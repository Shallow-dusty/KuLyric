import AppKit
import KuLyricCore
import ServiceManagement
import SwiftUI

public struct BehaviorAndHotkeysView: View {
    @ObservedObject public var coordinator: LyricCoordinator
    @State private var localAccess = false
    @State private var cachedCount: Int = 0
    @State private var loginError: String?
    @State private var launchAtLogin: Bool = false

    public init(coordinator: LyricCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("酷狗行为与快捷键")
                        .font(.system(size: 24, weight: .bold))
                    Text("纯菜单栏静默运行（无 Dock 图标、不抢前台焦点），专注酷狗音乐体验")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                // Kugou integration
                groupCard(title: "酷狗音乐专属联动", icon: "music.note") {
                    Toggle("登录 macOS 时静默自启动（菜单栏后台运行）", isOn: Binding(
                        get: { launchAtLogin },
                        set: { enabled in
                            loginError = nil
                            do {
                                if enabled {
                                    try SMAppService.mainApp.register()
                                } else {
                                    try SMAppService.mainApp.unregister()
                                }
                                launchAtLogin = (SMAppService.mainApp.status == .enabled)
                            } catch {
                                loginError = error.localizedDescription
                                launchAtLogin = (SMAppService.mainApp.status == .enabled)
                            }
                        }
                    ))
                    if let loginError { Text(loginError).foregroundStyle(.red) }
                    if let issue = coordinator.connectionError { Text(issue).foregroundStyle(.orange) }
                    if let issue = coordinator.storageError { Text("听歌统计：" + issue).foregroundStyle(.red) }
                    Divider()
                    Toggle("仅响应酷狗音乐（忽略浏览器、视频及其他播放器）", isOn: $coordinator.config.onlyShowForKugou)
                    if !coordinator.config.onlyShowForKugou {
                        Toggle("允许将其他播放器的标题、作者和时长发送到酷狗搜词", isOn: $coordinator.config.allowOtherPlayerSearch)
                    }
                    Toggle("暂停播放后自动淡出隐藏桌面歌词", isOn: $coordinator.config.autoHideWhenPaused)

                    if coordinator.config.autoHideWhenPaused {
                        HStack(spacing: 12) {
                            Text("暂停隐藏延迟")
                                .frame(width: 110, alignment: .leading)
                            Slider(value: $coordinator.config.pauseHideDelaySeconds, in: 1...20, step: 1)
                            Text("\(Int(coordinator.config.pauseHideDelaySeconds)) 秒")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }

                    Divider()

                    Toggle("优先读取酷狗本机缓存的 KRC 歌词", isOn: $coordinator.config.preferLocalKugouCache)

                    HStack {
                        let ok = localAccess
                        Label(
                            ok ? "酷狗本地缓存目录可访问" : "酷狗缓存目录不可访问或尚未创建，可使用在线歌词",
                            systemImage: ok ? "checkmark.seal.fill" : "info.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(ok ? .green : .secondary)
                        Spacer()
                        if !ok {
                            Button("前往系统设置") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                // Anti-distraction & Privacy
                groupCard(title: "防打扰、锁定与时间校准", icon: "lock.shield") {
                    Toggle("锁定桌面歌词位置并开启鼠标点击穿透", isOn: $coordinator.config.isLocked)
                    Toggle("锁定状态下鼠标悬停自动淡化避让", isOn: $coordinator.config.fadeOnHoverWhenLocked)

                    if coordinator.config.fadeOnHoverWhenLocked {
                        HStack(spacing: 12) {
                            Text("避让时透明度")
                                .frame(width: 110, alignment: .leading)
                            Slider(value: $coordinator.config.hoverFadeOpacity, in: 0.05...0.6, step: 0.05)
                            Text("\(Int(coordinator.config.hoverFadeOpacity * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }

                    Toggle("尝试在屏幕捕获中隐藏歌词（会议共享前请实测或手动隐藏）", isOn: $coordinator.config.hideInScreenCapture)

                    Divider()

                    HStack {
                        Text("全局歌词偏移（正值提前）")
                        Spacer()
                        Stepper(
                            "\(coordinator.config.globalOffsetMs >= 0 ? "+" : "")\(coordinator.config.globalOffsetMs) ms",
                            value: $coordinator.config.globalOffsetMs,
                            in: -5000...5000,
                            step: 50
                        )
                        if coordinator.config.globalOffsetMs != 0 {
                            Button("归零") { coordinator.config.globalOffsetMs = 0 }
                                .controlSize(.small)
                        }
                    }
                }

                // Global Hotkeys
                groupCard(title: "全局快捷键（无需辅助功能权限）", icon: "keyboard") {
                    if !coordinator.unavailableShortcuts.isEmpty {
                        Text("注册失败，请检查快捷键冲突：" + coordinator.unavailableShortcuts.joined(separator: "、"))
                            .foregroundStyle(.orange)
                    }
                    ForEach(GlobalHotKeyAction.allCases, id: \.rawValue) { action in
                        HStack {
                            Text(action.title)
                                .font(.subheadline)
                            Spacer()
                            Text(action.shortcutDescription)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }

                // Cache & Storage
                groupCard(title: "本地数据与缓存", icon: "internaldrive") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("已缓存歌词：\(cachedCount) 首")
                                .font(.subheadline)
                            Text("数据目录：~/Library/Application Support/KuLyric")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("在访达中显示") {
                            let dir = coordinator.configStore.configURL.deletingLastPathComponent()
                            NSWorkspace.shared.activateFileViewerSelecting([dir])
                        }
                        .buttonStyle(.bordered)
                        Button("清空歌词缓存") {
                            coordinator.clearLyricCache()
                            cachedCount = coordinator.lyricClient.cachedFileCount()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(24)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            localAccess = coordinator.lyricClient.hasKugouLocalAccess
        }
        .onAppear {
            localAccess = coordinator.lyricClient.hasKugouLocalAccess
            cachedCount = coordinator.lyricClient.cachedFileCount()
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    private func groupCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }
}
