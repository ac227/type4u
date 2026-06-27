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
        self.candidatesPanel.setSelectionKeys(
            [18, 19, 20, 21, 22, 23, 24, 25, 26].map { NSNumber(value: $0) }
        )
        self.candidatesPanel.setDismissesAutomatically(false)
        self.candidatesPanel.setAttributes([
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 14, weight: .medium),
            NSAttributedString.Key.foregroundColor: NSColor.white,
            NSAttributedString.Key.backgroundColor: NSColor(white: 0.13, alpha: 0.97)
        ])
    }

    // MARK: - IMKStateSetting

    public override func activateServer(_ sender: any IMKTextInput) {
        NSLog("Type4uIM: activateServer")
        compositionBuffer = ""
        candidates = []
        selectedIndex = 0
    }

    public override func deactivateServer(_ sender: any IMKTextInput) {
        NSLog("Type4uIM: deactivateServer")
        compositionBuffer = ""
        candidates = []
        selectedIndex = 0
        hideCandidateWindow()
    }

    // MARK: - State

    /// The committed composition buffer (what the user has typed before committing).
    private var compositionBuffer: String = ""

    /// Currently visible candidates fetched from the Rust engine.
    private var candidates: [Candidate] = []

    /// Index of the selected candidate (highlighted).
    private var selectedIndex: Int = 0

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

        for ch in string {
            if ch == "\r" || ch == "\t" || ch == "\u{1B}" {
                continue
            }
            compositionBuffer.append(ch)
        }

        if !compositionBuffer.isEmpty {
            updateCandidatesFromEngine(prefix: compositionBuffer, client: sender)
        }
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

        // ── Number key 1-9 → commit candidate ────────────────────────────
        if !modifiers.contains(.command) && !modifiers.contains(.control) {
            for i in 0..<min(9, candidates.count) {
                let numberKeys: [Int] = [18, 19, 20, 21, 22, 23, 24, 25, 26]
                if keyCode == numberKeys[i] {
                    commitCandidate(at: i, client: sender)
                    return true
                }
            }
        }

        // ── Up / Down → navigate candidates ─────────────────────────────
        if keyCode == kVK_DownArrow && !candidates.isEmpty {
            selectedIndex = (selectedIndex + 1) % candidates.count
            updateMarkedText(client: sender)
            return true
        }
        if keyCode == kVK_UpArrow && !candidates.isEmpty {
            selectedIndex = (selectedIndex - 1 + candidates.count) % candidates.count
            updateMarkedText(client: sender)
            return true
        }

        // ── Tab / Shift+Tab → next/prev ─────────────────────────────────
        if keyCode == kVK_Tab {
            if modifiers.contains(.shift) {
                selectedIndex = (selectedIndex - 1 + candidates.count) % candidates.count
            } else {
                selectedIndex = (selectedIndex + 1) % max(1, candidates.count)
            }
            updateMarkedText(client: sender)
            return true
        }

        // ── Return → commit ─────────────────────────────────────────────
        if keyCode == kVK_Return {
            if !candidates.isEmpty && selectedIndex < candidates.count {
                commitCandidate(at: selectedIndex, client: sender)
            } else if !compositionBuffer.isEmpty {
                commitBuffer(client: sender)
            }
            return true
        }

        // ── Escape → cancel ─────────────────────────────────────────────
        if keyCode == kVK_Escape {
            cancelComposition(client: sender)
            return true
        }

        // ── Backspace ───────────────────────────────────────────────────
        if keyCode == kVK_Delete {
            if !compositionBuffer.isEmpty {
                compositionBuffer.remove(at: compositionBuffer.index(before: compositionBuffer.endIndex))
                if compositionBuffer.isEmpty {
                    hideCandidateWindow()
                    clearMarkedText(client: sender)
                } else {
                    updateCandidatesFromEngine(prefix: compositionBuffer, client: sender)
                }
                return true
            }
            return false
        }

        // ── Printable characters ─────────────────────────────────────────
        if let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
            if modifiers.contains(.command) || modifiers.contains(.control) {
                return false
            }
            for ch in chars {
                if ch == "\r" || ch == "\t" || ch == "\u{1B}" {
                    continue
                }
                compositionBuffer.append(ch)
            }
            updateCandidatesFromEngine(prefix: compositionBuffer, client: sender)
            return true
        }

        return false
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
                        // 保持候选窗口打开，让用户知道输入法正在工作
                    } else {
                        self.clearMarkedText(client: client)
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

        client.insertText(chosen, replacementRange: NSRange(location: NSNotFound, length: 0))

        Task {
            await engine.recordInput(
                sessionId: sessionId,
                context: nil,
                typed: compositionBuffer,
                chosen: chosen,
                source: "imk"
            )
        }

        // If the candidate specifies a consumed prefix, only remove that part.
        // The remainder stays in the buffer for continued pinyin input.
        if let consumed = candidates[index].consumed, !consumed.isEmpty {
            if compositionBuffer.hasPrefix(consumed) {
                compositionBuffer = String(compositionBuffer.dropFirst(consumed.count))
            } else {
                compositionBuffer = ""
            }
        } else {
            compositionBuffer = ""
        }

        candidates = []
        selectedIndex = 0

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
        compositionBuffer = ""
        candidates = []
        selectedIndex = 0
        hideCandidateWindow()
    }

    private func cancelComposition(client: any IMKTextInput) {
        compositionBuffer = ""
        candidates = []
        selectedIndex = 0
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
