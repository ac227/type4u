import AppKit
import Carbon.HIToolbox
import SwiftUI
import Type4uCore

// MARK: - Model

@MainActor
final class TrialModel: ObservableObject {
    @Published var text: String = ""
    /// UTF-16 offset of the insertion point (NSTextView's coordinate space).
    @Published var caret: Int = 0
    @Published var candidates: [Candidate] = []
    @Published var selectedIndex: Int = 0
    @Published var query: String = ""
    @Published var elapsedUS: Int = 0
    @Published var status: String = "开始打字…"

    /// Called after a candidate is committed so the memory panel can refresh.
    var onAccepted: (() -> Void)?

    private let engine = EngineService.shared
    private let sessionID = UUID().uuidString
    private var queryTask: Task<Void, Never>?

    func scheduleQuery() {
        queryTask?.cancel()

        let snapshotText = text
        let snapshotCaret = caret
        let ns = snapshotText as NSString
        guard snapshotCaret <= ns.length else { return }
        let prefix = ns.substring(to: snapshotCaret)

        guard !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            candidates = []
            query = ""
            elapsedUS = 0
            status = "开始打字…"
            return
        }

        queryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled, let self else { return }

            let result = await self.engine.candidates(prefix: prefix, context: nil)
            guard !Task.isCancelled,
                  self.text == snapshotText,
                  self.caret == snapshotCaret else { return }

            self.candidates = result.candidates
            self.selectedIndex = 0
            self.query = result.query
            self.elapsedUS = result.elapsedUS
            self.status = self.candidates.isEmpty
                ? "没有候选"
                : "\(self.candidates.count) 个候选"
        }
    }

    // MARK: Editor callbacks

    func textDidChange(_ newText: String, caret newCaret: Int) {
        text = newText
        caret = newCaret
        scheduleQuery()
    }

    func selectionDidChange(caret newCaret: Int) {
        guard caret != newCaret else { return }
        caret = newCaret
        scheduleQuery()
    }

    // MARK: Key handling

    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard !candidates.isEmpty else { return false }

        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            accept(candidates[selectedIndex])
            return true
        case kVK_Escape:
            candidates = []
            query = ""
            status = "已取消"
            return true
        case kVK_DownArrow:
            move(1)
            return true
        case kVK_UpArrow:
            move(-1)
            return true
        case kVK_Tab:
            move(event.modifierFlags.contains(.shift) ? -1 : 1)
            return true
        default:
            break
        }

        if let chars = event.charactersIgnoringModifiers,
           chars.count == 1,
           let digit = Int(chars),
           (1...9).contains(digit),
           digit <= candidates.count {
            accept(candidates[digit - 1])
            return true
        }

        return false
    }

    func move(_ delta: Int) {
        guard !candidates.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + candidates.count) % candidates.count
    }

    func accept(_ candidate: Candidate) {
        let result = CandidateAcceptance.apply(
            text: text,
            caret: caret,
            query: query,
            candidate: candidate
        )

        let historyQuery = query
        let chosen = candidate.text
        let source = candidate.source.rawValue
        let context = result.context
        Task { [weak self] in
            guard let self else { return }
            try? await self.engine.recordInput(
                sessionID: self.sessionID,
                context: context,
                typed: historyQuery,
                chosen: chosen,
                source: source
            )
            self.onAccepted?()
        }

        text = result.text
        caret = min(result.caret, result.text.utf16.count)
        candidates = []
        selectedIndex = 0
        query = ""
        status = "已上屏: \(chosen)"
        scheduleQuery()
    }

    func clear() {
        queryTask?.cancel()
        text = ""
        caret = 0
        candidates = []
        selectedIndex = 0
        query = ""
        elapsedUS = 0
        status = "开始打字…"
    }
}

// MARK: - NSTextView

private final class TrialNSTextView: NSTextView {
    weak var trialModel: TrialModel?

    override func keyDown(with event: NSEvent) {
        if trialModel?.handleKeyDown(event) == true {
            return
        }

        // This editor is a typing surface for Type4u's own engine, so raw
        // Latin keystrokes must reach the model directly. Going through
        // `super` would hand them to whatever input method the system has
        // active (e.g. SCIM Pinyin), which composes and commits its own
        // Chinese text before our engine ever sees the query.
        if Self.insertsDirectly(event) {
            insertText(event.characters ?? "", replacementRange: selectedRange())
            return
        }

        super.keyDown(with: event)
    }

    /// Printable characters that should be inserted verbatim, bypassing the
    /// system input method. Shortcuts and control/arrow/function keys still
    /// take the normal AppKit path.
    private static func insertsDirectly(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
            return false
        }
        guard let chars = event.characters, !chars.isEmpty else { return false }
        return chars.unicodeScalars.allSatisfy { scalar in
            let value = scalar.value
            return value >= 0x20
                && value != 0x7F
                && !(0xF700...0xF8FF).contains(value) // function/arrow key range
        }
    }
}

private struct TrialTextView: NSViewRepresentable {
    @ObservedObject var model: TrialModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let textView = TrialNSTextView()
        textView.trialModel = model
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 16)
        textView.textColor = .textColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: 0,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.string = model.text
        textView.setSelectedRange(NSRange(location: min(model.caret, (model.text as NSString).length), length: 0))

        scrollView.documentView = textView

        DispatchQueue.main.async {
            if let window = textView.window {
                window.makeFirstResponder(textView)
            } else {
                // The view may not be attached to a window yet when the trial
                // panel is the first one shown.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    textView.window?.makeFirstResponder(textView)
                }
            }
        }

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? TrialNSTextView else { return }
        context.coordinator.model = model
        textView.trialModel = model

        if textView.string != model.text {
            textView.string = model.text
            let length = (model.text as NSString).length
            textView.setSelectedRange(
                NSRange(location: min(model.caret, length), length: 0)
            )
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var model: TrialModel

        init(model: TrialModel) {
            self.model = model
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            model.textDidChange(
                textView.string,
                caret: textView.selectedRange().location
            )
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            model.selectionDidChange(caret: textView.selectedRange().location)
        }
    }
}

// MARK: - View

struct TrialView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var trial = TrialModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            TrialTextView(model: trial)
                .frame(minHeight: 260)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor))
                )
                .overlay(alignment: .topLeading) {
                    if trial.text.isEmpty {
                        Text("开始打字，候选会自动出现…（中英代码混合均可）")
                            .font(.system(size: 16))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 17)
                            .padding(.vertical, 17)
                            .allowsHitTesting(false)
                    }
                }

            candidateBar
            footer
            Spacer(minLength: 0)
        }
        .padding(24)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            trial.onAccepted = {
                Task {
                    await model.refreshStats()
                    await model.refreshHistory()
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("试用编辑器")
                    .font(.title2.bold())
                Text("与输入法共用同一套引擎和记忆。Enter 上屏，↑↓/Tab 选择，数字键直接选，Esc 取消。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                trial.clear()
            } label: {
                Label("清空", systemImage: "trash")
            }
        }
    }

    private var candidateBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if trial.candidates.isEmpty {
                    Text(trial.text.isEmpty ? "开始打字，候选会自动出现。" : "没有候选。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    ForEach(Array(trial.candidates.enumerated()), id: \.element.id) { index, candidate in
                        Button {
                            trial.accept(candidate)
                        } label: {
                            HStack(spacing: 6) {
                                Text("\(index + 1)")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(
                                        index == trial.selectedIndex
                                            ? Color.white.opacity(0.7)
                                            : Color.secondary
                                    )
                                Text(candidate.text)
                                    .font(.system(size: 15, weight: index == trial.selectedIndex ? .semibold : .medium))
                                    .foregroundStyle(
                                        index == trial.selectedIndex ? Color.white : Color.primary
                                    )
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(
                                        index == trial.selectedIndex
                                            ? Color.accentColor
                                            : Color(nsColor: .controlBackgroundColor)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .frame(height: 48)
    }

    private var footer: some View {
        HStack(spacing: 18) {
            metric("查询", trial.query.isEmpty ? "—" : trial.query)
            metric("语言", queryLanguage(trial.query))
            metric("延迟", "\(trial.elapsedUS) μs")
            metric("状态", trial.status)
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .foregroundStyle(.tertiary)
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.system(size: 11, design: .monospaced))
    }
}
