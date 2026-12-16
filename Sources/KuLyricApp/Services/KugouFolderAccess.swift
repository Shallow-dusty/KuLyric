import AppKit
import Foundation

/// Keep a user-selected folder open for the lifetime of local matching. The
/// bookmark is only a way to reopen the picker grant; actual access is probed
/// against SQLite, never inferred from successful bookmark resolution.
@MainActor
final class KugouFolderAccess {
    let directory: URL
    private let defaults: UserDefaults
    private let key = "kugouDataFolderBookmark"
    private var activeScope: URL?

    init(directory: URL, defaults: UserDefaults = .standard) {
        self.directory = directory
        self.defaults = defaults
    }

    var hasBookmark: Bool { defaults.data(forKey: key) != nil }

    func accepts(_ url: URL) -> Bool {
        url.isFileURL && url.standardizedFileURL.path == directory.standardizedFileURL.path
    }

    func choose(completion: @escaping @MainActor (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "选择酷狗数据目录"
        panel.prompt = "选择此目录"
        panel.message = "请选择 com.kugou.mac.Music 文件夹（内含 kugou3.sqlite 和 Caches）。KuLyric 只读访问。"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = directory
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            completion(url)
        }
    }

    func activate(_ url: URL) {
        guard accepts(url) else { return }
        stop()
        if url.startAccessingSecurityScopedResource() { activeScope = url }
    }

    func remember(_ url: URL) -> Bool {
        guard accepts(url) else { return false }
        let options: URL.BookmarkCreationOptions = [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
        // Non-sandboxed ad-hoc builds may only support a standard bookmark.
        guard let data = (try? url.bookmarkData(options: options)) ?? (try? url.bookmarkData(options: [])) else { return false }
        defaults.set(data, forKey: key)
        return true
    }

    func restore() {
        guard activeScope == nil, let data = defaults.data(forKey: key) else { return }
        var stale = false
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI, .withoutMounting]
        guard let url = (try? URL(resolvingBookmarkData: data, options: options, bookmarkDataIsStale: &stale)) ??
                (try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)),
              accepts(url) else { return }
        activate(url)
        if stale { _ = remember(url) }
    }

    func stop() {
        activeScope?.stopAccessingSecurityScopedResource()
        activeScope = nil
    }

    func forget() {
        stop()
        defaults.removeObject(forKey: key)
    }
}
