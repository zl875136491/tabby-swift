import Foundation
import TabbyCore

public struct TerminalPoint: Equatable, Comparable, Sendable {
    /// Absolute row index across scrollback + screen (0 = oldest scrollback line)
    public var row: Int
    public var col: Int

    public init(row: Int, col: Int) {
        self.row = row
        self.col = col
    }

    public static func < (lhs: TerminalPoint, rhs: TerminalPoint) -> Bool {
        if lhs.row != rhs.row { return lhs.row < rhs.row }
        return lhs.col < rhs.col
    }
}

public struct TerminalSelection: Equatable, Sendable {
    public var start: TerminalPoint
    public var end: TerminalPoint

    public init(start: TerminalPoint, end: TerminalPoint) {
        self.start = start
        self.end = end
    }

    public var normalized: (TerminalPoint, TerminalPoint) {
        start <= end ? (start, end) : (end, start)
    }

    public var isEmpty: Bool {
        start == end
    }
}

public struct TerminalSearchMatch: Equatable, Sendable {
    public let row: Int // absolute row index
    public let colRange: Range<Int>

    public init(row: Int, colRange: Range<Int>) {
        self.row = row
        self.colRange = colRange
    }
}

public struct SavedCursorState: Sendable {
    public var row: Int = 0
    public var col: Int = 0
    public var fg: TerminalColor = .defaultColor
    public var bg: TerminalColor = .defaultColor
    public var attributes: CellAttributes = []
    public var originMode: Bool = false
    public var autoWrap: Bool = true
}

public enum MouseTrackingMode: Int, Sendable {
    case none = 0
    case x10 = 9
    case normal = 1000
    case buttonEvent = 1002
    case anyEvent = 1003
}

public final class TerminalBuffer: @unchecked Sendable {
    public private(set) var cols: Int
    public private(set) var rows: Int
    public var maxScrollback: Int

    // Primary screen + scrollback
    public private(set) var scrollback: [TerminalLine] = []
    public private(set) var primaryLines: [TerminalLine] = []

    // Alternate screen (vim, less, htop, tmux)
    public private(set) var alternateLines: [TerminalLine] = []
    public private(set) var isUsingAlternateScreen: Bool = false

    // Cursor & pen state
    public var cursorRow: Int = 0
    public var cursorCol: Int = 0
    public var pendingWrap: Bool = false
    public var currentFG: TerminalColor = .defaultColor
    public var currentBG: TerminalColor = .defaultColor
    public var currentAttributes: CellAttributes = []
    public var currentHyperlink: String? = nil

    // Modes
    public var cursorVisible: Bool = true
    public var cursorShapeOverride: CursorShape? = nil
    public var applicationCursorKeys: Bool = false
    public var applicationKeypad: Bool = false
    public var bracketedPasteMode: Bool = false
    public var autoWrapMode: Bool = true
    public var originMode: Bool = false
    public var insertMode: Bool = false
    public var focusReporting: Bool = false
    public var mouseTrackingMode: MouseTrackingMode = .none
    public var sgrMouseMode: Bool = false

    // Scroll region (0-indexed inclusive)
    public var scrollTop: Int = 0
    public var scrollBottom: Int

    // Tab stops
    public var tabStops: Set<Int> = []

    // Saved cursor per screen
    public var savedPrimaryCursor = SavedCursorState()
    public var savedAlternateCursor = SavedCursorState()

    // Viewport scroll offset (0 = pinned to bottom; >0 = scrolled up by N lines)
    public var scrollOffset: Int = 0

    // Selection & Search
    public var selection: TerminalSelection? = nil
    public var searchMatches: [TerminalSearchMatch] = []
    public var activeSearchMatchIndex: Int = 0

    // Metadata
    public var title: String = ""
    public var currentWorkingDirectory: String? = nil

    // Dirty tracking for minimal redraws
    public var needsFullRedraw: Bool = true
    public private(set) var generation: UInt64 = 0

    private let lock = NSLock()

    public init(cols: Int = 80, rows: Int = 24, maxScrollback: Int = 25_000) {
        self.cols = max(2, cols)
        self.rows = max(2, rows)
        self.maxScrollback = max(0, maxScrollback)
        self.scrollBottom = max(1, rows - 1)
        self.primaryLines = (0..<self.rows).map { _ in TerminalLine(cols: self.cols) }
        self.alternateLines = (0..<self.rows).map { _ in TerminalLine(cols: self.cols) }
        resetTabStops()
    }

    public func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public func withLock<T>(_ body: (TerminalBuffer) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(self)
    }

    public var activeLines: [TerminalLine] {
        get { isUsingAlternateScreen ? alternateLines : primaryLines }
        set {
            if isUsingAlternateScreen {
                alternateLines = newValue
            } else {
                primaryLines = newValue
            }
        }
    }

    public var totalLineCount: Int {
        isUsingAlternateScreen ? rows : (scrollback.count + rows)
    }

    public var scrollbackCount: Int {
        isUsingAlternateScreen ? 0 : scrollback.count
    }

    public func absoluteLine(at absoluteRow: Int) -> TerminalLine? {
        if isUsingAlternateScreen {
            guard absoluteRow >= 0 && absoluteRow < alternateLines.count else { return nil }
            return alternateLines[absoluteRow]
        }
        if absoluteRow < 0 { return nil }
        if absoluteRow < scrollback.count {
            return scrollback[absoluteRow]
        }
        let screenIdx = absoluteRow - scrollback.count
        guard screenIdx >= 0 && screenIdx < primaryLines.count else { return nil }
        return primaryLines[screenIdx]
    }

    public func markDirty() {
        generation &+= 1
        needsFullRedraw = true
    }

    public func resetTabStops() {
        tabStops.removeAll()
        var c = 8
        while c < cols {
            tabStops.insert(c)
            c += 8
        }
    }

    public func reset() {
        isUsingAlternateScreen = false
        scrollback.removeAll(keepingCapacity: true)
        primaryLines = (0..<rows).map { _ in TerminalLine(cols: cols) }
        alternateLines = (0..<rows).map { _ in TerminalLine(cols: cols) }
        cursorRow = 0
        cursorCol = 0
        pendingWrap = false
        currentFG = .defaultColor
        currentBG = .defaultColor
        currentAttributes = []
        currentHyperlink = nil
        cursorVisible = true
        cursorShapeOverride = nil
        applicationCursorKeys = false
        applicationKeypad = false
        bracketedPasteMode = false
        autoWrapMode = true
        originMode = false
        insertMode = false
        focusReporting = false
        mouseTrackingMode = .none
        sgrMouseMode = false
        scrollTop = 0
        scrollBottom = rows - 1
        scrollOffset = 0
        selection = nil
        resetTabStops()
        markDirty()
    }

    public func clearScrollbackAndScreen() {
        scrollback.removeAll(keepingCapacity: true)
        primaryLines = (0..<rows).map { _ in TerminalLine(cols: cols) }
        cursorRow = 0
        cursorCol = 0
        pendingWrap = false
        scrollOffset = 0
        selection = nil
        markDirty()
    }

    public func enterAlternateScreen(saveCursor: Bool = true) {
        guard !isUsingAlternateScreen else { return }
        if saveCursor {
            savedPrimaryCursor = SavedCursorState(
                row: cursorRow,
                col: cursorCol,
                fg: currentFG,
                bg: currentBG,
                attributes: currentAttributes,
                originMode: originMode,
                autoWrap: autoWrapMode
            )
        }
        isUsingAlternateScreen = true
        alternateLines = (0..<rows).map { _ in TerminalLine(cols: cols) }
        cursorRow = 0
        cursorCol = 0
        pendingWrap = false
        scrollTop = 0
        scrollBottom = rows - 1
        scrollOffset = 0
        selection = nil
        markDirty()
    }

    public func exitAlternateScreen(restoreCursor: Bool = true) {
        guard isUsingAlternateScreen else { return }
        isUsingAlternateScreen = false
        if restoreCursor {
            cursorRow = min(savedPrimaryCursor.row, rows - 1)
            cursorCol = min(savedPrimaryCursor.col, cols - 1)
            currentFG = savedPrimaryCursor.fg
            currentBG = savedPrimaryCursor.bg
            currentAttributes = savedPrimaryCursor.attributes
            originMode = savedPrimaryCursor.originMode
            autoWrapMode = savedPrimaryCursor.autoWrap
        }
        pendingWrap = false
        scrollTop = 0
        scrollBottom = rows - 1
        scrollOffset = 0
        selection = nil
        markDirty()
    }

    public func saveCursor() {
        let state = SavedCursorState(
            row: cursorRow,
            col: cursorCol,
            fg: currentFG,
            bg: currentBG,
            attributes: currentAttributes,
            originMode: originMode,
            autoWrap: autoWrapMode
        )
        if isUsingAlternateScreen {
            savedAlternateCursor = state
        } else {
            savedPrimaryCursor = state
        }
    }

    public func restoreCursor() {
        let state = isUsingAlternateScreen ? savedAlternateCursor : savedPrimaryCursor
        cursorRow = max(0, min(rows - 1, state.row))
        cursorCol = max(0, min(cols - 1, state.col))
        currentFG = state.fg
        currentBG = state.bg
        currentAttributes = state.attributes
        originMode = state.originMode
        autoWrapMode = state.autoWrap
        pendingWrap = false
    }

    public func resize(cols newCols: Int, rows newRows: Int) {
        let clampedCols = max(2, newCols)
        let clampedRows = max(2, newRows)
        guard clampedCols != cols || clampedRows != rows else { return }

        // Adjust primary lines
        for i in 0..<primaryLines.count {
            primaryLines[i].resize(to: clampedCols)
        }
        if clampedRows > primaryLines.count {
            let extra = clampedRows - primaryLines.count
            // Pull back from scrollback if available
            let pullCount = min(extra, scrollback.count)
            if pullCount > 0 {
                let pulled = scrollback.suffix(pullCount)
                scrollback.removeLast(pullCount)
                var resizedPulled = Array(pulled)
                for i in 0..<resizedPulled.count {
                    resizedPulled[i].resize(to: clampedCols)
                }
                primaryLines.insert(contentsOf: resizedPulled, at: 0)
                cursorRow += pullCount
            }
            while primaryLines.count < clampedRows {
                primaryLines.append(TerminalLine(cols: clampedCols))
            }
        } else if clampedRows < primaryLines.count {
            let diff = primaryLines.count - clampedRows
            let pushCount = min(diff, max(0, cursorRow - (clampedRows - 1)))
            if pushCount > 0 {
                for i in 0..<pushCount {
                    appendToScrollback(primaryLines[i])
                }
                primaryLines.removeFirst(pushCount)
                cursorRow = max(0, cursorRow - pushCount)
            }
            if primaryLines.count > clampedRows {
                primaryLines.removeLast(primaryLines.count - clampedRows)
            }
        }

        // Adjust alternate lines
        for i in 0..<alternateLines.count {
            alternateLines[i].resize(to: clampedCols)
        }
        while alternateLines.count < clampedRows {
            alternateLines.append(TerminalLine(cols: clampedCols))
        }
        if alternateLines.count > clampedRows {
            alternateLines.removeLast(alternateLines.count - clampedRows)
        }

        self.cols = clampedCols
        self.rows = clampedRows
        self.scrollTop = 0
        self.scrollBottom = clampedRows - 1
        self.cursorRow = max(0, min(clampedRows - 1, cursorRow))
        self.cursorCol = max(0, min(clampedCols - 1, cursorCol))
        self.pendingWrap = false
        resetTabStops()
        markDirty()
    }

    private func appendToScrollback(_ line: TerminalLine) {
        guard maxScrollback > 0 else { return }
        scrollback.append(line)
        if scrollback.count > maxScrollback {
            scrollback.removeFirst(scrollback.count - maxScrollback)
        }
        if scrollOffset > 0 {
            scrollOffset = min(scrollOffset + 1, scrollback.count)
        }
    }

    public func putCharacter(_ ch: Character, width: Int) {
        guard width > 0 else { return }

        if pendingWrap {
            if autoWrapMode {
                setLineWrapped(cursorRow, true)
                cursorCol = 0
                lineFeed()
            }
            pendingWrap = false
        }

        if width == 2 && cursorCol == cols - 1 {
            if autoWrapMode {
                setCell(row: cursorRow, col: cursorCol, cell: blankCellWithCurrentBG())
                setLineWrapped(cursorRow, true)
                cursorCol = 0
                lineFeed()
            } else {
                cursorCol = max(0, cols - 2)
            }
        }

        if insertMode {
            insertBlankChars(width)
        }

        var attrs = currentAttributes
        if width == 2 {
            attrs.insert(.wideChar)
        }

        let cell = TerminalCell(
            character: ch,
            fg: currentFG,
            bg: currentBG,
            attributes: attrs,
            hyperlink: currentHyperlink
        )
        setCell(row: cursorRow, col: cursorCol, cell: cell)

        if width == 2 && cursorCol + 1 < cols {
            var contAttrs = currentAttributes
            contAttrs.insert(.wideContinuation)
            let contCell = TerminalCell(
                character: " ",
                fg: currentFG,
                bg: currentBG,
                attributes: contAttrs,
                hyperlink: currentHyperlink
            )
            setCell(row: cursorRow, col: cursorCol + 1, cell: contCell)
        }

        if cursorCol + width >= cols {
            if autoWrapMode {
                cursorCol = cols - 1
                pendingWrap = true
            } else {
                cursorCol = cols - 1
            }
        } else {
            cursorCol += width
        }
        markDirty()
    }

    public func blankCellWithCurrentBG() -> TerminalCell {
        TerminalCell(character: " ", fg: .defaultColor, bg: currentBG, attributes: [])
    }

    private func setCell(row: Int, col: Int, cell: TerminalCell) {
        guard row >= 0 && row < rows && col >= 0 && col < cols else { return }
        if isUsingAlternateScreen {
            alternateLines[row].cells[col] = cell
        } else {
            primaryLines[row].cells[col] = cell
        }
    }

    private func setLineWrapped(_ row: Int, _ wrapped: Bool) {
        guard row >= 0 && row < rows else { return }
        if isUsingAlternateScreen {
            alternateLines[row].isWrapped = wrapped
        } else {
            primaryLines[row].isWrapped = wrapped
        }
    }

    public func lineFeed() {
        pendingWrap = false
        if cursorRow == scrollBottom {
            scrollUp(count: 1)
        } else if cursorRow < rows - 1 {
            cursorRow += 1
        }
        markDirty()
    }

    public func reverseIndex() {
        pendingWrap = false
        if cursorRow == scrollTop {
            scrollDown(count: 1)
        } else if cursorRow > 0 {
            cursorRow -= 1
        }
        markDirty()
    }

    public func scrollUp(count: Int) {
        let n = max(1, min(count, scrollBottom - scrollTop + 1))
        let fill = blankCellWithCurrentBG()
        if isUsingAlternateScreen {
            alternateLines.removeSubrange(scrollTop..<(scrollTop + n))
            let blanks = (0..<n).map { _ in TerminalLine(cols: cols, fill: fill) }
            alternateLines.insert(contentsOf: blanks, at: scrollBottom - n + 1)
        } else {
            if scrollTop == 0 && scrollBottom == rows - 1 {
                for i in 0..<n {
                    appendToScrollback(primaryLines[i])
                }
            }
            primaryLines.removeSubrange(scrollTop..<(scrollTop + n))
            let blanks = (0..<n).map { _ in TerminalLine(cols: cols, fill: fill) }
            primaryLines.insert(contentsOf: blanks, at: scrollBottom - n + 1)
        }
        markDirty()
    }

    public func scrollDown(count: Int) {
        let n = max(1, min(count, scrollBottom - scrollTop + 1))
        let fill = blankCellWithCurrentBG()
        let blanks = (0..<n).map { _ in TerminalLine(cols: cols, fill: fill) }
        if isUsingAlternateScreen {
            alternateLines.removeSubrange((scrollBottom - n + 1)...scrollBottom)
            alternateLines.insert(contentsOf: blanks, at: scrollTop)
        } else {
            primaryLines.removeSubrange((scrollBottom - n + 1)...scrollBottom)
            primaryLines.insert(contentsOf: blanks, at: scrollTop)
        }
        markDirty()
    }

    public func eraseInDisplay(mode: Int) {
        let fill = blankCellWithCurrentBG()
        switch mode {
        case 0: // cursor to end
            eraseInLine(mode: 0)
            if cursorRow + 1 < rows {
                for r in (cursorRow + 1)..<rows {
                    replaceLine(r, with: TerminalLine(cols: cols, fill: fill))
                }
            }
        case 1: // start to cursor
            for r in 0..<cursorRow {
                replaceLine(r, with: TerminalLine(cols: cols, fill: fill))
            }
            eraseInLine(mode: 1)
        case 2: // entire screen
            for r in 0..<rows {
                replaceLine(r, with: TerminalLine(cols: cols, fill: fill))
            }
        case 3: // entire screen + scrollback
            scrollback.removeAll(keepingCapacity: true)
            for r in 0..<rows {
                replaceLine(r, with: TerminalLine(cols: cols, fill: fill))
            }
        default:
            break
        }
        markDirty()
    }

    public func eraseInLine(mode: Int) {
        let fill = blankCellWithCurrentBG()
        guard cursorRow >= 0 && cursorRow < rows else { return }
        switch mode {
        case 0: // cursor to end of line
            for c in cursorCol..<cols {
                setCell(row: cursorRow, col: c, cell: fill)
            }
        case 1: // start of line to cursor
            for c in 0...min(cursorCol, cols - 1) {
                setCell(row: cursorRow, col: c, cell: fill)
            }
        case 2: // entire line
            replaceLine(cursorRow, with: TerminalLine(cols: cols, fill: fill))
        default:
            break
        }
        markDirty()
    }

    public func eraseChars(_ count: Int) {
        let n = max(1, count)
        let fill = blankCellWithCurrentBG()
        let endCol = min(cols, cursorCol + n)
        for c in cursorCol..<endCol {
            setCell(row: cursorRow, col: c, cell: fill)
        }
        markDirty()
    }

    public func insertBlankChars(_ count: Int) {
        let n = max(1, min(count, cols - cursorCol))
        let fill = blankCellWithCurrentBG()
        guard cursorRow >= 0 && cursorRow < rows else { return }
        if isUsingAlternateScreen {
            alternateLines[cursorRow].cells.insert(contentsOf: repeatElement(fill, count: n), at: cursorCol)
            alternateLines[cursorRow].cells.removeLast(n)
        } else {
            primaryLines[cursorRow].cells.insert(contentsOf: repeatElement(fill, count: n), at: cursorCol)
            primaryLines[cursorRow].cells.removeLast(n)
        }
        markDirty()
    }

    public func deleteChars(_ count: Int) {
        let n = max(1, min(count, cols - cursorCol))
        let fill = blankCellWithCurrentBG()
        guard cursorRow >= 0 && cursorRow < rows else { return }
        if isUsingAlternateScreen {
            alternateLines[cursorRow].cells.removeSubrange(cursorCol..<(cursorCol + n))
            alternateLines[cursorRow].cells.append(contentsOf: repeatElement(fill, count: n))
        } else {
            primaryLines[cursorRow].cells.removeSubrange(cursorCol..<(cursorCol + n))
            primaryLines[cursorRow].cells.append(contentsOf: repeatElement(fill, count: n))
        }
        markDirty()
    }

    public func insertLines(_ count: Int) {
        guard cursorRow >= scrollTop && cursorRow <= scrollBottom else { return }
        let n = max(1, min(count, scrollBottom - cursorRow + 1))
        let fill = blankCellWithCurrentBG()
        let blanks = (0..<n).map { _ in TerminalLine(cols: cols, fill: fill) }
        if isUsingAlternateScreen {
            alternateLines.removeSubrange((scrollBottom - n + 1)...scrollBottom)
            alternateLines.insert(contentsOf: blanks, at: cursorRow)
        } else {
            primaryLines.removeSubrange((scrollBottom - n + 1)...scrollBottom)
            primaryLines.insert(contentsOf: blanks, at: cursorRow)
        }
        cursorCol = 0
        pendingWrap = false
        markDirty()
    }

    public func deleteLines(_ count: Int) {
        guard cursorRow >= scrollTop && cursorRow <= scrollBottom else { return }
        let n = max(1, min(count, scrollBottom - cursorRow + 1))
        let fill = blankCellWithCurrentBG()
        let blanks = (0..<n).map { _ in TerminalLine(cols: cols, fill: fill) }
        if isUsingAlternateScreen {
            alternateLines.removeSubrange(cursorRow..<(cursorRow + n))
            alternateLines.insert(contentsOf: blanks, at: scrollBottom - n + 1)
        } else {
            primaryLines.removeSubrange(cursorRow..<(cursorRow + n))
            primaryLines.insert(contentsOf: blanks, at: scrollBottom - n + 1)
        }
        cursorCol = 0
        pendingWrap = false
        markDirty()
    }

    private func replaceLine(_ row: Int, with line: TerminalLine) {
        guard row >= 0 && row < rows else { return }
        if isUsingAlternateScreen {
            alternateLines[row] = line
        } else {
            primaryLines[row] = line
        }
    }

    public func setCursor(row: Int, col: Int) {
        let minRow = originMode ? scrollTop : 0
        let maxRow = originMode ? scrollBottom : (rows - 1)
        let targetRow = originMode ? (scrollTop + row) : row
        cursorRow = max(minRow, min(maxRow, targetRow))
        cursorCol = max(0, min(cols - 1, col))
        pendingWrap = false
        markDirty()
    }

    public func setScrollRegion(top: Int, bottom: Int) {
        let t = max(0, min(rows - 1, top))
        let b = max(0, min(rows - 1, bottom))
        if t < b {
            scrollTop = t
            scrollBottom = b
            setCursor(row: 0, col: 0)
        }
    }

    public func tabForward() {
        pendingWrap = false
        for c in (cursorCol + 1)..<cols {
            if tabStops.contains(c) {
                cursorCol = c
                return
            }
        }
        cursorCol = cols - 1
    }

    /// Extract selected text cleanly across wrapped and unwrapped lines (Tabby-style smart copy)
    public func selectedText() -> String? {
        guard let sel = selection else { return nil }
        let (start, end) = sel.normalized
        var output = ""
        for r in start.row...end.row {
            guard let line = absoluteLine(at: r) else { continue }
            let colStart = (r == start.row) ? max(0, min(start.col, line.cells.count)) : 0
            let colEnd = (r == end.row) ? max(0, min(end.col + 1, line.cells.count)) : line.cells.count
            guard colStart < colEnd else {
                if r < end.row { output.append("\n") }
                continue
            }
            var chunk = ""
            var c = colStart
            if c > 0 && c < line.cells.count && line.cells[c].attributes.contains(.wideContinuation) {
                c -= 1
            }
            while c < colEnd {
                let cell = line.cells[c]
                if cell.attributes.contains(.wideContinuation) {
                    c += 1
                    continue
                }
                chunk.append(cell.character)
                c += 1
            }
            // Trim trailing padding spaces on non-wrapped lines (and on final line if selection reaches blank area)
            if !line.isWrapped {
                let lastNonSpaceCol = line.cells.lastIndex(where: { $0.character != " " && !$0.attributes.contains(.wideContinuation) }) ?? -1
                if r != end.row || colEnd > lastNonSpaceCol + 1 {
                    while chunk.last == " " { chunk.removeLast() }
                }
            }
            output.append(chunk)
            if r < end.row && !line.isWrapped {
                output.append("\n")
            }
        }
        return output.isEmpty ? nil : output
    }

    /// Returns the logical line range (startRow...endRow) across soft-wrapped rows for triple-click selection
    public func logicalLineRange(containing absRow: Int) -> ClosedRange<Int> {
        var top = absRow
        while top > 0, let prev = absoluteLine(at: top - 1), prev.isWrapped {
            top -= 1
        }
        var bottom = absRow
        while bottom + 1 < totalLineCount, let cur = absoluteLine(at: bottom), cur.isWrapped {
            bottom += 1
        }
        return top...bottom
    }

    /// Search across entire scrollback + active screen
    public func search(query: String, caseSensitive: Bool, isRegex: Bool) -> [TerminalSearchMatch] {
        guard !query.isEmpty else {
            searchMatches = []
            activeSearchMatchIndex = 0
            markDirty()
            return []
        }

        var results: [TerminalSearchMatch] = []
        let total = totalLineCount

        if isRegex {
            let options: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
            guard let regex = try? NSRegularExpression(pattern: query, options: options) else {
                searchMatches = []
                markDirty()
                return []
            }
            for row in 0..<total {
                guard let line = absoluteLine(at: row) else { continue }
                let text = line.plainText
                guard !text.isEmpty else { continue }
                let ns = text as NSString
                let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
                for m in matches where m.range.length > 0 {
                    results.append(TerminalSearchMatch(row: row, colRange: m.range.location..<(m.range.location + m.range.length)))
                }
            }
        } else {
            let compareOptions: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
            for row in 0..<total {
                guard let line = absoluteLine(at: row) else { continue }
                let text = line.plainText
                guard !text.isEmpty else { continue }
                var searchStart = text.startIndex
                while searchStart < text.endIndex,
                      let found = text.range(of: query, options: compareOptions, range: searchStart..<text.endIndex) {
                    let startCol = text.distance(from: text.startIndex, to: found.lowerBound)
                    let endCol = text.distance(from: text.startIndex, to: found.upperBound)
                    results.append(TerminalSearchMatch(row: row, colRange: startCol..<endCol))
                    searchStart = found.upperBound
                }
            }
        }

        searchMatches = results
        activeSearchMatchIndex = results.isEmpty ? 0 : results.count - 1
        markDirty()
        return results
    }

    public func scrollToRow(_ absoluteRow: Int) {
        guard !isUsingAlternateScreen else { return }
        let bottomAbsoluteRow = scrollback.count + rows - 1
        let targetBottom = min(bottomAbsoluteRow, max(rows - 1, absoluteRow + rows / 2))
        scrollOffset = max(0, min(scrollback.count, bottomAbsoluteRow - targetBottom))
        markDirty()
    }
}
