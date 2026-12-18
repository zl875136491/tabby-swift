import Foundation
import AppKit
import SwiftUI

public struct RGBColor: Codable, Equatable, Hashable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 3 {
            let r = UInt8(((value & 0xF00) >> 8) * 17)
            let g = UInt8(((value & 0x0F0) >> 4) * 17)
            let b = UInt8((value & 0x00F) * 17)
            self.init(r: r, g: g, b: b)
        } else {
            let r = UInt8((value & 0xFF0000) >> 16)
            let g = UInt8((value & 0x00FF00) >> 8)
            let b = UInt8(value & 0x0000FF)
            self.init(r: r, g: g, b: b)
        }
    }

    public var hexString: String {
        String(format: "#%02x%02x%02x", r, g, b)
    }

    public var nsColor: NSColor {
        NSColor(
            srgbRed: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: 1.0
        )
    }

    public var cgColor: CGColor {
        nsColor.cgColor
    }

    public var swiftUIColor: Color {
        Color(nsColor: nsColor)
    }

    public var luminance: Double {
        let rf = Double(r) / 255.0
        let gf = Double(g) / 255.0
        let bf = Double(b) / 255.0
        return 0.2126 * rf + 0.7152 * gf + 0.0722 * bf
    }

    public func blended(with other: RGBColor, fraction: Double) -> RGBColor {
        let f = max(0, min(1, fraction))
        let inv = 1.0 - f
        return RGBColor(
            r: UInt8(max(0, min(255, Double(r) * inv + Double(other.r) * f))),
            g: UInt8(max(0, min(255, Double(g) * inv + Double(other.g) * f))),
            b: UInt8(max(0, min(255, Double(b) * inv + Double(other.b) * f)))
        )
    }
}

public struct TerminalColorScheme: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: String { name }
    public var name: String
    public var foreground: String
    public var background: String
    public var cursor: String
    public var selection: String?
    public var colors: [String]

    public init(
        name: String,
        foreground: String,
        background: String,
        cursor: String,
        selection: String? = nil,
        colors: [String]
    ) {
        self.name = name
        self.foreground = foreground
        self.background = background
        self.cursor = cursor
        self.selection = selection
        self.colors = colors
    }

    public var foregroundRGB: RGBColor { RGBColor(hex: foreground) }
    public var backgroundRGB: RGBColor { RGBColor(hex: background) }
    public var cursorRGB: RGBColor { RGBColor(hex: cursor) }
    public var selectionRGB: RGBColor {
        if let selection {
            return RGBColor(hex: selection)
        }
        return isDark
            ? backgroundRGB.blended(with: RGBColor(r: 120, g: 165, b: 255), fraction: 0.35)
            : backgroundRGB.blended(with: RGBColor(r: 70, g: 130, b: 240), fraction: 0.28)
    }

    public var isDark: Bool {
        backgroundRGB.luminance < 0.5
    }

    public var ansiRGBPalette: [RGBColor] {
        var result = colors.prefix(16).map { RGBColor(hex: $0) }
        while result.count < 16 {
            result.append(foregroundRGB)
        }
        return result
    }

    /// Derived UI surface colors matching Tabby's "Follow the color scheme" theme
    public var chromeBackground: Color {
        let base = backgroundRGB
        let target = isDark ? RGBColor(r: 0, g: 0, b: 0) : RGBColor(r: 220, g: 224, b: 230)
        return base.blended(with: target, fraction: isDark ? 0.28 : 0.35).swiftUIColor
    }

    public var tabActiveBackground: Color {
        backgroundRGB.swiftUIColor
    }

    public var tabInactiveBackground: Color {
        let base = backgroundRGB
        let target = isDark ? RGBColor(r: 255, g: 255, b: 255) : RGBColor(r: 0, g: 0, b: 0)
        return base.blended(with: target, fraction: 0.04).swiftUIColor
    }

    public var borderSubtle: Color {
        let target = isDark ? RGBColor(r: 255, g: 255, b: 255) : RGBColor(r: 0, g: 0, b: 0)
        return backgroundRGB.blended(with: target, fraction: 0.14).swiftUIColor
    }

    public var accentColor: Color {
        let palette = ansiRGBPalette
        return palette[4].swiftUIColor
    }

    public static let tabbyDefault = TerminalColorScheme(
        name: "Tabby Default",
        foreground: "#cacaca",
        background: "#171717",
        cursor: "#bbbbbb",
        colors: [
            "#000000", "#ff615a", "#b1e969", "#ebd99c",
            "#5da9f6", "#e86aff", "#82fff7", "#dedacf",
            "#313131", "#f58c80", "#ddf88f", "#eee5b2",
            "#a5c7ff", "#ddaaff", "#b7fff9", "#ffffff"
        ]
    )

    public static let tabbyDefaultLight = TerminalColorScheme(
        name: "Tabby Default Light",
        foreground: "#4d4d4c",
        background: "#f8f9fa",
        cursor: "#4d4d4c",
        colors: [
            "#000000", "#c82829", "#718c00", "#eab700",
            "#4271ae", "#8959a8", "#3e999f", "#ffffff",
            "#000000", "#c82829", "#718c00", "#eab700",
            "#4271ae", "#8959a8", "#3e999f", "#ffffff"
        ]
    )
}

public final class ColorSchemeRegistry: @unchecked Sendable {
    public static let shared = ColorSchemeRegistry()

    public let schemes: [TerminalColorScheme]
    private let schemesByName: [String: TerminalColorScheme]

    private init() {
        var loaded: [TerminalColorScheme] = []
        if let url = Bundle.module.url(forResource: "color_schemes", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([TerminalColorScheme].self, from: data) {
            loaded = decoded
        }
        if loaded.isEmpty {
            loaded = [.tabbyDefault, .tabbyDefaultLight]
        }
        self.schemes = loaded
        var map: [String: TerminalColorScheme] = [:]
        for s in loaded {
            map[s.name] = s
        }
        self.schemesByName = map
    }

    public func scheme(named name: String) -> TerminalColorScheme {
        schemesByName[name] ?? .tabbyDefault
    }

    public func search(_ query: String) -> [TerminalColorScheme] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return schemes }
        return schemes.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }
}
