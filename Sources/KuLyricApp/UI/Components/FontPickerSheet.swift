import KuLyricCore
import SwiftUI

public struct FontPickerSheet: View {
    @Binding public var selectedFontName: String
    @Environment(\.dismiss) private var dismiss
    @State private var searchText: String = ""
    @State private var families: [String] = []

    public init(selectedFontName: Binding<String>) {
        self._selectedFontName = selectedFontName
    }

    private var filtered: [String] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return families }
        return families.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("选择系统字体")
                    .font(.headline)
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()

            TextField("搜索字体名称（如 PingFang、Songti、Kaiti、Helvetica…）", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal)
                .padding(.bottom, 10)

            Divider()

            List(filtered, id: \.self) { family in
                Button {
                    selectedFontName = family
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(family)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.primary)
                            Text("河岸灯光次第明 · KuLyric 123")
                                .font(LyricFontBuilder.swiftUIFont(name: family, size: 17, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if selectedFontName == family {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .contentShape(Rectangle())
                    .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 440, height: 500)
        .onAppear {
            if families.isEmpty {
                families = LyricFontBuilder.availableSystemFontFamilies()
            }
        }
    }
}
