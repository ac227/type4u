import AppKit
import QuartzCore

/// A custom horizontal candidate bar drawn as a single rounded, vibrancy
/// panel. Replaces the stock `IMKCandidates` row, whose Aqua styling and
/// selection highlight are hard to tame.
///
/// The bar is a non-activating panel: clicking a candidate commits it without
/// taking keyboard focus away from the text field.
@MainActor
final class CandidateBar: NSPanel {
    /// Called with the candidate index when the user clicks a cell.
    var onSelect: ((Int) -> Void)?

    private let effect = NSVisualEffectView()
    private let stack = NSStackView()
    private var cells: [CandidateCellView] = []
    private var texts: [String] = []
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
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true

        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 1
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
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

    /// Show (or refresh) the bar under `caret` (screen coordinates).
    func present(texts newTexts: [String], selected: Int, caret: NSRect) {
        if newTexts != texts {
            rebuild(newTexts)
        }
        updateSelection(selected)

        effect.layoutSubtreeIfNeeded()
        let fitted = stack.fittingSize
        let measured = measuredSize(for: newTexts)
        let size = NSSize(width: max(fitted.width, measured.width), height: 42)
        guard size.width > 0 else { return }

        let origin = Self.origin(for: size, caret: caret)
        setFrame(NSRect(origin: origin, size: size), display: true)

        fadeGeneration += 1
        // Show instantly: animating a window's alpha from an IME process is
        // not always reliable, and the bar must appear on the first keystroke.
        alphaValue = 1
        orderFrontRegardless()
    }

    /// Move the highlight without re-laying out or re-reading the caret.
    func updateSelection(_ index: Int) {
        for (cellIndex, cell) in cells.enumerated() {
            cell.setSelected(cellIndex == index)
        }
    }

    func hideBar(animated: Bool = true) {
        guard isVisible else { return }
        fadeGeneration += 1
        let generation = fadeGeneration
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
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

    private func rebuild(_ newTexts: [String]) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        cells = newTexts.enumerated().map { index, text in
            let cell = CandidateCellView(index: index, text: text)
            cell.onClick = { [weak self] in self?.onSelect?(index) }
            return cell
        }
        for cell in cells {
            stack.addArrangedSubview(cell)
        }
        texts = newTexts
    }

    /// Manual width estimate; `NSStackView.fittingSize` can be zero before a
    /// window has ever been laid out.
    private func measuredSize(for texts: [String]) -> NSSize {
        let textFont = NSFont.systemFont(ofSize: 16, weight: .medium)
        let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        let numberWidth = ceil(("8" as NSString).size(withAttributes: [.font: numberFont]).width)
        var width: CGFloat = 12 // stack edge insets
        for (index, text) in texts.enumerated() {
            if index > 0 { width += 1 }
            let textWidth = ceil((text as NSString).size(withAttributes: [.font: textFont]).width)
            width += ceil(9 + numberWidth + 5 + textWidth + 10)
        }
        return NSSize(width: width, height: 42)
    }

    /// Reject uninitialized/garbage rects some clients return from
    /// `firstRectForCharacterRange:`. NSRect normalizes a negative size, so a
    /// merely "height > 0" check is not enough.
    private static func isSaneCaret(_ caret: NSRect) -> Bool {
        let values = [caret.origin.x, caret.origin.y, caret.width, caret.height]
        guard values.allSatisfy({ $0.isFinite }) else { return false }
        guard caret.height >= 4, caret.height <= 300, caret.width <= 4_000 else { return false }
        let center = NSPoint(x: caret.midX, y: caret.midY)
        return NSScreen.screens.contains { screen in
            screen.frame.insetBy(dx: -400, dy: -400).contains(center)
        }
    }

    /// Place the bar just below the caret, clamped to the screen. If the
    /// caret rect is unusable (some clients report zero) or there is no room
    /// below, the bar still lands inside the visible frame.
    static func origin(for size: NSSize, caret: NSRect, gap: CGFloat = 8) -> NSPoint {
        let caretCenter = NSPoint(x: caret.midX, y: caret.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(caretCenter) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else {
            return NSPoint(x: max(caret.minX, 8), y: max(caret.minY - size.height - gap, 8))
        }

        var origin = NSPoint(x: caret.minX, y: caret.minY - size.height - gap)
        if !isSaneCaret(caret) {
            // No usable caret rect: sit at the bottom-left of the active
            // screen rather than clamp garbage to the top-left corner.
            origin = NSPoint(x: visible.minX + 24, y: visible.minY + 24)
        } else if origin.y < visible.minY + 8 {
            origin.y = caret.maxY + gap
        }

        origin.x = min(max(origin.x, visible.minX + 8), max(visible.minX + 8, visible.maxX - size.width - 8))
        origin.y = min(max(origin.y, visible.minY + 8), max(visible.minY + 8, visible.maxY - size.height - 8))
        return origin
    }
}

/// One selectable candidate in the bar: a small key hint plus the text.
@MainActor
final class CandidateCellView: NSStackView {
    var onClick: (() -> Void)?

    private let indexLabel = NSTextField(labelWithString: "")
    private let textLabel = NSTextField(labelWithString: "")
    private var selected = false
    private var hovering = false
    private var trackingArea: NSTrackingArea?

    init(index: Int, text: String) {
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .firstBaseline
        spacing = 5
        edgeInsets = NSEdgeInsets(top: 5, left: 9, bottom: 5, right: 10)

        indexLabel.stringValue = "\(index + 1)"
        indexLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        textLabel.stringValue = text
        textLabel.font = .systemFont(ofSize: 16, weight: .medium)
        textLabel.lineBreakMode = .byTruncatingTail

        indexLabel.setContentHuggingPriority(.required, for: .horizontal)
        addArrangedSubview(indexLabel)
        addArrangedSubview(textLabel)

        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        heightAnchor.constraint(equalToConstant: 30).isActive = true
        applyAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSelected(_ isSelected: Bool) {
        guard selected != isSelected else { return }
        selected = isSelected
        applyAppearance()
    }

    private func applyAppearance() {
        textLabel.font = .systemFont(ofSize: 16, weight: selected ? .semibold : .medium)
        if selected {
            layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            textLabel.textColor = .white
            indexLabel.textColor = NSColor.white.withAlphaComponent(0.72)
        } else {
            layer?.backgroundColor = hovering
                ? NSColor.labelColor.withAlphaComponent(0.07).cgColor
                : NSColor.clear.cgColor
            textLabel.textColor = .labelColor
            indexLabel.textColor = .tertiaryLabelColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        applyAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    /// Labels are non-interactive; make the whole cell the click target.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }
}
