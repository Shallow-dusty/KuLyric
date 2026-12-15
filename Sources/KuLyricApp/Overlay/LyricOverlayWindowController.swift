import AppKit
import Combine
import KuLyricCore
import SwiftUI

public enum OverlaySnapPosition: String, CaseIterable, Identifiable {
    case bottomCenter = "底部居中"
    case topCenter = "顶部居中"
    case rightCenter = "右侧居中（竖屏推荐）"
    case leftCenter = "左侧居中（竖屏推荐）"

    public var id: String { rawValue }
}

private final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Borderless non-activating panel:
/// - Window strictly wraps the visible lyric card (WYSIWYG: what you see is the exact drag area)
/// - Uses an explicit AppKit modal tracking loop for dragging so macOS never clamps or snaps back against invisible walls
/// - Clicks inside the compact floating controls pill pass straight to SwiftUI buttons
/// - Command + Scroll Wheel smoothly resizes lyric font in place
final class NonActivatingLyricPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    var onManualDragStarted: (() -> Void)?
    var onManualDragEnded: (() -> Void)?
    var onCommandScrollDelta: ((CGFloat) -> Void)?
    var controlBarRectInWindow: CGRect = .zero
    var isControlBarVisible: Bool = false

    /// Unrestricted free placement across the entire display & multi-display space.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }

    override func sendEvent(_ event: NSEvent) {
        guard !ignoresMouseEvents else {
            super.sendEvent(event)
            return
        }

        if event.type == .scrollWheel, event.modifierFlags.contains(.command) {
            let delta = event.scrollingDeltaY
            if abs(delta) > 0.2 {
                onCommandScrollDelta?(delta)
            }
            return
        }

        if event.type == .leftMouseDown {
            let loc = event.locationInWindow
            if isControlBarVisible && controlBarRectInWindow.contains(loc) {
                super.sendEvent(event)
                return
            }

            // Explicit modal drag loop: 100% unrestricted movement, zero lost mouseUp, zero bounce-back
            let startMouse = NSEvent.mouseLocation
            let startOrigin = frame.origin
            onManualDragStarted?()
            NSCursor.closedHand.set()

            while let next = nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
                if next.type == .leftMouseDragged {
                    let cur = NSEvent.mouseLocation
                    let dx = cur.x - startMouse.x
                    let dy = cur.y - startMouse.y
                    setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
                } else if next.type == .leftMouseUp {
                    break
                }
            }

            NSCursor.arrow.set()
            onManualDragEnded?()
            return
        }

        super.sendEvent(event)
    }
}

private struct OverlaySizePreferenceKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 1 && next.height > 1 {
            value = next
        }
    }
}

struct ControlBarFrame: Equatable, Sendable {
    var rect: CGRect = .zero
    var visible = false

    func hitRect(height: CGFloat) -> CGRect {
        guard visible, rect.width > 1, rect.height > 1 else { return .zero }
        return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
            .insetBy(dx: -4, dy: -4)
    }
}

private struct ControlBarFramePreferenceKey: PreferenceKey {
    static let defaultValue = ControlBarFrame()
    static func reduce(value: inout ControlBarFrame, nextValue: () -> ControlBarFrame) {
        // A sibling without a toolbar contributes the default (empty) preference.
        // It must not erase the frame emitted by the visible controls.
        let next = nextValue()
        if next.visible, next.rect.width > 1, next.rect.height > 1 { value = next }
    }
}

private struct OverlayRootView: View {
    @ObservedObject var coordinator: LyricCoordinator
    @ObservedObject var hoverState: OverlayHoverState
    var maxHorizontalWidth: CGFloat
    var maxVerticalHeight: CGFloat
    var onMeasuredSize: (CGSize) -> Void
    var onControlBarFrame: (CGRect, Bool) -> Void

    var body: some View {
        let cfg = coordinator.config
        let showControls = (!cfg.isLocked && hoverState.isMouseInside)
            || (cfg.isLocked && hoverState.isOptionHeld && hoverState.isMouseInside)
        let isUnlockedHover = !cfg.isLocked && hoverState.isMouseInside
        let lockedFadeOpacity = (cfg.isLocked && cfg.fadeOnHoverWhenLocked && hoverState.isMouseInside && !hoverState.isOptionHeld)
            ? cfg.hoverFadeOpacity
            : 1.0

        VStack(spacing: 6) {
            if cfg.orientation == .horizontal {
                if showControls { controlsSlot(compact: false).transition(.opacity) }
                HorizontalLyricView(
                    coordinator: coordinator,
                    isHoveringUnlocked: isUnlockedHover,
                    maxContentWidth: maxHorizontalWidth
                )
            } else {
                VerticalLyricView(
                    coordinator: coordinator,
                    isHoveringUnlocked: isUnlockedHover,
                    maxAvailableHeight: maxVerticalHeight, maxAvailableWidth: maxHorizontalWidth
                )
                if showControls { controlsSlot(compact: true).transition(.opacity) }
            }
        }
        .padding(4)
        // Always measure true natural content size in both horizontal & vertical modes (clamped by maxHorizontalWidth/maxVerticalHeight)
        .fixedSize(horizontal: true, vertical: true)
        .background(
            GeometryReader { geo in
                Color.clear
                    .preference(key: OverlaySizePreferenceKey.self, value: geo.size)
            }
        )
        .onPreferenceChange(OverlaySizePreferenceKey.self) { size in
            if size.width > 10 && size.height > 10 {
                onMeasuredSize(size)
            }
        }
        .onPreferenceChange(ControlBarFramePreferenceKey.self) { frame in
            onControlBarFrame(frame.rect, frame.visible)
        }
        .opacity(cfg.overallOpacity * lockedFadeOpacity)
        .animation(.easeOut(duration: 0.16), value: hoverState.isMouseInside)
        .animation(.easeOut(duration: 0.16), value: hoverState.isOptionHeld)
        .coordinateSpace(name: "OverlayRootSpace")
    }

    private func controlsSlot(compact: Bool) -> some View {
        OverlayQuickControlsBar(coordinator: coordinator, compact: compact)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: ControlBarFramePreferenceKey.self,
                        value: ControlBarFrame(rect: geo.frame(in: .named("OverlayRootSpace")), visible: true)
                    )
                }
            )
    }
}

@MainActor
private final class OverlayHoverState: ObservableObject {
    @Published var isMouseInside: Bool = false
    @Published var isOptionHeld: Bool = false
}

@MainActor
public final class LyricOverlayWindowController: NSObject, NSWindowDelegate {
    private let coordinator: LyricCoordinator
    private let hoverState = OverlayHoverState()
    private(set) var panel: NonActivatingLyricPanel!
    private let mouseLocation: () -> NSPoint
    private var hostingView: DraggableHostingView<OverlayRootView>!
    private var cancellables: Set<AnyCancellable> = []
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?

    private var isProgrammaticFrameUpdate = false
    private var isUserDragging = false
    private var hoverUpdateScheduled = false
    private var lastScrollAdjustTime: TimeInterval = 0
    private var lastControlBarSwiftUIRect: CGRect = .zero
    private var measuredSizes: [LyricOrientation: CGSize] = [:]
    private var snapped: OverlaySnapPosition?
    private var lastAlignment: LyricTextAlignment?
    private var lastDirection: KuLyricCore.VerticalDirection?
    private var maxHorizontalWidth: CGFloat = 1040

    private var currentAnchor: CGPoint = .zero
    private var hasInitializedAnchor = false

    public init(coordinator: LyricCoordinator, mouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation }) {
        self.coordinator = coordinator
        self.mouseLocation = mouseLocation
        super.init()
        setupPanel()
        bindCoordinator()
        setupMouseAndModifierMonitors()
        NotificationCenter.default.addObserver(self, selector: #selector(screenEnvironmentChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        restoreAnchorAndFrame(for: coordinator.config.orientation)
        syncPanelProperties(coordinator.config)
        updateVisibility(coordinator.overlayShouldShow)
    }

    public func cleanup() {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m) }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m) }
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m) }
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m) }
        globalMouseMonitor = nil
        localMouseMonitor = nil
        globalFlagsMonitor = nil
        localFlagsMonitor = nil
        NotificationCenter.default.removeObserver(self)
        panel?.orderOut(nil)
    }

    public func snapTo(_ position: OverlaySnapPosition) {
        snapped = position
        let screen = activeScreen()
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let origin: CGPoint

        switch position {
        case .bottomCenter:
            origin = CGPoint(
                x: visible.midX - size.width / 2,
                y: visible.minY + 18
            )
        case .topCenter:
            origin = CGPoint(
                x: visible.midX - size.width / 2,
                y: visible.maxY - size.height - 12
            )
        case .rightCenter:
            origin = CGPoint(
                x: visible.maxX - size.width - 14,
                y: visible.midY - size.height / 2
            )
        case .leftCenter:
            origin = CGPoint(
                x: visible.minX + 14,
                y: visible.midY - size.height / 2
            )
        }

        setPanelFrame(CGRect(origin: origin, size: size))
        captureAnchorFromPanelFrame()
        if !hoverState.isMouseInside { persistCurrentFrame() }
    }

    // MARK: - Setup

    private func setupPanel() {
        let screenVisible = activeScreen().visibleFrame
        maxHorizontalWidth = min(1040, max(160, screenVisible.width - 136))
        let maxVHeight = min(620, max(280, screenVisible.height * 0.70))

        let initialRect = CGRect(x: 200, y: 120, width: 480, height: 120)
        panel = NonActivatingLyricPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.delegate = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true

        panel.onManualDragStarted = { [weak self] in
            self?.snapped = nil
            self?.isUserDragging = true
        }
        panel.onManualDragEnded = { [weak self] in
            guard let self else { return }
            self.isUserDragging = false
            self.screenEnvironmentChanged()
            self.captureAnchorFromPanelFrame()
            if let size = self.measuredSizes[self.coordinator.config.orientation] { self.handleMeasuredContentSize(size) }
            self.persistCurrentFrame()
        }
        panel.onCommandScrollDelta = { [weak self] delta in
            self?.handleCommandScroll(delta)
        }

        let root = OverlayRootView(
            coordinator: coordinator,
            hoverState: hoverState,
            maxHorizontalWidth: maxHorizontalWidth,
            maxVerticalHeight: maxVHeight,
            onMeasuredSize: { [weak self] newSize in
                DispatchQueue.main.async {
                    self?.handleMeasuredContentSize(newSize)
                }
            },
            onControlBarFrame: { [weak self] swiftUIRect, visible in
                DispatchQueue.main.async {
                    self?.updateControlBarHitRect(swiftUIRect: swiftUIRect, visible: visible)
                }
            }
        )
        hostingView = DraggableHostingView(rootView: root)
        hostingView.sizingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = hostingView
    }

    private func bindCoordinator() {
        coordinator.$overlayShouldShow
            .removeDuplicates()
            .sink { [weak self] shouldShow in
                self?.updateVisibility(shouldShow)
            }
            .store(in: &cancellables)

        coordinator.onConfigChanged = { [weak self] cfg in
            self?.syncPanelProperties(cfg)
        }

        coordinator.onOrientationChanged = { [weak self] newOrientation in
            self?.snapped = nil
            self?.restoreAnchorAndFrame(for: newOrientation)
        }
    }

    private func setupMouseAndModifierMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshHoverStateThrottled()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseEntered, .mouseExited]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.refreshHoverStateThrottled()
            }
            return event
        }
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.updateOptionModifier(event.modifierFlags.contains(.option))
            }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.updateOptionModifier(event.modifierFlags.contains(.option))
            }
            return event
        }
    }

    // MARK: - Tight Content-Wrapping & Anchor Geometry

    private func handleMeasuredContentSize(_ measured: CGSize) {
        let screen = activeScreen().visibleFrame
        let maxW = screen.width - 16
        let targetW = min(maxW, ceil(max(116, measured.width)))
        let targetH = min(screen.height - 16, ceil(max(40, measured.height)))
        let newSize = CGSize(width: targetW, height: targetH)
        measuredSizes[coordinator.config.orientation] = newSize

        guard !isUserDragging else { return }

        let oldSize = panel.frame.size
        if abs(oldSize.width - targetW) < 1.5 && abs(oldSize.height - targetH) < 1.5 {
            updateControlBarHitRect(swiftUIRect: lastControlBarSwiftUIRect, visible: panel.isControlBarVisible)
            return
        }

        if !hasInitializedAnchor {
            restoreAnchorAndFrame(for: coordinator.config.orientation)
            return
        }

        let targetOrigin = originForSize(newSize, anchor: currentAnchor, orientation: coordinator.config.orientation)
        setPanelFrame(CGRect(origin: targetOrigin, size: newSize))
        if let snapped { snapTo(snapped) } else { keepPartiallyOnScreen() }
        updateControlBarHitRect(swiftUIRect: lastControlBarSwiftUIRect, visible: panel.isControlBarVisible)
    }

    private func updateControlBarHitRect(swiftUIRect: CGRect, visible: Bool) {
        lastControlBarSwiftUIRect = swiftUIRect
        panel.isControlBarVisible = visible
        panel.controlBarRectInWindow = ControlBarFrame(rect: swiftUIRect, visible: visible).hitRect(height: panel.frame.height)
    }

    private func restoreAnchorAndFrame(for orientation: LyricOrientation) {
        let visible = activeScreen().visibleFrame
        let saved = (orientation == .horizontal) ? coordinator.config.horizontalFrame : coordinator.config.verticalFrame

        let size = measuredSizes[orientation] ?? saved.map { CGSize(width: max(40, min(visible.width, $0.width)), height: max(40, min(visible.height, $0.height))) }
            ?? (orientation == .horizontal ? CGSize(width: 480, height: 100) : CGSize(width: 140, height: 400))
        if let saved {
            let savedRect = CGRect(x: saved.x, y: saved.y, width: saved.width, height: saved.height)
            currentAnchor = anchorPoint(from: savedRect, orientation: orientation)
            hasInitializedAnchor = true
            let origin = originForSize(size, anchor: currentAnchor, orientation: orientation)
            setPanelFrame(CGRect(origin: origin, size: size))
            keepPartiallyOnScreen()
            captureAnchorFromPanelFrame()
        } else {
            let defaultOrigin: CGPoint
            if orientation == .horizontal {
                defaultOrigin = CGPoint(
                    x: visible.midX - size.width / 2,
                    y: visible.minY + 24
                )
            } else {
                defaultOrigin = CGPoint(
                    x: visible.maxX - size.width - 18,
                    y: visible.midY - size.height / 2
                )
            }
            setPanelFrame(CGRect(origin: defaultOrigin, size: size))
            captureAnchorFromPanelFrame()
        }
    }

    private func anchorPoint(from rect: CGRect, orientation: LyricOrientation) -> CGPoint {
        switch orientation {
        case .horizontal:
            switch coordinator.config.horizontalAlignment {
            case .leading: return CGPoint(x: rect.minX, y: rect.minY)
            case .center: return CGPoint(x: rect.midX, y: rect.minY)
            case .trailing: return CGPoint(x: rect.maxX, y: rect.minY)
            }
        case .vertical:
            if coordinator.config.verticalDirection == .rightToLeft {
                return CGPoint(x: rect.maxX, y: rect.maxY)
            } else {
                return CGPoint(x: rect.minX, y: rect.maxY)
            }
        }
    }

    private func originForSize(_ size: CGSize, anchor: CGPoint, orientation: LyricOrientation) -> CGPoint {
        switch orientation {
        case .horizontal:
            let x: CGFloat
            switch coordinator.config.horizontalAlignment {
            case .leading: x = anchor.x
            case .center: x = anchor.x - size.width / 2
            case .trailing: x = anchor.x - size.width
            }
            return CGPoint(x: x, y: anchor.y)
        case .vertical:
            let x = (coordinator.config.verticalDirection == .rightToLeft)
                ? (anchor.x - size.width)
                : anchor.x
            return CGPoint(x: x, y: anchor.y - size.height)
        }
    }

    private func captureAnchorFromPanelFrame() {
        currentAnchor = anchorPoint(from: panel.frame, orientation: coordinator.config.orientation)
        hasInitializedAnchor = true
    }

    private func keepPartiallyOnScreen() {
        guard !NSScreen.screens.isEmpty else { return }
        var frame = panel.frame
        let bounds = activeScreen().visibleFrame.insetBy(dx: 8, dy: 8)
        frame.size.width = min(bounds.width, frame.width)
        frame.size.height = min(bounds.height, frame.height)
        frame.origin.x = max(bounds.minX, min(frame.minX, bounds.maxX - frame.width))
        frame.origin.y = max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
        if frame != panel.frame { setPanelFrame(frame) }
    }

    @objc private func screenEnvironmentChanged() {
        guard !isUserDragging, !NSScreen.screens.isEmpty, hostingView != nil else { return }
        let visible = activeScreen().visibleFrame
        maxHorizontalWidth = min(1040, max(160, visible.width - 136))
        hostingView.rootView.maxHorizontalWidth = maxHorizontalWidth
        hostingView.rootView.maxVerticalHeight = min(620, max(140, visible.height * 0.70))
        if let snapped { snapTo(snapped) } else { keepPartiallyOnScreen() }
        captureAnchorFromPanelFrame()
    }

    public func windowDidChangeScreen(_ notification: Notification) {
        guard !isProgrammaticFrameUpdate else { return }
        screenEnvironmentChanged()
    }

    // MARK: - Interaction Helpers

    private func handleCommandScroll(_ delta: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastScrollAdjustTime < 0.05 { return }
        lastScrollAdjustTime = now
        let step: Double = delta > 0 ? 1.5 : -1.5
        coordinator.config.fontSize = min(72, max(16, coordinator.config.fontSize + step))
    }

    private func refreshHoverStateThrottled() {
        guard panel.isVisible else {
            if hoverState.isMouseInside { hoverState.isMouseInside = false }
            return
        }
        guard !hoverUpdateScheduled else { return }
        hoverUpdateScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in
            guard let self else { return }
            self.hoverUpdateScheduled = false
            if self.panel.isVisible { self.updateHover() }
        }
    }

    func updateHover() {
        let mouseLoc = mouseLocation()
        let inside = panel.frame.contains(mouseLoc)
        if hoverState.isMouseInside != inside {
            hoverState.isMouseInside = inside
        }
        let opt = NSEvent.modifierFlags.contains(.option)
        updateOptionModifier(opt)
    }

    private func updateOptionModifier(_ held: Bool) {
        if hoverState.isOptionHeld != held {
            hoverState.isOptionHeld = held
            syncClickThrough(coordinator.config)
        }
    }

    private func syncPanelProperties(_ cfg: LyricAppearanceConfig) {
        if lastAlignment != nil && (lastAlignment != cfg.horizontalAlignment || lastDirection != cfg.verticalDirection) {
            captureAnchorFromPanelFrame()
        }
        lastAlignment = cfg.horizontalAlignment
        lastDirection = cfg.verticalDirection
        panel.sharingType = cfg.hideInScreenCapture ? .none : .readOnly
        syncClickThrough(cfg)
    }

    private func syncClickThrough(_ cfg: LyricAppearanceConfig) {
        let effectiveLocked = cfg.isLocked && !hoverState.isOptionHeld
        panel.ignoresMouseEvents = effectiveLocked
    }

    private func updateVisibility(_ shouldShow: Bool) {
        if shouldShow {
            panel.orderFrontRegardless()
            updateHover()
        } else {
            panel.orderOut(nil)
            hoverState.isMouseInside = false
        }
    }

    private func activeScreen() -> NSScreen {
        panel?.screen ?? NSScreen.main ?? NSScreen.screens.first!
    }

    private func setPanelFrame(_ frame: CGRect) {
        isProgrammaticFrameUpdate = true
        panel.setFrame(frame, display: true, animate: false)
        isProgrammaticFrameUpdate = false
    }

    // MARK: - NSWindowDelegate

    public func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticFrameUpdate, !isUserDragging else { return }
        captureAnchorFromPanelFrame()
        persistCurrentFrame()
    }

    private func persistCurrentFrame() {
        let f = panel.frame
        let saved = WindowRect(x: f.origin.x, y: f.origin.y, width: f.size.width, height: f.size.height)
        if coordinator.config.orientation == .horizontal {
            coordinator.config.horizontalFrame = saved
        } else {
            coordinator.config.verticalFrame = saved
        }
    }
}
