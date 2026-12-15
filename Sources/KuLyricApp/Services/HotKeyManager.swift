import Carbon
import Foundation

public enum GlobalHotKeyAction: UInt32, CaseIterable, Sendable {
    case toggleVisibility = 1
    case toggleLock = 2
    case toggleOrientation = 3
    case offsetEarlier = 4
    case offsetLater = 5

    var deltaMs: Int { self == .offsetEarlier ? 100 : (self == .offsetLater ? -100 : 0) }

    public var title: String {
        switch self {
        case .toggleVisibility: return "显示 / 隐藏桌面歌词"
        case .toggleLock: return "锁定 / 解锁歌词穿透"
        case .toggleOrientation: return "切换横屏 / 竖屏模式"
        case .offsetEarlier: return "歌词时间提前 0.1 秒"
        case .offsetLater: return "歌词时间延后 0.1 秒"
        }
    }

    public var shortcutDescription: String {
        switch self {
        case .toggleVisibility: return "⌃ ⌥ ⌘ L"
        case .toggleLock: return "⌃ ⌥ ⌘ K"
        case .toggleOrientation: return "⌃ ⌥ ⌘ V"
        case .offsetEarlier: return "⌃ ⌥ ⌘ ["
        case .offsetLater: return "⌃ ⌥ ⌘ ]"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .toggleVisibility: return UInt32(kVK_ANSI_L)
        case .toggleLock: return UInt32(kVK_ANSI_K)
        case .toggleOrientation: return UInt32(kVK_ANSI_V)
        case .offsetEarlier: return UInt32(kVK_ANSI_LeftBracket)
        case .offsetLater: return UInt32(kVK_ANSI_RightBracket)
        }
    }
}

@MainActor
public final class HotKeyManager {
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?
    private let onAction: (GlobalHotKeyAction) -> Void

    private static weak var activeInstance: HotKeyManager?

    public init(onAction: @escaping (GlobalHotKeyAction) -> Void) {
        self.onAction = onAction
        Self.activeInstance = self
    }

    public func registerAll() -> [GlobalHotKeyAction] {
        var failed: [GlobalHotKeyAction] = []
        unregisterAll()

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if status == noErr, hotKeyID.signature == 0x4B4C5952, let action = GlobalHotKeyAction(rawValue: hotKeyID.id) {
                Task { @MainActor in
                    HotKeyManager.activeInstance?.onAction(action)
                }
                return noErr
            }
            return OSStatus(eventNotHandledErr)
        }

        let installed = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )

        guard installed == noErr else { return GlobalHotKeyAction.allCases }

        let modifiers: UInt32 = UInt32(cmdKey | optionKey | controlKey)
        let signature: OSType = 0x4B4C5952 // 'KLYR'

        for action in GlobalHotKeyAction.allCases {
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: signature, id: action.rawValue)
            let status = RegisterEventHotKey(
                action.keyCode,
                modifiers,
                hkID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs.append(ref)
            } else { failed.append(action) }
        }
        return failed
    }

    public func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }
}
