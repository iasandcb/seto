import AppKit
import ApplicationServices
import os
import SetoCore

/// Reads the system-wide focused element through Accessibility. Without the
/// Accessibility permission this returns nil and nothing changes.
enum FocusedElementReader {
    nonisolated(unsafe) private static var prompted = false
    nonisolated(unsafe) private static var enabledPID: pid_t = 0
    nonisolated(unsafe) private static var observer: AXObserver?
    nonisolated(unsafe) private static var observedPID: pid_t = 0
    /// Set from the accessibility callback when focus moves inside the embedded
    /// editor. The key path reads it; the callback itself does not call AX.
    nonisolated(unsafe) private static var focusDirty = false

    static func addressBarFocused(bundleIdentifier: String?) -> Bool {
        guard AddressBar.isBrowser(bundleIdentifier) else { return false }
        guard trusted(prompt: true) else { return false }
        guard let element = applicationFocus(bundleIdentifier: bundleIdentifier, wake: .chrome) else { return false }
        return AddressBar.contains(snapshot(element), bundleIdentifier: bundleIdentifier)
    }

    /// VS Code and its forks are one bundle for the editor and the terminal.
    /// English defaults apply only when the focused node is xterm.js.
    /// Chromium hides the web tree until an assistive client sets
    /// AXManualAccessibility and, on Electron, AXEnhancedUserInterface.
    static func embeddedTerminalFocus(bundleIdentifier: String?) -> TerminalFocus {
        // Before any bundle or permission gate, so a missed host still leaves a trace.
        TerminalLog.line("detect-enter bundle=\(bundleIdentifier ?? "nil") trust=\(AXIsProcessTrusted() ? 1 : 0)")
        guard let root = TerminalField.embeddedHostRoot(bundleIdentifier) else {
            TerminalLog.line("skip bundle=\(bundleIdentifier ?? "nil") host=0 trust=\(AXIsProcessTrusted() ? 1 : 0)")
            return .plain
        }
        guard trusted(prompt: true) else {
            TerminalLog.line("bundle=\(bundleIdentifier ?? "nil") root=\(root) trust=0 decision=unknown")
            return .unknown
        }
        guard let pid = processIdentifier(root) else {
            TerminalLog.line("bundle=\(bundleIdentifier ?? "nil") root=\(root) trust=1 pid=missing frontmost=\(frontmostBundle()) decision=unknown")
            return .unknown
        }
        let app = AXUIElementCreateApplication(pid.pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        let wake = wakeEmbeddedTree(app)
        guard let value = attribute(app, kAXFocusedUIElementAttribute) else {
            TerminalLog.line("bundle=\(bundleIdentifier ?? "nil") pid=\(pid.pid) source=\(pid.source) trust=1 \(wake) focused=missing decision=unknown")
            return .unknown
        }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)
        observeFocusChanges(pid: pid.pid)
        focusDirty = false
        let start = deepestFocus(element)
        let probe = inspect(start)
        let decision = TerminalField.classify(
            domClassChain: probe.classes,
            role: probe.role,
            accessibilityLabels: probe.labels
        )
        TerminalLog.line(
            "bundle=\(bundleIdentifier ?? "nil") root=\(root) pid=\(pid.pid) source=\(pid.source) trust=1 \(wake) role=\(probe.role ?? "-") subrole=\(probe.subrole ?? "-") roleDescription=\(TerminalLog.clip(probe.roleDescription)) classes=\(probe.classText) title=\(TerminalLog.clip(probe.title)) description=\(TerminalLog.clip(probe.descriptionText)) decision=\(decision.logName)"
        )
        return decision
    }

    static func hasPendingFocusChange() -> Bool {
        focusDirty
    }

    static func consumeFocusDirty() -> Bool {
        let dirty = focusDirty
        focusDirty = false
        return dirty
    }

    private static let focusCallback: AXObserverCallback = { _, _, _, _ in
        focusDirty = true
    }

    private static func trusted(prompt: Bool) -> Bool {
        if AXIsProcessTrusted() { return true }
        if prompt, !prompted {
            prompted = true
            // The value of kAXTrustedCheckOptionPrompt, which Swift 6
            // treats as shared mutable state.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        return false
    }

    /// Electron reports DOM focus moves on the application element once the
    /// accessibility tree is awake. One observer covers every window of that pid.
    private static func observeFocusChanges(pid: pid_t) {
        guard pid != observedPID else { return }
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            AXObserverRemoveNotification(observer, AXUIElementCreateApplication(observedPID), kAXFocusedUIElementChangedNotification as CFString)
        }
        var created: AXObserver?
        guard AXObserverCreate(pid, focusCallback, &created) == .success, let created else {
            TerminalLog.line("observer pid=\(pid) create=failed")
            return
        }
        let app = AXUIElementCreateApplication(pid)
        let added = AXObserverAddNotification(created, app, kAXFocusedUIElementChangedNotification as CFString, nil)
        guard added == .success else {
            TerminalLog.line("observer pid=\(pid) add=\(added.rawValue)")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        observedPID = pid
    }

    /// Ask Chromium to build the web accessibility tree. AXDOMClassList is not
    /// present on the native window group until this happens. Both attributes
    /// are set on every probe: the tree can go back to sleep, and the first
    /// read after waking is often still the shallow tree.
    private static func wakeEmbeddedTree(_ app: AXUIElement) -> String {
        let manual = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let enhanced = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        var windowNote = "window=missing"
        if let value = attribute(app, kAXFocusedWindowAttribute) {
            let window = value as! AXUIElement
            AXUIElementSetMessagingTimeout(window, 0.25)
            let windowManual = AXUIElementSetAttributeValue(window, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            let windowEnhanced = AXUIElementSetAttributeValue(window, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            windowNote = "manualWindow=\(windowManual.rawValue) enhancedWindow=\(windowEnhanced.rawValue)"
        }
        return "manual=\(manual.rawValue) enhancedApp=\(enhanced.rawValue) \(windowNote)"
    }

    private enum TreeWake {
        /// Chrome's omnibox. Manual accessibility once per pid; the enhanced
        /// flag makes Chrome show its automation banner.
        case chrome
    }

    private static func applicationFocus(bundleIdentifier: String?, wake: TreeWake) -> AXUIElement? {
        guard let pid = processIdentifier(bundleIdentifier) else { return nil }
        let app = AXUIElementCreateApplication(pid.pid)
        if wake == .chrome, enabledPID != pid.pid {
            enabledPID = pid.pid
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        // A cold tree can take longer than 0.1s on the first query.
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let value = attribute(app, kAXFocusedUIElementAttribute) else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)
        return element
    }

    /// The web contents are often the focused node. Keyboard focus is that
    /// node's focused child, sometimes several groups down.
    private static func deepestFocus(_ element: AXUIElement) -> AXUIElement {
        var current = element
        for _ in 0..<10 {
            let role = stringAttribute(current, kAXRoleAttribute)
            let container = role.map { containerRoles.contains($0) } ?? true
            guard container, let value = attribute(current, kAXFocusedUIElementAttribute) else { break }
            let inner = value as! AXUIElement
            if CFEqual(inner as CFTypeRef, current as CFTypeRef) { break }
            AXUIElementSetMessagingTimeout(inner, 0.25)
            current = inner
            let classes = stringList(attribute(current, TerminalField.domClassListAttribute))
            if TerminalField.decides(classes) { break }
        }
        return current
    }

    private static let containerRoles: Set<String> = [
        "AXWebArea", "AXScrollArea", "AXGroup", "AXSplitGroup", "AXLayoutArea",
        "AXBrowser", "AXUnknown", "AXGenericElement", "AXWindow", "AXApplication",
    ]

    private struct Probe {
        var role: String?
        var subrole: String?
        var roleDescription: String?
        var classes: [[String]]
        var title: String?
        var descriptionText: String?
        var labels: [String] {
            [descriptionText, title].compactMap { value in
                guard let value, !value.isEmpty else { return nil }
                return value
            }
        }
        var classText: String {
            let joined = classes.flatMap { $0 }.joined(separator: ",")
            return joined.isEmpty ? "-" : TerminalLog.clip(joined, limit: 240)
        }
    }

    private static func inspect(_ start: AXUIElement) -> Probe {
        var classes: [[String]] = []
        var current = start
        let role = stringAttribute(start, kAXRoleAttribute)
        let subrole = stringAttribute(start, kAXSubroleAttribute)
        let roleDescription = stringAttribute(start, kAXRoleDescriptionAttribute)
        let descriptionText = stringAttribute(start, kAXDescriptionAttribute)
        let title = stringAttribute(start, kAXTitleAttribute)
        for _ in 0..<10 {
            let nodeClasses = stringList(attribute(current, TerminalField.domClassListAttribute))
            classes.append(nodeClasses)
            if TerminalField.decides(nodeClasses) { break }
            guard let value = attribute(current, kAXParentAttribute) else { break }
            let parent = value as! AXUIElement
            AXUIElementSetMessagingTimeout(parent, 0.25)
            let parentRole = stringAttribute(parent, kAXRoleAttribute)
            if parentRole == kAXWindowRole || parentRole == kAXApplicationRole || parentRole == "AXWebArea" {
                break
            }
            current = parent
        }
        return Probe(
            role: role,
            subrole: subrole,
            roleDescription: roleDescription,
            classes: classes,
            title: title,
            descriptionText: descriptionText
        )
    }

    private static func snapshot(_ element: AXUIElement) -> FocusedElement {
        let role = stringAttribute(element, kAXRoleAttribute)
        return FocusedElement(
            role: role,
            subrole: stringAttribute(element, kAXSubroleAttribute),
            identifier: stringAttribute(element, kAXIdentifierAttribute),
            insideWebArea: role == "AXWebArea" || hasWebAreaAncestor(element)
        )
    }

    /// The frontmost app when it is the client, otherwise its first instance.
    private static func processIdentifier(_ bundleIdentifier: String?) -> (pid: pid_t, source: String)? {
        guard let bundleIdentifier else { return nil }
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == bundleIdentifier {
            return (front.processIdentifier, "frontmost")
        }
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first {
            return (running.processIdentifier, "running")
        }
        return nil
    }

    private static func frontmostBundle() -> String {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil"
    }

    private static func hasWebAreaAncestor(_ element: AXUIElement) -> Bool {
        var current = element
        for _ in 0..<64 {
            guard let value = attribute(current, kAXParentAttribute) else { return false }
            let parent = value as! AXUIElement
            let role = stringAttribute(parent, kAXRoleAttribute)
            if role == "AXWebArea" { return true }
            if role == kAXWindowRole || role == kAXApplicationRole { return false }
            current = parent
        }
        return false
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    private static func stringList(_ value: CFTypeRef?) -> [String] {
        guard let value else { return [] }
        if let list = value as? [String] { return list }
        if let list = value as? NSArray {
            return list.compactMap { $0 as? String }
        }
        if let text = value as? String {
            return text.split(whereSeparator: \.isWhitespace).map(String.init)
        }
        return []
    }
}

enum TerminalLog {
    /// Bumped when the logging path changes, so Console and `strings` can
    /// prove which binary is running.
    static let probe = "3"
    private static let logger = Logger(subsystem: "com.ias.inputmethod.seto", category: "terminal")
    private static let oslog = OSLog(subsystem: "com.ias.inputmethod.seto", category: "terminal")

    static func line(_ message: String) {
        let text = "probe=\(probe) \(message)"
        // .default (Logger.notice / os_log type .default) is stored and is what
        // `log stream` shows without --info. Logger.info is memory-only and
        // `log show` never returns it.
        logger.notice("Seto.terminal \(text, privacy: .public)")
        os_log("Seto.terminal %{public}@", log: oslog, type: .default, text as NSString)
        NSLog("Seto.terminal %@", text)
    }

    static func clip(_ value: String?, limit: Int = 160) -> String {
        guard let value, !value.isEmpty else { return "-" }
        let single = value.replacingOccurrences(of: "\n", with: " ")
        guard single.count > limit else { return single }
        return String(single.prefix(limit)) + "…"
    }
}

private extension TerminalFocus {
    var logName: String {
        switch self {
        case .terminal: "terminal"
        case .plain: "plain"
        case .unknown: "unknown"
        }
    }
}
