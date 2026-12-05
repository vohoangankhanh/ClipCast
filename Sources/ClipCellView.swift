import Cocoa

final class ClipCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("ClipCellView")

    private let iconBox = NSView()
    private let iconView = NSImageView()
    private let colorSwatch = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let badgeStack = NSStackView()
    private let pinImageView = NSImageView()
    private let shortcutLabel = NSTextField(labelWithString: "")

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        wantsLayer = true

        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 7
        iconBox.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        iconBox.translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBox.addSubview(iconView)

        colorSwatch.wantsLayer = true
        colorSwatch.layer?.cornerRadius = 5
        colorSwatch.layer?.borderWidth = 1
        colorSwatch.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        colorSwatch.translatesAutoresizingMaskIntoConstraints = false
        colorSwatch.isHidden = true
        iconBox.addSubview(colorSwatch)

        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        pinImageView.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")
        pinImageView.contentTintColor = .systemOrange
        pinImageView.translatesAutoresizingMaskIntoConstraints = false
        pinImageView.isHidden = true

        shortcutLabel.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
        shortcutLabel.textColor = .tertiaryLabelColor
        shortcutLabel.alignment = .right
        shortcutLabel.translatesAutoresizingMaskIntoConstraints = false

        badgeStack.orientation = .horizontal
        badgeStack.spacing = 6
        badgeStack.alignment = .centerY
        badgeStack.translatesAutoresizingMaskIntoConstraints = false
        badgeStack.addArrangedSubview(pinImageView)
        badgeStack.addArrangedSubview(shortcutLabel)

        addSubview(iconBox)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(badgeStack)

        NSLayoutConstraint.activate([
            iconBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBox.widthAnchor.constraint(equalToConstant: 32),
            iconBox.heightAnchor.constraint(equalToConstant: 32),

            iconView.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            colorSwatch.leadingAnchor.constraint(equalTo: iconBox.leadingAnchor, constant: 5),
            colorSwatch.trailingAnchor.constraint(equalTo: iconBox.trailingAnchor, constant: -5),
            colorSwatch.topAnchor.constraint(equalTo: iconBox.topAnchor, constant: 5),
            colorSwatch.bottomAnchor.constraint(equalTo: iconBox.bottomAnchor, constant: -5),

            titleLabel.leadingAnchor.constraint(equalTo: iconBox.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeStack.leadingAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeStack.leadingAnchor, constant: -8),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),

            badgeStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            badgeStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            pinImageView.widthAnchor.constraint(equalToConstant: 11),
            pinImageView.heightAnchor.constraint(equalToConstant: 11)
        ])
    }

    func configure(with item: ClipItem, rowIndex: Int) {
        titleLabel.stringValue = item.displayTitle

        let relTime = Self.relativeFormatter.localizedString(for: item.createdAt, relativeTo: Date())
        let appPart = item.sourceAppName ?? "Clipboard"
        subtitleLabel.stringValue = "\(appPart) · \(relTime)"

        pinImageView.isHidden = !item.isPinned
        if rowIndex < 9 {
            shortcutLabel.stringValue = "⌘\(rowIndex + 1)"
            shortcutLabel.isHidden = false
        } else {
            shortcutLabel.isHidden = true
        }

        colorSwatch.isHidden = true
        iconView.isHidden = false
        iconView.imageScaling = .scaleProportionallyUpOrDown

        switch item.kind {
        case .text:
            iconView.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: "Text")
            iconView.contentTintColor = .secondaryLabelColor
        case .link:
            iconView.image = NSImage(systemSymbolName: "link", accessibilityDescription: "Link")
            iconView.contentTintColor = .systemBlue
        case .file:
            iconView.image = NSImage(systemSymbolName: "doc", accessibilityDescription: "File")
            iconView.contentTintColor = .systemTeal
        case .color:
            if let text = item.text, let color = ClipStore.parseHexColor(text) {
                iconView.isHidden = true
                colorSwatch.isHidden = false
                colorSwatch.layer?.backgroundColor = color.cgColor
            } else {
                iconView.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: "Color")
                iconView.contentTintColor = .systemPink
            }
        case .image:
            if let img = ClipStore.shared.loadImage(for: item) {
                iconView.image = img
                iconView.contentTintColor = nil
            } else {
                iconView.image = NSImage(systemSymbolName: "photo", accessibilityDescription: "Image")
                iconView.contentTintColor = .systemPurple
            }
        }
    }
}
