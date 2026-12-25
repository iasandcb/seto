import AppKit
import Carbon
import InputMethodKit
import SetoCore

final class SmokeClient: NSObject, IMKTextInput {
    var text = ""
    var mark = NSRange(location: NSNotFound, length: 0)
    var ignoresReplacementOutsideMark = false
    var clientBundleIdentifier = "com.sebeol390.SmokeClient"
    var lagsSelection = false
    var placeholderEditor = false
    /// Safari/WebKit can expose the document through `attributedSubstring`.
    /// Terminal and the default smoke client leave this off and return nil.
    var supportsDocumentSubstring = false
    /// Empty contenteditable fields can drop the marked range after
    /// `setMarkedText` while leaving the composed characters in the document.
    var dropMarkAfterMarkedText = false
    /// Safari kept `markedRange` at `{0,1}` but treated the next
    /// `replacementRange: NSNotFound` as an insert, so `ㄱ` stayed and `그`
    /// was marked after it. Later `NSNotFound` updates replace only the
    /// composition suffix. An explicit replacement range still replaces the
    /// document range.
    var insertsWhenMarkUpdateOmitsReplacement = false
    /// The same Safari client also ignored an explicit replacement range on
    /// that first mark update, so recovery has to clear the inserted mark.
    var ignoresExplicitReplacementOnFirstMarkUpdate = false
    private var markedTextUpdates = 0
    private var compositionStart = 0
    var caretOverride: Int?
    private var cachedSelection = NSRange(location: 0, length: 0)
    private var optimisticSelection: NSRange?
    /// Safari's address bar: after plain text is inserted, the next event
    /// loop appends the rest of a matching URL and selects it.
    var inlineCompletion: String?
    private(set) var completionSelection: NSRange?
    var onInsert: (() -> Void)?
    var onMark: (() -> Void)?
    private func value(_ input: Any?) -> String {
        (input as? NSAttributedString)?.string ?? (input as? String ?? "")
    }
    private func target(_ range: NSRange) -> NSRange {
        if placeholderEditor && text == "\u{FEFF}" {
            return NSRange(location: 0, length: (text as NSString).length)
        }
        if range.location != NSNotFound && !(ignoresReplacementOutsideMark && mark.location == NSNotFound) { return range }
        return mark.location != NSNotFound ? mark : NSRange(location: (text as NSString).length, length: 0)
    }
    /// Typing replaces a selected completion; an edit elsewhere drops it and
    /// the field completes again later.
    private func dropCompletion() {
        guard let selection = completionSelection else { return }
        completionSelection = nil
        text = (text as NSString).replacingCharacters(in: selection, with: "")
    }
    /// The app's own Backspace while a completion is selected deletes it.
    func deleteSelectedCompletion() -> Bool {
        guard completionSelection != nil else { return false }
        dropCompletion()
        return true
    }
    func insertText(_ input: Any?, replacementRange: NSRange) {
        dropCompletion()
        let optimisticLocation = (text as NSString).length + (value(input) as NSString).length
        let replacement = target(replacementRange)
        text = (text as NSString).replacingCharacters(in: replacement, with: value(input))
        mark = NSRange(location: NSNotFound, length: 0)
        if placeholderEditor { optimisticSelection = NSRange(location: optimisticLocation, length: 0) }
        onInsert?()
    }
    func setMarkedText(_ input: Any?, selectionRange: NSRange, replacementRange: NSRange) {
        dropCompletion()
        let optimisticLocation = (text as NSString).length + (value(input) as NSString).length
        let string = value(input)
        let omitOrIgnoreReplacement = replacementRange.location == NSNotFound
            || (ignoresExplicitReplacementOnFirstMarkUpdate && markedTextUpdates == 1)
        if insertsWhenMarkUpdateOmitsReplacement, omitOrIgnoreReplacement, mark.location != NSNotFound {
            if markedTextUpdates == 1, !string.isEmpty {
                compositionStart = (text as NSString).length
                text += string
                mark = NSRange(location: 0, length: (string as NSString).length)
                markedTextUpdates += 1
                if placeholderEditor { optimisticSelection = NSRange(location: optimisticLocation, length: 0) }
                onMark?()
                return
            }
            let suffix = NSRange(location: compositionStart, length: (text as NSString).length - compositionStart)
            text = (text as NSString).replacingCharacters(in: suffix, with: string)
            if string.isEmpty {
                mark = NSRange(location: NSNotFound, length: 0)
            } else {
                mark = NSRange(location: 0, length: (string as NSString).length)
            }
            markedTextUpdates += 1
            if placeholderEditor { optimisticSelection = NSRange(location: optimisticLocation, length: 0) }
            onMark?()
            return
        }
        let replacement = target(replacementRange)
        text = (text as NSString).replacingCharacters(in: replacement, with: string)
        compositionStart = replacement.location
        mark = NSRange(location: replacement.location, length: (string as NSString).length)
        markedTextUpdates += 1
        if dropMarkAfterMarkedText {
            mark = NSRange(location: NSNotFound, length: 0)
        }
        if placeholderEditor { optimisticSelection = NSRange(location: optimisticLocation, length: 0) }
        onMark?()
    }
    func syncSelection() {
        if let inlineCompletion, completionSelection == nil, mark.location == NSNotFound,
           !text.isEmpty, inlineCompletion.hasPrefix(text), inlineCompletion != text {
            let typed = (text as NSString).length
            completionSelection = NSRange(location: typed, length: (inlineCompletion as NSString).length - typed)
            text = inlineCompletion
        }
        cachedSelection = NSRange(location: (text as NSString).length, length: 0)
        optimisticSelection = nil
    }
    func selectedRange() -> NSRange {
        if let caretOverride { return NSRange(location: caretOverride, length: 0) }
        if let completionSelection { return completionSelection }
        if let optimisticSelection { return optimisticSelection }
        return lagsSelection ? cachedSelection : NSRange(location: (text as NSString).length, length: 0)
    }
    func markedRange() -> NSRange { mark }
    func attributedSubstring(from range: NSRange) -> NSAttributedString? {
        guard supportsDocumentSubstring else { return nil }
        let document = text as NSString
        guard range.location != NSNotFound, range.location >= 0,
              range.location + range.length <= document.length else { return nil }
        return NSAttributedString(string: document.substring(with: range))
    }
    func length() -> Int { (text as NSString).length }
    func characterIndex(for point: NSPoint, tracking: IMKLocationToOffsetMappingMode, inMarkedRange: UnsafeMutablePointer<ObjCBool>?) -> Int { 0 }
    func attributes(forCharacterIndex index: Int, lineHeightRectangle: UnsafeMutablePointer<NSRect>?) -> [AnyHashable: Any]? { [:] }
    func validAttributesForMarkedText() -> [Any]? { [] }
    func overrideKeyboard(withKeyboardNamed name: String?) {}
    func selectMode(_ mode: String?) {}
    func supportsUnicode() -> Bool { true }
    func bundleIdentifier() -> String? { clientBundleIdentifier }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { true }
    func uniqueClientIdentifierString() -> String? { "smoke" }
    func string(from range: NSRange, actualRange: NSRangePointer?) -> String? { nil }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect { .zero }
}

@MainActor
private func press(_ raw: Character, modifiers: NSEvent.ModifierFlags = [], controller: SebeolInputController, client: SmokeClient) -> Bool {
    client.syncSelection()
    let shift = modifiers.contains(.shift)
    let code = (0..<128).first { Keymap.qwertyCharacter(keyCode: UInt16($0), shift: shift) == raw }!
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, characters: String(raw), charactersIgnoringModifiers: String(raw), isARepeat: false, keyCode: UInt16(code))!
    return controller.handle(event, client: client)
}

@MainActor
private func backspace(controller: SebeolInputController, client: SmokeClient) {
    client.syncSelection()
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{8}", charactersIgnoringModifiers: "\u{8}", isARepeat: false, keyCode: Keymap.delete)!
    if !controller.handle(event, client: client), !client.deleteSelectedCompletion(), !client.text.isEmpty {
        client.text.removeLast()
        client.mark = NSRange(location: NSNotFound, length: 0)
    }
}

@main struct ClientSmoke {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        var failures = 0
        var cases = 0
        let previousLayout = UserDefaults.standard.object(forKey: "keyboardLayout")
        Preferences.layout = .sebeol390
        let previousAutomatic = UserDefaults.standard.object(forKey: "autoSwitch")
        UserDefaults.standard.set(true, forKey: "autoSwitch")
        defer {
            if let previousLayout { UserDefaults.standard.set(previousLayout, forKey: "keyboardLayout") }
            else { UserDefaults.standard.removeObject(forKey: "keyboardLayout") }
            if let previousAutomatic { UserDefaults.standard.set(previousAutomatic, forKey: "autoSwitch") }
            else { UserDefaults.standard.removeObject(forKey: "autoSwitch") }
        }
        for callbacks in ["none", "insert", "mark", "both"] {
            for (keys, expected, startsInEnglish) in [
                ("gitjgs lfw uvdhc", "git은 잘 되네", true),
                ("0ts'gyvw", "컨트롤", true),
                ("pfjd'daB", "파이팅!", true),
                ("ntwodmr2jt?", "설치했어?", true),
                ("V3jcnt", "V3에서", true),
                ("V3jcnt pfjd'daB", "V3에서 파이팅!", true),
                ("Kjvf", "5와", false),
                ("Kjvf pfjd'daB", "5와 파이팅!", false),
                ("'cng'g", "테스트", true),
                (";t'gs", "버튼", true),
                (";f;v", "바보", true),
                ("mgz", "흠", true),
                ("lfw", "잘", true),
                ("apihgs", "api는", true),
                ("hello", "hello", true),
                ("of", "of", true),
                ("md", "md", true),
                ("cd", "cd", false),
                ("cd ../src", "cd ../src", false),
            ] {
                cases += 1
                let client = SmokeClient()
                if keys == "pfjd'daB" || keys.hasPrefix("V3") || keys.hasPrefix("Kjvf") {
                    client.ignoresReplacementOutsideMark = true
                }
                // The plain initializer avoids registering an input server or
                // sending synthetic keystrokes to a real application.
                let controller = SebeolInputController()
                func key(_ raw: Character, shift: Bool = false) {
                    precondition(press(raw, modifiers: shift ? [.shift] : [], controller: controller, client: client))
                }
                if startsInEnglish { key(" ", shift: true) }
                let commit = { [weak controller, weak client] in
                    guard let client else { return }
                    controller?.commitComposition(client)
                }
                if callbacks == "insert" || callbacks == "both" { client.onInsert = commit }
                if callbacks == "mark" || callbacks == "both" { client.onMark = commit }
                for raw in keys {
                    let needsShift = !(0..<128).contains {
                        Keymap.qwertyCharacter(keyCode: UInt16($0), shift: false) == raw
                    }
                    key(raw, shift: needsShift)
                }
                if client.text != expected {
                    print("FAIL callbacks=\(callbacks): \(keys) → \(client.text), expected \(expected)")
                    failures += 1
                }
                // A real commit outside a client edit must still unmark the
                // completed text, including when insertText echoes a commit.
                controller.commitComposition(client)
                if client.text != expected || client.mark.length != 0 {
                    print("FAIL explicit commit callbacks=\(callbacks): \(client.text)")
                    failures += 1
                }
            }
            for automatic in [false, true] {
                UserDefaults.standard.set(automatic, forKey: "autoSwitch")
                for english in [false, true] {
                    cases += 1
                    let client = SmokeClient()
                    let controller = SebeolInputController()
                    if english { precondition(press(" ", modifiers: [.shift], controller: controller, client: client)) }
                    let commit = { [weak controller, weak client] in
                        guard let client else { return }
                        controller?.commitComposition(client)
                    }
                    if callbacks == "insert" || callbacks == "both" { client.onInsert = commit }
                    if callbacks == "mark" || callbacks == "both" { client.onMark = commit }
                    for raw: Character in english ? "of" : "lfw" {
                        precondition(press(raw, controller: controller, client: client))
                    }
                    precondition(press(",", modifiers: [.control], controller: controller, client: client))
                    precondition(press(".", modifiers: [.control], controller: controller, client: client))
                    precondition(press("M", modifiers: [.shift], controller: controller, client: client))
                    // A shifted digit stays in composition until its word settles (8시 vs "Int").
                    controller.commitComposition(client)
                    let expected = english ? "of←→M" : "잘←→1"
                    if client.text != expected || client.mark.length != 0 {
                        print("FAIL arrow shortcuts callbacks=\(callbacks) automatic=\(automatic) english=\(english): \(client.text)")
                        failures += 1
                    }
                    // Other modifier combinations must still reach the app.
                    for (raw, modifiers): (Character, NSEvent.ModifierFlags) in [
                        (".", [.option]), (",", [.option]), (">", [.control, .shift]),
                        ("<", [.control, .shift]), (".", [.command]),
                        (" ", [.command]), (" ", [.command, .option]),
                        (".", [.control, .option]), (".", [.control, .function]),
                    ] {
                        if press(raw, modifiers: modifiers, controller: controller, client: client) {
                            print("FAIL intercepted shortcut: \(raw), \(modifiers.rawValue)")
                            failures += 1
                        }
                    }
                    if client.text != expected { failures += 1 }
                }
            }
        }
        for callbacks in [false, true] {
            for (keys, expected) in [
                ("pfjdw", "파일"), ("Hpfjdw", "'파일"), ("HpfjdwH", "'파일'"),
                ("Hello", "Hello"), ("Please", "Please"), ("Git", "Git"), ("TV", "TV"),
            ] {
                cases += 1
                let client = SmokeClient()
                let controller = SebeolInputController()
                client.ignoresReplacementOutsideMark = true
                if callbacks {
                    let commit = { [weak controller, weak client] in
                        guard let client else { return }
                        controller?.commitComposition(client)
                    }
                    client.onInsert = commit
                    client.onMark = commit
                }
                var trace: [String] = []
                for raw in keys {
                    precondition(press(raw, modifiers: raw.isUppercase ? [.shift] : [], controller: controller, client: client))
                    trace.append("\(raw): \(client.text), mark=\(client.mark)")
                }
                if client.text != expected {
                    print("FAIL quoted file callbacks=\(callbacks): \(client.text), expected \(expected)")
                    print(trace.joined(separator: "\n"))
                    failures += 1
                }
            }
        }
        // Chrome catches up its selectedRange between key events, after
        // insertText initially reports the previous caret.
        for (keys, expected) in [("Sophia", "Sophia"), ("Sophia ", "Sophia "), ("Hello ", "Hello ")] {
            cases += 1
            let client = SmokeClient()
            client.clientBundleIdentifier = "com.google.Chrome"
            client.lagsSelection = true
            let controller = SebeolInputController()
            controller.beginInputContext(bundleIdentifier: client.clientBundleIdentifier)
            for raw in keys {
                let modifiers: NSEvent.ModifierFlags = raw.isUppercase ? [.shift] : []
                precondition(press(raw, modifiers: modifiers, controller: controller, client: client))
            }
            controller.commitComposition(client)
            if client.text != expected || client.mark.length != 0 {
                print("FAIL Chrome lagging selection \(keys): \(client.text), expected \(expected)")
                failures += 1
            }
        }
        // Discord's empty editor starts with a zero width placeholder. The
        // first edit replaces it, while selectedRange briefly reports the
        // optimistic caret beyond the inserted text until the next key event.
        for (keys, expected) in [("Sophia", "Sophia"), ("Sophia ", "Sophia "), ("Hello ", "Hello ")] {
            cases += 1
            let client = SmokeClient()
            client.clientBundleIdentifier = "com.google.Chrome"
            client.text = "\u{FEFF}"
            client.placeholderEditor = true
            let controller = SebeolInputController()
            controller.beginInputContext(bundleIdentifier: client.clientBundleIdentifier)
            for raw in keys {
                let modifiers: NSEvent.ModifierFlags = raw.isUppercase ? [.shift] : []
                precondition(press(raw, modifiers: modifiers, controller: controller, client: client))
            }
            controller.commitComposition(client)
            if client.text != expected || client.mark.length != 0 {
                print("FAIL Chrome placeholder editor \(keys): \(client.text), expected \(expected)")
                failures += 1
            }
        }
        // Terminal can handle Return itself when no composition is open.
        // Its output then moves the caret without another IMK event.
        for receivesReturn in [false, true] {
            cases += 1
            let client = SmokeClient()
            let controller = SebeolInputController()
            for raw in "ls" {
                precondition(press(raw, controller: controller, client: client))
            }
            if receivesReturn {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: Keymap.return)!
                if controller.handle(event, client: client) {
                    print("FAIL terminal Return was consumed")
                    failures += 1
                }
            }
            client.text += "\nfile.txt\n$ "
            for raw in "ls" {
                precondition(press(raw, controller: controller, client: client))
            }
            if client.text != "ls\nfile.txt\n$ ls" || client.mark.length != 0 {
                print("FAIL terminal next command receivesReturn=\(receivesReturn): \(client.text)")
                failures += 1
            }
        }
        // Spotlight shortcuts must pass through even with a live Hangul mark.
        for callbacks in [false, true] {
            for modifiers: NSEvent.ModifierFlags in [[.command], [.command, .option]] {
                cases += 1
                let client = SmokeClient()
                let controller = SebeolInputController()
                if callbacks {
                    let commit = { [weak controller, weak client] in
                        guard let client else { return }
                        controller?.commitComposition(client)
                    }
                    client.onInsert = commit
                    client.onMark = commit
                }
                for raw in "lfw" {
                    precondition(press(raw, controller: controller, client: client))
                }
                if press(" ", modifiers: modifiers, controller: controller, client: client)
                    || client.text != "잘" || client.mark.length != 0 {
                    print("FAIL Spotlight shortcut during composition: \(client.text)")
                    failures += 1
                }
            }
        }
        // Delete and retype at every key boundary of 나왔습니다, including
        // temporary Latin readings and shrinking a multi-syllable mark.
        for callbacks in [false, true] {
            for automatic in [false, true] {
                UserDefaults.standard.set(automatic, forKey: "autoSwitch")
                for (keys, expected) in [("hfjvf2ng3hduf", "나왔습니다"), ("hello", "hello"), ("apihgs", "api는")] {
                    for count in 1...keys.count {
                        cases += 1
                        let client = SmokeClient()
                        let controller = SebeolInputController()
                        if callbacks {
                            let commit = { [weak controller, weak client] in
                                guard let client else { return }
                                controller?.commitComposition(client)
                            }
                            client.onInsert = commit
                            client.onMark = commit
                        }
                        let reference = Session(lexicon: SharedLexicon.lexicon, autoSwitch: automatic)
                        reference.correctsTypos = Preferences.correctsTypos
                        for raw in keys {
                            _ = reference.input(raw)
                            precondition(press(raw, controller: controller, client: client))
                        }
                        for _ in 0..<count {
                            _ = reference.backspace()
                            backspace(controller: controller, client: client)
                            if client.text != reference.document {
                                print("FAIL delete callbacks=\(callbacks) automatic=\(automatic): \(keys), count=\(count), text=\(client.text), expected=\(reference.document)")
                                failures += 1
                            }
                        }
                        for raw in keys.suffix(count) {
                            _ = reference.input(raw)
                            precondition(press(raw, controller: controller, client: client))
                            if client.text != reference.document {
                                print("FAIL retype callbacks=\(callbacks) automatic=\(automatic): \(keys), count=\(count), text=\(client.text), expected=\(reference.document)")
                                failures += 1
                            }
                        }
                        if (automatic || keys == "hfjvf2ng3hduf"), client.text != expected {
                            print("FAIL restored word: \(client.text), expected \(expected)")
                            failures += 1
                        }
                    }
                }
            }
        }
        UserDefaults.standard.set(true, forKey: "autoSwitch")
        // After committing 나왔습니, the next consonant and vowel must
        // still compose as one syllable rather than remain as Latin text.
        for (keys, suffix) in [("uf", "다"), ("ud", "디")] {
            cases += 1
            let client = SmokeClient()
            let controller = SebeolInputController()
            for raw in "hfjvf2ng3hd" {
                precondition(press(raw, controller: controller, client: client))
            }
            controller.commitComposition(client)
            for raw in keys {
                precondition(press(raw, controller: controller, client: client))
                if client.mark.length == 0 { controller.commitComposition(client) }
            }
            if client.text != "나왔습니" + suffix {
                print("FAIL final syllable: \(client.text), expected 나왔습니\(suffix)")
                failures += 1
            }
        }
        // An editor may finish the mark itself while processing a deletion,
        // without sending commitComposition. The next key must start a new
        // token instead of replaying the old word beside the committed text.
        for emptyMark in [false, true] {
            for boundary in ["input", "delete", "commit", "original"] {
                cases += 1
                let client = SmokeClient()
                let controller = SebeolInputController()
                for raw in "hfjvf2ng3hduf" {
                    precondition(press(raw, controller: controller, client: client))
                }
                backspace(controller: controller, client: client)
                let kept = client.text
                client.mark = NSRange(location: emptyMark ? (kept as NSString).length : NSNotFound, length: 0)
                let expected: String
                switch boundary {
                case "input":
                    precondition(press("h", controller: controller, client: client))
                    precondition(press("f", controller: controller, client: client))
                    expected = kept + "나"
                case "delete":
                    backspace(controller: controller, client: client)
                    expected = String(kept.dropLast())
                case "original":
                    if !controller.originalString(client).string.isEmpty {
                        print("FAIL lost mark originalString returned stale text")
                        failures += 1
                    }
                    expected = kept
                default:
                    controller.commitComposition(client)
                    expected = kept
                }
                if client.text != expected {
                    print("FAIL lost mark boundary=\(boundary): \(client.text), expected \(expected)")
                    failures += 1
                }
            }
        }
        // Model a web editor that ignores replacement ranges outside a live
        // composition. An acronym's particle must never need that operation.
        for callbacks in [false, true] {
            for startsInEnglish in [false, true] {
                for (keys, expected) in [("AIhgs", "AI는"), ("AIyv", "AI로"), ("apihgs", "api는")] {
                    cases += 1
                    let client = SmokeClient()
                    client.ignoresReplacementOutsideMark = true
                    let controller = SebeolInputController()
                    if startsInEnglish { precondition(press(" ", modifiers: [.shift], controller: controller, client: client)) }
                    if callbacks {
                        let commit = { [weak controller, weak client] in
                            guard let client else { return }
                            controller?.commitComposition(client)
                        }
                        client.onInsert = commit
                        client.onMark = commit
                    }
                    for raw in keys {
                        let modifiers: NSEvent.ModifierFlags = raw.isUppercase ? [.shift] : []
                        precondition(press(raw, modifiers: modifiers, controller: controller, client: client))
                    }
                    controller.commitComposition(client)
                    if client.text != expected || client.mark.length != 0 {
                        print("FAIL web acronym callbacks=\(callbacks) english=\(startsInEnglish): \(keys) → \(client.text), expected \(expected)")
                        failures += 1
                    }
                }
            }
        }
        // Re-entering an input context starts in Korean, including after a
        // manually selected English mode. Leaving preserves marked text.
        for manualEnglish in [false, true] {
            cases += 1
            let controller = SebeolInputController()
            let first = SmokeClient()
            controller.beginInputContext()
            if manualEnglish {
                precondition(press(" ", modifiers: [.shift], controller: controller, client: first))
            } else {
                for raw in "hello " { precondition(press(raw, controller: controller, client: first)) }
            }
            controller.commitComposition(first)
            let second = SmokeClient()
            controller.beginInputContext()
            for raw in "namu" { precondition(press(raw, controller: controller, client: second)) }
            controller.commitComposition(second)
            if second.text != "ㅅㅇㅎㄷ" || second.mark.length != 0 {
                print("FAIL activation reset manualEnglish=\(manualEnglish): \(second.text)")
                failures += 1
            }
        }
        // A number and a counter stay Korean even when their keys spell an
        // English word: Ind → 8시, Our → 9대, Olfa → 9장.
        // Web editors cannot replace committed Latin text, so "In" must not
        // be committed before d turns it into 8시.
        for web in [false, true] {
        for (keys, expected) in [("Ind ", "8시 "), ("Our ", "9대 "), ("Olfa ", "9장 "), ("MNkr ", "10개 "), ("Ind;b't ", "8시부터 "), ("Murj8 ", "1대의 "), ("Int ", "Int "), ("Open ", "Open "), ("My ", "My ")] {
            cases += 1
            let controller = SebeolInputController()
            let client = SmokeClient()
            client.ignoresReplacementOutsideMark = web
            controller.beginInputContext()
            for raw in keys {
                let modifiers: NSEvent.ModifierFlags = raw.isUppercase ? [.shift] : []
                precondition(press(raw, modifiers: modifiers, controller: controller, client: client))
            }
            controller.commitComposition(client)
            if client.text != expected || client.mark.length != 0 {
                print("FAIL number counter web=\(web) \(keys): \(client.text), expected \(expected)")
                failures += 1
            }
        }
        }
        // Terminal alone starts in English, and leaving it resets to Korean.
        do {
            let controller = SebeolInputController()
            for (bundleID, expected): (String?, String) in [
                ("com.apple.Terminal", "namu"),
                ("com.sebeol390.SmokeClient", "ㅅㅇㅎㄷ"),
                ("com.apple.Terminal", "namu"),
                (nil, "ㅅㅇㅎㄷ"),
            ] {
                cases += 1
                let client = SmokeClient()
                controller.beginInputContext(bundleIdentifier: bundleID)
                for raw in "namu" { precondition(press(raw, controller: controller, client: client)) }
                controller.commitComposition(client)
                if client.text != expected {
                    print("FAIL initial mode bundle=\(bundleID ?? "nil"): \(client.text)")
                    failures += 1
                }
            }
        }
        // VS Code's bundle is the editor and the terminal. The bundle stays
        // Korean; only an xterm field (embeddedTerminal) starts in English,
        // and the next editor context is Korean again. The preference gates
        // both Terminal.app and that field.
        do {
            let saved = Preferences.terminalUsesEnglishDefaults
            let savedAutoSwitch = Preferences.autoSwitch
            Preferences.autoSwitch = true
            let controller = SebeolInputController()
            let hosts = [
                "com.microsoft.VSCode",
                "com.microsoft.VSCodeInsiders",
                "com.vscodium",
                "com.vscodium.VSCodiumInsiders",
                "com.visualstudio.code.oss",
                "com.todesktop.230313mzl4w4u92",
            ]
            Preferences.terminalUsesEnglishDefaults = true
            for host in hosts {
                for (embedded, expected) in [(false, "ㅅㅇㅎㄷ"), (true, "namu"), (false, "ㅅㅇㅎㄷ")] {
                    cases += 1
                    let client = SmokeClient()
                    controller.beginInputContext(bundleIdentifier: host, embeddedTerminal: embedded)
                    for raw in "namu" { precondition(press(raw, controller: controller, client: client)) }
                    controller.commitComposition(client)
                    if client.text != expected {
                        print("FAIL embedded terminal host=\(host) embedded=\(embedded): \(client.text)")
                        failures += 1
                    }
                }
            }
            let editor = SmokeClient()
            cases += 1
            controller.beginInputContext(bundleIdentifier: "com.apple.TextEdit", embeddedTerminal: true)
            for raw in "namu" { precondition(press(raw, controller: controller, client: editor)) }
            controller.commitComposition(editor)
            if editor.text != "ㅅㅇㅎㄷ" {
                print("FAIL embedded flag outside a host: \(editor.text)")
                failures += 1
            }
            Preferences.terminalUsesEnglishDefaults = false
            for (bundleID, embedded, expected) in [
                ("com.apple.Terminal", false, "ㅅㅇㅎㄷ"),
                ("com.microsoft.VSCode", true, "ㅅㅇㅎㄷ"),
                ("com.todesktop.230313mzl4w4u92", true, "ㅅㅇㅎㄷ"),
            ] {
                cases += 1
                let client = SmokeClient()
                controller.beginInputContext(bundleIdentifier: bundleID, embeddedTerminal: embedded)
                for raw in "namu" { precondition(press(raw, controller: controller, client: client)) }
                controller.commitComposition(client)
                if client.text != expected {
                    print("FAIL terminal preference off bundle=\(bundleID) embedded=\(embedded): \(client.text)")
                    failures += 1
                }
            }
            Preferences.terminalUsesEnglishDefaults = saved
            Preferences.autoSwitch = savedAutoSwitch
        }
        // Leaving the integrated terminal restores the editor state saved on
        // the way in, not a fresh Korean session that ignores that state.
        do {
            let saved = Preferences.terminalUsesEnglishDefaults
            let savedAutoSwitch = Preferences.autoSwitch
            Preferences.terminalUsesEnglishDefaults = true
            Preferences.autoSwitch = true
            let controller = SebeolInputController()
            controller.beginInputContext(bundleIdentifier: "com.microsoft.VSCode")
            let editor = SmokeClient()
            for raw in "namu" { precondition(press(raw, controller: controller, client: editor)) }
            controller.commitComposition(editor)
            cases += 1
            if editor.text != "ㅅㅇㅎㄷ" {
                print("FAIL editor before terminal: \(editor.text)")
                failures += 1
            }
            controller.applyEmbeddedFocus("com.microsoft.VSCode", .terminal, trigger: "test")
            let terminal = SmokeClient()
            for raw in "namu" { precondition(press(raw, controller: controller, client: terminal)) }
            controller.commitComposition(terminal)
            cases += 1
            if terminal.text != "namu" {
                print("FAIL terminal after editor: \(terminal.text)")
                failures += 1
            }
            controller.applyEmbeddedFocus("com.microsoft.VSCode", .plain, trigger: "test")
            let restored = SmokeClient()
            for raw in "namu" { precondition(press(raw, controller: controller, client: restored)) }
            controller.commitComposition(restored)
            cases += 1
            if restored.text != "ㅅㅇㅎㄷ" || !Preferences.autoSwitch {
                print("FAIL editor restored from terminal: \(restored.text) auto=\(Preferences.autoSwitch)")
                failures += 1
            }
            Preferences.terminalUsesEnglishDefaults = saved
            Preferences.autoSwitch = savedAutoSwitch
        }
        // A browser address bar starts in English with automatic conversion
        // and typo correction off; the next context restores Korean and the
        // preferences.
        do {
            let savedAutoSwitch = Preferences.autoSwitch
            let savedTypos = Preferences.correctsTypos
            Preferences.autoSwitch = true
            Preferences.correctsTypos = true
            let controller = SebeolInputController()
            for addressBar in [true, false, true] {
                cases += 1
                let client = SmokeClient()
                controller.beginInputContext(bundleIdentifier: "com.apple.Safari", addressBar: addressBar)
                // Like Terminal: English and no conversion in the address bar,
                // Korean in the next ordinary context.
                for raw in "namu" { precondition(press(raw, controller: controller, client: client)) }
                controller.commitComposition(client)
                if client.text != (addressBar ? "namu" : "ㅅㅇㅎㄷ") {
                    print("FAIL address bar=\(addressBar): \(client.text)")
                    failures += 1
                }
            }
            if !Preferences.autoSwitch || !Preferences.correctsTypos {
                print("FAIL address bar changed saved preferences")
                failures += 1
            }
            Preferences.autoSwitch = savedAutoSwitch
            Preferences.correctsTypos = savedTypos
        }
        // Safari's address bar completes dr to dr[ive.google.com] and selects
        // the tail between key events. That selection is not a caret move:
        // restarting the token there read the rest as 390 Hangul (dr모e).
        // Korean with automatic conversion is the field when the address bar
        // was not recognized; the recognized English field must not regress.
        do {
            let savedAutoSwitch = Preferences.autoSwitch
            Preferences.autoSwitch = true
            for (addressBar, keys, expected) in [
                (false, "drive", "drive"),
                (true, "drive", "drive"),
                // Backspace deletes only the selected completion.
                (false, "dr\u{8}ive", "drive"),
                // Toggling twice rewrites the whole token, which must still be d-r-i-v-e.
                (false, "drive\u{1}\u{1}", "drive"),
            ] {
                cases += 1
                let client = SmokeClient()
                client.clientBundleIdentifier = "com.apple.Safari"
                client.inlineCompletion = "drive.google.com"
                let controller = SebeolInputController()
                controller.beginInputContext(bundleIdentifier: client.clientBundleIdentifier, addressBar: addressBar)
                for raw in keys {
                    switch raw {
                    case "\u{8}": backspace(controller: controller, client: client)
                    case "\u{1}": precondition(press(" ", modifiers: [.shift], controller: controller, client: client))
                    default: precondition(press(raw, controller: controller, client: client))
                    }
                }
                controller.commitComposition(client)
                if client.text != expected || client.mark.length != 0 {
                    print("FAIL Safari inline completion addressBar=\(addressBar) \(keys.debugDescription): \(client.text), expected \(expected)")
                    failures += 1
                }
            }
            Preferences.autoSwitch = savedAutoSwitch
        }
        // Each controller reads the persisted layout, and menu selections retain
        // the current language. Reentrant editor callbacks also apply here.
        for layout in KeyboardLayout.allCases {
            for callbacks in [false, true] {
                Preferences.layout = layout
                let controller = SebeolInputController()
                let client = SmokeClient()
                if callbacks {
                    let commit = { [weak controller, weak client] in
                        guard let client else { return }
                        controller?.commitComposition(client)
                    }
                    client.onInsert = commit
                    client.onMark = commit
                }
                let keys = layout == .dubeol ? "gksrmf" : "mfskgw"
                for raw in keys { precondition(press(raw, controller: controller, client: client)) }
                // Change preferences while Hangul is marked. The next physical
                // event must commit using the old layout and start the new one.
                Preferences.layout = layout == .dubeol ? .sebeolFinal : .dubeol
                let next = Preferences.layout == .dubeol ? "r" : "k"
                precondition(press(Character(next), controller: controller, client: client))
                controller.commitComposition(client)
                cases += 1
                if client.text != "한글ㄱ" || client.mark.length != 0 {
                    print("FAIL layout switch \(layout): \(client.text)")
                    failures += 1
                }
            }
            Preferences.layout = layout
            let controller = SebeolInputController()
            let menu = controller.menu()!
            let korean = menu.items.first { $0.title == "한글 (\(layout.title))" }
            let choices = menu.items.first { $0.title == "한글 자판" }?.submenu
            cases += 1
            if korean == nil || choices?.items.count != 3 || choices?.items.first(where: { $0.state == .on })?.title != layout.title {
                print("FAIL layout menu \(layout)")
                failures += 1
            }
            if let selection = choices?.items.first(where: { $0.title == "세벌식 최종" }), let action = selection.action {
                _ = NSApp.sendAction(action, to: selection.target, from: selection)
                cases += 1
                if Preferences.layout != .sebeolFinal { failures += 1 }
            }
        }
        // Physical Shift events must use each layout's own jamo and symbols.
        Preferences.autoSwitch = false
        for (layout, keys, expected) in [
            (KeyboardLayout.sebeol390, "ifDB", "맑!"),
            (.sebeolFinal, "if@B HJKL:YUIOP", "맑? 0123456789"),
            (.dubeol, "Rk", "까"),
        ] {
            for english in [false, true] {
                Preferences.layout = layout
                let controller = SebeolInputController()
                let client = SmokeClient()
                if english { precondition(press(" ", modifiers: [.shift], controller: controller, client: client)) }
                for raw in keys {
                    let unshifted = (0..<128).contains { Keymap.qwertyCharacter(keyCode: UInt16($0), shift: false) == raw }
                    precondition(press(raw, modifiers: unshifted ? [] : [.shift], controller: controller, client: client))
                }
                controller.commitComposition(client)
                cases += 1
                let wanted = english ? keys : expected
                if client.text != wanted {
                    print("FAIL shifted layout \(layout), english=\(english): \(client.text), expected \(wanted)")
                    failures += 1
                }
            }
        }
        UserDefaults.standard.set("unknown-layout", forKey: "keyboardLayout")
        cases += 1
        if Preferences.layout != .sebeol390 { failures += 1 }
        // Safari can drop the marked range after the first jamo in an empty
        // field, leaving ㅎ in the document. The next mark must replace that
        // orphan so 한글 stays 한글. A client that cannot read surrounding
        // text still resets, matching Terminal. Moving the caret off the
        // orphan also starts a new token.
        Preferences.layout = .sebeol390
        for dropEveryMark in [false, true] {
            for (layout, keys) in [(KeyboardLayout.sebeol390, "mfskgw"), (.dubeol, "gksrmf")] {
                cases += 1
                Preferences.layout = layout
                let client = SmokeClient()
                client.supportsDocumentSubstring = true
                client.dropMarkAfterMarkedText = true
                let controller = SebeolInputController()
                controller.beginInputContext()
                var first = true
                for raw in keys {
                    precondition(press(raw, controller: controller, client: client))
                    if first {
                        first = false
                        if !dropEveryMark { client.dropMarkAfterMarkedText = false }
                    }
                }
                controller.commitComposition(client)
                if client.text != "한글" || client.mark.length != 0 {
                    print("FAIL Safari dropped mark layout=\(layout) every=\(dropEveryMark): \(client.text)")
                    failures += 1
                }
            }
        }
        do {
            cases += 1
            Preferences.layout = .sebeol390
            let client = SmokeClient()
            client.supportsDocumentSubstring = true
            let controller = SebeolInputController()
            controller.beginInputContext()
            precondition(press("m", controller: controller, client: client))
            client.mark = NSRange(location: NSNotFound, length: 0)
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: Keymap.return)!
            _ = controller.handle(event, client: client)
            if client.text != "ㅎ" {
                print("FAIL Safari dropped mark Return: \(client.text)")
                failures += 1
            }
        }
        do {
            cases += 1
            Preferences.layout = .sebeol390
            let client = SmokeClient()
            client.supportsDocumentSubstring = true
            let controller = SebeolInputController()
            controller.beginInputContext()
            precondition(press("m", controller: controller, client: client))
            client.mark = NSRange(location: NSNotFound, length: 0)
            client.caretOverride = 0
            precondition(press("f", controller: controller, client: client))
            if client.text == "하" || client.text == "ㅎ하" {
                print("FAIL caret left orphaned preedit: \(client.text)")
                failures += 1
            }
        }
        do {
            cases += 1
            Preferences.layout = .sebeol390
            let client = SmokeClient()
            let controller = SebeolInputController()
            controller.beginInputContext()
            precondition(press("m", controller: controller, client: client))
            client.mark = NSRange(location: NSNotFound, length: 0)
            precondition(press("f", controller: controller, client: client))
            controller.commitComposition(client)
            // No surrounding-text read: keep the Terminal reset. The next key
            // starts a new token instead of rewriting the orphaned ㅎ as 하.
            if client.text == "하" || client.text == "한글" {
                print("FAIL nil attributedSubstring kept composing: \(client.text)")
                failures += 1
            }
        }
        // Safari reported marked={0,1} selected={1,0} after ㄱ, then
        // setMarkedText("그", NSNotFound) left ㄱ and moved the caret to
        // {2,0}. 근데 must stay 근데, including the explicit-range update
        // and the leak recovery if a client still inserts.
        do {
            cases += 1
            Preferences.layout = .sebeol390
            let client = SmokeClient()
            client.clientBundleIdentifier = "com.apple.Safari"
            client.supportsDocumentSubstring = true
            client.insertsWhenMarkUpdateOmitsReplacement = true
            let controller = SebeolInputController()
            controller.beginInputContext(bundleIdentifier: client.clientBundleIdentifier)
            for raw in "kgsuc" {
                precondition(press(raw, controller: controller, client: client))
            }
            controller.commitComposition(client)
            if client.text != "근데" || client.mark.length != 0 {
                print("FAIL Safari inserted mark update: \(client.text)")
                failures += 1
            }
        }
        do {
            cases += 1
            Preferences.layout = .sebeol390
            let client = SmokeClient()
            client.clientBundleIdentifier = "com.apple.Safari"
            client.supportsDocumentSubstring = true
            client.insertsWhenMarkUpdateOmitsReplacement = true
            client.ignoresExplicitReplacementOnFirstMarkUpdate = true
            let controller = SebeolInputController()
            controller.beginInputContext(bundleIdentifier: client.clientBundleIdentifier)
            for raw in "kgsuc" {
                precondition(press(raw, controller: controller, client: client))
            }
            controller.commitComposition(client)
            if client.text != "근데" || client.mark.length != 0 {
                print("FAIL Safari leak recovery: \(client.text)")
                failures += 1
            }
        }
        Preferences.layout = .sebeol390
        print("IMK client integration: \(cases) cases, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
