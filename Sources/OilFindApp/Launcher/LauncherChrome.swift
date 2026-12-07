import AppKit

final class LauncherNavigation: FlippedView {
    private let categories = NSSegmentedControl(labels: LauncherCategory.allCases.map { L10n.text("launcher." + $0.key) },
                                               trackingMode: .selectOne, target: nil, action: nil)
    private let back = NSButton()
    private let home = NSButton()
    private let path = Theme.label(11.5, .regular, .secondaryLabelColor)
    private let clipboardOptions = NSButton()

    var onSelect: ((LauncherCategory) -> Void)?
    var onBack: (() -> Void)?
    var onHome: (() -> Void)?
    var onClipboardOptions: ((NSButton) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        categories.segmentStyle = .rounded
        categories.controlSize = .small
        categories.target = self
        categories.action = #selector(selectedCategory)
        configure(back, symbol: "chevron.left", action: #selector(backPressed))
        configure(home, symbol: "house", action: #selector(homePressed))
        configure(clipboardOptions, symbol: "ellipsis.circle", action: #selector(clipboardPressed))
        path.lineBreakMode = .byTruncatingMiddle
        [categories, back, home, path, clipboardOptions].forEach(addSubview)
        localize()
        update(category: .finder, folder: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configure(_ button: NSButton, symbol: String, action: Selector) {
        button.image = Theme.symbol(symbol, size: 14, weight: .medium)
        button.isBordered = false
        button.target = self
        button.action = action
    }

    func localize() {
        for category in LauncherCategory.allCases {
            let index = category.rawValue
            let title = L10n.text("launcher." + category.key)
            categories.setLabel(title, forSegment: index)
            categories.setWidth(max(62, Theme.textWidth(title, font: .systemFont(ofSize: 12)) + 20), forSegment: index)
            categories.setToolTip(title + "  ⌃\(index + 1)", forSegment: index)
        }
        for (button, key) in [(back, "launcher.back"), (home, "launcher.home"), (clipboardOptions, "launcher.clipboardOptions")] {
            button.toolTip = L10n.text(key)
            button.setAccessibilityLabel(L10n.text(key))
        }
        needsLayout = true
    }

    func update(category: LauncherCategory, folder: URL?) {
        categories.selectedSegment = category.rawValue
        let showPath = category == .finder && folder != nil
        back.isHidden = !showPath
        home.isHidden = !showPath
        path.isHidden = !showPath
        path.stringValue = folder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? ""
        path.toolTip = folder?.path
        clipboardOptions.isHidden = category != .clipboard
    }

    override func layout() {
        super.layout()
        categories.sizeToFit()
        categories.setFrameOrigin(NSPoint(x: 20, y: (bounds.height - categories.frame.height) / 2))
        let x = categories.frame.maxX + 12
        back.frame = NSRect(x: x, y: 6, width: 24, height: 24)
        home.frame = NSRect(x: x + 24, y: 6, width: 24, height: 24)
        path.frame = NSRect(x: x + 53, y: 10, width: max(0, bounds.width - x - 73), height: 17)
        clipboardOptions.frame = NSRect(x: bounds.width - 43, y: 6, width: 24, height: 24)
    }

    @objc private func selectedCategory() {
        if let category = LauncherCategory(rawValue: categories.selectedSegment) { onSelect?(category) }
    }
    @objc private func backPressed() { onBack?() }
    @objc private func homePressed() { onHome?() }
    @objc private func clipboardPressed() { onClipboardOptions?(clipboardOptions) }
}

final class LauncherClipboardPreview: FlippedView {
    private let text = NSTextView()
    private let scroll = NSScrollView()
    private let image = NSImageView()
    private let done = NSButton()
    var onClose: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.documentView = text
        text.isEditable = false
        text.isRichText = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        text.textContainerInset = NSSize(width: 10, height: 8)
        text.textContainer?.widthTracksTextView = true
        image.imageScaling = .scaleProportionallyDown
        done.bezelStyle = .rounded
        done.target = self
        done.action = #selector(close)
        [scroll, image, done].forEach(addSubview)
        isHidden = true
        localize()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func localize() { done.title = L10n.text("launcher.closePreview"); needsLayout = true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(rect: bounds).fill()
    }

    func show(_ entry: ClipboardEntry) {
        switch entry.payload {
        case .text(let value): text.string = value
        case .files(let urls): text.string = urls.map(\.path).joined(separator: "\n")
        case .image(let data, _): image.image = NSImage(data: data); text.string = L10n.text("launcher.imageUnavailable")
        }
        image.isHidden = image.image == nil
        scroll.isHidden = !image.isHidden
        scroll.contentView.scroll(to: .zero)
        isHidden = false
    }

    func dismiss() {
        isHidden = true
        text.string = ""
        image.image = nil
    }

    override func layout() {
        super.layout()
        done.sizeToFit()
        done.setFrameOrigin(NSPoint(x: bounds.width - done.frame.width - 20, y: 8))
        let content = NSRect(x: 20, y: 42, width: max(0, bounds.width - 40), height: max(0, bounds.height - 54))
        scroll.frame = content
        image.frame = content
    }

    @objc private func close() { onClose?() }
}
