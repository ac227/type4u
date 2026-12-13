import AppKit
import QuartzCore

/// A short-lived mode badge shown next to the caret after a Shift-tap:
/// a small colored dot plus 中英 / 英文, in a soft capsule panel.
@MainActor
final class ModeBadge: NSPanel {
    private let effect = NSVisualEffectView()
    private let stack = NSStackView()
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")
    private var hideWorkItem: DispatchWorkItem?
    private var fadeGeneration = 0

    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false

        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
        ])

        label.font = .systemFont(ofSize: 13, weight: .semibold)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 7
        stack.edgeInsets = NSEdgeInsets(top: 7, left: 12, bottom: 7, right: 13)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(dot)
        stack.addArrangedSubview(label)

        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        contentView = effect
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(text: String, tint: NSColor, caret: NSRect, autoHideAfter delay: TimeInterval = 0.9) {
        hideWorkItem?.cancel()

        label.attributedStringValue = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor.labelColor,
                .kern: 0.6,
            ]
        )
        dot.layer?.backgroundColor = tint.cgColor

        effect.layoutSubtreeIfNeeded()
        var size = stack.fittingSize
        size.height = max(size.height, 30)
        guard size.width > 0 else { return }
        effect.layer?.cornerRadius = size.height / 2

        setFrame(
            NSRect(
                origin: CandidateBar.origin(for: size, caret: caret, gap: 6),
                size: size
            ),
            display: true
        )

        fadeGeneration += 1
        if !isVisible {
            alphaValue = 0
            orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.10
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 1
            }
        } else {
            alphaValue = 1
            orderFrontRegardless()
        }

        let work = DispatchWorkItem { [weak self] in self?.hide(animated: true) }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func hide(animated: Bool) {
        guard isVisible else { return }
        fadeGeneration += 1
        let generation = fadeGeneration
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                animator().alphaValue = 0
            } completionHandler: { [weak self] in
                guard let self, self.fadeGeneration == generation else { return }
                self.orderOut(nil)
                self.alphaValue = 1
            }
        } else {
            alphaValue = 1
            orderOut(nil)
        }
    }
}
