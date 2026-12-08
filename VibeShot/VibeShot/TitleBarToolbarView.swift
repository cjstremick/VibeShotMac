import Cocoa

// MARK: - Toolbar Metrics

/// Shared sizing for the custom markup toolbar. The editor window and the
/// toolbar's intrinsic width read the same numbers so they cannot drift apart.
enum MarkupToolbarMetrics {
    static let toolButtonWidth: CGFloat = 40
    static let thicknessButtonWidth: CGFloat = 40
    static let colorButtonWidth: CGFloat = 32
    static let separatorWidth: CGFloat = 1
    static let spacing: CGFloat = 8
    static let leadingInset: CGFloat = 12
    static let trailingInset: CGFloat = 16
    static let height: CGFloat = 32

    /// Width of the markup area with every tool and accessory visible.
    static var width: CGFloat {
        let toolCount = CGFloat(MarkupTool.allCases.count)
        let accessoryCount: CGFloat = 3  // separator, thickness, color
        let itemCount = toolCount + accessoryCount
        let content = toolCount * toolButtonWidth
            + separatorWidth + thicknessButtonWidth + colorButtonWidth
            + max(CGFloat(0), itemCount - 1) * spacing
        return content + leadingInset + trailingInset
    }
}

// MARK: - Toolbar View
protocol MarkupToolbarDelegate: AnyObject {
    func toolbarDidSelectTool(_ tool: MarkupTool)
    func toolbarDidSelectColor(_ color: NSColor)
    func toolbarDidSelectSticker(_ sticker: Sticker)
}

// MARK: - Sticker Picker

private final class StickerPickerButton: NSButton {
    let sticker: Sticker

    init(sticker: Sticker) {
        self.sticker = sticker
        super.init(frame: .zero)
        title = sticker.emoji
        font = Sticker.emojiFont(size: 22)
        bezelStyle = .regularSquare
        isBordered = false
        setButtonType(.momentaryPushIn)
        imagePosition = .noImage
        toolTip = sticker.name
        setAccessibilityLabel(sticker.name)
        wantsLayer = true
        layer?.cornerRadius = 7
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 38).isActive = true
        heightAnchor.constraint(equalToConstant: 38).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// A grouped emoji grid shown in a popover from the Sticker tool button.
final class StickerPickerViewController: NSViewController {
    var onSelect: ((Sticker) -> Void)?
    var selectedSticker: Sticker? {
        didSet { updateSelection() }
    }

    private var buttons: [StickerPickerButton] = []

    override func loadView() {
        let columns = 8
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = true

        for category in StickerCategory.allCases {
            let stickers = StickerCatalog.stickers(in: category)
            guard !stickers.isEmpty else { continue }

            let header = NSTextField(labelWithString: category.rawValue.uppercased())
            header.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            header.textColor = .secondaryLabelColor
            stack.addArrangedSubview(header)

            var start = 0
            while start < stickers.count {
                let end = min(start + columns, stickers.count)
                let row = NSStackView()
                row.orientation = .horizontal
                row.spacing = 5
                row.alignment = .centerY
                for sticker in stickers[start..<end] {
                    let button = StickerPickerButton(sticker: sticker)
                    button.target = self
                    button.action = #selector(stickerPressed(_:))
                    row.addArrangedSubview(button)
                    buttons.append(button)
                }
                stack.addArrangedSubview(row)
                start = end
            }
        }

        stack.layoutSubtreeIfNeeded()
        let contentSize = stack.fittingSize
        stack.frame = NSRect(x: 16, y: 16,
                             width: max(contentSize.width, 304),
                             height: contentSize.height)

        let root = NSView(frame: NSRect(x: 0, y: 0,
                                        width: stack.frame.width + 32,
                                        height: stack.frame.height + 32))
        root.addSubview(stack)
        view = root
        preferredContentSize = root.frame.size
        updateSelection()
    }

    @objc private func stickerPressed(_ sender: StickerPickerButton) {
        selectedSticker = sender.sticker
        onSelect?(sender.sticker)
    }

    private func updateSelection() {
        for button in buttons {
            let isSelected = button.sticker == selectedSticker
            button.layer?.backgroundColor = isSelected
                ? NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
                : NSColor.clear.cgColor
            button.layer?.borderWidth = isSelected ? 1 : 0
            button.layer?.borderColor = isSelected
                ? NSColor.controlAccentColor.cgColor
                : NSColor.clear.cgColor
        }
    }
}

// MARK: - Thickness Preview View

class ThicknessPreviewView: NSView {
    private let thickness: CGFloat
    
    init(thickness: CGFloat) {
        self.thickness = thickness
        super.init(frame: .zero)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        
        context.setStrokeColor(NSColor.labelColor.cgColor)
        context.setLineWidth(thickness)
        context.setLineCap(.round)
        
        let y = bounds.midY
        let startX = bounds.minX + 4
        let endX = bounds.maxX - 4
        
        context.move(to: CGPoint(x: startX, y: y))
        context.addLine(to: CGPoint(x: endX, y: y))
        context.strokePath()
    }
}

final class TitleBarToolbarView: NSView {
    weak var delegate: MarkupToolbarDelegate?
    
    private var selectedTool: MarkupTool = .arrow  // Match the controller's default
    private var toolButtons: [MarkupTool: NSButton] = [:]
    private var thicknessButton: NSButton!
    private var colorButton: NSButton!
    private var activeMenu: NSMenu?
    private var displayedColor = MarkupColorManager.shared.currentColor
    private var displayedSticker = StickerCatalog.defaultSticker
    private var stickerPopover: NSPopover?
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        
        // CRITICAL: Disable autoresizing mask constraints FIRST
        translatesAutoresizingMaskIntoConstraints = false
        
        setupToolbar()
        setupAppearanceObserver()
        
        // Force layout after setup
        needsLayout = true
        layoutSubtreeIfNeeded()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }
    
    private func setupAppearanceObserver() {
        // Listen for system appearance changes using the app's notification
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(appearanceDidChange),
            name: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
    }
    
    @objc private func appearanceDidChange() {
        DispatchQueue.main.async { [weak self] in
            self?.updateAppearance()
        }
    }
    
    private func setupToolbar() {
        wantsLayer = true
        updateToolbarBackground()
        
        let stackView = NSStackView()
        stackView.orientation = .horizontal
        stackView.spacing = MarkupToolbarMetrics.spacing
        stackView.alignment = .centerY
        stackView.distribution = .fillProportionally
        
        // CRITICAL: Disable autoresizing mask constraints on stack view too
        stackView.translatesAutoresizingMaskIntoConstraints = false
        
        // Add tool buttons
        for tool in MarkupTool.allCases {
            let button = createToolButton(for: tool)
            toolButtons[tool] = button
            stackView.addArrangedSubview(button)
        }
        
        // Add separator
        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.separatorColor.cgColor
        separator.widthAnchor.constraint(equalToConstant: MarkupToolbarMetrics.separatorWidth).isActive = true
        separator.heightAnchor.constraint(equalToConstant: 24).isActive = true
        stackView.addArrangedSubview(separator)
        
        // Add line thickness picker button
        thicknessButton = createThicknessButton()
        thicknessButton.setAccessibilityLabel("Line Thickness")
        stackView.addArrangedSubview(thicknessButton)
        
        // Add color picker button
        colorButton = createColorButton()
        colorButton.setAccessibilityLabel("Choose Color")
        stackView.addArrangedSubview(colorButton)
        
        // Add stack view to toolbar
        addSubview(stackView)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: MarkupToolbarMetrics.leadingInset),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -MarkupToolbarMetrics.trailingInset),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),
            stackView.heightAnchor.constraint(equalToConstant: MarkupToolbarMetrics.height)
        ])
        
        // Select arrow tool by default instead of selection tool
        selectedTool = .arrow
        updateToolSelection()
        updateThicknessButton()
        updateColorButton()
        updateStickerButton()
    }
    
    override var intrinsicContentSize: NSSize {
        NSSize(width: MarkupToolbarMetrics.width, height: MarkupToolbarMetrics.height)
    }
    
    private func updateToolbarBackground() {
        // For title bar accessories, use transparent background to let the title bar handle the appearance
        // This ensures proper dark mode support as the title bar itself adapts to the system theme
        layer?.backgroundColor = NSColor.clear.cgColor
    }
    
    private func updateAppearance() {
        updateToolbarBackground()
        updateToolSelection()
        updateThicknessButton()
        updateColorButton()
        
        // Update thickness and color button appearance
        updateThicknessButtonAppearance(thicknessButton)
        updateColorButtonAppearance(colorButton)
        
        // Update separator color - find the separator view in the stack view
        if let stackView = subviews.first as? NSStackView {
            for subview in stackView.arrangedSubviews {
                if subview.widthAnchor.constraint(equalToConstant: 1).isActive {
                    subview.layer?.backgroundColor = NSColor.separatorColor.cgColor
                    break
                }
            }
        }
    }
    
    private func createToolButton(for tool: MarkupTool) -> NSButton {
        let button = NSButton()
        
        // Set the icon with fallback
        if let image = NSImage(systemSymbolName: tool.iconName, accessibilityDescription: tool.displayName) {
            button.image = image
        } else {
            // Fallback to text if system symbol fails
            button.title = tool.displayName
        }
        
        // Set tooltip with keyboard shortcut
        button.toolTip = tool.displayNameWithShortcut
        button.setAccessibilityLabel(tool.displayName)
        
        button.imageScaling = .scaleProportionallyDown
        button.bezelStyle = .texturedSquare  // Use textured square for title bar compatibility
        button.isBordered = false
        button.setButtonType(.toggle)
        button.target = self
        button.action = #selector(toolButtonPressed(_:))
        button.tag = MarkupTool.allCases.firstIndex(of: tool) ?? 0
        
        // Ensure button has proper sizing
        button.widthAnchor.constraint(equalToConstant: MarkupToolbarMetrics.toolButtonWidth).isActive = true
        button.heightAnchor.constraint(equalToConstant: MarkupToolbarMetrics.height).isActive = true
        
        // Style the button better with clear visual states
        button.imagePosition = .imageOnly
        button.isBordered = false  // Keep borderless for transparent title bar style
        
        // Add transparent background styling for title bar
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor.clear.cgColor
        button.layer?.cornerRadius = 4
        
        return button
    }
    
    @objc private func toolButtonPressed(_ sender: NSButton) {
        let toolIndex = sender.tag
        guard toolIndex < MarkupTool.allCases.count else { return }
        
        selectedTool = MarkupTool.allCases[toolIndex]
        updateToolSelection()
        delegate?.toolbarDidSelectTool(selectedTool)
    }
    
    private func updateToolSelection() {
        for (tool, button) in toolButtons {
            let isSelected = (tool == selectedTool)
            button.state = isSelected ? .on : .off
            
            // Use adaptive colors for better dark mode support
            if isSelected {
                button.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
                // Use white text on the accent color, which works in both light and dark mode
                button.contentTintColor = NSColor.white
            } else {
                button.layer?.backgroundColor = NSColor.clear.cgColor
                // Use labelColor which automatically adapts to light/dark mode
                button.contentTintColor = NSColor.labelColor
            }
        }
    }
    
    private func createThicknessButton() -> NSButton {
        let button = NSButton()
        button.title = ""
        button.bezelStyle = .texturedSquare  // Use textured square for title bar compatibility
        button.isBordered = false  // Remove border for transparent title bar style
        button.setButtonType(.momentaryPushIn)
        button.target = self
        button.action = #selector(thicknessButtonPressed(_:))
        button.toolTip = "Line Thickness"
        button.isEnabled = true  // Explicitly enable the button
        
        // Ensure AutoLayout works properly
        button.translatesAutoresizingMaskIntoConstraints = false
        
        // Set button size
        button.widthAnchor.constraint(equalToConstant: MarkupToolbarMetrics.thicknessButtonWidth).isActive = true
        button.heightAnchor.constraint(equalToConstant: MarkupToolbarMetrics.height).isActive = true
        
        // Style the button according to macOS HIG for title bar accessories
        button.wantsLayer = true
        button.layer?.cornerRadius = 4
        button.layer?.borderWidth = 0  // No border for title bar style
        updateThicknessButtonAppearance(button)
        
        return button
    }
    
    private func updateThicknessButtonAppearance(_ button: NSButton) {
        // Follow macOS HIG for title bar accessories - transparent background
        button.layer?.backgroundColor = NSColor.clear.cgColor
        button.layer?.borderColor = NSColor.clear.cgColor
        
        // Clear any existing subviews
        button.subviews.removeAll()
        
        // Add thickness preview line
        let currentThickness = MarkupLineThicknessManager.shared.currentThickness
        let lineView = ThicknessPreviewView(thickness: currentThickness)
        lineView.frame = NSRect(x: 8, y: (button.frame.height - 8) / 2, width: button.frame.width - 16, height: 8)
        button.addSubview(lineView)
    }
    
    private func createColorButton() -> NSButton {
        let button = NSButton()
        button.title = ""
        button.bezelStyle = .texturedSquare  // Use textured square for title bar compatibility
        button.setButtonType(.momentaryPushIn)
        button.target = self
        button.action = #selector(colorButtonPressed(_:))
        button.toolTip = "Choose Color"
        button.isEnabled = true  // Explicitly enable the button
        
        // Ensure AutoLayout works properly
        button.translatesAutoresizingMaskIntoConstraints = false
        
        // Set button size - make it smaller and more rectangular
        button.widthAnchor.constraint(equalToConstant: MarkupToolbarMetrics.colorButtonWidth).isActive = true
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        
        // Style the button according to macOS HIG for title bar accessories
        button.wantsLayer = true
        button.layer?.borderWidth = 0  // No border for title bar style
        updateColorButtonAppearance(button)
        
        return button
    }
    
    private func updateColorButtonAppearance(_ button: NSButton) {
        // Follow macOS HIG for title bar accessories - transparent background
        button.layer?.backgroundColor = NSColor.clear.cgColor
        button.layer?.borderColor = NSColor.clear.cgColor
        button.layer?.cornerRadius = 6  // Smaller corner radius for rounded rectangle shape
        
        // Set up hover effects
        button.layer?.masksToBounds = false
        
        // The color preview will be handled by updateColorButton method
    }
    
    @objc private func thicknessButtonPressed(_ sender: NSButton) {
        showThicknessMenu(from: sender)
    }
    
    private func showThicknessMenu(from button: NSButton) {
        let menu = NSMenu()
        activeMenu = menu
        
        for thickness in MarkupLineThicknessManager.shared.availableThicknesses {
            let item = NSMenuItem(title: "\(Int(thickness)) pt", action: #selector(thicknessMenuItemSelected(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(thickness * 10)
            item.state = thickness == MarkupLineThicknessManager.shared.currentThickness ? .on : .off
            menu.addItem(item)
        }

        // Show menu below the button
        let buttonFrame = button.frame
        let menuLocation = NSPoint(x: buttonFrame.minX, y: buttonFrame.minY)
        menu.popUp(positioning: nil, at: menuLocation, in: button.superview)
        
        activeMenu = nil
    }
    
    @objc private func thicknessMenuItemSelected(_ sender: NSMenuItem) {
        let thickness = CGFloat(sender.tag) / 10.0 // Convert back from tag (e.g., 20 -> 2.0)
        MarkupLineThicknessManager.shared.currentThickness = thickness
        updateThicknessButton()
        
        // Close the active menu
        activeMenu?.cancelTracking()
    }
    
    func showColorPicker() { colorButtonPressed(colorButton) }

    @objc private func colorButtonPressed(_ sender: NSButton) {
        // Create and show color picker
        let colorPanel = NSColorPanel.shared
        colorPanel.color = displayedColor
        colorPanel.isContinuous = true // Enable continuous updates for real-time color changes
        
        // Remove any existing observer first to avoid duplicates
        NotificationCenter.default.removeObserver(
            self,
            name: NSColorPanel.colorDidChangeNotification,
            object: colorPanel
        )
        
        // Set up a notification observer for color changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(colorPanelColorDidChange(_:)),
            name: NSColorPanel.colorDidChangeNotification,
            object: colorPanel
        )
        
        colorPanel.makeKeyAndOrderFront(nil)
    }
    
    @objc private func colorPanelColorDidChange(_ notification: Notification) {
        guard let colorPanel = notification.object as? NSColorPanel else { return }
        let newColor = colorPanel.color
        delegate?.toolbarDidSelectColor(newColor)
        updateColorButton()
        
        // Don't remove observer here - let it continue listening for more color changes
        // Observer will be removed when the view controller is deallocated or when setting up a new color panel session
    }
    
    private func updateColorButton() {
        // Clear any existing color preview subviews
        colorButton.subviews.removeAll()
        
        // Create a color preview view with rounded corners
        let colorPreview = NSView()
        let currentColor = displayedColor
        colorPreview.wantsLayer = true
        colorPreview.layer?.backgroundColor = currentColor.cgColor
        colorPreview.layer?.cornerRadius = 4
        colorPreview.layer?.borderWidth = 1
        colorPreview.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.3).cgColor
        
        // Position the color preview in the center of the button
        colorPreview.frame = NSRect(x: 4, y: 4, width: colorButton.frame.width - 8, height: colorButton.frame.height - 8)
        colorButton.addSubview(colorPreview)
    }
    
    private func updateThicknessButton() {
        // Update thickness button appearance
        updateThicknessButtonAppearance(thicknessButton)
    }

    private func showStickerPicker(from button: NSButton) {
        // The palette is only meaningful for a visible editor (menu and
        // keyboard shortcuts reach this path too).
        guard button.window?.isVisible == true else { return }

        if let stickerPopover, stickerPopover.isShown {
            stickerPopover.close()
            self.stickerPopover = nil
        }

        let picker = StickerPickerViewController()
        picker.selectedSticker = displayedSticker
        picker.onSelect = { [weak self] sticker in
            guard let self else { return }
            self.displayedSticker = sticker
            self.updateStickerButton()
            self.delegate?.toolbarDidSelectSticker(sticker)
            self.stickerPopover?.close()
            self.stickerPopover = nil
        }
        _ = picker.view

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = picker
        popover.contentSize = picker.preferredContentSize
        stickerPopover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
    }

    /// Show the current stamp in the toolbar button so the active choice is
    /// visible without reopening the palette.
    private func updateStickerButton() {
        guard let button = toolButtons[.sticker] else { return }
        button.image = nil
        button.title = displayedSticker.emoji
        button.font = Sticker.emojiFont(size: 22)
        button.imagePosition = .noImage
        button.toolTip = "Sticker: \(displayedSticker.name) (\(MarkupTool.sticker.keyboardShortcut.uppercased()))"
        button.setAccessibilityLabel("Sticker: \(displayedSticker.name)")
    }

    func selectSticker(_ sticker: Sticker) {
        displayedSticker = sticker
        updateStickerButton()
    }

    /// Open the sticker palette from the toolbar button, for menu and keyboard
    /// selections of the Sticker tool.
    func showStickerPicker() {
        guard let button = toolButtons[.sticker] else { return }
        showStickerPicker(from: button)
    }
    
    func selectTool(_ tool: MarkupTool) {
        selectedTool = tool
        updateToolSelection()
    }
    
    func updateColor(_ color: NSColor) {
        displayedColor = color
        updateColorButton()
    }
    
    func updateThickness(_ thickness: CGFloat) {
        updateThicknessButton()
    }
}
