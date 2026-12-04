/// Whether an embedded editor's focused field should use terminal defaults.
public enum TerminalFocus: Equatable, Sendable {
    /// The xterm.js field is focused.
    case terminal
    /// Some other field in that app. The editor must keep ordinary behavior.
    case plain
    /// Accessibility did not answer. The app is not treated as a terminal.
    case unknown
}

/// Terminal.app is a terminal in every field, so its bundle id is enough.
/// VS Code and its forks are not: the editor and the integrated terminal share
/// one bundle, and only xterm.js's helper textarea should start in English.
public enum TerminalField {
    public static let nativeBundleIdentifier = "com.apple.Terminal"
    /// Chromium exposes an element's CSS classes under this attribute.
    public static let domClassListAttribute = "AXDOMClassList"
    /// The textarea xterm.js focuses for keyboard and IME input.
    public static let xtermHelperTextareaClass = "xterm-helper-textarea"
    /// The terminal widget root (`div.terminal.xterm`).
    public static let xtermRootClass = "xterm"
    /// Monaco's hidden textarea. Present on the editor, absent on the terminal.
    public static let editorTextareaClass = "inputarea"
    public static let editorRootClass = "monaco-editor"

    /// Electron editors that embed the same xterm.js terminal. The bundle alone
    /// never selects terminal defaults; the focused element has to as well.
    public static let embeddedHostBundleIdentifiers: Set<String> = [
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.vscodium",
        "com.vscodium.VSCodiumInsiders",
        "com.visualstudio.code.oss",
        "com.todesktop.230313mzl4w4u92",
    ]

    public static func isNativeTerminal(_ bundleIdentifier: String?) -> Bool {
        bundleIdentifier == nativeBundleIdentifier
    }

    public static func isEmbeddedHost(_ bundleIdentifier: String?) -> Bool {
        bundleIdentifier.map(embeddedHostBundleIdentifiers.contains) ?? false
    }

    /// Class lists walk from the focused node toward the window. The first
    /// decisive node wins, so an editor textarea is plain even if a label
    /// happens to contain the word Terminal.
    public static func decides(_ classes: [String]) -> Bool {
        isXterm(classes) || isEditor(classes)
    }

    /// `role` and `accessibilityLabels` are the focused element's AX role,
    /// AXDescription, and AXTitle. Role description is intentionally absent:
    /// a textarea's role description is "text area" (or "텍스트 영역"), and a
    /// bare "Terminal" string also matches editor tabs named Terminal.
    public static func classify(
        domClassChain: [[String]],
        role: String? = nil,
        accessibilityLabels: [String] = []
    ) -> TerminalFocus {
        for classes in domClassChain {
            if isXterm(classes) { return .terminal }
            if isEditor(classes) { return .plain }
        }
        if acceptsTerminalLabel(role), accessibilityLabels.contains(where: matchesTerminalLabel) {
            return .terminal
        }
        if domClassChain.contains(where: { !$0.isEmpty }) { return .plain }
        if let role, !textEntryRoles.contains(role) {
            // A web area's document title is not the field. Ask again once the
            // inner textarea exists. Any other non-text role is a real answer.
            if role == "AXWebArea" || role == "AXScrollArea" { return .unknown }
            return .plain
        }
        if !accessibilityLabels.isEmpty { return .plain }
        return .unknown
    }

    private static let textEntryRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox"]

    private static func isXterm(_ classes: [String]) -> Bool {
        classes.contains(xtermHelperTextareaClass) || classes.contains(xtermRootClass)
    }

    private static func isEditor(_ classes: [String]) -> Bool {
        classes.contains(editorTextareaClass) || classes.contains(editorRootClass)
    }

    /// A web area's title is not the field's name. Only a text field can fall
    /// back to the label xterm and VS Code put on the helper textarea.
    private static func acceptsTerminalLabel(_ role: String?) -> Bool {
        guard let role else { return true }
        return textEntryRoles.contains(role)
    }

    /// English and Korean VS Code strings. Other locales need the CSS class,
    /// which is not translated. The label is only used when Chromium did not
    /// expose a class list.
    static func matchesTerminalLabel(_ raw: String) -> Bool {
        let line = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? raw
        let value = trim(line)
        if value == "Terminal input" || value == "터미널 입력" { return true }
        for prefix in ["Terminal ", "터미널 "] {
            guard value.hasPrefix(prefix) else { continue }
            var rest = value.dropFirst(prefix.count)
            guard let first = rest.first, first.isASCII, first.isNumber else { continue }
            rest = rest.dropFirst()
            while let next = rest.first, next.isASCII, next.isNumber {
                rest = rest.dropFirst()
            }
            if rest.isEmpty || rest.first == "," || rest.first == " " { return true }
        }
        return false
    }

    private static func trim(_ value: String) -> String {
        var view = value[...]
        while let first = view.first, first.isWhitespace { view = view.dropFirst() }
        while let last = view.last, last.isWhitespace { view = view.dropLast() }
        return String(view)
    }
}
