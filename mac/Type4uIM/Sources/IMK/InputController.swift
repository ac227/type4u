import Foundation
import IMKSwift
import AppKit
import Carbon.HIToolbox
import Type4uCore

/// The IMK input controller — handles keystrokes and candidate selection.
/// The completion engine runs in-process through `EngineService`.
@objc(InputController)
@MainActor
public final class InputController: IMKInputSessionController {

    // MARK: - IMKInputSessionController

    /// Required by IMKSwift — the framework calls this to instantiate the controller.
    public override init(
        server: IMKServer,
        delegate: Any?,
        client: any IMKTextInput
    ) {
        super.init(server: server, delegate: delegate, client: client)
        NSLog("Type4uIM: InputController initWithServer")
        self.candidateBar.onSelect = { [weak self] index in
            guard let self, let client = self.currentClient else { return }
            self.commitCandidate(at: index, client: client)
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(inputModePreferenceChanged),
            name: InputMode.didChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - IMKStateSetting

    public override func activateServer(_ sender: any IMKTextInput) {
        NSLog("Type4uIM: activateServer")
        mixedMode = InputMode.current == .mixed
        punctuation.reset()
        resetState()
    }

    public override func deactivateServer(_ sender: any IMKTextInput) {
        NSLog("Type4uIM: deactivateServer")
        resetState()
        hideCandidateWindow()
    }

    private func resetState() {
        compositionBuffer = ""
        candidates = []
        selectedIndex = 0
        lastQuery = ""
        pendingPrefix = ""
        shiftDownAt = nil
        shiftUsedWithOtherKey = false
    }

    /// Key events plus modifier changes, so a bare Shift tap can toggle 中/英.
    public override func recognizedEvents(_ sender: any IMKTextInput) -> UInt {
        UInt(NSEvent.EventTypeMask.keyDown.rawValue | NSEvent.EventTypeMask.flagsChanged.rawValue)
    }

    // MARK: - State

    /// The committed composition buffer (what the user has typed before committing).
    private var compositionBuffer: String = ""

    /// Currently visible candidates from the engine.
    private var candidates: [Candidate] = []

    /// Index of the selected candidate (highlighted).
    private var selectedIndex: Int = 0

    /// The query string the engine actually extracted for the current
    /// `candidates` (the *tail* of the buffer we sent). `Candidate.consumed`
    /// is relative to this, NOT to the full composition buffer.
    private var lastQuery: String = ""

    /// Session ID — random per-app-launch.
    private let sessionId: String = UUID().uuidString

    /// The in-process completion engine and memory store.
    private let engine = EngineService.shared

    /// Custom horizontal candidate bar, positioned just below the caret.
    private let candidateBar = CandidateBar()

    /// Tracks the prefix string for the in-flight engine request.
    /// Any response whose prefix does not match this value is a stale race and
    /// must be discarded — otherwise it would clear the current composition buffer.
    private var pendingPrefix: String = ""

    /// Mixed Chinese/English (compose pinyin + suggest English) vs. pure
    /// English (pass keys straight through). Read from `InputMode.current`
    /// and kept in sync across sessions.
    private var mixedMode: Bool = (InputMode.current == .mixed)

    /// Full-width punctuation state (quote pairing) for the current session.
    private var punctuation = ChinesePunctuation()

    /// Shift-tap detection: a clean Shift press/release toggles 中/英.
    private var shiftDownAt: TimeInterval?
    private var shiftUsedWithOtherKey = false

    /// Soft capsule badge shown briefly at the caret after a mode switch.
    private let modeBadge = ModeBadge()

    /// Last client seen during a handle()/inputText() call, so a click on the
    /// candidate bar knows where to commit.
    private var currentClient: (any IMKTextInput)?

    // MARK: - IMKServerInput

    /// The trial editor inside this same app is a plain typing surface that
    /// runs its own copy of the engine. Never compose its keystrokes with the
    /// system-wide input method — let the app handle them directly.
    private func isOwnAppClient(_ client: any IMKTextInput) -> Bool {
        client.bundleIdentifier() == Bundle.main.bundleIdentifier
    }

    /// Simple text input handler — receives characters directly from the system.
    public override func inputText(_ string: String, client sender: any IMKTextInput) -> Bool {
        guard !isOwnAppClient(sender) else { return false }
        // Pure English mode: never compose; let the client receive the text.
        guard mixedMode else { return false }
        NSLog("Type4uIM: inputText() called with: '\(string)'")
        currentClient = sender

        let letters = string.filter { $0.isASCII && $0.isLetter }
        if letters.isEmpty {
            // Digits, punctuation, spaces… — when idle they must reach the
            // app untouched; while composing we commit the raw buffer first
            // and still let the keystroke through.
            if compositionBuffer.isEmpty {
                return false
            }
            commitBuffer(client: sender)
            return false
        }

        compositionBuffer.append(contentsOf: letters.lowercased())
        updateCandidatesFromEngine(prefix: compositionBuffer, client: sender)
        return true
    }

    /// Called on every key event. Return true if the event was consumed.
    public override func handle(_ event: NSEvent!, client sender: any IMKTextInput) -> Bool {
        guard !isOwnAppClient(sender) else { return false }
        guard let event = event else { return false }

        // Modifier changes arrive here because `recognizedEvents` asks for
        // them: a clean Shift tap toggles Chinese / English.
        if event.type == .flagsChanged {
            handleModifierChange(event, client: sender)
            return false
        }
        guard event.type == .keyDown else { return false }

        NSLog("Type4uIM: handle() keyCode=\(event.keyCode) chars='\(event.characters ?? "?")'")

        let keyCode = Int(event.keyCode)
        let modifiers = event.modifierFlags
        currentClient = sender

        // ── App shortcuts (⌘ / ⌃ / ⌥) always pass through ────────────────
        if modifiers.contains(.command) || modifiers.contains(.control) || modifiers.contains(.option) {
            return false
        }

        if modifiers.contains(.shift) {
            shiftUsedWithOtherKey = true
        }

        // ── Pure English mode: no composition, every key reaches the app ─
        if !mixedMode {
            return false
        }

        let composing = !compositionBuffer.isEmpty

        // ── Digit 1-9 → commit candidate (character-based: Shift+1 = '!'
        //    or '=' must never select) ──────────────────────────────────────
        if !candidates.isEmpty,
           !modifiers.contains(.shift),
           let chars = event.charactersIgnoringModifiers,
           chars.count == 1,
           let digit = Int(chars), (1...9).contains(digit) {
            if digit <= candidates.count {
                commitCandidate(at: digit - 1, client: sender)
            }
            return true
        }

        // ── Left / Right → navigate the horizontal candidate bar ────────
        if keyCode == kVK_LeftArrow || keyCode == kVK_RightArrow {
            guard !candidates.isEmpty else {
                return composing
            }
            let delta = keyCode == kVK_RightArrow ? 1 : candidates.count - 1
            selectedIndex = (selectedIndex + delta) % candidates.count
            updateMarkedText(client: sender)
            candidateBar.updateSelection(selectedIndex)
            return true
        }

        // ── Up / Down → navigate candidates ─────────────────────────────
        if keyCode == kVK_DownArrow || keyCode == kVK_UpArrow {
            guard !candidates.isEmpty else {
                // Swallow while composing (the caret is inside marked text);
                // pass through when idle.
                return composing
            }
            let delta = keyCode == kVK_DownArrow ? 1 : candidates.count - 1
            selectedIndex = (selectedIndex + delta) % candidates.count
            updateMarkedText(client: sender)
            candidateBar.updateSelection(selectedIndex)
            return true
        }

        // ── Tab / Shift+Tab → next/prev ─────────────────────────────────
        if keyCode == kVK_Tab {
            guard !candidates.isEmpty else { return false }
            if modifiers.contains(.shift) {
                selectedIndex = (selectedIndex - 1 + candidates.count) % candidates.count
            } else {
                selectedIndex = (selectedIndex + 1) % candidates.count
            }
            updateMarkedText(client: sender)
            candidateBar.updateSelection(selectedIndex)
            return true
        }

        // ── Space → commit the highlighted candidate ────────────────────
        if keyCode == kVK_Space {
            if !candidates.isEmpty && selectedIndex < candidates.count {
                commitCandidate(at: selectedIndex, client: sender)
                return true
            }
            if composing {
                // No candidates: commit the raw buffer, let the space through.
                commitBuffer(client: sender)
            }
            return false
        }

        // ── Return → commit ─────────────────────────────────────────────
        if keyCode == kVK_Return {
            if !candidates.isEmpty && selectedIndex < candidates.count {
                commitCandidate(at: selectedIndex, client: sender)
                return true
            }
            if composing {
                commitBuffer(client: sender)
                return true
            }
            return false // idle — the app gets its Enter
        }

        // ── Escape → cancel ─────────────────────────────────────────────
        if keyCode == kVK_Escape {
            guard composing || !candidates.isEmpty else { return false }
            cancelComposition(client: sender)
            return true
        }

        // ── Backspace ───────────────────────────────────────────────────
        if keyCode == kVK_Delete {
            guard composing else { return false }
            compositionBuffer.remove(at: compositionBuffer.index(before: compositionBuffer.endIndex))
            if compositionBuffer.isEmpty {
                candidates = []
                selectedIndex = 0
                lastQuery = ""
                pendingPrefix = ""
                hideCandidateWindow()
                clearMarkedText(client: sender)
            } else {
                updateCandidatesFromEngine(prefix: compositionBuffer, client: sender)
            }
            return true
        }

        // ── Chinese punctuation ──────────────────────────────────────────
        if let typed = event.characters, let mapped = punctuation.map(typed) {
            insertPunctuation(mapped, client: sender)
            return true
        }

        // ── Printable characters ─────────────────────────────────────────
        if let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
            let letters = chars.filter { $0.isASCII && $0.isLetter }
            if !letters.isEmpty {
                if modifiers.contains(.shift) {
                    // Shift + letter types that Latin letter directly —
                    // commit anything composing first, like other IMEs.
                    if composing {
                        commitBuffer(client: sender)
                    }
                    sender.insertText(
                        event.characters ?? chars,
                        replacementRange: NSRange(location: NSNotFound, length: 0)
                    )
                    return true
                }
                compositionBuffer.append(contentsOf: letters.lowercased())
                updateCandidatesFromEngine(prefix: compositionBuffer, client: sender)
                return true
            }
            // Non-letter (digit while no candidates, punctuation, or a
            // function/arrow key's U+F7xx control character): never absorb
            // it into the pinyin buffer. Commit what we have and pass the
            // keystroke through.
            if composing {
                commitBuffer(client: sender)
            }
            return false
        }

        return false
    }

    // MARK: - Input mode (中 / 英)

    /// A clean Shift tap (no other key pressed in between) toggles the mode.
    private func handleModifierChange(_ event: NSEvent, client: any IMKTextInput) {
        guard event.keyCode == UInt16(kVK_Shift) || event.keyCode == UInt16(kVK_RightShift) else {
            return
        }
        NSLog("Type4uIM: shift flagsChanged down=\(event.modifierFlags.contains(.shift))")
        if event.modifierFlags.contains(.shift) {
            shiftDownAt = event.timestamp
            shiftUsedWithOtherKey = false
            return
        }
        guard let pressedAt = shiftDownAt else { return }
        shiftDownAt = nil
        let isTap = event.timestamp - pressedAt <= 0.35 && !shiftUsedWithOtherKey
        shiftUsedWithOtherKey = false
        guard isTap, compositionBuffer.isEmpty else { return }
        setMode(mixedMode ? .english : .mixed, client: client)
    }

    private func setMode(_ mode: InputMode, client: any IMKTextInput) {
        let current: InputMode = mixedMode ? .mixed : .english
        guard mode != current else { return }
        if !compositionBuffer.isEmpty {
            commitBuffer(client: client)
        }
        InputMode.current = mode
        mixedMode = mode == .mixed
        punctuation.reset()
        NSLog("Type4uIM: input mode -> \(mode.rawValue)")
        showModeIndicator(mode, client: client)
        NotificationCenter.default.post(name: InputMode.didChangeNotification, object: nil)
    }

    /// The menu bar (another object in this process) changed the mode.
    @objc private func inputModePreferenceChanged() {
        let wantsMixed = InputMode.current == .mixed
        guard wantsMixed != mixedMode else { return }
        if !compositionBuffer.isEmpty, let client = currentClient {
            commitBuffer(client: client)
        }
        mixedMode = wantsMixed
        punctuation.reset()
        if let client = currentClient {
            showModeIndicator(InputMode.current, client: client)
        }
    }

    /// A short-lived soft capsule at the text caret — standard feedback for
    /// an IME mode switch. Blue dot = 中英混合, orange dot = 纯英文.
    private func showModeIndicator(_ mode: InputMode, client: any IMKTextInput) {
        let selection = client.selectedRange()
        let location = selection.location == NSNotFound ? 0 : selection.location
        let caret = client.firstRect(
            forCharacterRange: NSRange(location: location, length: 0),
            actualRange: nil
        )
        let mixed = mode == .mixed
        modeBadge.show(
            text: mixed ? "中英" : "英文",
            tint: mixed ? .systemBlue : .systemOrange,
            caret: caret
        )
    }

    // MARK: - Punctuation

    private func insertPunctuation(_ text: String, client: any IMKTextInput) {
        let leftover = commitForPunctuation(client: client)
        client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        if leftover.isEmpty {
            resetState()
            hideCandidateWindow()
        } else {
            // A trailing partial syllable stayed unconsumed: keep composing it
            // after the punctuation, so no typed letters are lost.
            compositionBuffer = leftover
            candidates = []
            selectedIndex = 0
            lastQuery = ""
            pendingPrefix = ""
            updateCandidatesFromEngine(prefix: leftover, client: client)
        }
    }

    /// Commits the highlighted candidate (or the raw buffer) before a
    /// punctuation mark, returning pinyin the candidate did not consume.
    private func commitForPunctuation(client: any IMKTextInput) -> String {
        guard !compositionBuffer.isEmpty else { return "" }
        guard !candidates.isEmpty, selectedIndex < candidates.count else {
            client.insertText(compositionBuffer, replacementRange: NSRange(location: NSNotFound, length: 0))
            return ""
        }

        let candidate = candidates[selectedIndex]
        let typedSnapshot = compositionBuffer
        var head = ""
        var queryPart = compositionBuffer
        if !lastQuery.isEmpty && compositionBuffer.hasSuffix(lastQuery) {
            head = String(compositionBuffer.dropLast(lastQuery.count))
            queryPart = lastQuery
        }
        var leftover = ""
        if let consumed = candidate.consumed,
           !consumed.isEmpty,
           queryPart.hasPrefix(consumed) {
            leftover = String(queryPart.dropFirst(consumed.count))
        }

        client.insertText(
            head + candidate.text,
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        Task { [weak self] in
            guard let self else { return }
            try? await self.engine.recordInput(
                sessionID: self.sessionId,
                context: nil,
                typed: typedSnapshot,
                chosen: candidate.text,
                source: "imk"
            )
        }
        return leftover
    }

    // MARK: - Engine communication

    private func updateCandidatesFromEngine(prefix: String, client: any IMKTextInput) {
        self.pendingPrefix = prefix
        Task { [weak self] in
            guard let self else { return }
            let result = await self.engine.candidates(prefix: prefix, context: nil)
            // The task inherits @MainActor isolation from this class.
            // Discard stale response from an earlier keystroke.
            guard self.pendingPrefix == prefix else { return }

            self.candidates = result.candidates
            self.selectedIndex = 0
            self.lastQuery = result.query

            if self.candidates.isEmpty {
                // 保持显示拼音，带下划线表示正在输入
                if !self.compositionBuffer.isEmpty {
                    client.setMarkedText(
                        NSAttributedString(
                            string: self.compositionBuffer,
                            attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue]
                        ),
                        selectionRange: NSRange(location: self.compositionBuffer.count, length: 0),
                        replacementRange: NSRange(location: NSNotFound, length: 0)
                    )
                    self.hideCandidateWindow()
                } else {
                    self.clearMarkedText(client: client)
                    self.hideCandidateWindow()
                }
            } else {
                self.updateMarkedText(client: client)
                self.showCandidateWindow(client: client)
            }
        }
    }

    private func updateMarkedText(client: any IMKTextInput) {
        guard !candidates.isEmpty, selectedIndex < candidates.count else { return }
        let selected = candidates[selectedIndex]
        let markedStr = "\(compositionBuffer)\(selected.text)"

        let attrs: [NSAttributedString.Key: Any] = [
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]

        client.setMarkedText(
            NSAttributedString(string: markedStr, attributes: attrs),
            selectionRange: NSRange(location: compositionBuffer.count, length: selected.text.count),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
    }

    private func clearMarkedText(client: any IMKTextInput) {
        client.setMarkedText(
            NSAttributedString(string: ""),
            selectionRange: NSRange(location: 0, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
    }

    private func commitCandidate(at index: Int, client: any IMKTextInput) {
        guard index < candidates.count else { return }
        let chosen = candidates[index].text
        // Snapshot BEFORE mutating: the async record must report what the
        // user actually typed, not the post-commit leftover.
        let typedSnapshot = compositionBuffer

        // The engine extracted `lastQuery` from the *tail* of the buffer we
        // sent. Anything before it ("hello " in "hello nihao") is raw text
        // the user typed earlier — commit it verbatim, never drop it.
        var head = ""
        var queryPart = compositionBuffer
        if !lastQuery.isEmpty && compositionBuffer.hasSuffix(lastQuery) {
            head = String(compositionBuffer.dropLast(lastQuery.count))
            queryPart = lastQuery
        }

        // A pinyin candidate may consume only part of the query
        // (e.g. "nihao" → 你 consumes "ni"); the rest stays in the buffer
        // for continued typing.
        var leftover = ""
        if let consumed = candidates[index].consumed,
           !consumed.isEmpty,
           queryPart.hasPrefix(consumed) {
            leftover = String(queryPart.dropFirst(consumed.count))
        }

        client.insertText(
            head + chosen,
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )

        Task { [weak self] in
            guard let self else { return }
            try? await self.engine.recordInput(
                sessionID: self.sessionId,
                context: nil,
                typed: typedSnapshot,
                chosen: chosen,
                source: "imk"
            )
        }

        compositionBuffer = leftover
        candidates = []
        selectedIndex = 0
        lastQuery = ""

        if !compositionBuffer.isEmpty {
            // Continue typing — re-query with remaining buffer
            updateCandidatesFromEngine(prefix: compositionBuffer, client: client)
        } else {
            pendingPrefix = ""
            hideCandidateWindow()
        }
    }

    private func commitBuffer(client: any IMKTextInput) {
        guard !compositionBuffer.isEmpty else { return }
        client.insertText(compositionBuffer, replacementRange: NSRange(location: NSNotFound, length: 0))
        resetState()
        hideCandidateWindow()
    }

    private func cancelComposition(client: any IMKTextInput) {
        resetState()
        clearMarkedText(client: client)
        hideCandidateWindow()
    }

    // MARK: - Candidate bar

    private func showCandidateWindow(client: any IMKTextInput) {
        currentClient = client
        guard !candidates.isEmpty else {
            hideCandidateWindow()
            return
        }
        let caret = anchorRect(for: client)
        candidateBar.present(
            texts: candidates.map(\.text),
            selected: selectedIndex,
            caret: caret
        )
    }

    /// Screen rect of the composition start (or the caret when idle). The bar
    /// hangs below this point, like other macOS input methods.
    ///
    /// `firstRectForCharacterRange:` is unreliable in some clients (they
    /// return uninitialized memory even for a one-character range), so the
    /// older line-height API is preferred. Both are validated against the
    /// actual screens. A zero rect means "no usable anchor"; the bar then
    /// falls back to a fixed on-screen position.
    private func anchorRect(for client: any IMKTextInput) -> NSRect {
        let marked = client.markedRange()
        let selected = client.selectedRange()

        // The client directly reports the line rectangle used for candidate
        // placement. The index is relative to the inline session; 0 is the
        // composition start (or the caret when idle).
        var lineIndices = [0]
        if marked.length > 0 {
            lineIndices.append(marked.length - 1)
        }
        for index in lineIndices {
            var lineRect = NSRect.zero
            _ = client.attributes(forCharacterIndex: index, lineHeightRectangle: &lineRect)
            if Self.isUsableCaret(lineRect) {
                return lineRect
            }
        }

        var probes: [NSRange] = []
        if marked.location != NSNotFound, marked.length > 0 {
            probes.append(NSRange(location: marked.location, length: 1))
            let end = marked.location + marked.length
            if end > marked.location {
                probes.append(NSRange(location: end - 1, length: 1))
            }
        }
        if selected.location != NSNotFound {
            probes.append(NSRange(location: selected.location, length: 0))
            if selected.location > 0 {
                probes.append(NSRange(location: selected.location - 1, length: 1))
            }
        }
        if probes.isEmpty {
            probes.append(NSRange(location: 0, length: 0))
        }

        for range in probes {
            let rect = client.firstRect(forCharacterRange: range, actualRange: nil)
            if Self.isUsableCaret(rect) {
                return rect
            }
        }
        return .zero
    }

    /// A caret/character rect must be finite, have a sane line height, and sit
    /// on (or very near) a screen.
    private static func isUsableCaret(_ rect: NSRect) -> Bool {
        let values = [rect.origin.x, rect.origin.y, rect.width, rect.height]
        guard values.allSatisfy({ $0.isFinite }) else { return false }
        guard rect.height >= 4, rect.height <= 300, rect.width <= 4_000 else { return false }
        let center = NSPoint(x: rect.midX, y: rect.midY)
        return NSScreen.screens.contains { screen in
            screen.frame.insetBy(dx: -400, dy: -400).contains(center)
        }
    }

    private func hideCandidateWindow() {
        candidateBar.hideBar()
    }
}
