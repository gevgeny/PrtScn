import AppKit

// Permissions the assigned keys need. Requested when a key that needs them is assigned,
// not later on first use (e.g. Screen Recording on the first screenshot).
enum Permission: CaseIterable {
    case inputMonitoring, accessibility, screenRecording

    // Posted when the set of missing permissions may have changed (icon, menu header refresh).
    static let changed = Notification.Name("PermissionChanged")

    var title: String {
        switch self {
        case .inputMonitoring: "Input Monitoring"
        case .accessibility: "Accessibility"
        case .screenRecording: "Screen Recording"
        }
    }

    // Live checks; System Settings changes show up without a restart.
    var granted: Bool {
        switch self {
        case .inputMonitoring: CGPreflightListenEventAccess()
        case .accessibility: AXIsProcessTrusted()
        case .screenRecording: CGPreflightScreenCaptureAccess()
        }
    }

    var settingsURL: URL {
        let pane = switch self {
        case .inputMonitoring: "Privacy_ListenEvent"
        case .accessibility: "Privacy_Accessibility"
        case .screenRecording: "Privacy_ScreenCapture"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }

    // Any key -> Input Monitoring; a top-row key -> Accessibility (to block its media action);
    // a capture action -> Screen Recording.
    static var needed: [Permission] {
        let actions = Bindings.all.values
        var needed: [Permission] = []
        if !actions.isEmpty { needed.append(.inputMonitoring) }
        if Bindings.all.keys.contains(where: { $0.media != nil }) { needed.append(.accessibility) }
        if actions.contains(where: \.needsScreenRecording) { needed.append(.screenRecording) }
        return needed
    }

    static var missing: [Permission] { needed.filter { !$0.granted } }

    // System prompt only, like Babbler: it adds PrtScn to the System Settings list (switched off) and its
    // "Open System Settings" button goes straight there. macOS shows it once; later calls do nothing.
    func request() {
        print("[PrtScn] requesting \(title)")
        UserDefaults.standard.set(true, forKey: askedKey)
        switch self {
        case .inputMonitoring: CGRequestListenEventAccess()
        case .accessibility: AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screenRecording: CGRequestScreenCaptureAccess()
        }
    }

    // Menu button: the prompt if never shown, else Settings directly. Never both at once.
    func grant() {
        if UserDefaults.standard.bool(forKey: askedKey) { NSWorkspace.shared.open(settingsURL) } else { request() }
    }

    private var askedKey: String { "asked.\(self)" }

    static func requestMissing() {
        missing.forEach { $0.request() }
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

extension Action {
    var needsScreenRecording: Bool {
        switch self {
        case .pickColor: false // System loupe handles it itself.
        default: true
        }
    }
}

// Secure input (password fields, 1Password, Terminal's Secure Keyboard Entry) hides key presses from
// other apps. Fn and modifiers still arrive as flagsChanged; top-row keys sent as keyDown don't.
enum SecureInput {
    // App that turned secure input on, when it blocks an assigned key right now; nil otherwise.
    // ponytail: assumes top-row keys with a keyCode are blocked and NX system events (nx) aren't; unverified per key.
    static var blocker: String? {
        guard Bindings.all.keys.contains(where: { $0.media?.keyCodes.isEmpty == false }), let pid = pid() else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.localizedName ?? "An app"
    }

    // IOKit read, no subprocess; cheap enough for the 2 s poll. Same check as Babbler.
    private static func pid() -> pid_t? {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(root) }
        let users = IORegistryEntryCreateCFProperty(root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [[String: Any]]
        // Our own session only; another logged-in user may have secure input on.
        return users?.first { $0["kCGSSessionUserIDKey"] as? uid_t == getuid() }?["kCGSSessionSecureInputPID"] as? pid_t
    }
}
