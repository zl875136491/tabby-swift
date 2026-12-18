import Foundation
import AppKit
import CoreText
import UniformTypeIdentifiers
import TabbyCore

public final class NativeTerminalView: NSView, NSTextInputClient {
    public weak var controller: TerminalController? {
        didSet {
            oldValue?.onBufferUpdated = nil
            controller?.onBufferUpdated = { [weak self] in
                self?.needsDisplay = true
            }
            updateGridSize()
            needsDisplay = true
        }
    }

    public var colorScheme: TerminalColorScheme = .tabbyDefault {
        didSet {
            if oldValue != colorScheme {
                needsDisplay = true
            }
        }
    }

    public var terminalConfig: TerminalConfig = TerminalConfig() {
        didSet {
            if oldValue.fontFamily != terminalConfig.fontFamily ||
               oldValue.fontSize != terminalConfig.fontSize ||
               oldValue.lineHeight != terminalConfig.lineHeight {
                rebuildFonts()
                updateGridSize()
            }
            if oldValue.cursorBlink != terminalConfig.cursorBlink {
                setupCursorBlinkTimer()
            }
            needsDisplay = true
        }
    }

    public var backgroundOpacity: CGFloat = 1.0 {
        didSet { needsDisplay = true }
    }

    public var onActivatePane: (() -> Void)?
    public var onSplitRight: (() -> Void)?
    public var onSplitDown: (() -> Void)?
    public var onOpenSearch: (() -> Void)?
    public var onToggleSFTP: (() -> Void)?

    // Font metrics cache
    private var regularFont: NSFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
    private var boldFont: NSFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .bold)
    private var italicFont: NSFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
    private var boldItalicFont: NSFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .bold)
    private var cellWidth: CGFloat = 8.4
    private var cellHeight: CGFloat = 17.0
    private var fontAscent: CGFloat = 12.0
    private var fontDescent: CGFloat = 3.0
    private let paddingX: CGFloat = 8
    private let paddingY: CGFloat = 6

    // Cursor blink
    private var cursorBlinkOn: Bool = true
    private var cursorTimer: Timer?

    // Selection & Mouse tracking
    private var isDraggingSelection = false
    private var selectionAnchor: TerminalPoint?
    private var scrollAccumulator: CGFloat = 0

    // IME marked text
    private var markedTextStorage = NSMutableAttributedString()
    private var markedRangeStorage = NSRange(location: NSNotFound, length: 0)
    private var selectedRangeStorage = NSRange(location: 0, length: 0)

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    deinit {
        cursorTimer?.invalidate()
    }

    private func commonInit() {
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        rebuildFonts()
        setupCursorBlinkTimer()
        registerForDraggedTypes([.fileURL, .string])
    }

    public override var acceptsFirstResponder: Bool { true }
    public override var isFlipped: Bool { true }
    public override var isOpaque: Bool { backgroundOpacity >= 0.999 }

    public override func becomeFirstResponder() -> Bool {
        onActivatePane?()
        cursorBlinkOn = true
        if let buf = controller?.buffer, buf.withLock({ buf.focusReporting }) {
            controller?.sendData(Data("\u{1B}[I".utf8))
        }
        needsDisplay = true
        return true
    }

    public override func resignFirstResponder() -> Bool {
        if let buf = controller?.buffer, buf.withLock({ buf.focusReporting }) {
            controller?.sendData(Data("\u{1B}[O".utf8))
        }
        needsDisplay = true
        return true
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateGridSize()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateGridSize()
    }

    private func setupCursorBlinkTimer() {
        cursorTimer?.invalidate()
        cursorTimer = nil
        cursorBlinkOn = true
        guard terminalConfig.cursorBlink else { return }
        cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.window?.firstResponder === self {
                self.cursorBlinkOn.toggle()
                self.needsDisplay = true
            }
        }
    }

    private func rebuildFonts() {
        let size = CGFloat(max(8, min(48, terminalConfig.fontSize)))
        let base = NSFont(name: terminalConfig.fontFamily, size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        let fm = NSFontManager.shared
        self.regularFont = base
        self.boldFont = fm.convert(base, toHaveTrait: .boldFontMask)
        self.italicFont = fm.convert(base, toHaveTrait: .italicFontMask)
        self.boldItalicFont = fm.convert(self.boldFont, toHaveTrait: .italicFontMask)

        let ctFont = regularFont as CTFont
        var glyph = CGGlyph(0)
        var ch: UniChar = 0x4D // 'M'
        CTFontGetGlyphsForCharacters(ctFont, &ch, &glyph, 1)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(ctFont, .horizontal, &glyph, &advance, 1)

        // Keep exact advance width (no 0.5pt rounding drift between selection grid and rendered glyphs!)
        self.cellWidth = max(4.0, advance.width)
        self.fontAscent = CTFontGetAscent(ctFont)
        self.fontDescent = CTFontGetDescent(ctFont)
        let leading = CTFontGetLeading(ctFont)
        let rawLineHeight = fontAscent + fontDescent + leading
        self.cellHeight = max(8.0, ceil(rawLineHeight * CGFloat(terminalConfig.lineHeight)))
    }

    public func updateGridSize() {
        guard cellWidth > 0 && cellHeight > 0 else { return }
        let usableW = max(0, bounds.width - paddingX * 2)
        let usableH = max(0, bounds.height - paddingY * 2)
        let cols = max(10, Int(floor(usableW / cellWidth)))
        let rows = max(4, Int(floor(usableH / cellHeight)))
        controller?.resize(cols: cols, rows: rows)
    }

    // MARK: - CoreText / CoreGraphics High-Speed Exact-Grid Rendering

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let bgRGB = colorScheme.backgroundRGB

        ctx.setFillColor(bgRGB.nsColor.withAlphaComponent(backgroundOpacity).cgColor)
        ctx.fill(dirtyRect)

        guard let buffer = controller?.buffer else { return }

        let scheme = colorScheme
        let isFocused = (window?.firstResponder === self)

        buffer.withLock {
            let totalLines = buffer.totalLineCount
            let visibleRows = buffer.rows
            let visibleCols = buffer.cols
            let topAbsoluteRow = max(0, totalLines - visibleRows - buffer.scrollOffset)

            let selBounds = buffer.selection?.normalized
            let matches = buffer.searchMatches
            let activeMatchIdx = buffer.activeSearchMatchIndex

            let firstVisRow = max(0, Int(floor((dirtyRect.minY - paddingY) / cellHeight)))
            let lastVisRow = min(visibleRows - 1, Int(ceil((dirtyRect.maxY - paddingY) / cellHeight)))
            guard firstVisRow <= lastVisRow else { return }

            let selCGColor = scheme.selectionRGB.nsColor.withAlphaComponent(0.65).cgColor
            let matchCGColor = NSColor.systemYellow.withAlphaComponent(0.35).cgColor
            let activeMatchCGColor = NSColor.systemOrange.withAlphaComponent(0.75).cgColor

            for visRow in firstVisRow...lastVisRow {
                let absRow = topAbsoluteRow + visRow
                guard let line = buffer.absoluteLine(at: absRow) else { continue }
                let rowY = paddingY + CGFloat(visRow) * cellHeight
                let cellCount = min(visibleCols, line.cells.count)

                // Pass 1: Coalesced background fills (cell BG, selection, search matches)
                var col = 0
                while col < cellCount {
                    let cell = line.cells[col]
                    let isSelected = isCellSelected(absRow: absRow, col: col, bounds: selBounds)
                    let isInverse = cell.attributes.contains(.inverse)

                    var cellBG: CGColor? = nil
                    if isSelected {
                        cellBG = selCGColor
                    } else if isInverse {
                        let fgResolved = cell.fg.resolve(scheme: scheme, isForeground: true, boldBright: cell.attributes.contains(.bold))
                        cellBG = fgResolved.cgColor
                    } else if cell.bg != .defaultColor {
                        cellBG = cell.bg.resolve(scheme: scheme, isForeground: false).cgColor
                    }

                    if let bg = cellBG {
                        var runEnd = col + 1
                        while runEnd < cellCount {
                            let nextCell = line.cells[runEnd]
                            let nextSel = isCellSelected(absRow: absRow, col: runEnd, bounds: selBounds)
                            if nextSel != isSelected { break }
                            if !isSelected {
                                let nextInv = nextCell.attributes.contains(.inverse)
                                if nextInv != isInverse { break }
                                if isInverse {
                                    if nextCell.fg != cell.fg { break }
                                } else {
                                    if nextCell.bg != cell.bg { break }
                                }
                            }
                            runEnd += 1
                        }
                        let rect = CGRect(
                            x: paddingX + CGFloat(col) * cellWidth,
                            y: rowY,
                            width: CGFloat(runEnd - col) * cellWidth,
                            height: cellHeight
                        )
                        ctx.setFillColor(bg)
                        ctx.fill(rect)
                        col = runEnd
                    } else {
                        col += 1
                    }
                }

                // Search highlights on this row
                if !matches.isEmpty {
                    for (idx, m) in matches.enumerated() where m.row == absRow {
                        let x = paddingX + CGFloat(m.colRange.lowerBound) * cellWidth
                        let w = CGFloat(m.colRange.count) * cellWidth
                        ctx.setFillColor(idx == activeMatchIdx ? activeMatchCGColor : matchCGColor)
                        ctx.fill(CGRect(x: x, y: rowY, width: w, height: cellHeight))
                    }
                }

                // Pass 2: Exact-grid glyph rendering (guarantees 1:1 visual alignment with selection & mouse grid)
                ctx.saveGState()
                ctx.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
                let baselineY = rowY + (cellHeight - (fontAscent + fontDescent)) * 0.5 + fontAscent

                col = 0
                while col < cellCount {
                    let cell = line.cells[col]
                    if cell.attributes.contains(.wideContinuation) || cell.attributes.contains(.hidden) {
                        col += 1
                        continue
                    }
                    if cell.character == " " && !cell.attributes.contains(.underline) && !cell.attributes.contains(.strikethrough) && cell.hyperlink == nil {
                        col += 1
                        continue
                    }

                    let isWide = cell.attributes.contains(.wideChar)
                    let isBold = cell.attributes.contains(.bold)
                    let isItalic = cell.attributes.contains(.italic)
                    let isInverse = cell.attributes.contains(.inverse)
                    let isDim = cell.attributes.contains(.dim)
                    let isUnderline = cell.attributes.contains(.underline) || (cell.hyperlink != nil)
                    let isStrike = cell.attributes.contains(.strikethrough)

                    var fgRGB = isInverse
                        ? cell.bg.resolve(scheme: scheme, isForeground: false)
                        : cell.fg.resolve(scheme: scheme, isForeground: true, boldBright: isBold)
                    if isDim {
                        fgRGB = fgRGB.blended(with: bgRGB, fraction: 0.45)
                    }

                    let font: NSFont
                    if isBold && isItalic { font = boldItalicFont }
                    else if isBold { font = boldFont }
                    else if isItalic { font = italicFont }
                    else { font = regularFont }

                    // Fast path: batch pure ASCII narrow characters drawn at exact cell grid positions
                    if !isWide && cell.character.isASCII {
                        var asciiCols: [Int] = [col]
                        var asciiChars: [UniChar] = [cell.character.utf16.first ?? 0x20]
                        var nextCol = col + 1
                        while nextCol < cellCount {
                            let nc = line.cells[nextCol]
                            if nc.attributes.contains(.wideChar) || nc.attributes.contains(.wideContinuation) || nc.attributes.contains(.hidden) {
                                break
                            }
                            if !nc.character.isASCII { break }
                            if nc.fg != cell.fg || nc.bg != cell.bg || nc.attributes != cell.attributes || nc.hyperlink != cell.hyperlink {
                                break
                            }
                            asciiCols.append(nextCol)
                            asciiChars.append(nc.character.utf16.first ?? 0x20)
                            nextCol += 1
                        }

                        let count = asciiChars.count
                        var glyphs = [CGGlyph](repeating: 0, count: count)
                        let ctFont = font as CTFont
                        if CTFontGetGlyphsForCharacters(ctFont, &asciiChars, &glyphs, count) {
                            // CTFontDrawGlyphs transforms `positions` through `textMatrix`.
                            // With flipped NSView (isFlipped = true), set ty = baselineY and d = -1,
                            // and pass y = 0 so every glyph lands at (x, baselineY) upright.
                            ctx.textMatrix = CGAffineTransform(a: 1.0, b: 0.0, c: 0.0, d: -1.0, tx: 0.0, ty: baselineY)
                            var positions = [CGPoint](repeating: .zero, count: count)
                            for i in 0..<count {
                                positions[i] = CGPoint(x: paddingX + CGFloat(asciiCols[i]) * cellWidth, y: 0)
                            }
                            ctx.setFillColor(fgRGB.cgColor)
                            CTFontDrawGlyphs(ctFont, &glyphs, &positions, count, ctx)
                        } else {
                            // Fallback per-cell CTLine
                            ctx.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
                            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fgRGB.nsColor]
                            for i in 0..<count {
                                let xPos = paddingX + CGFloat(asciiCols[i]) * cellWidth
                                let s = String(UnicodeScalar(asciiChars[i]) ?? " ")
                                let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
                                ctx.textPosition = CGPoint(x: xPos, y: baselineY)
                                CTLineDraw(ctLine, ctx)
                            }
                        }

                        let xStart = paddingX + CGFloat(col) * cellWidth
                        let runWidth = CGFloat(count) * cellWidth
                        if isUnderline {
                            ctx.setFillColor(fgRGB.cgColor)
                            ctx.fill(CGRect(x: xStart, y: baselineY + 1.5, width: runWidth, height: 1.0))
                        }
                        if isStrike {
                            ctx.setFillColor(fgRGB.cgColor)
                            ctx.fill(CGRect(x: xStart, y: rowY + cellHeight * 0.5, width: runWidth, height: 1.0))
                        }
                        col += count
                    } else {
                        // Single non-ASCII or Wide (CJK/Emoji) character positioned at exact cell col
                        ctx.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
                        let runCols = isWide ? 2 : 1
                        let xPos = paddingX + CGFloat(col) * cellWidth
                        let attrs: [NSAttributedString.Key: Any] = [
                            .font: font,
                            .foregroundColor: fgRGB.nsColor
                        ]
                        let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: String(cell.character), attributes: attrs))
                        ctx.textPosition = CGPoint(x: xPos, y: baselineY)
                        CTLineDraw(ctLine, ctx)

                        if isUnderline {
                            ctx.setFillColor(fgRGB.cgColor)
                            ctx.fill(CGRect(x: xPos, y: baselineY + 1.5, width: CGFloat(runCols) * cellWidth, height: 1.0))
                        }
                        if isStrike {
                            ctx.setFillColor(fgRGB.cgColor)
                            ctx.fill(CGRect(x: xPos, y: rowY + cellHeight * 0.5, width: CGFloat(runCols) * cellWidth, height: 1.0))
                        }
                        col += runCols
                    }
                }
                ctx.restoreGState()
            }

            // Pass 3: Render Cursor
            if buffer.scrollOffset == 0 && buffer.cursorVisible {
                let cRow = buffer.cursorRow
                let cCol = buffer.cursorCol
                if cRow >= 0 && cRow < visibleRows && cCol >= 0 && cCol < visibleCols {
                    let cx = paddingX + CGFloat(cCol) * cellWidth
                    let cy = paddingY + CGFloat(cRow) * cellHeight
                    let shape = buffer.cursorShapeOverride ?? terminalConfig.cursorShape
                    let cursorColor = scheme.cursorRGB.nsColor

                    if !isFocused {
                        ctx.setStrokeColor(cursorColor.withAlphaComponent(0.7).cgColor)
                        ctx.setLineWidth(1.2)
                        ctx.stroke(CGRect(x: cx + 0.5, y: cy + 0.5, width: cellWidth - 1, height: cellHeight - 1))
                    } else if cursorBlinkOn || !terminalConfig.cursorBlink {
                        ctx.setFillColor(cursorColor.withAlphaComponent(0.85).cgColor)
                        switch shape {
                        case .block:
                            ctx.fill(CGRect(x: cx, y: cy, width: cellWidth, height: cellHeight))
                            if let line = buffer.absoluteLine(at: topAbsoluteRow + cRow), cCol < line.cells.count {
                                let ch = line.cells[cCol].character
                                if ch != " " {
                                    ctx.saveGState()
                                    ctx.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
                                    let baselineY = cy + (cellHeight - (fontAscent + fontDescent)) * 0.5 + fontAscent
                                    let attrStr = NSAttributedString(string: String(ch), attributes: [
                                        .font: regularFont,
                                        .foregroundColor: bgRGB.nsColor
                                    ])
                                    ctx.textPosition = CGPoint(x: cx, y: baselineY)
                                    CTLineDraw(CTLineCreateWithAttributedString(attrStr), ctx)
                                    ctx.restoreGState()
                                }
                            }
                        case .beam:
                            ctx.fill(CGRect(x: cx, y: cy, width: 2.0, height: cellHeight))
                        case .underline:
                            ctx.fill(CGRect(x: cx, y: cy + cellHeight - 2.5, width: cellWidth, height: 2.5))
                        }
                    }
                }
            }

            // Pass 4: IME Marked Text Overlay
            if markedTextStorage.length > 0 {
                let cx = paddingX + CGFloat(buffer.cursorCol) * cellWidth
                let cy = paddingY + CGFloat(buffer.cursorRow) * cellHeight
                let str = markedTextStorage.string
                let width = max(cellWidth * 2, CGFloat(str.count) * cellWidth * 1.8)
                ctx.setFillColor(scheme.backgroundRGB.blended(with: scheme.foregroundRGB, fraction: 0.2).cgColor)
                ctx.fill(CGRect(x: cx, y: cy, width: width, height: cellHeight))
                ctx.saveGState()
                ctx.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
                let baselineY = cy + (cellHeight - (fontAscent + fontDescent)) * 0.5 + fontAscent
                let attr = NSAttributedString(string: str, attributes: [
                    .font: regularFont,
                    .foregroundColor: scheme.foregroundRGB.nsColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ])
                ctx.textPosition = CGPoint(x: cx, y: baselineY)
                CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
                ctx.restoreGState()
            }

            // Pass 5: Subtle scrollbar indicator
            if buffer.scrollOffset > 0 && buffer.scrollbackCount > 0 {
                let trackH = bounds.height - 12
                let ratio = CGFloat(visibleRows) / CGFloat(totalLines)
                let thumbH = max(24, trackH * ratio)
                let progress = CGFloat(buffer.scrollbackCount - buffer.scrollOffset) / CGFloat(buffer.scrollbackCount)
                let thumbY = 6 + (trackH - thumbH) * progress
                let thumbRect = CGRect(x: bounds.width - 7, y: thumbY, width: 4, height: thumbH)
                let path = CGPath(roundedRect: thumbRect, cornerWidth: 2, cornerHeight: 2, transform: nil)
                ctx.addPath(path)
                ctx.setFillColor(scheme.foregroundRGB.nsColor.withAlphaComponent(0.35).cgColor)
                ctx.fillPath()
            }
        }
    }

    @inline(__always)
    private func isCellSelected(absRow: Int, col: Int, bounds: (TerminalPoint, TerminalPoint)?) -> Bool {
        guard let (start, end) = bounds else { return false }
        if absRow < start.row || absRow > end.row { return false }
        if start.row == end.row {
            return col >= start.col && col <= end.col
        }
        if absRow == start.row { return col >= start.col }
        if absRow == end.row { return col <= end.col }
        return true
    }

    // MARK: - Standard macOS Responder Actions (Cmd+C, Cmd+V, Cmd+A)

    @objc public func copy(_ sender: Any?) {
        controller?.copySelection()
    }

    @objc public func paste(_ sender: Any?) {
        controller?.pasteFromClipboard()
    }

    @objc public override func selectAll(_ sender: Any?) {
        guard let buffer = controller?.buffer else { return }
        buffer.withLock {
            let lastRow = max(0, buffer.totalLineCount - 1)
            buffer.selection = TerminalSelection(
                start: TerminalPoint(row: 0, col: 0),
                end: TerminalPoint(row: lastRow, col: max(0, buffer.cols - 1))
            )
        }
        needsDisplay = true
    }

    // MARK: - Keyboard & IME Input (Cmd+C, Cmd+V, Ctrl+C, Ctrl+Z)

    public override func keyDown(with event: NSEvent) {
        cursorBlinkOn = true
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if flags.contains(.command) {
            if !handleCommandShortcut(event, flags: flags) {
                super.keyDown(with: event)
            }
            return
        }

        // Shift+PageUp / Shift+PageDown for scrollback
        if flags.contains(.shift) && (event.keyCode == 116 || event.keyCode == 121) {
            let delta = (event.keyCode == 116) ? 15 : -15
            scrollLines(delta)
            return
        }

        // Control shortcuts (Ctrl+C, Ctrl+Z, Ctrl+D, etc.) ALWAYS bypass IME and send directly to PTY
        if flags.contains(.control) {
            let appCursor = controller?.buffer.withLock { $0.applicationCursorKeys } ?? false
            if let encoded = TerminalInputEncoder.encodeKeyEvent(
                event,
                applicationCursorKeys: appCursor,
                altIsMeta: terminalConfig.altIsMeta
            ) {
                controller?.sendData(encoded)
                return
            }
        }

        // Use IME only when no Control/Option-as-Meta and not a special function/arrow key
        let isSpecialKey = [36, 48, 51, 53, 76, 96, 97, 98, 99, 100, 101, 103, 109, 111, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126].contains(event.keyCode)
        if !flags.contains(.control) && !(flags.contains(.option) && terminalConfig.altIsMeta != .none) && !isSpecialKey {
            if let ctx = inputContext, ctx.handleEvent(event) {
                return
            }
        }

        let appCursor = controller?.buffer.withLock { $0.applicationCursorKeys } ?? false
        if let encoded = TerminalInputEncoder.encodeKeyEvent(
            event,
            applicationCursorKeys: appCursor,
            altIsMeta: terminalConfig.altIsMeta
        ) {
            controller?.sendData(encoded)
        }
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Intercept Cmd+C / Cmd+V / Cmd+A / Cmd+K / Cmd+F directly
        if flags.contains(.command) {
            if handleCommandShortcut(event, flags: flags) {
                return true
            }
        }

        // Intercept Control+key (Ctrl+C, Ctrl+Z, etc.) before macOS/SwiftUI can swallow them
        if flags.contains(.control) && !flags.contains(.command) {
            let appCursor = controller?.buffer.withLock { $0.applicationCursorKeys } ?? false
            if let encoded = TerminalInputEncoder.encodeKeyEvent(
                event,
                applicationCursorKeys: appCursor,
                altIsMeta: terminalConfig.altIsMeta
            ) {
                controller?.sendData(encoded)
                return true
            }
        }

        return super.performKeyEquivalent(with: event)
    }

    private func handleCommandShortcut(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        guard flags == .command else { return false }
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased()
        if chars == "c" || keyCode == 8 {
            if let text = controller?.buffer.withLock({ $0.selectedText() }), !text.isEmpty {
                controller?.copySelection()
                return true
            }
            return true
        }
        if chars == "v" || keyCode == 9 {
            controller?.pasteFromClipboard()
            return true
        }
        if chars == "a" || keyCode == 0 {
            selectAll(nil)
            return true
        }
        if chars == "k" || keyCode == 40 {
            controller?.clearBuffer()
            return true
        }
        if chars == "f" || keyCode == 3 {
            onOpenSearch?()
            return true
        }
        return false
    }

    // MARK: - NSTextInputClient (CJK IME Support)

    public func insertText(_ string: Any, replacementRange: NSRange) {
        let text: String
        if let attr = string as? NSAttributedString {
            text = attr.string
        } else if let str = string as? String {
            text = str
        } else {
            return
        }
        markedTextStorage = NSMutableAttributedString()
        markedRangeStorage = NSRange(location: NSNotFound, length: 0)
        controller?.sendText(text)
        needsDisplay = true
    }

    public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if let attr = string as? NSAttributedString {
            markedTextStorage = NSMutableAttributedString(attributedString: attr)
        } else if let str = string as? String {
            markedTextStorage = NSMutableAttributedString(string: str)
        }
        markedRangeStorage = markedTextStorage.length > 0
            ? NSRange(location: 0, length: markedTextStorage.length)
            : NSRange(location: NSNotFound, length: 0)
        selectedRangeStorage = selectedRange
        needsDisplay = true
    }

    public func unmarkText() {
        markedTextStorage = NSMutableAttributedString()
        markedRangeStorage = NSRange(location: NSNotFound, length: 0)
        needsDisplay = true
    }

    public func selectedRange() -> NSRange { selectedRangeStorage }
    public func markedRange() -> NSRange { markedRangeStorage }
    public func hasMarkedText() -> Bool { markedTextStorage.length > 0 }
    public func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    public func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    public func characterIndex(for point: NSPoint) -> Int { 0 }

    public func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let buffer = controller?.buffer, let win = window else { return .zero }
        let (cRow, cCol) = buffer.withLock { ($0.cursorRow, $0.cursorCol) }
        let localRect = NSRect(
            x: paddingX + CGFloat(cCol) * cellWidth,
            y: paddingY + CGFloat(cRow) * cellHeight,
            width: cellWidth,
            height: cellHeight
        )
        let winRect = convert(localRect, to: nil)
        return win.convertToScreen(winRect)
    }

    public override func doCommand(by selector: Selector) {}

    // MARK: - Mouse, Smart Selection, Right-Click Paste, Links & Scrolling

    private func gridCoordinates(for event: NSEvent) -> (visRow: Int, col: Int, absRow: Int)? {
        guard let buffer = controller?.buffer else { return nil }
        let pt = convert(event.locationInWindow, from: nil)
        let col = max(0, Int(floor((pt.x - paddingX) / cellWidth)))
        let visRow = max(0, Int(floor((pt.y - paddingY) / cellHeight)))
        return buffer.withLock {
            let clampedCol = min(buffer.cols - 1, col)
            let clampedRow = min(buffer.rows - 1, visRow)
            let topAbs = max(0, buffer.totalLineCount - buffer.rows - buffer.scrollOffset)
            return (clampedRow, clampedCol, topAbs + clampedRow)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onActivatePane?()
        guard let coords = gridCoordinates(for: event), let buffer = controller?.buffer else { return }

        // Cmd+Click opens links (OSC 8 or Linkifier URL/file)
        if event.modifierFlags.contains(.command) && terminalConfig.linkifyEnabled {
            if let url = linkURL(atAbsRow: coords.absRow, col: coords.col, buffer: buffer) {
                NSWorkspace.shared.open(url)
                return
            }
        }

        // Mouse reporting to terminal app (vim, tmux, htop)
        let mouseMode = buffer.withLock { ($0.mouseTrackingMode, $0.sgrMouseMode) }
        if mouseMode.0 != .none && !event.modifierFlags.contains(.option) {
            if mouseMode.1 {
                controller?.sendData(TerminalInputEncoder.encodeSGRMouse(button: 0, col: coords.col, row: coords.visRow, isRelease: false))
            }
            return
        }

        // Double click -> smart word selection; Triple click -> full logical line selection
        if event.clickCount == 2 {
            selectWord(absRow: coords.absRow, col: coords.col, buffer: buffer)
            if terminalConfig.copyOnSelect { controller?.copySelection() }
            needsDisplay = true
            return
        } else if event.clickCount >= 3 {
            buffer.withLock {
                let rowRange = buffer.logicalLineRange(containing: coords.absRow)
                let lastLine = buffer.absoluteLine(at: rowRange.upperBound)
                let lastNonSpace = lastLine?.cells.lastIndex(where: { $0.character != " " && !$0.attributes.contains(.wideContinuation) }) ?? (buffer.cols - 1)
                buffer.selection = TerminalSelection(
                    start: TerminalPoint(row: rowRange.lowerBound, col: 0),
                    end: TerminalPoint(row: rowRange.upperBound, col: max(0, lastNonSpace))
                )
            }
            if terminalConfig.copyOnSelect { controller?.copySelection() }
            needsDisplay = true
            return
        }

        let point = TerminalPoint(row: coords.absRow, col: coords.col)
        selectionAnchor = point
        isDraggingSelection = true
        buffer.withLock { buffer.selection = nil }
        needsDisplay = true
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isDraggingSelection,
              let anchor = selectionAnchor,
              let coords = gridCoordinates(for: event),
              let buffer = controller?.buffer else { return }
        let current = TerminalPoint(row: coords.absRow, col: coords.col)
        buffer.withLock {
            buffer.selection = TerminalSelection(start: anchor, end: current)
        }
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        if let coords = gridCoordinates(for: event), let buffer = controller?.buffer {
            let mouseMode = buffer.withLock { ($0.mouseTrackingMode, $0.sgrMouseMode) }
            if mouseMode.0 != .none && mouseMode.1 && !event.modifierFlags.contains(.option) {
                controller?.sendData(TerminalInputEncoder.encodeSGRMouse(button: 0, col: coords.col, row: coords.visRow, isRelease: true))
                return
            }
        }
        if isDraggingSelection {
            isDraggingSelection = false
            if terminalConfig.copyOnSelect {
                controller?.copySelection()
            }
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onActivatePane?()
        if terminalConfig.rightClickAction == "paste" {
            controller?.pasteFromClipboard()
            return
        }
        super.rightMouseDown(with: event)
    }

    public override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 && terminalConfig.pasteOnMiddleClick {
            controller?.pasteFromClipboard()
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        guard let buffer = controller?.buffer else { return }
        let deltaY = event.hasPreciseScrollingDeltas ? (event.scrollingDeltaY / max(1, cellHeight)) : event.scrollingDeltaY

        let isAltScreen = buffer.withLock { $0.isUsingAlternateScreen }
        let mouseMode = buffer.withLock { ($0.mouseTrackingMode, $0.sgrMouseMode) }

        if isAltScreen && mouseMode.0 != .none && mouseMode.1 {
            guard let coords = gridCoordinates(for: event) else { return }
            let btn = deltaY > 0 ? 64 : 65
            let steps = max(1, Int(abs(deltaY)))
            for _ in 0..<min(steps, 5) {
                controller?.sendData(TerminalInputEncoder.encodeSGRMouse(button: btn, col: coords.col, row: coords.visRow, isRelease: false))
            }
            return
        }

        if isAltScreen {
            scrollAccumulator += deltaY
            let lines = Int(scrollAccumulator)
            if lines != 0 {
                scrollAccumulator -= CGFloat(lines)
                let seq = lines > 0 ? "\u{1B}[A" : "\u{1B}[B"
                for _ in 0..<min(abs(lines), 6) {
                    controller?.sendData(Data(seq.utf8))
                }
            }
            return
        }

        scrollAccumulator += deltaY
        let lines = Int(scrollAccumulator)
        if lines != 0 {
            scrollAccumulator -= CGFloat(lines)
            scrollLines(lines)
        }
    }

    private func scrollLines(_ delta: Int) {
        guard let buffer = controller?.buffer else { return }
        buffer.withLock {
            let maxOffset = buffer.scrollbackCount
            buffer.scrollOffset = max(0, min(maxOffset, buffer.scrollOffset + delta))
            buffer.markDirty()
        }
        needsDisplay = true
    }

    /// Tabby-style smart double-click selection (respects wordSeparators, CJK wide chars & whitespace runs)
    private func selectWord(absRow: Int, col: Int, buffer: TerminalBuffer) {
        let separators = Set(terminalConfig.wordSeparators)
        buffer.withLock {
            guard let line = buffer.absoluteLine(at: absRow), col < line.cells.count else { return }
            var pivot = col
            if pivot > 0 && line.cells[pivot].attributes.contains(.wideContinuation) {
                pivot -= 1
            }
            let clickedChar = line.cells[pivot].character
            let clickedIsSpace = (clickedChar == " ")
            let clickedIsSep = !clickedIsSpace && separators.contains(clickedChar)

            var startCol = pivot
            var endCol = pivot

            if clickedIsSpace {
                while startCol > 0 && line.cells[startCol - 1].character == " " {
                    startCol -= 1
                }
                while endCol + 1 < line.cells.count && line.cells[endCol + 1].character == " " {
                    endCol += 1
                }
            } else if clickedIsSep {
                // Single punctuation separator selected
                if line.cells[endCol].attributes.contains(.wideChar) && endCol + 1 < line.cells.count {
                    endCol += 1
                }
            } else {
                // Smart token/word (filenames, paths, IPs, URLs, identifiers)
                while startCol > 0 {
                    let prev = line.cells[startCol - 1]
                    if prev.attributes.contains(.wideContinuation) {
                        startCol -= 1
                        continue
                    }
                    if separators.contains(prev.character) { break }
                    startCol -= 1
                }
                while endCol + 1 < line.cells.count {
                    let next = line.cells[endCol + 1]
                    if next.attributes.contains(.wideContinuation) {
                        endCol += 1
                        continue
                    }
                    if separators.contains(next.character) { break }
                    endCol += 1
                }
                if line.cells[endCol].attributes.contains(.wideChar) && endCol + 1 < line.cells.count {
                    endCol += 1
                }
            }

            buffer.selection = TerminalSelection(
                start: TerminalPoint(row: absRow, col: startCol),
                end: TerminalPoint(row: absRow, col: endCol)
            )
        }
    }

    private func linkURL(atAbsRow absRow: Int, col: Int, buffer: TerminalBuffer) -> URL? {
        buffer.withLock {
            guard let line = buffer.absoluteLine(at: absRow), col < line.cells.count else { return nil }
            if let osc8 = line.cells[col].hyperlink, let url = URL(string: osc8) {
                return url
            }
            let text = line.plainText
            for detected in Linkifier.detectLinks(in: text) {
                if detected.range.contains(col) {
                    return detected.targetURL
                }
            }
            return nil
        }
    }

    // MARK: - Context Menu

    public override func menu(for event: NSEvent) -> NSMenu? {
        if terminalConfig.rightClickAction == "paste" {
            return nil
        }
        let menu = NSMenu()
        let copyItem = NSMenuItem(title: LocalizationService.shared.t("action.copy"), action: #selector(copy(_:)), keyEquivalent: "c")
        copyItem.target = self
        menu.addItem(copyItem)

        let pasteItem = NSMenuItem(title: LocalizationService.shared.t("action.paste"), action: #selector(paste(_:)), keyEquivalent: "v")
        pasteItem.target = self
        menu.addItem(pasteItem)

        menu.addItem(.separator())

        let splitR = NSMenuItem(title: LocalizationService.shared.t("action.split_right"), action: #selector(contextSplitRight), keyEquivalent: "")
        splitR.target = self
        menu.addItem(splitR)

        let splitD = NSMenuItem(title: LocalizationService.shared.t("action.split_down"), action: #selector(contextSplitDown), keyEquivalent: "")
        splitD.target = self
        menu.addItem(splitD)

        menu.addItem(.separator())

        let findItem = NSMenuItem(title: LocalizationService.shared.t("menu.find"), action: #selector(contextFind), keyEquivalent: "f")
        findItem.target = self
        menu.addItem(findItem)

        let clearItem = NSMenuItem(title: LocalizationService.shared.t("menu.clear"), action: #selector(contextClear), keyEquivalent: "k")
        clearItem.target = self
        menu.addItem(clearItem)

        if controller?.profile.type == .ssh {
            menu.addItem(.separator())
            let sftpItem = NSMenuItem(title: LocalizationService.shared.t("menu.toggle_sftp"), action: #selector(contextSFTP), keyEquivalent: "")
            sftpItem.target = self
            menu.addItem(sftpItem)
        }

        return menu
    }

    @objc private func contextSplitRight() { onSplitRight?() }
    @objc private func contextSplitDown() { onSplitDown?() }
    @objc private func contextFind() { onOpenSearch?() }
    @objc private func contextClear() { controller?.clearBuffer() }
    @objc private func contextSFTP() { onToggleSFTP?() }

    // MARK: - Drag & Drop File Paths

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        return .copy
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty {
            let escaped = urls.map { shellEscape($0.path) }.joined(separator: " ") + " "
            controller?.sendText(escaped)
            return true
        }
        if let str = pb.string(forType: .string) {
            controller?.sendText(str)
            return true
        }
        return false
    }

    private func shellEscape(_ path: String) -> String {
        if path.rangeOfCharacter(from: CharacterSet(charactersIn: " '\"\\()[]{}&;|<>$`!*?")) == nil {
            return path
        }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
