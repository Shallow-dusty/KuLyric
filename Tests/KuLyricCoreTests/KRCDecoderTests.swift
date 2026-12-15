import XCTest
@testable import KuLyricCore

final class KRCDecoderTests: XCTestCase {
    func testEncryptAndDecryptKRCRoundTrip() throws {
        let sampleKRC = """
        [ti:河畔测试曲]
        [ar:测试歌手]
        [offset:150]
        [31260,4690]<0,1188,0>河 <1188,248,0>岸<1436,253,0>灯<1689,1496,0>光 <3185,252,0>次<3437,251,0>第<3688,1002,0>明
        [36385,2056]<0,112,0>小<112,188,0>船<300,313,0>驶<613,248,0>向<861,753,0>远<1614,442,0>方
        """
        let encrypted = try XCTUnwrap(KRCDecoder.encryptKRC(sampleKRC))
        XCTAssertEqual(Array(encrypted.prefix(4)), [107, 114, 99, 49]) // krc1

        let decrypted = try KRCDecoder.decryptKRC(encrypted)
        XCTAssertEqual(decrypted, sampleKRC)

        let parsed = KRCDecoder.parseKRCText(decrypted)
        XCTAssertEqual(parsed.title, "河畔测试曲")
        XCTAssertEqual(parsed.artist, "测试歌手")
        XCTAssertEqual(parsed.offsetMs, 150)
        XCTAssertTrue(parsed.hasWordTiming)
        XCTAssertEqual(parsed.lines.count, 2)
        XCTAssertEqual(parsed.lines[0].text, "河 岸灯光 次第明")
        XCTAssertEqual(parsed.lines[0].words.count, 7)
        XCTAssertEqual(parsed.lines[0].words[0].durationMs, 1188)
        XCTAssertEqual(parsed.lines[1].text, "小船驶向远方")
    }

    func testInvalidKRCHeaderThrows() {
        let bad = Data("notkrc".utf8)
        XCTAssertThrowsError(try KRCDecoder.decryptKRC(bad)) { error in
            XCTAssertEqual(error as? KRCError, .invalidHeader)
        }
    }

    func testLanguageTranslationAndRomanizationParsing() {
        let langJSON = """
        {"content":[{"type":1,"lyricContent":[["以下歌词翻译由文曲大模型提供"],["月亮升起了"]]},{"type":0,"lyricContent":[["hoshi","to"],["tsuki","ga noboru"]]}]}
        """
        let b64 = Data(langJSON.utf8).base64EncodedString()
        let krcText = """
        [ti:Night]
        [ar:Tester]
        [language:\(b64)]
        [1000,3000]<0,1500,0>星<1500,1500,0>と
        [4500,3000]<0,1500,0>月<1500,1500,0>が昇る
        """
        let parsed = KRCDecoder.parseKRCText(krcText)
        XCTAssertEqual(parsed.lines.count, 2)
        // First line watermark should be filtered out
        XCTAssertNil(parsed.lines[0].translation)
        XCTAssertEqual(parsed.lines[1].translation, "月亮升起了")
        XCTAssertEqual(parsed.lines[0].romanization, "hoshi to")
        XCTAssertEqual(parsed.lines[1].romanization, "tsuki ga noboru")
    }

    func testBlankInterludeLineDoesNotShiftTranslationsAndTrimKeepsWordAlignment() {
        let langJSON = """
        {"content":[{"type":1,"lyricContent":[["第一句翻译"],[""],["第二句翻译"]]},{"type":0,"lyricContent":[["di yi ju"],[""],["di er ju"]]}]}
        """
        let b64 = Data(langJSON.utf8).base64EncodedString()
        let krcText = """
        [language:\(b64)]
        [1000,2000]<0,200,0> <200,900,0>第一<1100,900,0>句\u{20}
        [3500,1500]<0,1500,0>\u{20}\u{20}\u{20}
        [5000,2000]<0,1000,0>第二<1000,1000,0>句
        """
        let parsed = KRCDecoder.parseKRCText(krcText)
        XCTAssertEqual(parsed.lines.count, 2)
        // Words must stay 1:1 aligned with cleaned text
        XCTAssertEqual(parsed.lines[0].text, "第一句")
        XCTAssertEqual(parsed.lines[0].words.map(\.text).joined(), "第一句")
        // Translations must NOT shift after the skipped blank interlude row
        XCTAssertEqual(parsed.lines[0].translation, "第一句翻译")
        XCTAssertEqual(parsed.lines[1].translation, "第二句翻译")
        XCTAssertEqual(parsed.lines[1].romanization, "di er ju")
    }

    func testStandardLRCWithMultiTagsAndBilingualLines() {
        let lrc = """
        [ti:Test Song]
        [ar:Tester]
        [00:10.50][00:30.00]Hello World
        [00:10.50]你好世界
        [00:20.000]Second Line
        """
        let parsed = KRCDecoder.parseLRCText(lrc)
        XCTAssertFalse(parsed.hasWordTiming)
        XCTAssertEqual(parsed.lines.count, 3)
        XCTAssertEqual(parsed.lines[0].startMs, 10_500)
        XCTAssertEqual(parsed.lines[0].text, "Hello World")
        XCTAssertEqual(parsed.lines[0].translation, "你好世界")
        XCTAssertEqual(parsed.lines[1].startMs, 20_000)
        XCTAssertEqual(parsed.lines[2].startMs, 30_000)
    }
}
