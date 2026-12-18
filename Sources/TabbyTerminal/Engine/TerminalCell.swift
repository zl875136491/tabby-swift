import Foundation
import TabbyCore

public enum TerminalColor: Equatable, Hashable, Sendable {
    case defaultColor
    case ansi(UInt8)        // 0..15
    case indexed(UInt8)     // 0..255
    case rgb(UInt8, UInt8, UInt8)

    public func resolve(scheme: TerminalColorScheme, isForeground: Bool, boldBright: Bool = false) -> RGBColor {
        switch self {
        case .defaultColor:
            return isForeground ? scheme.foregroundRGB : scheme.backgroundRGB
        case .ansi(let idx):
            var effective = Int(idx)
            if boldBright && effective < 8 {
                effective += 8
            }
            let palette = scheme.ansiRGBPalette
            return palette[min(max(effective, 0), 15)]
        case .indexed(let idx):
            if idx < 16 {
                return TerminalColor.ansi(idx).resolve(scheme: scheme, isForeground: isForeground, boldBright: boldBright)
            } else if idx < 232 {
                let offset = Int(idx) - 16
                let rIdx = offset / 36
                let gIdx = (offset % 36) / 6
                let bIdx = offset % 6
                let levels: [UInt8] = [0, 95, 135, 175, 215, 255]
                return RGBColor(r: levels[rIdx], g: levels[gIdx], b: levels[bIdx])
            } else {
                let gray = UInt8(8 + (Int(idx) - 232) * 10)
                return RGBColor(r: gray, g: gray, b: gray)
            }
        case .rgb(let r, let g, let b):
            return RGBColor(r: r, g: g, b: b)
        }
    }
}

public struct CellAttributes: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    public static let bold              = CellAttributes(rawValue: 1 << 0)
    public static let dim               = CellAttributes(rawValue: 1 << 1)
    public static let italic            = CellAttributes(rawValue: 1 << 2)
    public static let underline         = CellAttributes(rawValue: 1 << 3)
    public static let blink             = CellAttributes(rawValue: 1 << 4)
    public static let inverse           = CellAttributes(rawValue: 1 << 5)
    public static let hidden            = CellAttributes(rawValue: 1 << 6)
    public static let strikethrough     = CellAttributes(rawValue: 1 << 7)
    public static let wideChar          = CellAttributes(rawValue: 1 << 8)
    public static let wideContinuation  = CellAttributes(rawValue: 1 << 9)
}

public struct TerminalCell: Equatable, Sendable {
    public var character: Character
    public var fg: TerminalColor
    public var bg: TerminalColor
    public var attributes: CellAttributes
    public var hyperlink: String?

    public init(
        character: Character = " ",
        fg: TerminalColor = .defaultColor,
        bg: TerminalColor = .defaultColor,
        attributes: CellAttributes = [],
        hyperlink: String? = nil
    ) {
        self.character = character
        self.fg = fg
        self.bg = bg
        self.attributes = attributes
        self.hyperlink = hyperlink
    }

    public static let empty = TerminalCell()
}

public struct TerminalLine: Equatable, Sendable {
    public var cells: [TerminalCell]
    public var isWrapped: Bool

    public init(cols: Int, fill: TerminalCell = .empty, isWrapped: Bool = false) {
        self.cells = Array(repeating: fill, count: max(1, cols))
        self.isWrapped = isWrapped
    }

    public mutating func resize(to cols: Int) {
        if cells.count < cols {
            cells.append(contentsOf: repeatElement(TerminalCell.empty, count: cols - cells.count))
        } else if cells.count > cols {
            cells.removeLast(cells.count - cols)
        }
    }

    public var plainText: String {
        var result = String()
        result.reserveCapacity(cells.count)
        for cell in cells {
            if cell.attributes.contains(.wideContinuation) { continue }
            result.append(cell.character)
        }
        // Trim trailing spaces
        while result.last == " " {
            result.removeLast()
        }
        return result
    }
}

public enum UnicodeWidth {
    /// Returns terminal cell display width (0, 1, or 2) for a Unicode scalar.
    @inline(__always)
    public static func width(of scalar: UnicodeScalar) -> Int {
        let v = scalar.value
        if v < 0x20 || (v >= 0x7F && v < 0xA0) { return 0 }
        if v < 0x300 { return 1 }

        // Combining diacritical marks & zero-width joiners
        if (v >= 0x0300 && v <= 0x036F) ||
           (v >= 0x1AB0 && v <= 0x1AFF) ||
           (v >= 0x1DC0 && v <= 0x1DFF) ||
           (v >= 0x200B && v <= 0x200F) ||
           (v >= 0x20D0 && v <= 0x20FF) ||
           (v >= 0xFE00 && v <= 0xFE0F) ||
           (v >= 0xFE20 && v <= 0xFE2F) {
            return 0
        }

        // East Asian Wide & Fullwidth + Emoji ranges
        if (v >= 0x1100 && v <= 0x115F) ||
           v == 0x2329 || v == 0x232A ||
           (v >= 0x2E80 && v <= 0x303E) ||
           (v >= 0x3040 && v <= 0xA4CF) ||
           (v >= 0xAC00 && v <= 0xD7A3) ||
           (v >= 0xF900 && v <= 0xFAFF) ||
           (v >= 0xFE10 && v <= 0xFE19) ||
           (v >= 0xFE30 && v <= 0xFE6F) ||
           (v >= 0xFF00 && v <= 0xFF60) ||
           (v >= 0xFFE0 && v <= 0xFFE6) ||
           (v >= 0x1F300 && v <= 0x1F9FF) ||
           (v >= 0x1FA00 && v <= 0x1FAFF) ||
           (v >= 0x20000 && v <= 0x3FFFD) {
            return 2
        }
        return 1
    }
}
