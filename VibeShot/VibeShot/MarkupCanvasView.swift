import Cocoa

// MARK: - Custom Text View for Cmd+Enter handling
class MarkupTextView: NSTextView {
    weak var markupDelegate: MarkupTextViewDelegate?
    
    override func keyDown(with event: NSEvent) {
        // Handle Cmd+Enter specifically
        if event.keyCode == 36 && event.modifierFlags.contains(.command) { // Enter key with Cmd
            markupDelegate?.textViewDidReceiveCommandEnter()
            return
        }
        
        // Handle Escape key to cancel editing
        if event.keyCode == 53 { // Escape key
            markupDelegate?.textViewDidReceiveEscape()
            return
        }
        
        // Let the parent handle all other keys
        super.keyDown(with: event)
    }
}

protocol MarkupTextViewDelegate: AnyObject {
    func textViewDidReceiveCommandEnter()
    func textViewDidReceiveEscape()
}

// MARK: - Canvas View
protocol MarkupCanvasDelegate: AnyObject {
    func canvasDidStartDrawing(at point: CGPoint)
    func canvasDidFinishDrawing(from startPoint: CGPoint, to endPoint: CGPoint)
    func canvasDidFinishCrop(rect: CGRect)
    func canvasDidReceiveKeyDown(with event: NSEvent)
    func canvasDidUpdateElements(_ elements: [any MarkupElement])
    func canvasDidSelectElement(_ element: any MarkupElement)
    func canvasWillResize()  // Called before a resize operation starts
    func canvasWillCommitTextChange()  // Called before a text edit changes the document
    func canvasDidRequestToolChange(_ tool: MarkupTool)  // Request tool switch (e.g., click-to-select)
    var selectedElement: (any MarkupElement)? { get }
}

final class MarkupCanvasView: NSView {
    weak var delegate: MarkupCanvasDelegate?
    
    var image: NSImage {
        didSet {
            frame.size = image.size
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    var markupElements: [any MarkupElement] = [] {
        didSet {
            needsDisplay = true
        }
    }
    
    override var intrinsicContentSize: NSSize {
        return image.size
    }
    
    private var dragStartPoint: CGPoint?
    private var currentDragPoint: CGPoint?
    private var isDrawing = false
    var highlightColor: NSColor = .systemYellow
    private var currentTool: MarkupTool = .arrow

    // Reuse the previous drag frame's blur so dragging does not re-run
    // CIGaussianBlur at the display refresh rate. Cleared when a new drag starts.
    private var blurPreviewCache: (rect: CGRect, image: NSImage)?
    
    // Selection-specific properties
    private var selectionRect: CGRect?
    private var isMovingSelection = false  // True when dragging selected elements, false when drawing selection rect
    
    // Resize-specific properties
    private var isResizing = false
    private var activeResizeHandle: ResizeHandle?
    private var resizingElement: (any ResizableElement)?
    private var isResizingStart = false  // For arrow elements: true = start point, false = end point
    
    // Crop-specific properties
    var cropSelectionRect: CGRect?
    
    // Text editing properties
    private var editingTextLayout: AnnotationTextLayout?
    private var originalText: String?
    private var isNewTextElement = false
    private var currentTextElement: TextElement?
    var textView: MarkupTextView?
    
    init(baseImage: NSImage) {
        self.image = baseImage
        super.init(frame: NSRect(origin: .zero, size: baseImage.size))
        setupView()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func setCurrentTool(_ tool: MarkupTool) {
        currentTool = tool
        blurPreviewCache = nil
        needsDisplay = true
    }
    
    /// Clamps a point to stay within the image bounds
    private func clampToImageBounds(_ point: CGPoint) -> CGPoint {
        let imageRect = NSRect(origin: .zero, size: image.size)
        return CGPoint(
            x: max(0, min(point.x, imageRect.maxX)),
            y: max(0, min(point.y, imageRect.maxY))
        )
    }
    
    private func setupView() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        
        // Enable mouse tracking
        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
    }
    
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        
        // Remove old tracking areas
        for trackingArea in trackingAreas {
            removeTrackingArea(trackingArea)
        }
        
        // Add new tracking area with current bounds
        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
    }
    
    override var isFlipped: Bool {
        return true  // Use top-left origin coordinate system
    }
    
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        
        guard let context = NSGraphicsContext.current?.cgContext else {
            return
        }
        
        // Draw base image
        let imageRect = NSRect(origin: .zero, size: image.size)
        image.draw(in: imageRect)
        
        // Draw all markup elements sorted by z-order (lower values draw first/behind)
        let sortedElements = markupElements.sorted { $0.zOrder < $1.zOrder }
        for element in sortedElements {
            // Skip drawing selected elements being moved to avoid showing them in original position
            if isDrawing && currentTool == .selection && isMovingSelection && element.isSelected {
                continue
            }
            element.draw(in: context)
        }
        
        // Draw preview based on current tool
        if isDrawing, !isResizing, let startPoint = dragStartPoint, let endPoint = currentDragPoint {
            switch currentTool {
            case .highlighter:
                let rect = CGRect(x: min(startPoint.x, endPoint.x), y: min(startPoint.y, endPoint.y),
                                  width: abs(endPoint.x - startPoint.x), height: abs(endPoint.y - startPoint.y))
                HighlighterElement(rect: rect, color: highlightColor).draw(in: context)
            case .line:
                let line = LineElement(startPoint: startPoint, endPoint: endPoint,
                                       color: MarkupColorManager.shared.currentColor.withAlphaComponent(0.7))
                line.draw(in: context)
            case .arrow:
                drawPreviewArrow(from: startPoint, to: endPoint, in: context)
            case .selection:
                // For selection tool, show elements being dragged if moving, or selection rect if selecting
                if isMovingSelection {
                    drawMovePreview(from: startPoint, to: endPoint, in: context)
                } else {
                    drawSelectionRect(from: startPoint, to: endPoint, in: context)
                }
            case .rectangle:
                drawRectanglePreview(from: startPoint, to: endPoint, in: context)
            case .stepCounter:
                // No preview needed for step counter (instant click action)
                break
            case .sticker:
                // No preview needed for stickers (instant click action)
                break
            case .text:
                // No preview needed for text (instant click action)
                break
            case .blur:
                drawBlurPreview(from: startPoint, to: endPoint, in: context)
            case .crop:
                // Crop preview is handled separately because it persists after drag
                break
            }
        }
        
        // Draw resize handles if exactly one resizable element is selected
        if !isDrawing || isResizing {
            drawResizeHandlesIfNeeded(in: context)
        }
        
        // Draw crop overlay if active
        if let cropRect = cropSelectionRect {
            drawCropOverlay(rect: cropRect, in: context)
        }
    }
    
    private func drawResizeHandlesIfNeeded(in context: CGContext) {
        // Only show resize handles when exactly one element is selected
        let selectedElements = markupElements.filter { $0.isSelected }
        guard selectedElements.count == 1,
              let element = selectedElements.first,
              let resizable = element as? (any ResizableElement) else {
            return
        }
        
        resizable.drawResizeHandles(in: context)
    }
    
    private func drawCropOverlay(rect: CGRect, in context: CGContext) {
        context.saveGState()
        
        // Use clipping to create a "hole" in the overlay
        // This ensures the underlying image is fully visible in the crop area
        // while the outside area is dimmed
        
        // 1. Add the full bounds rectangle
        context.addRect(bounds)
        
        // 2. Add the crop rectangle (the hole)
        context.addRect(rect)
        
        // 3. Clip using Even-Odd rule (EOClip)
        // This clips to the region that is inside the bounds but OUTSIDE the crop rect
        context.clip(using: .evenOdd)
        
        // 4. Fill the clipped region (the outside area) with semi-transparent black
        context.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        context.fill(bounds)
        
        // Reset clipping for border and handles
        context.restoreGState()
        context.saveGState()
        
        // Draw border around crop rect
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(2.0)
        context.setLineDash(phase: 0, lengths: [5, 5])
        context.stroke(rect)
        
        // Draw handles
        let handleSize: CGFloat = 10.0
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ]
        
        context.setFillColor(NSColor.white.cgColor)
        for corner in corners {
            let handleRect = CGRect(
                x: corner.x - handleSize/2,
                y: corner.y - handleSize/2,
                width: handleSize,
                height: handleSize
            )
            context.fill(handleRect)
        }
        
        context.restoreGState()
    }
    
    private func drawPreviewArrow(from startPoint: CGPoint, to endPoint: CGPoint, in context: CGContext) {
        context.saveGState()
        
        let color = MarkupColorManager.shared.currentColor.withAlphaComponent(0.7) // Semi-transparent preview
        let lineWidth = MarkupLineThicknessManager.shared.currentThickness
        
        // Set line properties
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        
        // Calculate arrow geometry - increased arrowhead size to match final arrows
        let angle = atan2(endPoint.y - startPoint.y, endPoint.x - startPoint.x)
        let arrowLength: CGFloat = lineWidth * 5.0  // Scale arrowhead with line thickness
        
        // Calculate where the line should end (closer to the arrowhead tip for better connection)
        let lineEndPoint = CGPoint(
            x: endPoint.x - arrowLength * 0.6 * cos(angle),  // Reduced from full length to 60%
            y: endPoint.y - arrowLength * 0.6 * sin(angle)
        )
        
        // Draw the line (shortened to not extend past arrowhead)
        context.move(to: startPoint)
        context.addLine(to: lineEndPoint)
        context.strokePath()
        
        // Draw arrowhead
        let arrowAngle: CGFloat = .pi / 6 // 30 degrees
        
        let arrowPoint1 = CGPoint(
            x: endPoint.x - arrowLength * cos(angle - arrowAngle),
            y: endPoint.y - arrowLength * sin(angle - arrowAngle)
        )
        
        let arrowPoint2 = CGPoint(
            x: endPoint.x - arrowLength * cos(angle + arrowAngle),
            y: endPoint.y - arrowLength * sin(angle + arrowAngle)
        )
        
        context.setFillColor(color.cgColor)
        context.move(to: endPoint)
        context.addLine(to: arrowPoint1)
        context.addLine(to: arrowPoint2)
        context.closePath()
        context.fillPath()
        
        context.restoreGState()
    }
    
    private func drawSelectionRect(from startPoint: CGPoint, to endPoint: CGPoint, in context: CGContext) {
        context.saveGState()
        
        let rect = CGRect(
            x: min(startPoint.x, endPoint.x),
            y: min(startPoint.y, endPoint.y),
            width: abs(endPoint.x - startPoint.x),
            height: abs(endPoint.y - startPoint.y)
        )
        
        // Draw selection rectangle
        context.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.8).cgColor)
        context.setFillColor(NSColor.systemBlue.withAlphaComponent(0.1).cgColor)
        context.setLineWidth(1.0)
        context.setLineDash(phase: 0, lengths: [4, 4])
        
        context.fill(rect)
        context.stroke(rect)
        
        context.restoreGState()
    }
    
    private func drawRectanglePreview(from startPoint: CGPoint, to endPoint: CGPoint, in context: CGContext) {
        context.saveGState()
        
        let rect = CGRect(
            x: min(startPoint.x, endPoint.x),
            y: min(startPoint.y, endPoint.y),
            width: abs(endPoint.x - startPoint.x),
            height: abs(endPoint.y - startPoint.y)
        )
        
        let color = MarkupColorManager.shared.currentColor.withAlphaComponent(0.7) // Semi-transparent preview using same color as arrows
        let lineWidth = MarkupLineThicknessManager.shared.currentThickness
        let cornerRadius: CGFloat = 8.0
        
        // Set line properties
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        
        // Draw rounded rectangle preview
        let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        context.addPath(path)
        context.strokePath()
        
        context.restoreGState()
    }
    
    private func drawBlurPreview(from startPoint: CGPoint, to endPoint: CGPoint, in context: CGContext) {
        let rect = CGRect(
            x: min(startPoint.x, endPoint.x),
            y: min(startPoint.y, endPoint.y),
            width: abs(endPoint.x - startPoint.x),
            height: abs(endPoint.y - startPoint.y)
        )
        
        // Only show blur preview if the rect has some size
        guard rect.width > 5 && rect.height > 5 else { return }
        
        context.saveGState()

        // Only re-run the Gaussian blur when the drag moves or resizes noticeably.
        // Between those steps the previous frame's blur is reused, which keeps
        // dragging smooth instead of blurring again on every mouse-move event.
        let threshold: CGFloat = 8
        let canReuse = blurPreviewCache.map { cached in
            abs(cached.rect.width - rect.width) <= threshold &&
            abs(cached.rect.height - rect.height) <= threshold &&
            hypot(cached.rect.midX - rect.midX, cached.rect.midY - rect.midY) <= threshold
        } ?? false

        let blurredImage: NSImage?
        if canReuse, let cached = blurPreviewCache {
            blurredImage = cached.image
        } else if let generated = BlurElement.createBlurredImage(from: image, rect: rect) {
            blurPreviewCache = (rect, generated)
            blurredImage = generated
        } else {
            blurredImage = nil
        }

        if let blurredImage {
            NSGraphicsContext.saveGraphicsState()
            let nsContext = NSGraphicsContext(cgContext: context, flipped: true)
            NSGraphicsContext.current = nsContext

            blurredImage.draw(in: rect)

            NSGraphicsContext.restoreGraphicsState()
        }
        
        // Draw border around the blur area
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
        context.setLineWidth(1.0)
        context.setLineDash(phase: 0, lengths: [4, 4])
        context.stroke(rect)
        
        context.restoreGState()
    }
    
    private func drawMovePreview(from startPoint: CGPoint, to endPoint: CGPoint, in context: CGContext) {
        // Get all selected elements sorted by z-order
        let selectedElements = markupElements.filter { $0.isSelected }.sorted { $0.zOrder < $1.zOrder }
        guard !selectedElements.isEmpty else { return }
        
        // Calculate the movement delta
        let deltaX = endPoint.x - startPoint.x
        let deltaY = endPoint.y - startPoint.y
        
        // Save the current state
        context.saveGState()
        
        // Draw at full opacity since this is the only version of the elements shown
        context.setAlpha(1.0)
        
        // Draw all selected elements at the new position
        for element in selectedElements {
            if let blurElement = element as? BlurElement {
                let originalBounds = blurElement.bounds
                let newRect = originalBounds.offsetBy(dx: deltaX, dy: deltaY)

                // Reuse the element's cached blur while dragging; the controller
                // calls finalizeBlur() on mouse-up to regenerate the exact pixels.
                let blurredImage = blurElement.previewImage
                    ?? BlurElement.createBlurredImage(from: image, rect: newRect)
                if let blurredImage {
                    NSGraphicsContext.saveGraphicsState()
                    let nsContext = NSGraphicsContext(cgContext: context, flipped: true)
                    NSGraphicsContext.current = nsContext

                    blurredImage.draw(in: newRect)

                    NSGraphicsContext.restoreGraphicsState()

                    // Draw selection indicator
                    if blurElement.isSelected {
                        context.setStrokeColor(NSColor.selectedControlColor.cgColor)
                        context.setLineWidth(2.0)
                        context.setLineDash(phase: 0, lengths: [4, 4])
                        context.stroke(newRect)
                    }
                }
            } else {
                // For other elements, just translate and draw
                context.saveGState()
                context.translateBy(x: deltaX, y: deltaY)
                element.draw(in: context)
                context.restoreGState()
            }
        }
        
        context.restoreGState()
    }
    
    // MARK: - Mouse Events
    override func mouseDown(with event: NSEvent) {
        let rawPoint = convert(event.locationInWindow, from: nil)
        let point = clampToImageBounds(rawPoint)
        dragStartPoint = point
        currentDragPoint = point
        isDrawing = true
        selectionRect = nil
        isResizing = false
        activeResizeHandle = nil
        resizingElement = nil
        blurPreviewCache = nil
        
        // Check if we're clicking on a resize handle (only when exactly one element is selected)
        if currentTool == .selection {
            let selectedElements = markupElements.filter { $0.isSelected }
            if selectedElements.count == 1, let element = selectedElements.first {
                if let resizable = element as? (any ResizableElement) {
                    // Special handling for arrows - they have handles at endpoints
                    if let arrow = element as? LineElement {
                        if let isStart = arrow.hitTestEndpoint(point: point) {
                            isResizing = true
                            resizingElement = arrow
                            isResizingStart = isStart
                            isMovingSelection = false
                            delegate?.canvasWillResize()
                            delegate?.canvasDidStartDrawing(at: point)
                            needsDisplay = true
                            return
                        }
                    } else {
                        // Standard four-corner resize handles
                        if let handle = ResizeHandle.hitTest(point: point, bounds: resizable.bounds) {
                            isResizing = true
                            activeResizeHandle = handle
                            resizingElement = resizable
                            isMovingSelection = false
                            delegate?.canvasWillResize()
                            delegate?.canvasDidStartDrawing(at: point)
                            needsDisplay = true
                            return
                        }
                    }
                }
            }
        }
        
        // Check if we're clicking on an element (to move it)
        // Note: We check ANY element, not just selected ones, because the controller
        // will select the clicked element and we want to enable immediate dragging
        isMovingSelection = false
        if currentTool == .selection {
            for element in markupElements.reversed() {
                if element.contains(point: point) {
                    isMovingSelection = true
                    break
                }
            }
        }
        
        delegate?.canvasDidStartDrawing(at: point)
        
        needsDisplay = true
    }
    
    override func mouseDragged(with event: NSEvent) {
        guard isDrawing else { return }
        let rawPoint = convert(event.locationInWindow, from: nil)
        currentDragPoint = clampToImageBounds(rawPoint)
        
        // Handle resizing
        if isResizing, let point = currentDragPoint {
            if let arrow = resizingElement as? LineElement {
                if isResizingStart {
                    arrow.setStartPoint(point)
                } else {
                    arrow.setEndPoint(point)
                }
            } else if let handle = activeResizeHandle, let resizable = resizingElement {
                resizable.resize(handle: handle, to: point)
            }
            needsDisplay = true
            return
        }
        
        // Update selection rect for selection tool (only if not moving or resizing selected elements)
        if currentTool == .selection && !isMovingSelection && !isResizing, let startPoint = dragStartPoint, let endPoint = currentDragPoint {
            selectionRect = CGRect(
                x: min(startPoint.x, endPoint.x),
                y: min(startPoint.y, endPoint.y),
                width: abs(endPoint.x - startPoint.x),
                height: abs(endPoint.y - startPoint.y)
            )
        }
        
        // Update crop rect for crop tool
        if currentTool == .crop, let startPoint = dragStartPoint, let endPoint = currentDragPoint {
            cropSelectionRect = CGRect(
                x: min(startPoint.x, endPoint.x),
                y: min(startPoint.y, endPoint.y),
                width: abs(endPoint.x - startPoint.x),
                height: abs(endPoint.y - startPoint.y)
            )
        }
        
        needsDisplay = true
    }
    
    override func mouseUp(with event: NSEvent) {
        guard isDrawing, let startPoint = dragStartPoint else {
            return
        }
        
        let rawEndPoint = convert(event.locationInWindow, from: nil)
        let endPoint = clampToImageBounds(rawEndPoint)
        isDrawing = false
        dragStartPoint = nil
        currentDragPoint = nil
        
        // Handle resize completion
        if isResizing {
            // Finalize blur if we were resizing a blur element
            if let blur = resizingElement as? BlurElement {
                blur.finalizeBlur()
            }
            isResizing = false
            activeResizeHandle = nil
            resizingElement = nil
            isResizingStart = false
            needsDisplay = true
            return
        }
        
        // Click-to-select: If using a drawing tool (not selection, stepCounter, or crop)
        // and user clicked (didn't drag) on an existing element, switch to selection
        let dragDistance = hypot(endPoint.x - startPoint.x, endPoint.y - startPoint.y)
        let isClick = dragDistance < 5.0
        if isClick && currentTool != .selection && currentTool != .stepCounter && currentTool != .sticker && currentTool != .crop {
            // Check if click is on an existing element
            for element in markupElements.reversed() {
                if element.contains(point: endPoint) {
                    // Clear previous selections and select this element
                    for el in markupElements {
                        el.isSelected = false
                    }
                    element.isSelected = true
                    
                    // Request tool change to selection
                    delegate?.canvasDidRequestToolChange(.selection)
                    delegate?.canvasDidSelectElement(element)
                    
                    isDrawing = false
                    dragStartPoint = nil
                    currentDragPoint = nil
                    selectionRect = nil
                    needsDisplay = true
                    return
                }
            }
        }
        
        // Handle selection rectangle if we were dragging to select (not moving)
        if currentTool == .selection && selectionRect != nil && !isMovingSelection {
            handleRectangleSelection()
        }
        
        // Reset move flag
        isMovingSelection = false
        
        // Handle crop immediately on mouse up
        if currentTool == .crop, let cropRect = cropSelectionRect {
            // Only crop if the rect has some size
            if cropRect.width > 5 && cropRect.height > 5 {
                delegate?.canvasDidFinishCrop(rect: cropRect)
            }
            // Clear the selection rect (controller will handle the actual crop)
            cropSelectionRect = nil
        }
        
        selectionRect = nil
        delegate?.canvasDidFinishDrawing(from: startPoint, to: endPoint)
        needsDisplay = true
    }
    
    private func handleRectangleSelection() {
        guard let rect = selectionRect else { return }
        
        // Clear previous selections
        for element in markupElements {
            element.isSelected = false
        }
        
        // Select elements that intersect with the selection rectangle
        var selectedElements: [any MarkupElement] = []
        for element in markupElements {
            if element.bounds.intersects(rect) {
                element.isSelected = true
                selectedElements.append(element)
            }
        }
        
        // Update the delegate with the selected element (if any)
        if let firstSelected = selectedElements.first {
            delegate?.canvasDidSelectElement(firstSelected)
        }
        
        needsDisplay = true
    }
    
    // MARK: - Text Editing
    func startTextEditing(at point: CGPoint) {
        
        // If we're in selection mode, don't start text editing - let selection handle it
        if currentTool == .selection {
            return
        }
        
        // Don't end existing text editing if we're clicking in the same area
        if let existingTextView = textView, existingTextView.frame.contains(point) {
            return
        }
        
        // End any existing text editing
        endTextEditing()
        
        // Check if we clicked on an existing text element
        for element in markupElements.reversed() {
            if let textElement = element as? TextElement, textElement.contains(point: point) {
                // Edit existing text element
                originalText = textElement.text
                isNewTextElement = false
                editTextElement(textElement)
                return
            }
        }
        
        // Create a new text element. It joins markupElements only when committed,
        // so cancelling never leaves an empty placeholder in undo history.
        let textElement = TextElement(position: point, text: "", color: MarkupColorManager.shared.currentColor,
                                      layoutWidth: max(1, image.size.width - point.x))
        needsDisplay = true
        
        originalText = nil
        isNewTextElement = true
        editTextElement(textElement)
    }
    
    func endTextEditingIfActive() {
        // Check if text editing is currently active
        if textView != nil || currentTextElement != nil {
            endTextEditing()
        }
    }
    
    private func editTextElement(_ textElement: TextElement) {
        currentTextElement = textElement
        textElement.isSelected = true
        textElement.isBeingEdited = true  // Hide the element while editing
        
        // Create text view immediately to avoid timing issues
        createTextViewForEditing(textElement)
        
        needsDisplay = true
    }
    
    private func createTextViewForEditing(_ textElement: TextElement) {
        
        textView?.removeFromSuperview()
        let layout = textElement.makeLayout(text: textElement.text)
        editingTextLayout = layout
        let newTextView = MarkupTextView(frame: CGRect(origin: textElement.bounds.origin,
                                                     size: layout.size), textContainer: layout.container)
        newTextView.allowsUndo = true
        newTextView.isEditable = true
        newTextView.isSelectable = true
        newTextView.drawsBackground = false
        newTextView.isRichText = false
        newTextView.importsGraphics = false
        newTextView.typingAttributes = layout.attributes
        newTextView.textColor = textElement.textColor
        newTextView.font = AnnotationTextLayout.font
        newTextView.delegate = self
        newTextView.markupDelegate = self
        newTextView.isVerticallyResizable = true
        newTextView.isHorizontallyResizable = false
        newTextView.textContainerInset = .zero
        newTextView.textContainer?.widthTracksTextView = false
        newTextView.textContainer?.heightTracksTextView = false
        newTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        newTextView.minSize = .zero
        addSubview(newTextView)
        self.textView = newTextView
        newTextView.undoManager?.removeAllActions()
        resizeTextEditor()

        DispatchQueue.main.async { [weak self, weak newTextView] in
            guard let self, let newTextView, self.textView === newTextView else { return }
            self.window?.makeFirstResponder(newTextView)
            newTextView.selectAll(nil)
        }
    }

    private func resizeTextEditor() {
        guard let textView, let manager = textView.layoutManager,
              let container = textView.textContainer else { return }
        // Keep the container width fixed; measuring wrapped text must never feed back into it.
        textView.frame.size = AnnotationTextLayout.size(manager: manager, container: container)
    }

    private func endTextEditing() {
        endTextEditing(shouldCancel: false)
    }
    
    private func endTextEditing(shouldCancel: Bool) {
        guard let textView = textView,
              let textElement = currentTextElement else { return }
        
        if shouldCancel {
            if !isNewTextElement {
                textElement.updateText(originalText ?? textElement.text)
            }
            // A new, uncommitted element was never added to markupElements.
        } else {
            // Normal completion - update the text element with the final text
            let finalText = textView.string
            let isBlank = finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

            let isChanging: Bool
            if isNewTextElement {
                isChanging = !isBlank
            } else {
                isChanging = isBlank || finalText != (originalText ?? textElement.text)
            }

            // Snapshot the document before it changes. Doing this here keeps text
            // edits undoable without leaving an empty snapshot when a new
            // annotation is cancelled with Escape.
            if isChanging { delegate?.canvasWillCommitTextChange() }

            if isBlank {
                // Remove empty text elements that were previously committed.
                if !isNewTextElement {
                    markupElements.removeAll { $0.id == textElement.id }
                }
            } else {
                if isNewTextElement {
                    markupElements.append(textElement)
                }
                textElement.updateText(finalText)
                textElement.isBeingEdited = false  // Show the element again
            }
        }
        
        // Text-session undo is separate from the editor's annotation snapshots.
        textView.undoManager?.removeAllActions()
        // Clean up
        textView.removeFromSuperview()
        self.textView = nil
        editingTextLayout = nil
        currentTextElement?.isSelected = false
        currentTextElement?.isBeingEdited = false
        currentTextElement = nil
        originalText = nil
        isNewTextElement = false
        
        needsDisplay = true
        
        // Notify delegate of updated elements
        delegate?.canvasDidUpdateElements(markupElements)
        
        // Return focus to canvas
        window?.makeFirstResponder(self)
    }
    
    // MARK: - Keyboard Events
    override var acceptsFirstResponder: Bool {
        return true
    }
    
    override func becomeFirstResponder() -> Bool {
        return super.becomeFirstResponder()
    }
    
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }
    
    override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point)
    }
    
    override func keyDown(with event: NSEvent) {
        delegate?.canvasDidReceiveKeyDown(with: event)
    }
}

// MARK: - Text View Delegate
extension MarkupCanvasView: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        resizeTextEditor()
    }

    func textDidEndEditing(_ notification: Notification) {
        // Only end editing if it's not due to a command we're handling
        let reasonCode = notification.userInfo?["NSTextMovement"] as? Int
        if reasonCode == NSTextMovement.return.rawValue {
            // This was triggered by Enter key, don't end editing
            return
        }
        endTextEditing()
    }
    
    func textDidBeginEditing(_ notification: Notification) {
    }
    
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            // Regular Enter - insert new line (let NSTextView handle it)
            return false // Let NSTextView handle the newline insertion
        }
        
        return false // Let NSTextView handle other commands
    }
}

// MARK: - MarkupTextViewDelegate
extension MarkupCanvasView: MarkupTextViewDelegate {
    func textViewDidReceiveCommandEnter() {
        endTextEditing()
    }
    
    func textViewDidReceiveEscape() {
        // Escape key handling to cancel text editing and remove the text element
        endTextEditing(shouldCancel: true)
    }
}
