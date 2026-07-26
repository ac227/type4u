import Foundation
import IMKSwift
import AppKit
import Carbon.HIToolbox

/// The IMK input controller — handles keystrokes and candidate selection.
/// The actual completion engine lives in the Rust app; we call it via HTTP.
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
        self.candidatesPanel = IMKCandidates(
            server: server,
            panelType: kIMKSingleColumnScrollingCandidatePanel
        )
        // ANSI keycodes for digits 1-9. NOT contiguous: 5=23, 6=22, 7=26, 8=28, 9=25.
        self.candidatesPanel.setSelectionKeys(
            Self.digitKeyCodes.map { NSNumber(value: $0) }
        )
        self.candidatesPanel.setDismissesAutomatically(false)
        self.candidatesPanel.setAttributes([
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 14, weight: .medium),
            NSAttributedString.Key.foregroundColor: NSColor.white,
            NSAttributedString.Key.backgroundColor: NSColor(white: 0.13, alpha: 0.97)
        ])
    }

    /// kVK_ANSI_1 … kVK_ANSI_9 in digit order.
    private static let digitKeyCodes: [Int] = [
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
        kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
    ]

    // MARK: - IMKStateSetting

    public override func activateServer(_ sender: any IMKTextInput) {
        NSLog("Type4uIM: activateServer")
        resetState()
        ensureEngineRunning()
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
    }

    // MARK: - State

    /// The committed composition buffer (what the user has typed before committing).
    private var compositionBuffer: String = ""

    /// Currently visible candidates fetched from the Rust engine.
    private var candidates: [Candidate] = []

    /// Index of the selected candidate (highlighted).
    private var selectedIndex: Int = 0

    /// The query string the server actually extracted for the current
    /// `candidates` (the *tail* of the buffer we sent). `Candidate.consumed`
    /// is relative to this, NOT to the full composition buffer.
    private var lastQuery: String = ""

    /// Session ID — random per-app-launch.
    private let sessionId: String = UUID().uuidString

    /// The HTTP client for talking to the Rust engine.
    private let engine = HttpClient.shared

    /// macOS-managed candidate panel — positions itself at the text cursor.
    private var candidatesPanel: IMKCandidates!

    /// Tracks the prefix string for the in-flight engine request.
    /// Any response whose prefix does not match this value is a stale race and
    /// must be discarded — otherwise it would clear the current composition buffer.
    private var pendingPrefix: String = ""

    /// Temporary storage for the current client during a handle() call so
    /// candidateSelected (which arrives async from the panel click) knows where
    /// to commit.  The IMKCandidates system does not pass the client forward.
    private var currentClient: (any IMKTextInput)?

    // MARK: - IMKServerInput

    /// Simple text input handler — receives characters directly from the system.
    public override func inputText(_ string: String, client sender: any IMKTextInput) -> Bool {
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

        compositionBuffer.append(contentsOf: letters)
        updateCandidatesFromEngine(prefix: compositionBuffer, client: sender)
        return true
    }

    /// Called on every key event. Return true if the event was consumed.
    public override func handle(_ event: NSEvent!, client sender: any IMKTextInput) -> Bool {
        guard let event = event else { return false }
        guard event.type == .keyDown else { return false }

        NSLog("Type4uIM: handle() keyCode=\(event.keyCode) chars='\(event.characters ?? "?")'")

        let keyCode = Int(event.keyCode)
        let modifiers = event.modifierFlags
        currentClient = sender

        // ── App shortcuts (⌘ / ⌃ / ⌥) always pass through ────────────────
        if modifiers.contains(.command) || modifiers.contains(.control) || modifiers.contains(.option) {
            return false
        }

        let composing = !compositionBuffer.isEmpty

        // ── Digit 1-9 → commit candidate (character-based: Shift+1 = '!'
        //    or '=' must never select) ──────────────────────────────────────
        if !candidates.isEmpty,
           let chars = event.charactersIgnoringModifiers,
           chars.count == 1,
           let digit = Int(chars), (1...9).contains(digit) {
            if digit <= candidates.count {
                commitCandidate(at: digit - 1, client: sender)
            }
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
            candidatesPanel.selectCandidate(Int(selectedIndex))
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
            candidatesPanel.selectCandidate(Int(selectedIndex))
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
                hideCandidateWindow()
                clearMarkedText(client: sender)
            } else {
                updateCandidatesFromEngine(prefix: compositionBuffer, client: sender)
            }
            return true
        }

        // ── Printable characters ─────────────────────────────────────────
        if let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
            let letters = chars.filter { $0.isASCII && $0.isLetter }
            if !letters.isEmpty {
                compositionBuffer.append(contentsOf: letters)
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

    // MARK: - Engine auto-launch

    /// Last time we tried to launch the engine app (throttled).
    private static var lastEngineLaunchAttempt: Date = .distantPast

    /// The IME is useless without the Rust engine on 127.0.0.1:18765.
    /// When the user switches to Type4u, health-check the engine and launch
    /// the Type4u.app settings/engine bundle in the background if needed.
    private func ensureEngineRunning() {
        Task {
            if await engine.healthCheck() { return }
            await MainActor.run { Self.launchEngineApp() }
        }
    }

    private static func launchEngineApp() {
        let now = Date()
        guard now.timeIntervalSince(lastEngineLaunchAttempt) > 10 else { return }
        lastEngineLaunchAttempt = now

        var appURL = NSWorkspace.shared
            .urlForApplication(withBundleIdentifier: "com.type4u.inputmethod")
        if appURL == nil {
            let fallbacks = [
                "/Applications/Type4u.app",
                (NSHomeDirectory() as NSString).appendingPathComponent("Applications/Type4u.app"),
            ]
            appURL = fallbacks
                .map { URL(fileURLWithPath: $0) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
        }
        guard let url = appURL else {
            NSLog("Type4uIM: engine app (com.type4u.inputmethod) not found — no candidates until Type4u.app is running")
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            if let error {
                NSLog("Type4uIM: failed to launch engine app: \(error.localizedDescription)")
            } else {
                NSLog("Type4uIM: engine app launched from \(url.path)")
            }
        }
    }

    // MARK: - Engine communication

    private func updateCandidatesFromEngine(prefix: String, client: any IMKTextInput) {
        self.pendingPrefix = prefix
        Task {
            let result = await engine.getCandidates(prefix: prefix, context: nil)
            await MainActor.run {
                // Discard stale response from an earlier keystroke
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
        // Snapshot BEFORE mutating: the async /record below must report what
        // the user actually typed, not the post-commit leftover.
        let typedSnapshot = compositionBuffer

        // The server extracted `lastQuery` from the *tail* of the buffer we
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

        Task {
            await engine.recordInput(
                sessionId: sessionId,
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

    // MARK: - IMKCandidates (IMKInputSessionControllerProtocol callbacks)

    /// IMKCandidates calls this when the user clicks a candidate.
    public override func candidateSelected(_ candidateString: NSAttributedString?) {
        guard let chosen = candidateString?.string,
              let idx = candidates.firstIndex(where: { $0.text == chosen }) else { return }
        // IMKCandidates doesn't give us the client — re-use the last seen client
        // from any active handle() call.  We store it for this purpose.
        if let c = currentClient {
            commitCandidate(at: idx, client: c)
        }
    }

    /// IMKCandidates calls this when the highlight moves in the panel.
    public override func candidateSelectionChanged(_ candidateString: NSAttributedString?) {
        // Sync our selectedIndex so Enter commits the highlighted choice.
        if let chosen = candidateString?.string,
           let idx = candidates.firstIndex(where: { $0.text == chosen }),
           idx < candidates.count {
            selectedIndex = idx
        }
    }

    // MARK: - Candidate Window (IMKCandidates)

    private func showCandidateWindow(client: any IMKTextInput) {
        currentClient = client
        let strings = candidates.map { $0.text }
        candidatesPanel.setCandidateData(strings as [Any])
        // macOS positions the panel near the text cursor automatically.
        candidatesPanel.show(kIMKLocateCandidatesBelowHint)
        candidatesPanel.selectCandidate(Int(selectedIndex))
    }

    private func hideCandidateWindow() {
        candidatesPanel?.hide()
    }
}
