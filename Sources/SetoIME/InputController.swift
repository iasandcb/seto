import AppKit
import Carbon
import InputMethodKit
import SetoCore
import SetoSupport
import os

@objc(SebeolInputController)
final class SebeolInputController: IMKInputController, NSMenuDelegate {
    private static func makeSession(mode: Language = .korean) -> Session {
        let session = Session(
            lexicon: SharedLexicon.lexicon,
            autoSwitch: Preferences.autoSwitch,
            mode: mode,
            typos: SharedTypoLog.store,
            layout: Preferences.layout
        )
        session.correctsTypos = Preferences.correctsTypos
        return session
    }
    private var session = SebeolInputController.makeSession()
    private var sawCapsLockDown = false
    private var shiftSpaceTracker = ShiftSpaceToggleTracker()
    private var active = false
    private var clientUpdateDepth = 0
    private var unmarkedSelection: NSRange?
    private var unmarkedSelectionAdvance = 0
    /// Last marked Hangul sent to the client. Safari can drop the marked
    /// range after the first `setMarkedText` in an empty field and leave that
    /// text in the document, so the next mark has to replace this string.
    private var lastMarkedText = ""
    /// Terminal and a browser address bar start with automatic conversion off
    /// for this input context. A manual toggle can override that until the
    /// next context activation.
    private var contextAutoSwitchOverride: Bool?
    /// A browser address bar also turns typo correction off, the same way.
    private var contextCorrectsTyposOverride: Bool?
    /// A browser context that was not an address bar at activation. The
    /// browser may move accessibility focus after IMK activates, so the first
    /// typed key checks once more.
    private var pendingAddressBarCheck: String?
    /// This context is Terminal.app or an embedded xterm field, even when the
    /// English-default preference is off, so toggling that preference reapplies.
    private var contextIsTerminal = false
    /// VS Code keeps one input client for the editor and the terminal. The
    /// first plain key, a caret jump, a new input client, or an accessibility
    /// focus change reads the focused element again.
    private var pendingEmbeddedTerminalCheck: String?
    /// Inconclusive accessibility reads. A shallow Electron tree is not treated
    /// as the editor, so the next keys try again until the web tree answers.
    private var embeddedReadAttempts = 0
    private var anchoredClientToken: String?
    /// One handle() trace per activation, even when the client token is stable.
    private var loggedHandleForActivation = false
    /// Drops a late accessibility answer after the field or the app has changed.
    private var embeddedProbeGeneration = 0
    /// The delayed probe must not be replaced by the key that is still inside handle().
    private var embeddedProbeInFlight = false
    /// A focus notification arrived while a probe was running, or the cached
    /// field decision no longer matches the screen.
    private var embeddedProbeStale = true
    private var embeddedProbeQueued = false
    private var embeddedProbeTrigger = "activate"
    /// Mode and automatic conversion in the editor, saved on the way into the
    /// integrated terminal and restored on the way back.
    private var editorStateBeforeTerminal: (mode: Language, autoSwitch: Bool)?
    private var embeddedWatchBundle: String?
    /// Ignores the focus notification our own accessibility read can produce.
    private var embeddedProbeStartedAt = Date.distantPast

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        loggedHandleForActivation = false
        if let client = sender as? IMKTextInput {
            CompositionLog.client("activate", client: client, preedit: session.preedit, lastMarked: lastMarkedText)
        } else {
            CompositionLog.line("activate client=nil preedit=\(session.preedit) lastMarked=\(lastMarkedText)")
        }
        // Browser address bars always start in English. Terminal.app does too
        // when that preference is on. VS Code's editor and integrated terminal
        // share a bundle, so only a focused xterm field uses terminal defaults.
        // A fresh session also drops the previous field's English context and
        // undo history.
        let bundleIdentifier = resolvedBundle(sender as? IMKTextInput)
        let clientID = (sender as? IMKTextInput)?.uniqueClientIdentifierString() ?? "-"
        TerminalLog.line("activate active=\(active ? 1 : 0) bundle=\(bundleIdentifier ?? "nil") client=\(clientID) trust=\(AXIsProcessTrusted() ? 1 : 0)")
        if !active {
            // VS Code cannot answer AX until this call returns, so the probe is async.
            beginInputContext(
                bundleIdentifier: bundleIdentifier,
                addressBar: TerminalField.isEmbeddedHost(bundleIdentifier)
                    ? false
                    : FocusedElementReader.addressBarFocused(bundleIdentifier: bundleIdentifier),
                embeddedTerminal: false,
                recheckEmbeddedTerminal: TerminalField.isEmbeddedHost(bundleIdentifier)
            )
            if TerminalField.isEmbeddedHost(bundleIdentifier) {
                ensureEmbeddedWatch(bundleIdentifier)
                embeddedProbeStale = true
                requestEmbeddedTerminalFocus(bundleIdentifier, trigger: "activate")
            }
        } else if TerminalField.isEmbeddedHost(bundleIdentifier) {
            // Same controller, new field inside VS Code. Bundle id did not change.
            ensureEmbeddedWatch(bundleIdentifier)
            embeddedProbeStale = true
            requestEmbeddedTerminalFocus(bundleIdentifier, trigger: "activate")
        } else if TerminalField.isNativeTerminal(bundleIdentifier), !contextIsTerminal {
            beginInputContext(bundleIdentifier: bundleIdentifier)
        }
        active = true
        let owner = ObjectIdentifier(self)
        let mode = session.mode
        let layout = session.layout
        let autoSwitch = session.autoSwitch
        // IMK's Objective-C callbacks run on the main thread but do not carry
        // Swift actor annotations. Bridge this menu into the main actor below.
        nonisolated(unsafe) let statusMenu = NSMenu(title: "세토")
        statusMenu.delegate = self
        MainActor.assumeIsolated {
            ModeStatusItem.shared.activate(owner: owner, mode: mode, layout: layout,
                                           autoSwitch: autoSwitch, menu: statusMenu)
        }
    }

    // Kept separate from IMK activation so the reset can be exercised by a
    // mock client without an InputMethodKit server connection.
    // `embeddedTerminal` is the xterm field inside VS Code and its forks.
    // Their bundle id alone stays Korean so the editor is unchanged.
    func beginInputContext(
        bundleIdentifier: String? = nil,
        addressBar: Bool = false,
        embeddedTerminal: Bool = false,
        recheckEmbeddedTerminal: Bool = false
    ) {
        let terminalContext = TerminalField.isNativeTerminal(bundleIdentifier)
            || (embeddedTerminal && TerminalField.isEmbeddedHost(bundleIdentifier))
        contextIsTerminal = terminalContext
        let terminalUsesEnglishDefaults = terminalContext && Preferences.terminalUsesEnglishDefaults
        let mode: Language = terminalUsesEnglishDefaults || addressBar ? .english : .korean
        contextAutoSwitchOverride = terminalUsesEnglishDefaults || addressBar ? false : nil
        contextCorrectsTyposOverride = addressBar ? false : nil
        pendingAddressBarCheck = !addressBar && AddressBar.isBrowser(bundleIdentifier) ? bundleIdentifier : nil
        // The first plain key reads again, including when activation already
        // saw the terminal: focus can move to the editor before that key.
        pendingEmbeddedTerminalCheck = recheckEmbeddedTerminal && TerminalField.isEmbeddedHost(bundleIdentifier)
            ? bundleIdentifier : nil
        session = Self.makeSession(mode: mode)
        session.autoSwitch = contextAutoSwitchOverride ?? Preferences.autoSwitch
        session.correctsTypos = contextCorrectsTyposOverride ?? Preferences.correctsTypos
        TerminalLog.line(
            "context bundle=\(bundleIdentifier ?? "nil") terminal=\(terminalContext ? 1 : 0) englishDefaults=\(terminalUsesEnglishDefaults ? 1 : 0) mode=\(mode == .english ? "english" : "korean") autoSwitch=\(session.autoSwitch ? 1 : 0)"
        )
        sawCapsLockDown = false
        unmarkedSelection = nil
        unmarkedSelectionAdvance = 0
        lastMarkedText = ""
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        let mask = NSEvent.EventTypeMask([.keyDown, .flagsChanged])
        return Int(mask.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, let client = sender as? IMKTextInput else { return false }
        CompositionLog.handle(event, client: client, preedit: session.preedit, lastMarked: lastMarkedText)
        let fieldChanged = reconcileComposition(client: client)
        if event.type == .flagsChanged {
            if IsSecureEventInputEnabled() {
                apply(session.discard(), client: client)
                return false
            }
            shiftSpaceTracker.shiftChanged(isDown: event.modifierFlags.contains(.shift))
            syncPreferences(client: client)
            return handleFlags(event, client: client)
        }
        guard event.type == .keyDown else { return false }

        let clientChanged = clientTokenChanged(client)
        if clientChanged || !loggedHandleForActivation {
            loggedHandleForActivation = true
            TerminalLog.line("handle bundle=\(resolvedBundle(client) ?? "nil") client=\(client.uniqueClientIdentifierString() ?? "-") changed=\(clientChanged ? 1 : 0) trust=\(AXIsProcessTrusted() ? 1 : 0)")
        }

        let secure = IsSecureEventInputEnabled()
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        SharedTypingStatistics.store.record(
            keyCode: event.keyCode,
            shift: flags.contains(.shift),
            shortcut: !flags.intersection([.command, .control, .option]).isEmpty,
            secure: secure
        )
        if secure {
            apply(session.discard(), client: client)
            return false
        }
        let plainKey = flags.intersection([.command, .control, .option]).isEmpty
        refreshEmbeddedTerminal(client: client, fieldChanged: fieldChanged, clientChanged: clientChanged)
        if let browser = pendingAddressBarCheck, plainKey {
            pendingAddressBarCheck = nil
            if FocusedElementReader.addressBarFocused(bundleIdentifier: browser) {
                beginInputContext(bundleIdentifier: browser, addressBar: true)
                updateModeStatus()
            }
        }
        syncPreferences(client: client)
        let shortcutFlags = flags.intersection([.command, .control, .option, .shift])
        let isAutoSwitchHotkey = flags.contains(.control) && flags.contains(.shift)
            && !flags.contains(.command) && !flags.contains(.option)
        let isAutoSwitchHotkeyKey = event.keyCode == 0x28 // Physical K
        if isAutoSwitchHotkey, isAutoSwitchHotkeyKey {
            toggleAutoSwitch()
            return true
        }
        let isTerminalDefaultsHotkeyKey = event.keyCode == 0x11 // Physical T
        if isAutoSwitchHotkey, isTerminalDefaultsHotkeyKey {
            toggleTerminalDefaults()
            return true
        }
        // Control+Shift+Delete (Backspace, keyCode 51). Drop a stuck mark and
        // pending conversion state without changing 한/영.
        if isAutoSwitchHotkey, event.keyCode == Keymap.delete {
            resetTangledInput(client: client)
            return true
        }
        if shortcutFlags == .control {
            let arrow: Character?
            switch Keymap.qwertyCharacter(keyCode: event.keyCode, shift: false) {
            case ",": arrow = "←"
            case ".": arrow = "→"
            default: arrow = nil
            }
            if let arrow {
                apply(session.input(arrow), client: client)
                return true
            }
        }
        if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
            apply(session.commitDisplayed(), client: client)
            return false
        }

        if event.keyCode == Keymap.delete {
            if let completion = inlineCompletion(client: client) {
                // The app deletes only the selected completion. Dropping the
                // last key here would leave the token one key short of the
                // text on screen.
                unmarkedSelection = NSRange(location: completion.location, length: 0)
                unmarkedSelectionAdvance = 0
                return false
            }
            let update = session.backspace()
            updateModeStatus()
            guard update.field != .none else {
                // The app moves the caret after handle() returns. Do not
                // mistake that expected deletion for an external edit.
                unmarkedSelection = nil
                unmarkedSelectionAdvance = 0
                return false
            }
            apply(update, client: client)
            return true
        }
        if Keymap.isNavigation(event.keyCode) {
            let endingRun = event.keyCode == Keymap.return
            apply(session.commitDisplayed(endingRun: endingRun), client: client)
            return false
        }

        let shift = flags.contains(.shift)
        let isSpace = event.keyCode == Keymap.space
        if shiftSpaceTracker.keyDown(isSpace: isSpace, shift: shift) {
            apply(session.toggle(), client: client)
            return true
        }
        guard let character = Keymap.qwertyCharacter(keyCode: event.keyCode, shift: shift) else {
            apply(session.commitDisplayed(), client: client)
            return false
        }
        apply(session.input(character), client: client)
        return true
    }

    override func commitComposition(_ sender: Any!) {
        // Some editors synchronously ask us to commit while insertText or
        // setMarkedText is still applying our update. This is an echo of that
        // edit, not a new boundary: clearing keys here loses Latin prefixes
        // before they can be recognized as Hangul (lfw → 잘).
        if let client = sender as? IMKTextInput {
            CompositionLog.client(
                "commitComposition depth=\(clientUpdateDepth) preedit=\(session.preedit) lastMarked=\(lastMarkedText)",
                client: client,
                preedit: session.preedit,
                lastMarked: lastMarkedText
            )
        } else {
            CompositionLog.line("commitComposition depth=\(clientUpdateDepth) client=nil preedit=\(session.preedit)")
        }
        guard clientUpdateDepth == 0 else { return }
        guard let client = sender as? IMKTextInput else { return }
        // The Bool only tells handle() that focus may have moved. Committing
        // does not reclassify the field.
        _ = reconcileComposition(client: client)
        apply(session.commitDisplayed(), client: client)
    }

    /// ESC and a client that ends composition on '.' ask for the original
    /// keystrokes. Those keys are `mr2jt` for 했어, so return the Hangul
    /// that is actually marked.
    override func originalString(_ sender: Any!) -> NSAttributedString! {
        if let client = sender as? IMKTextInput {
            _ = reconcileComposition(client: client)
        }
        return NSAttributedString(string: session.preedit)
    }

    override func cancelComposition() {
        guard clientUpdateDepth == 0 else { return }
        guard let client = client() else { return }
        _ = reconcileComposition(client: client)
        apply(session.commitDisplayed(), client: client)
    }

    /// Editors can end a mark or move the caret without an IMK event. Terminal
    /// can handle Return itself while English is unmarked, leaving the previous
    /// command in our token (ls + ls → ㅈㄴㅈㄴ). Start fresh without editing
    /// text or recording a retype from a token we no longer own. The reset keeps
    /// the current language; a true result tells the embedded-terminal check
    /// that the field may have changed.
    private func reconcileComposition(client: IMKTextInput) -> Bool {
        guard clientUpdateDepth == 0 else {
            CompositionLog.line("reconcile kept reason=clientUpdateDepth depth=\(clientUpdateDepth)")
            return false
        }
        if session.preedit.isEmpty {
            guard let expected = unmarkedSelection else {
                CompositionLog.line("reconcile kept reason=no-preedit-no-unmarkedSelection")
                return false
            }
            let selection = client.selectedRange()
            // Chrome editors may report either the old caret (before our
            // insertion) or an optimistic caret beyond it after replacing
            // neighbouring placeholder text. Both can differ by up to the
            // length of our own edit; a larger move still signals a new field
            // position, as in Terminal.
            let selectionIsOwnEdit = selection.location != NSNotFound
                && expected.length == 0 && selection.length == 0
                && abs(selection.location - expected.location) <= unmarkedSelectionAdvance
            // Safari's address bar inserts an inline completion after our
            // caret and selects it (dr → dr[ive.google.com]). The token before
            // the caret is unchanged and the next key replaces the selection,
            // so this is not a move. Restarting here split drive into dr모e.
            guard selection.location != NSNotFound, selection != expected, !selectionIsOwnEdit,
                  inlineCompletion(client: client) == nil else {
                CompositionLog.line(
                    "reconcile kept reason=unmarked-selection-stable expected=\(CompositionLog.range(expected)) selected=\(CompositionLog.range(selection)) ownEdit=\(selectionIsOwnEdit ? 1 : 0)"
                )
                return false
            }
            CompositionLog.line(
                "reconcile reset reason=unmarked-selection-moved expected=\(CompositionLog.range(expected)) selected=\(CompositionLog.range(selection))"
            )
        } else {
            let mark = client.markedRange()
            guard mark.location == NSNotFound || mark.length == 0 else {
                CompositionLog.line("reconcile kept reason=markedRange \(CompositionLog.range(mark)) preedit=\(session.preedit)")
                return false
            }
            // WebKit can unmark the first jamo when an empty field drops its
            // placeholder, while the same characters stay in front of the
            // caret. Keep the session so the next mark replaces that orphan
            // instead of starting a new syllable beside it. A client that
            // cannot read surrounding text, or a caret that has left the
            // orphan, still starts a new token.
            if let orphan = orphanedTextRange(matching: session.preedit, client: client) {
                CompositionLog.line(
                    "reconcile orphan-kept preedit=\(session.preedit) orphan=\(CompositionLog.range(orphan)) mark=\(CompositionLog.range(mark)) selected=\(CompositionLog.range(client.selectedRange()))"
                )
                return false
            }
            CompositionLog.line(
                "reconcile reset reason=mark-gone-no-orphan preedit=\(session.preedit) mark=\(CompositionLog.range(mark)) selected=\(CompositionLog.range(client.selectedRange())) before=\(CompositionLog.substringBeforeCaret(client, length: max(1, (session.preedit as NSString).length)))"
            )
        }
        session = Self.makeSession(mode: session.mode)
        unmarkedSelection = nil
        unmarkedSelectionAdvance = 0
        lastMarkedText = ""
        return true
    }

    /// The marked range is gone, the caret is collapsed, and the document
    /// still shows `text` immediately before that caret. `attributedSubstring`
    /// is the IMK surrounding-text read (`attributedSubstringFromRange:`).
    /// A nil answer means the client does not vend document text, which is
    /// the Terminal / smoke-client path that must keep resetting.
    private func orphanedTextRange(matching text: String, client: IMKTextInput) -> NSRange? {
        guard !text.isEmpty else { return nil }
        let mark = client.markedRange()
        guard mark.location == NSNotFound || mark.length == 0 else { return nil }
        let selection = client.selectedRange()
        let length = (text as NSString).length
        guard selection.location != NSNotFound, selection.length == 0, selection.location >= length else {
            return nil
        }
        let range = NSRange(location: selection.location - length, length: length)
        guard let shown = client.attributedSubstring(from: range)?.string, shown == text else { return nil }
        return range
    }

    /// Electron often keeps one text-input client for the whole window, so
    /// moving from the editor to the terminal does not activate a new IMK
    /// context. Read accessibility when that client changes, when focus moves,
    /// or while the web tree has not answered yet.
    private func refreshEmbeddedTerminal(client: IMKTextInput, fieldChanged: Bool, clientChanged: Bool) {
        let bundleIdentifier = resolvedBundle(client)
        guard TerminalField.isEmbeddedHost(bundleIdentifier) else { return }
        ensureEmbeddedWatch(bundleIdentifier)
        if FocusedElementReader.consumeFocusDirty() || fieldChanged || clientChanged {
            embeddedProbeStale = true
        }
        // A click inside Electron often produces no IMK callback. The observer
        // probes immediately. Each key re-probes when that answer is stale,
        // which includes the first key after a click the observer missed.
        guard embeddedProbeStale || fieldChanged || clientChanged else { return }
        requestEmbeddedTerminalFocus(bundleIdentifier, trigger: "key")
    }

    /// Runs after the input call has returned, so VS Code can answer accessibility.
    private func requestEmbeddedTerminalFocus(_ bundleIdentifier: String?, trigger: String) {
        embeddedProbeTrigger = trigger
        if embeddedProbeInFlight {
            embeddedProbeQueued = true
            return
        }
        if trigger == "observer", Date().timeIntervalSince(embeddedProbeStartedAt) < 0.4 {
            return
        }
        embeddedProbeStartedAt = Date()
        embeddedProbeInFlight = true
        embeddedProbeStale = false
        embeddedProbeGeneration += 1
        let generation = embeddedProbeGeneration
        let triggerForThisProbe = trigger
        FocusedElementReader.scheduleEmbeddedTerminalFocus(bundleIdentifier: bundleIdentifier) { [weak self] focus in
            guard let self, generation == self.embeddedProbeGeneration else { return }
            self.embeddedProbeInFlight = false
            _ = FocusedElementReader.consumeFocusDirty()
            self.applyEmbeddedFocus(bundleIdentifier, focus, trigger: triggerForThisProbe)
            // The next key confirms the field. A notification that arrived while
            // this probe was running already queued another read.
            self.embeddedProbeStale = true
            if self.embeddedProbeQueued {
                self.embeddedProbeQueued = false
                self.requestEmbeddedTerminalFocus(bundleIdentifier, trigger: self.embeddedProbeTrigger)
            }
        }
    }

    private func ensureEmbeddedWatch(_ bundleIdentifier: String?) {
        guard let bundleIdentifier, TerminalField.isEmbeddedHost(bundleIdentifier) else { return }
        if embeddedWatchBundle == bundleIdentifier { return }
        embeddedWatchBundle = bundleIdentifier
        FocusedElementReader.watchEmbeddedHost(bundleIdentifier: bundleIdentifier) { [weak self] in
            guard let self, self.active else { return }
            self.embeddedProbeStale = true
            self.requestEmbeddedTerminalFocus(bundleIdentifier, trigger: "observer")
        }
    }

    /// Terminal policy matches Terminal.app: English and automatic conversion off.
    /// Leaving the integrated terminal restores the editor's previous mode and
    /// automatic conversion. An inconclusive read keeps the current session.
    func applyEmbeddedFocus(_ bundleIdentifier: String?, _ focus: TerminalFocus, trigger: String) {
        switch focus {
        case .unknown:
            embeddedReadAttempts += 1
            embeddedProbeStale = true
            if embeddedReadAttempts < 8 {
                pendingEmbeddedTerminalCheck = bundleIdentifier
            } else {
                pendingEmbeddedTerminalCheck = nil
                TerminalLog.line("inconclusive bundle=\(bundleIdentifier ?? "nil") reads=\(embeddedReadAttempts)")
            }
        case .terminal, .plain:
            embeddedReadAttempts = 0
            pendingEmbeddedTerminalCheck = nil
            let wantsTerminal = focus == .terminal
            let from = contextIsTerminal ? "terminal" : "editor"
            let to = wantsTerminal ? "terminal" : "editor"
            guard wantsTerminal != contextIsTerminal else { return }
            if let client = client(), !session.preedit.isEmpty {
                apply(session.commitDisplayed(), client: client)
            }
            if wantsTerminal {
                editorStateBeforeTerminal = (mode: session.mode, autoSwitch: session.autoSwitch)
                beginInputContext(bundleIdentifier: bundleIdentifier, embeddedTerminal: true)
                TerminalLog.line("transition from=\(from) to=\(to) trigger=\(trigger) mode=\(session.mode == .english ? "english" : "korean") autoSwitch=\(session.autoSwitch ? 1 : 0)")
            } else {
                let restored = editorStateBeforeTerminal ?? (mode: Language.korean, autoSwitch: Preferences.autoSwitch)
                editorStateBeforeTerminal = nil
                restoreEmbeddedEditor(restored, bundleIdentifier: bundleIdentifier)
                TerminalLog.line("transition from=\(from) to=\(to) trigger=\(trigger) mode=\(restored.mode == .english ? "english" : "korean") autoSwitch=\(restored.autoSwitch ? 1 : 0)")
            }
            updateModeStatus()
        }
    }

    /// Puts back the editor state captured before the integrated terminal.
    /// Terminal.app does not use this path.
    private func restoreEmbeddedEditor(_ state: (mode: Language, autoSwitch: Bool), bundleIdentifier: String?) {
        contextIsTerminal = false
        contextAutoSwitchOverride = state.autoSwitch == Preferences.autoSwitch ? nil : state.autoSwitch
        contextCorrectsTyposOverride = nil
        pendingAddressBarCheck = nil
        pendingEmbeddedTerminalCheck = nil
        session = Self.makeSession(mode: state.mode)
        session.autoSwitch = state.autoSwitch
        session.correctsTypos = Preferences.correctsTypos
        TerminalLog.line(
            "context bundle=\(bundleIdentifier ?? "nil") terminal=0 restored=1 mode=\(state.mode == .english ? "english" : "korean") autoSwitch=\(state.autoSwitch ? 1 : 0)"
        )
        sawCapsLockDown = false
        unmarkedSelection = nil
        unmarkedSelectionAdvance = 0
        lastMarkedText = ""
    }

    /// IMK's bundle id is the app, not the field. The client token changes when
    /// Electron actually swaps text clients inside that app.
    private func clientTokenChanged(_ client: IMKTextInput) -> Bool {
        let token = (client.bundleIdentifier() ?? "") + "\n" + (client.uniqueClientIdentifierString() ?? "")
        if token == anchoredClientToken { return false }
        let changed = anchoredClientToken != nil
        anchoredClientToken = token
        return changed
    }

    private func resolvedBundle(_ client: IMKTextInput?) -> String? {
        if let identifier = client?.bundleIdentifier(), !identifier.isEmpty { return identifier }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let front {
            TerminalLog.line("client bundle missing frontmost=\(front)")
        }
        return front
    }

    /// A selection the app made right after our caret while no Hangul is
    /// marked: a browser's inline completion. Our caret is its start.
    private func inlineCompletion(client: IMKTextInput) -> NSRange? {
        guard session.preedit.isEmpty, let expected = unmarkedSelection else { return nil }
        let selection = client.selectedRange()
        guard selection.location != NSNotFound, selection.length > 0,
              selection.location == expected.location else { return nil }
        return selection
    }

    override func deactivateServer(_ sender: Any!) {
        if let client = sender as? IMKTextInput {
            CompositionLog.client("deactivate", client: client, preedit: session.preedit, lastMarked: lastMarkedText)
        } else {
            CompositionLog.line("deactivate client=nil preedit=\(session.preedit) lastMarked=\(lastMarkedText)")
        }
        commitComposition(sender)
        active = false
        anchoredClientToken = nil
        embeddedReadAttempts = 0
        embeddedProbeGeneration += 1
        embeddedProbeInFlight = false
        embeddedProbeQueued = false
        embeddedProbeStale = true
        editorStateBeforeTerminal = nil
        embeddedWatchBundle = nil
        loggedHandleForActivation = false
        FocusedElementReader.cancelEmbeddedProbes()
        TerminalLog.line("deactivate trust=\(AXIsProcessTrusted() ? 1 : 0)")
        let owner = ObjectIdentifier(self)
        MainActor.assumeIsolated {
            ModeStatusItem.shared.hide(owner: owner)
        }
        super.deactivateServer(sender)
    }

    /// Discard marked text and session history. The current language stays.
    private func resetTangledInput(client: IMKTextInput) {
        let marked = client.markedRange()
        apply(session.reset(), client: client)
        let leftover = client.markedRange()
        if leftover.location != NSNotFound, leftover.length > 0 {
            client.setMarkedText(
                "",
                selectionRange: NSRange(location: 0, length: 0),
                replacementRange: leftover
            )
        } else if marked.location != NSNotFound, marked.length > 0, session.preedit.isEmpty {
            client.setMarkedText(
                "",
                selectionRange: NSRange(location: 0, length: 0),
                replacementRange: marked
            )
        }
        shiftSpaceTracker.reset()
        sawCapsLockDown = false
        unmarkedSelection = nil
        unmarkedSelectionAdvance = 0
        lastMarkedText = ""
        updateModeStatus()
    }

    private func updateModeStatus() {
        guard active else { return }
        let owner = ObjectIdentifier(self)
        let mode = session.mode
        let layout = session.layout
        let autoSwitch = session.autoSwitch
        MainActor.assumeIsolated {
            ModeStatusItem.shared.update(owner: owner, mode: mode, layout: layout,
                                         autoSwitch: autoSwitch)
        }
    }

    func menuNeedsUpdate(_ statusMenu: NSMenu) {
        statusMenu.removeAllItems()
        guard let current = menu() else { return }
        for entry in current.items {
            current.removeItem(entry)
            statusMenu.addItem(entry)
        }
    }

    override func menu() -> NSMenu! {
        syncPreferences()
        let menu = NSMenu(title: "세토")
        let auto = menu.addItem(withTitle: "자동 한/영 전환 (⌃⇧K)", action: #selector(toggleAutoSwitch(_:)), keyEquivalent: "")
        auto.state = session.autoSwitch ? .on : .off
        auto.target = self
        let typos = menu.addItem(withTitle: "오타 자동 교정", action: #selector(toggleTypoCorrection(_:)), keyEquivalent: "")
        typos.state = session.correctsTypos ? .on : .off
        typos.target = self
        let terminal = menu.addItem(withTitle: "터미널: 영문 시작 및 자동 한/영 전환 끄기 (⌃⇧T)", action: #selector(toggleTerminalDefaults(_:)), keyEquivalent: "")
        terminal.state = Preferences.terminalUsesEnglishDefaults ? .on : .off
        terminal.target = self
        menu.addItem(.separator())
        let korean = menu.addItem(withTitle: "한글 (\(session.layout.title))", action: #selector(selectKorean(_:)), keyEquivalent: "")
        korean.state = session.mode == .korean ? .on : .off
        korean.target = self
        let english = menu.addItem(withTitle: "영문 (QWERTY)", action: #selector(selectEnglish(_:)), keyEquivalent: "")
        english.state = session.mode == .english ? .on : .off
        english.target = self
        menu.addItem(.separator())
        let layouts = menu.addItem(withTitle: "한글 자판", action: nil, keyEquivalent: "")
        let layoutMenu = NSMenu(title: "한글 자판")
        for layout in KeyboardLayout.allCases {
            let entry = layoutMenu.addItem(withTitle: layout.title, action: #selector(selectLayout(_:)), keyEquivalent: "")
            entry.representedObject = layout.rawValue
            entry.state = session.layout == layout ? .on : .off
            entry.target = self
        }
        layouts.submenu = layoutMenu
        menu.addItem(.separator())
        let dictionaries = menu.addItem(withTitle: "단어 사전", action: nil, keyEquivalent: "")
        let dictionaryMenu = NSMenu(title: "단어 사전")
        for (title, filename) in [("영어 사전 편집…", "english-words.txt"), ("영어 추가 사전 편집…", "english-extra.txt"), ("한국어 사전 편집…", "korean-words.txt"), ("한국어 오타 보호 사전 편집…", "korean-valid.txt")] {
            let entry = dictionaryMenu.addItem(withTitle: title, action: #selector(editDictionary(_:)), keyEquivalent: "")
            entry.representedObject = filename
            entry.target = self
        }
        dictionaryMenu.addItem(.separator())
        let reload = dictionaryMenu.addItem(withTitle: "수정한 사전 다시 불러오기", action: #selector(reloadDictionaries(_:)), keyEquivalent: "")
        reload.target = self
        dictionaries.submenu = dictionaryMenu
        let statistics = menu.addItem(withTitle: "타자 통계", action: nil, keyEquivalent: "")
        let detail = NSMenu(title: "타자 통계")
        let snapshot = SharedTypingStatistics.store.snapshot()
        for (label, counts) in [("이 맥 오늘", snapshot.today), ("이 맥 누적", snapshot.total)] {
            let ratio = counts.typed == 0 ? "—" : String(format: "%.2f%%", counts.backspaceRatio * 100)
            detail.addItem(withTitle: "\(label): \(ratio) (백스페이스 \(counts.backspaces)회 / 입력 \(counts.typed)타)", action: nil, keyEquivalent: "")
        }
        detail.addItem(.separator())
        let (history, syncStatus) = MainActor.assumeIsolated {
            (StatisticsSync.shared.combinedHistory(), StatisticsSync.shared.status)
        }
        let todayKey = SharedTypingStatistics.store.dayKey(at: Date())
        let today = history[todayKey] ?? .init()
        detail.addItem(withTitle: "맥 통합 오늘: \(today.typed)타 · 백스페이스 \(today.backspaces)회", action: nil, keyEquivalent: "")
        let daysMenu = NSMenu(title: "일별 통합")
        for day in history.keys.sorted(by: >).prefix(30) {
            let counts = history[day]!
            let ratio = counts.typed == 0 ? "—" : String(format: "%.2f%%", counts.backspaceRatio * 100)
            daysMenu.addItem(withTitle: "\(day): \(counts.typed)타 · 삭제 \(counts.backspaces)회 · \(ratio)", action: nil, keyEquivalent: "")
        }
        let days = detail.addItem(withTitle: "최근 30개 기록일 (한국 시간)", action: nil, keyEquivalent: "")
        days.submenu = daysMenu
        detail.addItem(withTitle: syncStatus, action: nil, keyEquivalent: "")
        let refresh = detail.addItem(withTitle: "지금 동기화", action: #selector(syncStatistics(_:)), keyEquivalent: "")
        refresh.target = self
        detail.addItem(.separator())
        detail.addItem(withTitle: "비율 = 백스페이스 횟수 ÷ 입력 타수", action: nil, keyEquivalent: "")
        detail.addItem(withTitle: "입력 타수: 자모·문자·공백·Enter·Tab", action: nil, keyEquivalent: "")
        statistics.submenu = detail
        return menu
    }

    @objc private func syncStatistics(_ sender: NSMenuItem) {
        MainActor.assumeIsolated { StatisticsSync.shared.sync() }
    }

    @objc private func editDictionary(_ sender: NSMenuItem) {
        do {
            let directory = try SharedLexicon.editableDirectory()
            guard let filename = sender.representedObject as? String else { return }
            let url = directory.appendingPathComponent(filename)
            NSWorkspace.shared.open(url)
        } catch {
            showDictionaryError(error)
        }
    }

    @objc private func reloadDictionaries(_ sender: Any?) {
        do {
            let loaded = try Lexicon.load(from: SharedLexicon.editableDirectory())
            if let client = client() { apply(session.commitDisplayed(), client: client) }
            let replacement = Session(lexicon: loaded, autoSwitch: session.autoSwitch,
                                      mode: session.mode, typos: SharedTypoLog.store, layout: session.layout)
            replacement.correctsTypos = session.correctsTypos
            SharedLexicon.lexicon = loaded
            session = replacement
            lastMarkedText = ""
        } catch {
            showDictionaryError(error)
        }
    }

    private func showDictionaryError(_ error: Error) {
        MainActor.assumeIsolated {
            let alert = NSAlert()
            alert.messageText = "사전을 열 수 없습니다"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func toggleAutoSwitch(_ sender: Any?) {
        toggleAutoSwitch()
    }

    private func toggleAutoSwitch() {
        if let override = contextAutoSwitchOverride {
            contextAutoSwitchOverride = !override
        } else {
            Preferences.autoSwitch = !Preferences.autoSwitch
        }
        session.autoSwitch = contextAutoSwitchOverride ?? Preferences.autoSwitch
        updateModeStatus()
    }

    @objc private func toggleTypoCorrection(_ sender: Any?) {
        session.correctsTypos.toggle()
        if contextCorrectsTyposOverride != nil {
            contextCorrectsTyposOverride = session.correctsTypos
        } else {
            Preferences.correctsTypos = session.correctsTypos
        }
    }

    @objc private func toggleTerminalDefaults(_ sender: Any?) {
        toggleTerminalDefaults()
    }

    private func toggleTerminalDefaults() {
        Preferences.terminalUsesEnglishDefaults.toggle()
        guard contextIsTerminal, let client = client() else { return }
        apply(session.commitDisplayed(), client: client)
        let bundleIdentifier = client.bundleIdentifier()
        beginInputContext(
            bundleIdentifier: bundleIdentifier,
            embeddedTerminal: TerminalField.isEmbeddedHost(bundleIdentifier)
        )
        updateModeStatus()
    }

    @objc private func selectLayout(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let layout = KeyboardLayout(rawValue: raw) else { return }
        Preferences.layout = layout
        syncPreferences()
        updateModeStatus()
    }

    private func syncPreferences(client inputClient: (any IMKTextInput)? = nil) {
        if session.layout != Preferences.layout {
            let update = session.commitDisplayed()
            if update.field != .none, let client = inputClient ?? client() {
                apply(update, client: client)
            }
            session = Self.makeSession(mode: session.mode)
            lastMarkedText = ""
            updateModeStatus()
        }
        session.autoSwitch = contextAutoSwitchOverride ?? Preferences.autoSwitch
        session.correctsTypos = contextCorrectsTyposOverride ?? Preferences.correctsTypos
        updateModeStatus()
    }

    @objc private func selectKorean(_ sender: Any?) {
        if let client = client() {
            apply(session.forceMode(.korean), client: client)
        } else {
            _ = session.forceMode(.korean)
        }
        updateModeStatus()
    }

    @objc private func selectEnglish(_ sender: Any?) {
        if let client = client() {
            apply(session.forceMode(.english), client: client)
        } else {
            _ = session.forceMode(.english)
        }
        updateModeStatus()
    }

    private func handleFlags(_ event: NSEvent, client: IMKTextInput) -> Bool {
        guard event.keyCode == Keymap.capsLock else { return false }
        let down = event.modifierFlags.contains(.capsLock)
        if down && !sawCapsLockDown {
            sawCapsLockDown = true
            apply(session.toggle(), client: client)
            CapsLockReset.turnOff()
            return true
        }
        if !down {
            sawCapsLockDown = false
        }
        return true
    }

    private func apply(_ update: SessionUpdate, client: IMKTextInput) {
        let initialDocumentLength = client.length()
        let initialMarkedLength = markedLength(client)
        let intendedAdvance: Int
        switch update.field {
        case .unmark(let text), .insert(let text):
            intendedAdvance = (text as NSString).length - initialMarkedLength
        case .insertReplacing(let utf16, let text):
            intendedAdvance = (text as NSString).length - utf16
        case .clearMarkThenInsert(let utf16, let text):
            intendedAdvance = (text as NSString).length - (utf16 + initialMarkedLength)
        case .rewrite(let utf16, let text, let thenMark) where thenMark.isEmpty:
            intendedAdvance = (text as NSString).length - utf16
        case .none, .mark, .replaceBeforeCaret, .insertThenMark, .insertReplacingThenMark,
             .clearMarkThenMark, .rewrite:
            intendedAdvance = 0
        }
        clientUpdateDepth += 1
        defer {
            if clientUpdateDepth == 1 {
                unmarkedSelection = nil
                unmarkedSelectionAdvance = 0
                if session.preedit.isEmpty {
                    let selection = client.selectedRange()
                    if selection.location != NSNotFound {
                        unmarkedSelection = selection
                        let observedAdvance = client.length() - initialDocumentLength
                        unmarkedSelectionAdvance = max(0, intendedAdvance, observedAdvance)
                    }
                }
            }
            clientUpdateDepth -= 1
        }
        updateModeStatus()
        let notFound = NSRange(location: NSNotFound, length: NSNotFound)
        switch update.field {
        case .none:
            return
        case .unmark(let text):
            guard !text.isEmpty else { return }
            insertCommitting(text, client: client)
        case .insert(let text):
            guard !text.isEmpty else { return }
            insertCommitting(text, client: client)
        case .mark(let text):
            setMarked(text, replacement: markReplacement(text, client: client), client: client)
        case .replaceBeforeCaret(let utf16, let text):
            setMarked(text, replacement: rangeBeforeCaret(utf16, client: client), client: client)
        case .insertThenMark(let insert, let mark):
            if !insert.isEmpty {
                client.insertText(insert, replacementRange: notFound)
            }
            setMarked(mark, replacement: notFound, client: client)
        case .insertReplacing(let utf16, let text):
            client.insertText(text, replacementRange: rangeBeforeCaret(utf16, client: client))
        case .insertReplacingThenMark(let utf16, let insert, let mark):
            client.insertText(insert, replacementRange: rangeBeforeCaret(utf16, client: client))
            setMarked(mark, replacement: notFound, client: client)
        case .clearMarkThenInsert(let utf16, let text):
            let span = utf16 + markedLength(client)
            client.insertText(text, replacementRange: rangeBeforeCaret(span, client: client))
        case .clearMarkThenMark(let utf16, let text):
            let span = utf16 + markedLength(client)
            setMarked(text, replacement: rangeBeforeCaret(span, client: client), client: client)
        case .rewrite(let utf16, let text, let thenMark):
            let range = rangeBeforeCaret(utf16, client: client)
            if thenMark.isEmpty {
                client.insertText(text, replacementRange: range)
            } else if text.isEmpty {
                setMarked(thenMark, replacement: range, client: client)
            } else {
                client.insertText(text, replacementRange: range)
                setMarked(thenMark, replacement: notFound, client: client)
            }
        }
    }

    /// A mark is the Hangul being composed. Replacing that range commits it.
    /// `NSNotFound` inserts at the caret instead, and the client then keeps
    /// the raw keys (`mr2jt`) and puts the period after a space.
    private func insertCommitting(_ text: String, client: IMKTextInput) {
        let marked = client.markedRange()
        let replacement: NSRange
        var orphan: NSRange?
        if marked.location != NSNotFound, marked.length > 0 {
            replacement = marked
        } else if let found = orphanedTextRange(matching: lastMarkedText, client: client) {
            // The mark was dropped, but the same preedit is still in front of
            // the caret. Replacing it commits once instead of inserting again.
            orphan = found
            replacement = found
        } else {
            replacement = NSRange(location: NSNotFound, length: NSNotFound)
        }
        CompositionLog.line(
            "insertText text=\(text) marked=\(CompositionLog.range(marked)) orphan=\(CompositionLog.range(orphan)) replacement=\(CompositionLog.range(replacement)) lastMarked=\(lastMarkedText)"
        )
        client.insertText(text, replacementRange: replacement)
        CompositionLog.client("insertText-after", client: client, preedit: session.preedit, lastMarked: lastMarkedText)
        lastMarkedText = ""
    }

    /// Growing a composition replaces the mark when the range is left unset.
    /// Shrinking it that way can commit the tail instead of deleting it, so
    /// Backspace passes the marked range and the shorter reading replaces it.
    /// A live mark keeps that policy. If the client dropped the mark and the
    /// previous preedit is still before the caret, replace that exact range
    /// so `하` does not land beside an orphaned `ㅎ`.
    private func markReplacement(_ text: String, client: IMKTextInput) -> NSRange {
        let notFound = NSRange(location: NSNotFound, length: NSNotFound)
        let existing = client.markedRange()
        let chosen: NSRange
        var orphan: NSRange?
        if existing.location != NSNotFound, existing.length > 0 {
            let selection = client.selectedRange()
            let caretAtMarkEnd = selection.location != NSNotFound
                && selection.length == 0
                && selection.location == existing.location + existing.length
            // Shrinking must name the mark, or the tail can commit. Safari
            // also needs the live range on the next update: `NSNotFound`
            // inserted `그` after `ㄱ` even though markedRange was `{0,1}`
            // and the caret was at the end of that mark. Only pass the range
            // when the caret still sits there, so a stale markedRange after
            // a leak is not used as a document offset.
            if (text as NSString).length < existing.length || caretAtMarkEnd {
                chosen = existing
            } else {
                chosen = notFound
            }
        } else {
            orphan = orphanedTextRange(matching: lastMarkedText, client: client)
            chosen = orphan ?? notFound
        }
        CompositionLog.line(
            "markReplacement text=\(text) existing=\(CompositionLog.range(existing)) orphan=\(CompositionLog.range(orphan)) chosen=\(CompositionLog.range(chosen)) lastMarked=\(lastMarkedText)"
        )
        return chosen
    }

    private func setMarked(_ text: String, replacement: NSRange, client: IMKTextInput) {
        let end = (text as NSString).length
        let previousMarked = lastMarkedText
        let beforeSelected = client.selectedRange()
        CompositionLog.line(
            "setMarkedText text=\(text) replacement=\(CompositionLog.range(replacement)) beforeMark=\(CompositionLog.range(client.markedRange())) beforeSelected=\(CompositionLog.range(beforeSelected))"
        )
        client.setMarkedText(
            marked(text),
            selectionRange: NSRange(location: end, length: 0),
            replacementRange: replacement
        )
        lastMarkedText = text
        CompositionLog.client("setMarkedText-after", client: client, preedit: session.preedit, lastMarked: lastMarkedText)
        recoverInsertedMark(newText: text, previousMarked: previousMarked, beforeSelected: beforeSelected, client: client)
    }

    /// Safari can leave the previous marked jamo in the document and insert
    /// the new reading after it. The caret then jumps by the new length, and
    /// the old jamo is still immediately before the new mark. Clear that new
    /// mark, then replace the leftover jamo with the reading that should
    /// have replaced it.
    private func recoverInsertedMark(
        newText: String,
        previousMarked: String,
        beforeSelected: NSRange,
        client: IMKTextInput
    ) {
        guard !previousMarked.isEmpty, !newText.isEmpty else { return }
        let afterSelected = client.selectedRange()
        let newLength = (newText as NSString).length
        let oldLength = (previousMarked as NSString).length
        guard beforeSelected.location != NSNotFound, beforeSelected.length == 0,
              afterSelected.location != NSNotFound, afterSelected.length == 0,
              afterSelected.location == beforeSelected.location + newLength else { return }
        let duplicateLocation = afterSelected.location - newLength - oldLength
        guard duplicateLocation >= 0,
              documentText(client, NSRange(location: duplicateLocation, length: oldLength)) == previousMarked,
              documentText(client, NSRange(location: afterSelected.location - newLength, length: newLength)) == newText
        else { return }

        CompositionLog.line(
            "recover-leak previous=\(previousMarked) new=\(newText) duplicate=\(CompositionLog.range(NSRange(location: duplicateLocation, length: oldLength))) beforeSelected=\(CompositionLog.range(beforeSelected)) afterSelected=\(CompositionLog.range(afterSelected))"
        )
        let notFound = NSRange(location: NSNotFound, length: NSNotFound)
        client.setMarkedText(
            "",
            selectionRange: NSRange(location: 0, length: 0),
            replacementRange: notFound
        )
        CompositionLog.client("recover-cleared", client: client, preedit: session.preedit, lastMarked: lastMarkedText)
        let cleared = client.selectedRange()
        guard cleared.location == duplicateLocation + oldLength,
              documentText(client, NSRange(location: duplicateLocation, length: oldLength)) == previousMarked
        else {
            CompositionLog.line("recover-leak aborted reason=clear-did-not-leave-previous")
            return
        }
        client.setMarkedText(
            marked(newText),
            selectionRange: NSRange(location: newLength, length: 0),
            replacementRange: NSRange(location: duplicateLocation, length: oldLength)
        )
        lastMarkedText = newText
        CompositionLog.client("recover-after", client: client, preedit: session.preedit, lastMarked: lastMarkedText)
    }

    private func documentText(_ client: IMKTextInput, _ range: NSRange) -> String? {
        client.attributedSubstring(from: range)?.string
    }

    private func markedLength(_ client: IMKTextInput) -> Int {
        let range = client.markedRange()
        if range.location == NSNotFound { return 0 }
        return range.length
    }

    /// During composition `selectedRange` is not a reliable document caret, so
    /// a replacement counted from it misses the marked syllables and inserts
    /// the word again. The caret is the end of the marked range.
    private func rangeBeforeCaret(_ utf16: Int, client: IMKTextInput) -> NSRange {
        let marked = client.markedRange()
        let caret: Int
        if marked.location != NSNotFound, marked.length > 0 {
            caret = marked.location + marked.length
        } else {
            let selection = client.selectedRange()
            caret = selection.location == NSNotFound ? 0 : selection.location
        }
        let location = max(0, caret - utf16)
        let length = caret - location
        return NSRange(location: location, length: length)
    }

    private func marked(_ text: String) -> Any {
        guard !text.isEmpty else { return text }
        let string = NSMutableAttributedString(string: text)
        let range = NSRange(location: 0, length: (text as NSString).length)
        if let raw = mark(forStyle: kTSMHiliteSelectedRawText, at: range) {
            var attributes: [NSAttributedString.Key: Any] = [:]
            for (key, value) in raw {
                let name = (key.base as? String) ?? (key.base as? NSAttributedString.Key)?.rawValue
                if let name {
                    attributes[NSAttributedString.Key(name)] = value
                }
            }
            if !attributes.isEmpty {
                string.addAttributes(attributes, range: range)
            }
        }
        return string
    }
}

/// Opt-in composition trace. Off unless
/// `defaults write com.ias.inputmethod.seto DebugCompositionLog -bool true`.
enum CompositionLog {
    private static let logger = Logger(subsystem: "com.ias.inputmethod.seto", category: "composition")
    private static let oslog = OSLog(subsystem: "com.ias.inputmethod.seto", category: "composition")

    static var enabled: Bool {
        UserDefaults.standard.bool(forKey: "DebugCompositionLog")
    }

    static func line(_ message: String) {
        guard enabled else { return }
        logger.notice("Seto.composition \(message, privacy: .public)")
        os_log("Seto.composition %{public}@", log: oslog, type: .default, message as NSString)
    }

    static func handle(_ event: NSEvent, client: IMKTextInput, preedit: String, lastMarked: String) {
        guard enabled else { return }
        let chars = event.characters ?? ""
        let lookback = max(1, (lastMarked as NSString).length)
        line(
            "handle bundle=\(client.bundleIdentifier() ?? "nil") type=\(event.type.rawValue) keyCode=\(event.keyCode) charsLen=\((chars as NSString).length) preedit=\(preedit) lastMarked=\(lastMarked) marked=\(range(client.markedRange())) selected=\(range(client.selectedRange())) before=\(substringBeforeCaret(client, length: lookback))"
        )
    }

    static func client(_ event: String, client: IMKTextInput, preedit: String, lastMarked: String) {
        guard enabled else { return }
        let lookback = max(1, (lastMarked as NSString).length)
        line(
            "\(event) bundle=\(client.bundleIdentifier() ?? "nil") preedit=\(preedit) lastMarked=\(lastMarked) marked=\(range(client.markedRange())) selected=\(range(client.selectedRange())) before=\(substringBeforeCaret(client, length: lookback))"
        )
    }

    static func range(_ range: NSRange?) -> String {
        guard let range else { return "nil" }
        let location = range.location == NSNotFound ? "notFound" : String(range.location)
        let length = range.length == NSNotFound ? "notFound" : String(range.length)
        return "{\(location),\(length)}"
    }

    static func substringBeforeCaret(_ client: IMKTextInput, length: Int) -> String {
        let selection = client.selectedRange()
        guard selection.location != NSNotFound, selection.location >= length else { return "nil" }
        let proposed = NSRange(location: selection.location - length, length: length)
        guard let shown = client.attributedSubstring(from: proposed)?.string else { return "nil" }
        return shown.isEmpty ? "empty" : shown
    }
}

enum SharedTypoLog {
    static let store = TypoLog()
}

enum SharedTypingStatistics {
    static let store = TypingStatistics()
}

/// Menu toggles. Missing keys stay on, which is the default.
enum Preferences {
    static var layout: KeyboardLayout {
        get {
            UserDefaults.standard.string(forKey: "keyboardLayout")
                .flatMap(KeyboardLayout.init(rawValue:)) ?? .sebeol390
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "keyboardLayout") }
    }

    private static let autoSwitchKey = "autoSwitch"
    private static let correctTyposKey = "correctTypos"
    private static let terminalUsesEnglishDefaultsKey = "terminalUsesEnglishDefaults"

    static var autoSwitch: Bool {
        get { stored(autoSwitchKey, default: true) }
        set { UserDefaults.standard.set(newValue, forKey: autoSwitchKey) }
    }

    static var correctsTypos: Bool {
        get { stored(correctTyposKey, default: true) }
        set { UserDefaults.standard.set(newValue, forKey: correctTyposKey) }
    }

    static var terminalUsesEnglishDefaults: Bool {
        get { stored(terminalUsesEnglishDefaultsKey, default: true) }
        set { UserDefaults.standard.set(newValue, forKey: terminalUsesEnglishDefaultsKey) }
    }

    private static func stored(_ key: String, default fallback: Bool) -> Bool {
        guard UserDefaults.standard.object(forKey: key) != nil else { return fallback }
        return UserDefaults.standard.bool(forKey: key)
    }
}

enum SharedLexicon {
    static func editableDirectory() throws -> URL {
        let manager = FileManager.default
        let directory = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                        appropriateFor: nil, create: true)
            .appendingPathComponent("Sebeol390/Dictionaries", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let bundled = Bundle.main.resourceURL ?? URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        // The menu edits these copies in place. Refresh them when the bundled
        // lists change, and keep lines the user has added or removed.
        try BundledDictionaries.sync(from: bundled, to: directory)
        return directory
    }

    // IMK controller creation and menu callbacks are serialized on the main thread.
    nonisolated(unsafe) static var lexicon: Lexicon = {
        if let directory = try? editableDirectory(), let loaded = try? Lexicon.load(from: directory) {
            return loaded
        }
        if let url = Bundle.main.resourceURL {
            if let loaded = try? Lexicon.load(from: url) {
                return loaded
            }
        }
        let beside = URL(fileURLWithPath: CommandLine.arguments[0])
            .deletingLastPathComponent()
        if let loaded = try? Lexicon.load(from: beside) {
            return loaded
        }
        return Lexicon(english: [], korean: [], abbreviations: Lexicon.defaultAbbreviations, techStems: Lexicon.defaultTechStems)
    }()
}
