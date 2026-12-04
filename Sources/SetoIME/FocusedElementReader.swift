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
    /// editor. The callback does not call AX; the main queue runs the handler.
    nonisolated(unsafe) private static var focusDirty = false
    private final class FocusWatchBox: @unchecked Sendable {
        var handler: (() -> Void)?
        func fire() { handler?() }
    }
    nonisolated(unsafe) private static let focusWatch = FocusWatchBox()

    static func addressBarFocused(bundleIdentifier: String?) -> Bool {
        guard AddressBar.isBrowser(bundleIdentifier) else { return false }
        guard trusted(prompt: true) else { return false }
        guard let element = applicationFocus(bundleIdentifier: bundleIdentifier, wake: .chrome) else { return false }
        return AddressBar.contains(snapshot(element), bundleIdentifier: bundleIdentifier)
    }

    /// VS Code and its forks are one bundle for the editor and the terminal.
    /// English defaults apply only when the focused node is xterm.js.
    /// The query runs off the input-method thread. During activateServer and
    /// handle the client is blocked waiting for us, so a synchronous AX call
    /// returns kAXErrorCannotComplete (-25204).
    static func scheduleEmbeddedTerminalFocus(bundleIdentifier: String?, completion: @escaping (TerminalFocus) -> Void) {
        TerminalLog.line("detect-enter bundle=\(bundleIdentifier ?? "nil") trust=\(AXIsProcessTrusted() ? 1 : 0)")
        guard let root = TerminalField.embeddedHostRoot(bundleIdentifier) else {
            TerminalLog.line("skip bundle=\(bundleIdentifier ?? "nil") host=0 trust=\(AXIsProcessTrusted() ? 1 : 0)")
            completion(.plain)
            return
        }
        guard trusted(prompt: true) else {
            TerminalLog.line("bundle=\(bundleIdentifier ?? "nil") root=\(root) trust=0 decision=unknown")
            completion(.unknown)
            return
        }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: root).map(\.processIdentifier)
        let front = NSWorkspace.shared.frontmostApplication
        let frontPID: pid_t? = {
            guard let front, front.bundleIdentifier == root || front.bundleIdentifier == bundleIdentifier else {
                return nil
            }
            return front.processIdentifier
        }()
        let pids = (frontPID.map { [$0] } ?? []) + running.filter { $0 != frontPID }
        TerminalLog.line(
            "pids root=\(root) running=\(running.map(String.init).joined(separator: ",")) chosen=\(pids.map(String.init).joined(separator: ",")) frontmost=\(front?.processIdentifier ?? 0) frontBundle=\(front?.bundleIdentifier ?? "nil")"
        )
        guard !pids.isEmpty else {
            TerminalLog.line("pid=missing root=\(root) decision=unknown succeeded=none")
            completion(.unknown)
            return
        }
        let serial = bumpProbeSerial()
        // The first delay lets activateServer/handle return so the client can answer AX.
        // The probe object is what crosses threads. The completion stays inside it and
        // runs only on the main queue, because it updates the input controller.
        EmbeddedTerminalProbe(
            serial: serial,
            pids: pids,
            delays: [0.08, 0.35, 0.8],
            completion: completion
        ).start()
    }

    static func cancelEmbeddedProbes() {
        _ = bumpProbeSerial()
    }

    /// Holds the caller's completion so only this object crosses to the background
    /// queue. The completion itself runs on the main queue.
    private final class EmbeddedTerminalProbe: @unchecked Sendable {
        let serial: Int
        let pids: [pid_t]
        let delays: [Double]
        let completion: (TerminalFocus) -> Void

        init(serial: Int, pids: [pid_t], delays: [Double], completion: @escaping (TerminalFocus) -> Void) {
            self.serial = serial
            self.pids = pids
            self.delays = delays
            self.completion = completion
        }

        func start() {
            step(0)
        }

        private func step(_ index: Int) {
            let wait = index == 0 ? delays[0] : delays[index] - delays[index - 1]
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + wait) { [self] in
                guard self.serial == currentProbeSerial() else { return }
                let result = probeOffMain(pids: self.pids, attempt: index + 1)
                guard self.serial == currentProbeSerial() else { return }
                if result.focus == .unknown, index + 1 < self.delays.count {
                    self.step(index + 1)
                    return
                }
                let focus = result.focus
                let pid = result.pid
                let approach = result.approach
                let attempt = index + 1
                DispatchQueue.main.async {
                    self.deliver(focus: focus, pid: pid, approach: approach, attempt: attempt)
                }
            }
        }

        private func deliver(focus: TerminalFocus, pid: pid_t, approach: String, attempt: Int) {
            guard serial == currentProbeSerial() else { return }
            if focus != .unknown {
                observeFocusChanges(pid: pid)
            }
            TerminalLog.line("result succeeded=\(approach) attempt=\(attempt) pid=\(pid) decision=\(focus.logName)")
            completion(focus)
        }
    }

    private struct ProbeResult: Sendable {
        var focus: TerminalFocus
        var pid: pid_t
        var approach: String
    }

    /// Tries the app element for each candidate pid, then the system-wide focused element.
    private static func probeOffMain(pids: [pid_t], attempt: Int) -> ProbeResult {
        for pid in pids {
            let result = readApplication(pid: pid, attempt: attempt)
            if result.focus != .unknown { return result }
        }
        return readSystemWide(allowed: pids, attempt: attempt)
    }

    private static func readApplication(pid: pid_t, attempt: Int) -> ProbeResult {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, backgroundTimeout)
        let wake = wakeEmbeddedTree(app)
        let (error, value) = copyValue(app, kAXFocusedUIElementAttribute)
        guard error == .success, let value else {
            TerminalLog.line("attempt=\(attempt) approach=app pid=\(pid) \(wake) focusedErr=\(error.rawValue) decision=unknown")
            return ProbeResult(focus: .unknown, pid: pid, approach: "none")
        }
        let decision = classifyElement(value as! AXUIElement)
        TerminalLog.line("attempt=\(attempt) approach=app pid=\(pid) \(wake) focusedErr=0 \(decision.detail) decision=\(decision.focus.logName)")
        return ProbeResult(focus: decision.focus, pid: pid, approach: "app")
    }

    private static func readSystemWide(allowed: [pid_t], attempt: Int) -> ProbeResult {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, backgroundTimeout)
        let (error, value) = copyValue(system, kAXFocusedUIElementAttribute)
        guard error == .success, let value else {
            TerminalLog.line("attempt=\(attempt) approach=systemWide focusedErr=\(error.rawValue) decision=unknown")
            return ProbeResult(focus: .unknown, pid: 0, approach: "none")
        }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, backgroundTimeout)
        var pid: pid_t = 0
        let pidError = AXUIElementGetPid(element, &pid)
        guard pidError == .success, allowed.contains(pid) else {
            TerminalLog.line("attempt=\(attempt) approach=systemWide pid=\(pid) pidErr=\(pidError.rawValue) pidMatch=0 decision=unknown")
            return ProbeResult(focus: .unknown, pid: pid, approach: "none")
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, backgroundTimeout)
        let wake = wakeEmbeddedTree(app)
        let (refreshedError, refreshed) = copyValue(app, kAXFocusedUIElementAttribute)
        let focusedValue = (refreshedError == .success ? refreshed : nil) ?? value
        let focused = focusedValue as! AXUIElement
        let decision = classifyElement(focused)
        TerminalLog.line("attempt=\(attempt) approach=systemWide pid=\(pid) pidMatch=1 \(wake) focusedErr=\(refreshedError.rawValue) \(decision.detail) decision=\(decision.focus.logName)")
        return ProbeResult(focus: decision.focus, pid: pid, approach: "systemWide")
    }

    private static let backgroundTimeout: Float = 1
    private static let serialLock = NSLock()
    nonisolated(unsafe) private static var probeSerial = 0

    private static func bumpProbeSerial() -> Int {
        serialLock.lock()
        defer { serialLock.unlock() }
        probeSerial += 1
        return probeSerial
    }

    private static func currentProbeSerial() -> Int {
        serialLock.lock()
        defer { serialLock.unlock() }
        return probeSerial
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
        DispatchQueue.main.async {
            focusWatch.fire()
        }
    }

    /// Installs the focus observer off the input-method callback. Mouse clicks
    /// inside Electron do not activate a new IMK context, so this notification
    /// is what starts a probe.
    static func watchEmbeddedHost(bundleIdentifier: String?, handler: @escaping () -> Void) {
        focusWatch.handler = handler
        guard let root = TerminalField.embeddedHostRoot(bundleIdentifier), trusted(prompt: false) else { return }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: root).map(\.processIdentifier)
        let front = NSWorkspace.shared.frontmostApplication
        let pid = (front?.bundleIdentifier == root || front?.bundleIdentifier == bundleIdentifier)
            ? front?.processIdentifier
            : running.first
        guard let pid, pid != 0 else { return }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08) {
            installObserver(pid: pid)
        }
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
        DispatchQueue.global(qos: .userInitiated).async {
            installObserver(pid: pid)
        }
    }

    /// AXObserverCreate talks to the app, so it stays off the input callback.
    /// The run-loop source is added on the main thread, where the callback runs.
    private static func installObserver(pid: pid_t) {
        if pid == observedPID, observer != nil { return }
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
        DispatchQueue.main.async {
            if let observer, observedPID != pid {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
                AXObserverRemoveNotification(observer, AXUIElementCreateApplication(observedPID), kAXFocusedUIElementChangedNotification as CFString)
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
            observer = created
            observedPID = pid
            TerminalLog.line("observer pid=\(pid) installed=1")
        }
    }

    /// Ask Chromium to build the web accessibility tree. AXDOMClassList is not
    /// present on the native window group until this happens. Both attributes
    /// are set on every probe: the tree can go back to sleep, and the first
    /// read after waking is often still the shallow tree.
    private static func wakeEmbeddedTree(_ app: AXUIElement) -> String {
        let manual = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let enhanced = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        let (windowError, windowValue) = copyValue(app, kAXFocusedWindowAttribute)
        var windowNote = "windowErr=\(windowError.rawValue)"
        if windowError == .success, let windowValue {
            let window = windowValue as! AXUIElement
            AXUIElementSetMessagingTimeout(window, backgroundTimeout)
            let windowManual = AXUIElementSetAttributeValue(window, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            let windowEnhanced = AXUIElementSetAttributeValue(window, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            windowNote = "windowErr=0 manualWindow=\(windowManual.rawValue) enhancedWindow=\(windowEnhanced.rawValue)"
        }
        return "manual=\(manual.rawValue) enhancedApp=\(enhanced.rawValue) \(windowNote)"
    }

    private static func classifyElement(_ element: AXUIElement) -> (focus: TerminalFocus, detail: String) {
        AXUIElementSetMessagingTimeout(element, backgroundTimeout)
        let start = deepestFocus(element)
        let probe = inspect(start)
        let focus = TerminalField.classify(
            domClassChain: probe.classes,
            role: probe.role,
            accessibilityLabels: probe.labels
        )
        let detail = "role=\(probe.role ?? "-") subrole=\(probe.subrole ?? "-") roleDescription=\(TerminalLog.clip(probe.roleDescription)) classes=\(probe.classText) title=\(TerminalLog.clip(probe.title)) description=\(TerminalLog.clip(probe.descriptionText))"
        return (focus, detail)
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
            AXUIElementSetMessagingTimeout(inner, backgroundTimeout)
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
            AXUIElementSetMessagingTimeout(parent, backgroundTimeout)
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

    private static func copyValue(_ element: AXUIElement, _ name: String) -> (AXError, CFTypeRef?) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return (error, error == .success ? value : nil)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        copyValue(element, name).1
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
    static let probe = "5"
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
