import AppKit
import ApplicationServices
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
        guard let element = applicationFocus(bundleIdentifier: bundleIdentifier) else { return false }
        return AddressBar.contains(snapshot(element), bundleIdentifier: bundleIdentifier)
    }

    /// VS Code and its forks are one bundle for the editor and the terminal.
    /// English defaults apply only when the focused node is xterm.js.
    static func embeddedTerminalFocus(bundleIdentifier: String?) -> TerminalFocus {
        guard TerminalField.isEmbeddedHost(bundleIdentifier) else { return .plain }
        guard trusted(prompt: true) else { return .unknown }
        guard let element = applicationFocus(bundleIdentifier: bundleIdentifier) else { return .unknown }
        observeFocusChanges(bundleIdentifier: bundleIdentifier)
        focusDirty = false
        return classify(deepestFocus(element))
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
    private static func observeFocusChanges(bundleIdentifier: String?) {
        guard let pid = processIdentifier(bundleIdentifier), pid != observedPID else { return }
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            AXObserverRemoveNotification(observer, AXUIElementCreateApplication(observedPID), kAXFocusedUIElementChangedNotification as CFString)
        }
        var created: AXObserver?
        guard AXObserverCreate(pid, focusCallback, &created) == .success, let created else { return }
        let app = AXUIElementCreateApplication(pid)
        guard AXObserverAddNotification(created, app, kAXFocusedUIElementChangedNotification as CFString, nil) == .success else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        observedPID = pid
    }

    private static func applicationFocus(bundleIdentifier: String?) -> AXUIElement? {
        guard let pid = processIdentifier(bundleIdentifier) else { return nil }
        let app = AXUIElementCreateApplication(pid)
        // Chrome and Electron build the native accessibility tree only for
        // assistive clients. This asks them to keep it. Other apps ignore it.
        // AXEnhancedUserInterface is left unset: Chrome treats that as a
        // screen-reader session and shows its automation banner.
        if enablesChromiumAccessibility(bundleIdentifier), enabledPID != pid {
            enabledPID = pid
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        // A cold tree can take longer than 0.1s on the first query.
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let value = attribute(app, kAXFocusedUIElementAttribute) else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)
        return element
    }

    /// The web contents are often the focused node, with the textarea as that
    /// node's own focused child.
    private static func deepestFocus(_ element: AXUIElement) -> AXUIElement {
        let role = stringAttribute(element, kAXRoleAttribute)
        guard role == "AXWebArea" || role == "AXScrollArea" || role == "AXGroup",
              let value = attribute(element, kAXFocusedUIElementAttribute) else { return element }
        let inner = value as! AXUIElement
        AXUIElementSetMessagingTimeout(inner, 0.25)
        if stringAttribute(inner, kAXRoleAttribute) == role { return element }
        return inner
    }

    private static func classify(_ start: AXUIElement) -> TerminalFocus {
        var chain: [[String]] = []
        var labels: [String] = []
        var current = start
        let role = stringAttribute(start, kAXRoleAttribute)
        for index in 0..<8 {
            let classes = stringList(attribute(current, TerminalField.domClassListAttribute))
            if index == 0 {
                for name in [kAXDescriptionAttribute, kAXTitleAttribute] {
                    if let label = stringAttribute(current, name), !label.isEmpty {
                        labels.append(label)
                    }
                }
            }
            chain.append(classes)
            if TerminalField.decides(classes) { break }
            guard let value = attribute(current, kAXParentAttribute) else { break }
            let parent = value as! AXUIElement
            AXUIElementSetMessagingTimeout(parent, 0.25)
            let parentRole = stringAttribute(parent, kAXRoleAttribute)
            if parentRole == kAXWindowRole || parentRole == kAXApplicationRole || parentRole == "AXWebArea" {
                break
            }
            current = parent
        }
        return TerminalField.classify(domClassChain: chain, role: role, accessibilityLabels: labels)
    }

    private static func enablesChromiumAccessibility(_ bundleIdentifier: String?) -> Bool {
        bundleIdentifier == "com.google.Chrome" || TerminalField.isEmbeddedHost(bundleIdentifier)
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
    private static func processIdentifier(_ bundleIdentifier: String?) -> pid_t? {
        guard let bundleIdentifier else { return nil }
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == bundleIdentifier {
            return front.processIdentifier
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?.processIdentifier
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
