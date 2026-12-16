import AppKit
import KuLyricCore
import SwiftUI

private let kKuLyricActivateNotification = Notification.Name("com.asgard.kulyric.activateDashboard")

@MainActor
final class DashboardState: ObservableObject {
    @Published var selection: DashboardSection = .overview
}

@MainActor
final class KuLyricAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private var coordinator: LyricCoordinator!
    private var overlayController: LyricOverlayWindowController!
    private var hotKeyManager: HotKeyManager!
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var popoverOutsideClickMonitor: Any?
    private var dashboardWindow: NSWindow?
    private let dashboardState = DashboardState()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Enforce single instance: if already running, ask the existing instance to open its dashboard and exit.
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0 != NSRunningApplication.current }
            if !others.isEmpty {
                DistributedNotificationCenter.default().post(
                    name: kKuLyricActivateNotification,
                    object: nil
                )
                NSApp.terminate(nil)
                return
            }
        }

        // Pure background menu bar agent: no Dock icon, never steals foreground unless Dashboard is explicitly opened.
        NSApp.setActivationPolicy(.accessory)

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleExternalActivate(_:)),
            name: kKuLyricActivateNotification,
            object: nil
        )

        coordinator = LyricCoordinator()
        overlayController = LyricOverlayWindowController(coordinator: coordinator)

        setupMenuBar()
        setupHotKeys()

        coordinator.start()
        if CommandLine.arguments.contains("--choose-kugou-directory") {
            openDashboard(section: .behavior)
            coordinator.chooseKugouFolder()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        DistributedNotificationCenter.default().removeObserver(self)
        removePopoverOutsideMonitor()
        hotKeyManager?.unregisterAll()
        overlayController?.cleanup()
        coordinator?.shutdown()
    }

    @objc private func handleExternalActivate(_ note: Notification) {
        openDashboard(section: .overview)
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "music.quarternote.3", accessibilityDescription: "KuLyric")
            img?.isTemplate = true
            button.image = img
            button.toolTip = "KuLyric · 酷狗桌面歌词与听歌统计"
            button.action = #selector(togglePopover(_:))
            button.target = self
        }

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        pop.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(
                coordinator: coordinator,
                onOpenDashboard: { [weak self] section in
                    self?.popover.performClose(nil)
                    self?.openDashboard(section: section)
                },
                onQuit: {
                    NSApp.terminate(nil)
                }
            )
        )
        popover = pop
    }

    private func setupHotKeys() {
        hotKeyManager = HotKeyManager { [weak self] action in
            guard let self else { return }
            switch action {
            case .toggleVisibility:
                self.coordinator.toggleVisibility()
            case .toggleLock:
                self.coordinator.toggleLock()
            case .toggleOrientation:
                self.coordinator.toggleOrientation()
            case .offsetEarlier:
                self.coordinator.adjustCurrentTrackOffset(by: GlobalHotKeyAction.offsetEarlier.deltaMs)
            case .offsetLater:
                self.coordinator.adjustCurrentTrackOffset(by: GlobalHotKeyAction.offsetLater.deltaMs)
            }
        }
        coordinator.unavailableShortcuts = hotKeyManager.registerAll().map(\.shortcutDescription)
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            installPopoverOutsideMonitor()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        removePopoverOutsideMonitor()
    }

    private func installPopoverOutsideMonitor() {
        removePopoverOutsideMonitor()
        popoverOutsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.popover.isShown else { return }
                self.popover.performClose(nil)
            }
        }
    }

    private func removePopoverOutsideMonitor() {
        if let m = popoverOutsideClickMonitor {
            NSEvent.removeMonitor(m)
            popoverOutsideClickMonitor = nil
        }
    }

    private func openDashboard(section: DashboardSection) {
        dashboardState.selection = section

        if let win = dashboardWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = DashboardWindowRoot(
            coordinator: coordinator,
            state: dashboardState,
            onSnapPosition: { [weak self] pos in
                self?.overlayController.snapTo(pos)
            }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "KuLyric · 酷狗桌面歌词与听歌统计"
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.contentViewController = NSHostingController(rootView: rootView)
        dashboardWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // Closing the dashboard returns KuLyric silently to the menu bar without quitting.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender == dashboardWindow {
            sender.orderOut(nil)
            return false
        }
        return true
    }
}

private struct DashboardWindowRoot: View {
    @ObservedObject var coordinator: LyricCoordinator
    @ObservedObject var state: DashboardState
    var onSnapPosition: (OverlaySnapPosition) -> Void

    var body: some View {
        MainDashboardView(
            coordinator: coordinator,
            selection: $state.selection,
            onSnapPosition: onSnapPosition
        )
    }
}

@main
struct KuLyricLauncher {
    static func main() {
        let app = NSApplication.shared
        let delegate = KuLyricAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
