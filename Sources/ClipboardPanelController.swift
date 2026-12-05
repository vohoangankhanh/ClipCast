import Cocoa

final class RoundedRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        if selectionHighlightStyle != .none {
            let insetRect = bounds.insetBy(dx: 6, dy: 2)
            let path = NSBezierPath(roundedRect: insetRect, xRadius: 8, yRadius: 8)
            NSColor.controlAccentColor.withAlphaComponent(isEmphasized ? 0.25 : 0.18).setFill()
            path.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.45).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }
}

final class FloatingClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class ClipboardPanelController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    static let shared = ClipboardPanelController()

    private let panel: FloatingClipboardPanel
    private let effectView = NSVisualEffectView()

    private let searchIcon = NSImageView()
    private let searchField = NSTextField()
    private let filterControl = NSSegmentedControl()
    private let countLabel = NSTextField(labelWithString: "")

    private let tableView = NSTableView()
    private let tableScroll = NSScrollView()

    private let previewContainer = NSView()
    private let textScroll = NSScrollView()
    private let previewTextView = NSTextView()
    private let previewImageView = NSImageView()
    private let colorCard = NSView()
    private let colorHexLabel = NSTextField(labelWithString: "")
    private let emptyStateLabel = NSTextField(labelWithString: "No clipboard items yet.\nCopy something with ⌘C to get started.")

    private let metaSourceLabel = NSTextField(labelWithString: "")
    private let metaTypeLabel = NSTextField(labelWithString: "")
    private let metaTimeLabel = NSTextField(labelWithString: "")
    private let metaStatsLabel = NSTextField(labelWithString: "")

    private let accessibilityButton = NSButton(title: "", target: nil, action: nil)
    private let footerHintsLabel = NSTextField(labelWithString: "↵ Paste   ⌘↵ Copy   ⌘P Pin   ⌘⌫ Delete   Esc Close")

    private var displayedItems: [ClipItem] = []
    private var selectedFilter: ClipFilter = .all
    private var previousApp: NSRunningApplication?
    private var keyMonitor: Any?
    private var isVisible = false

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()

    private override init() {
        panel = FloatingClipboardPanel(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 520),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.delegate = self
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true

        setupUI()

        ClipStore.shared.onUpdate = { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.isVisible else { return }
                self.reloadData(keepSelection: true)
            }
        }
    }

    private func setupUI() {
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 16
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        effectView.frame = panel.contentView!.bounds
        effectView.autoresizingMask = [.width, .height]
        panel.contentView?.addSubview(effectView)

        // --- Header ---
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")
        searchIcon.contentTintColor = .secondaryLabelColor
        searchIcon.translatesAutoresizingMaskIntoConstraints = false

        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 16, weight: .regular)
        searchField.placeholderString = "Search clipboard history..."
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        countLabel.textColor = .tertiaryLabelColor
        countLabel.alignment = .right
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        filterControl.segmentCount = ClipFilter.allCases.count
        for (idx, filter) in ClipFilter.allCases.enumerated() {
            filterControl.setLabel(filter.title, forSegment: idx)
        }
        filterControl.selectedSegment = 0
        filterControl.segmentStyle = .rounded
        filterControl.target = self
        filterControl.action = #selector(filterChanged)
        filterControl.translatesAutoresizingMaskIntoConstraints = false

        let topDivider = makeDivider()

        effectView.addSubview(searchIcon)
        effectView.addSubview(searchField)
        effectView.addSubview(countLabel)
        effectView.addSubview(filterControl)
        effectView.addSubview(topDivider)

        // --- Split Body ---
        let bodyContainer = NSView()
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(bodyContainer)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ClipColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.rowHeight = 52
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleDoubleClick)

        tableScroll.documentView = tableView
        tableScroll.hasVerticalScroller = true
        tableScroll.drawsBackground = false
        tableScroll.autohidesScrollers = true
        tableScroll.translatesAutoresizingMaskIntoConstraints = false

        let midDivider = makeDivider()

        // --- Right Preview Pane ---
        previewContainer.translatesAutoresizingMaskIntoConstraints = false

        previewTextView.isEditable = false
        previewTextView.isSelectable = true
        previewTextView.drawsBackground = false
        previewTextView.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        previewTextView.textColor = .labelColor
        previewTextView.textContainerInset = NSSize(width: 12, height: 12)
        previewTextView.isVerticallyResizable = true
        previewTextView.isHorizontallyResizable = false
        previewTextView.autoresizingMask = [.width]

        textScroll.documentView = previewTextView
        textScroll.hasVerticalScroller = true
        textScroll.drawsBackground = false
        textScroll.autohidesScrollers = true
        textScroll.translatesAutoresizingMaskIntoConstraints = false

        previewImageView.imageScaling = .scaleProportionallyDown
        previewImageView.wantsLayer = true
        previewImageView.layer?.cornerRadius = 8
        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.isHidden = true

        colorCard.wantsLayer = true
        colorCard.layer?.cornerRadius = 14
        colorCard.layer?.borderWidth = 1
        colorCard.layer?.borderColor = NSColor.separatorColor.cgColor
        colorCard.translatesAutoresizingMaskIntoConstraints = false
        colorCard.isHidden = true

        colorHexLabel.font = NSFont.monospacedSystemFont(ofSize: 18, weight: .semibold)
        colorHexLabel.alignment = .center
        colorHexLabel.translatesAutoresizingMaskIntoConstraints = false
        colorCard.addSubview(colorHexLabel)

        emptyStateLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        emptyStateLabel.textColor = .tertiaryLabelColor
        emptyStateLabel.alignment = .center
        emptyStateLabel.maximumNumberOfLines = 3
        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyStateLabel.isHidden = true

        let metaBox = NSView()
        metaBox.wantsLayer = true
        metaBox.layer?.cornerRadius = 10
        metaBox.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        metaBox.translatesAutoresizingMaskIntoConstraints = false

        let metaStack = NSStackView()
        metaStack.orientation = .vertical
        metaStack.alignment = .leading
        metaStack.spacing = 4
        metaStack.translatesAutoresizingMaskIntoConstraints = false

        for lbl in [metaSourceLabel, metaTypeLabel, metaTimeLabel, metaStatsLabel] {
            lbl.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
            lbl.textColor = .secondaryLabelColor
            lbl.lineBreakMode = .byTruncatingTail
            metaStack.addArrangedSubview(lbl)
        }
        metaBox.addSubview(metaStack)

        previewContainer.addSubview(textScroll)
        previewContainer.addSubview(previewImageView)
        previewContainer.addSubview(colorCard)
        previewContainer.addSubview(emptyStateLabel)
        previewContainer.addSubview(metaBox)

        bodyContainer.addSubview(tableScroll)
        bodyContainer.addSubview(midDivider)
        bodyContainer.addSubview(previewContainer)

        // --- Footer ---
        let bottomDivider = makeDivider()
        effectView.addSubview(bottomDivider)

        accessibilityButton.isBordered = false
        accessibilityButton.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        accessibilityButton.target = self
        accessibilityButton.action = #selector(openAccessibility)
        accessibilityButton.translatesAutoresizingMaskIntoConstraints = false

        footerHintsLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        footerHintsLabel.textColor = .tertiaryLabelColor
        footerHintsLabel.alignment = .right
        footerHintsLabel.translatesAutoresizingMaskIntoConstraints = false

        effectView.addSubview(accessibilityButton)
        effectView.addSubview(footerHintsLabel)

        NSLayoutConstraint.activate([
            searchIcon.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 16),
            searchIcon.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 16),
            searchIcon.widthAnchor.constraint(equalToConstant: 18),
            searchIcon.heightAnchor.constraint(equalToConstant: 18),

            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 10),
            searchField.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),
            searchField.trailingAnchor.constraint(equalTo: countLabel.leadingAnchor, constant: -10),

            countLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -16),
            countLabel.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),
            countLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),

            filterControl.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 16),
            filterControl.topAnchor.constraint(equalTo: searchIcon.bottomAnchor, constant: 12),

            topDivider.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            topDivider.topAnchor.constraint(equalTo: filterControl.bottomAnchor, constant: 10),
            topDivider.heightAnchor.constraint(equalToConstant: 1),

            bodyContainer.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            bodyContainer.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            bodyContainer.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            bodyContainer.bottomAnchor.constraint(equalTo: bottomDivider.topAnchor),

            tableScroll.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            tableScroll.topAnchor.constraint(equalTo: bodyContainer.topAnchor, constant: 4),
            tableScroll.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor, constant: -4),
            tableScroll.widthAnchor.constraint(equalToConstant: 330),

            midDivider.leadingAnchor.constraint(equalTo: tableScroll.trailingAnchor),
            midDivider.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            midDivider.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
            midDivider.widthAnchor.constraint(equalToConstant: 1),

            previewContainer.leadingAnchor.constraint(equalTo: midDivider.trailingAnchor),
            previewContainer.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            previewContainer.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            previewContainer.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),

            textScroll.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 8),
            textScroll.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -8),
            textScroll.topAnchor.constraint(equalTo: previewContainer.topAnchor, constant: 8),
            textScroll.bottomAnchor.constraint(equalTo: metaBox.topAnchor, constant: -10),

            previewImageView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 16),
            previewImageView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -16),
            previewImageView.topAnchor.constraint(equalTo: previewContainer.topAnchor, constant: 16),
            previewImageView.bottomAnchor.constraint(equalTo: metaBox.topAnchor, constant: -16),

            colorCard.centerXAnchor.constraint(equalTo: previewContainer.centerXAnchor),
            colorCard.centerYAnchor.constraint(equalTo: textScroll.centerYAnchor),
            colorCard.widthAnchor.constraint(equalToConstant: 200),
            colorCard.heightAnchor.constraint(equalToConstant: 120),

            colorHexLabel.centerXAnchor.constraint(equalTo: colorCard.centerXAnchor),
            colorHexLabel.centerYAnchor.constraint(equalTo: colorCard.centerYAnchor),

            emptyStateLabel.centerXAnchor.constraint(equalTo: previewContainer.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: previewContainer.centerYAnchor),

            metaBox.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 12),
            metaBox.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -12),
            metaBox.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: -12),

            metaStack.leadingAnchor.constraint(equalTo: metaBox.leadingAnchor, constant: 12),
            metaStack.trailingAnchor.constraint(equalTo: metaBox.trailingAnchor, constant: -12),
            metaStack.topAnchor.constraint(equalTo: metaBox.topAnchor, constant: 10),
            metaStack.bottomAnchor.constraint(equalTo: metaBox.bottomAnchor, constant: -10),

            bottomDivider.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            bottomDivider.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -34),
            bottomDivider.heightAnchor.constraint(equalToConstant: 1),

            accessibilityButton.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 14),
            accessibilityButton.centerYAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -17),

            footerHintsLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -14),
            footerHintsLabel.centerYAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -17)
        ])
    }

    private func makeDivider() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.28).cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }

    func toggle() {
        if isVisible {
            hide(restoreFocus: true)
        } else {
            show()
        }
    }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }

        // Capture current pasteboard immediately before showing in case timer hasn't ticked yet
        NotificationCenter.default.post(name: NSNotification.Name("ClipCastSyncNow"), object: nil)

        searchField.stringValue = ""
        selectedFilter = .all
        filterControl.selectedSegment = 0
        reloadData(keepSelection: false)
        updateAccessibilityStatus()

        positionPanelOnActiveScreen()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
        isVisible = true
        installKeyMonitor()
    }

    func hide(restoreFocus: Bool) {
        removeKeyMonitor()
        panel.orderOut(nil)
        isVisible = false
        if restoreFocus, let prev = previousApp, !prev.isTerminated,
           prev.bundleIdentifier != Bundle.main.bundleIdentifier {
            prev.activate(options: [.activateIgnoringOtherApps])
        }
    }

    private func positionPanelOnActiveScreen() {
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let x = visible.midX - size.width / 2
        let y = visible.maxY - size.height - max(80, visible.height * 0.14)
        panel.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
    }

    private func updateAccessibilityStatus() {
        if PasteHelper.isAccessibilityTrusted {
            accessibilityButton.title = "● Auto-Paste Ready"
            accessibilityButton.contentTintColor = .systemGreen
        } else {
            accessibilityButton.title = "⚠ Enable Auto-Paste (Accessibility)"
            accessibilityButton.contentTintColor = .systemOrange
        }
    }

    @objc private func openAccessibility() {
        PasteHelper.promptAccessibilityIfNeeded()
        PasteHelper.openAccessibilitySettings()
    }

    @objc private func filterChanged() {
        selectedFilter = ClipFilter(rawValue: filterControl.selectedSegment) ?? .all
        reloadData(keepSelection: false)
    }

    @objc private func handleDoubleClick() {
        activateSelectedItem(autoPaste: true)
    }

    private func reloadData(keepSelection: Bool) {
        let prevID = keepSelection ? selectedItem()?.id : nil
        displayedItems = ClipStore.shared.filteredItems(query: searchField.stringValue, filter: selectedFilter)
        countLabel.stringValue = "\(displayedItems.count) item\(displayedItems.count == 1 ? "" : "s")"
        tableView.reloadData()

        if displayedItems.isEmpty {
            updatePreview(for: nil)
            return
        }

        if let prevID = prevID, let idx = displayedItems.firstIndex(where: { $0.id == prevID }) {
            tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            updatePreview(for: displayedItems[idx])
        } else {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            tableView.scrollRowToVisible(0)
            updatePreview(for: displayedItems[0])
        }
    }

    private func selectedItem() -> ClipItem? {
        let row = tableView.selectedRow
        guard row >= 0 && row < displayedItems.count else { return nil }
        return displayedItems[row]
    }

    private func updatePreview(for item: ClipItem?) {
        guard let item = item else {
            textScroll.isHidden = true
            previewImageView.isHidden = true
            colorCard.isHidden = true
            emptyStateLabel.isHidden = false
            metaSourceLabel.stringValue = "Source: —"
            metaTypeLabel.stringValue = "Type: —"
            metaTimeLabel.stringValue = "Copied: —"
            metaStatsLabel.stringValue = "Details: —"
            return
        }

        emptyStateLabel.isHidden = true
        textScroll.isHidden = true
        previewImageView.isHidden = true
        colorCard.isHidden = true

        switch item.kind {
        case .text, .link, .file:
            textScroll.isHidden = false
            let fullText = item.text ?? ""
            if fullText.count > 50_000 {
                previewTextView.string = String(fullText.prefix(50_000)) + "\n\n… (preview truncated at 50,000 characters; full content will be pasted)"
            } else {
                previewTextView.string = fullText
            }
            previewTextView.scrollToBeginningOfDocument(nil)
        case .color:
            if let text = item.text, let color = ClipStore.parseHexColor(text) {
                colorCard.isHidden = false
                colorCard.layer?.backgroundColor = color.cgColor
                colorHexLabel.stringValue = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let luminance = (color.usingColorSpace(.sRGB)?.brightnessComponent ?? 0.5)
                colorHexLabel.textColor = luminance > 0.6 ? .black : .white
            } else {
                textScroll.isHidden = false
                previewTextView.string = item.text ?? ""
            }
        case .image:
            previewImageView.isHidden = false
            previewImageView.image = ClipStore.shared.loadImage(for: item)
        }

        metaSourceLabel.stringValue = "Source: \(item.sourceAppName ?? "Unknown")"
        metaTypeLabel.stringValue = "Type: \(item.kind.rawValue.capitalized)\(item.isPinned ? " · Pinned" : "")"
        metaTimeLabel.stringValue = "Copied: \(Self.dateFormatter.string(from: item.createdAt))"

        switch item.kind {
        case .text, .link, .color:
            let s = item.text ?? ""
            let words = s.split { $0.isWhitespace || $0.isNewline }.count
            metaStatsLabel.stringValue = "Size: \(s.count) chars · \(words) words"
        case .image:
            if let w = item.imageWidth, let h = item.imageHeight {
                metaStatsLabel.stringValue = "Dimensions: \(w) × \(h) px"
            } else {
                metaStatsLabel.stringValue = "Dimensions: —"
            }
        case .file:
            let count = item.filePaths?.count ?? 0
            metaStatsLabel.stringValue = "Files: \(count)"
        }
    }

    private func activateSelectedItem(autoPaste: Bool) {
        guard let item = selectedItem() else { return }
        activateItem(item, autoPaste: autoPaste)
    }

    private func activateItem(_ item: ClipItem, autoPaste: Bool) {
        let targetApp = previousApp
        hide(restoreFocus: false)
        _ = PasteHelper.pasteIntoPreviousApp(targetApp, item: item, autoPaste: autoPaste)
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.isVisible else { return event }
            if let editor = self.searchField.currentEditor() as? NSTextView, editor.hasMarkedText() {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // Esc closes panel
            if event.keyCode == 53 {
                self.hide(restoreFocus: true)
                return nil
            }

            // Cmd + 1..9 quick select & paste
            if flags == .command, let chars = event.charactersIgnoringModifiers,
               let num = Int(chars), (1...9).contains(num) {
                let idx = num - 1
                if idx < self.displayedItems.count {
                    self.activateItem(self.displayedItems[idx], autoPaste: true)
                    return nil
                }
            }

            // Cmd + P toggle pin
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "p" {
                if let item = self.selectedItem() {
                    ClipStore.shared.togglePin(id: item.id)
                    return nil
                }
            }

            // Cmd + Backspace delete item
            if flags == .command, event.keyCode == 51 {
                if let item = self.selectedItem() {
                    ClipStore.shared.delete(id: item.id)
                    return nil
                }
            }

            // Cmd + F focus search field
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
                self.panel.makeFirstResponder(self.searchField)
                return nil
            }

            // Enter / Cmd+Enter / Shift+Enter
            if event.keyCode == 36 || event.keyCode == 76 {
                let copyOnly = flags.contains(.command) || flags.contains(.shift)
                self.activateSelectedItem(autoPaste: !copyOnly)
                return nil
            }

            // Redirect printable typing to searchField if user clicked tableView/preview
            if flags.intersection([.command, .control, .option]).isEmpty,
               self.searchField.currentEditor() == nil,
               let chars = event.characters, !chars.isEmpty,
               let scalar = chars.unicodeScalars.first,
               scalar.value >= 32, scalar.value != 127,
               !(0xF700...0xF8FF).contains(scalar.value) {
                self.panel.makeFirstResponder(self.searchField)
                if let editor = self.searchField.currentEditor() as? NSTextView {
                    editor.insertText(chars, replacementRange: editor.selectedRange())
                }
                return nil
            }

            return event
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    // MARK: - NSWindowDelegate
    func windowDidResignKey(_ notification: Notification) {
        if isVisible {
            hide(restoreFocus: false)
        }
    }

    // MARK: - NSTextFieldDelegate
    func controlTextDidChange(_ obj: Notification) {
        reloadData(keepSelection: false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            moveSelection(delta: -1)
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            moveSelection(delta: 1)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            hide(restoreFocus: true)
            return true
        }
        return false
    }

    private func moveSelection(delta: Int) {
        guard !displayedItems.isEmpty else { return }
        let current = tableView.selectedRow
        let next = max(0, min(displayedItems.count - 1, current + delta))
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
        updatePreview(for: displayedItems[next])
    }

    // MARK: - NSTableViewDataSource & Delegate
    func numberOfRows(in tableView: NSTableView) -> Int {
        displayedItems.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        RoundedRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: ClipCellView.identifier, owner: self) as? ClipCellView)
            ?? ClipCellView()
        cell.identifier = ClipCellView.identifier
        cell.configure(with: displayedItems[row], rowIndex: row)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updatePreview(for: selectedItem())
    }
}
