import Testing
@testable import SetoCore

@Test func nativeTerminalIsOnlyTerminalApp() {
    #expect(TerminalField.isNativeTerminal("com.apple.Terminal"))
    #expect(!TerminalField.isNativeTerminal("com.microsoft.VSCode"))
    #expect(!TerminalField.isNativeTerminal("com.googlecode.iterm2"))
    #expect(!TerminalField.isNativeTerminal(nil))
    #expect(!TerminalField.isEmbeddedHost("com.apple.Terminal"))
}

@Test func embeddedHostsShareTheXtermTerminalButNotTheBundlePolicy() {
    #expect(TerminalField.embeddedHostBundleIdentifiers == [
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.vscodium",
        "com.vscodium.VSCodiumInsiders",
        "com.visualstudio.code.oss",
        "com.todesktop.230313mzl4w4u92",
    ])
    for bundle in TerminalField.embeddedHostBundleIdentifiers {
        #expect(TerminalField.isEmbeddedHost(bundle))
        #expect(!TerminalField.isNativeTerminal(bundle))
    }
    #expect(TerminalField.isEmbeddedHost("com.microsoft.VSCode.helper"))
    #expect(TerminalField.embeddedHostRoot("com.microsoft.VSCode.helper.Renderer") == "com.microsoft.VSCode")
    #expect(TerminalField.embeddedHostRoot("com.todesktop.230313mzl4w4u92.helper") == "com.todesktop.230313mzl4w4u92")
    #expect(!TerminalField.isEmbeddedHost("com.microsoft.VSCodeExtra"))
    #expect(!TerminalField.isEmbeddedHost(nil))
}

@Test func xtermHelperTextareaIsTheIntegratedTerminal() {
    let focus = TerminalField.classify(
        domClassChain: [[TerminalField.xtermHelperTextareaClass]],
        role: "AXTextArea",
        accessibilityLabels: ["Editor content"]
    )
    #expect(focus == .terminal)
}

@Test func xtermRootAboveTheFocusedNodeStillCounts() {
    let focus = TerminalField.classify(
        domClassChain: [["xterm-screen"], ["terminal", "xterm", "focus"]],
        role: "AXGroup"
    )
    #expect(focus == .terminal)
}

@Test func monacoEditorInTheSameAppStaysPlain() {
    let namedLikeATerminal = TerminalField.classify(
        domClassChain: [["inputarea"], ["monaco-editor"]],
        role: "AXTextArea",
        accessibilityLabels: ["Terminal.swift, editor"]
    )
    let labelLooksLikeTheTerminal = TerminalField.classify(
        domClassChain: [[TerminalField.editorTextareaClass]],
        role: "AXTextArea",
        accessibilityLabels: ["Terminal 1, zsh"]
    )
    #expect(namedLikeATerminal == .plain)
    #expect(labelLooksLikeTheTerminal == .plain)
    #expect(TerminalField.decides(["inputarea"]))
    #expect(TerminalField.decides(["monaco-editor"]))
}

@Test func terminalLabelIsAFallbackOnlyWhenClassesAreMissing() {
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXTextArea", accessibilityLabels: ["Terminal 1, zsh"]) == .terminal)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXTextArea", accessibilityLabels: ["터미널 2"]) == .terminal)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXTextField", accessibilityLabels: ["Terminal input"]) == .terminal)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXTextArea", accessibilityLabels: ["터미널 입력"]) == .terminal)
    #expect(TerminalField.classify(
        domClassChain: [[]],
        role: "AXTextArea",
        accessibilityLabels: ["Terminal 1, zsh\nRun the command: Toggle Screen Reader Accessibility Mode"]
    ) == .terminal)
    #expect(TerminalField.classify(
        domClassChain: [[]],
        role: "AXTextArea",
        accessibilityLabels: ["터미널 1 환경이 부실합니다. 자세한 정보를 보려면 '환경 정보 표시' 명령을 실행하세요."]
    ) == .terminal)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXTextArea", accessibilityLabels: ["Terminal"]) == .plain)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXTextArea", accessibilityLabels: ["편집기 콘텐츠"]) == .plain)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXTextArea", accessibilityLabels: ["Editor content"]) == .plain)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXList", accessibilityLabels: ["Terminal 1 bash"]) == .plain)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXTextArea", accessibilityLabels: []) == .unknown)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXWebArea", accessibilityLabels: ["Visual Studio Code"]) == .unknown)
}

@Test func shallowElectronContainerIsNotTheEditor() {
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXGroup", accessibilityLabels: []) == .unknown)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXWindow", accessibilityLabels: ["Visual Studio Code"]) == .unknown)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXGroup", accessibilityLabels: ["Terminal 1, zsh"]) == .terminal)
    #expect(TerminalField.classify(domClassChain: [[]], role: "AXGroup", accessibilityLabels: ["터미널 1"]) == .terminal)
}

@Test func editorClassBeatsALaterXtermAncestor() {
    let focus = TerminalField.classify(
        domClassChain: [["inputarea"], ["xterm"]],
        role: "AXTextArea",
        accessibilityLabels: ["Terminal 1"]
    )
    #expect(focus == .plain)
}
