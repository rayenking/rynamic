import AppKit
import SwiftUI

/// Island color mode: opposite of the system, follow the system, or custom (stored hex).
enum IslandColors {
    static let modeKey = "colorMode"          // "reverse" | "system" | "custom"
    static let customKey = "customColor"      // "#RRGGBB"
    static let savedKey = "savedColors"       // "#RRGGBB,#RRGGBB,..."
    static let defaultCustom = "#5E5CE6"

    static func background(mode: String, custom: String, dark: Bool) -> Color {
        switch mode {
        case "system": return dark ? Color(hex: "#1C1C1E") : Color(hex: "#F5F5F7")
        case "custom": return Color(hex: custom)
        default:       return dark ? .white : .black   // reverse
        }
    }

    /// Black / white text picked from how light the background is.
    static func foreground(for bg: Color) -> Color {
        let c = NSColor(bg).usingColorSpace(.sRGB) ?? .black
        let lum = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        return lum > 0.6 ? .black : .white
    }

    static func saved(_ raw: String) -> [String] {
        raw.split(separator: ",").map(String.init).filter { $0.hasPrefix("#") }
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x5E5CE6
        self.init(.sRGB,
                  red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }

    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .black
        return String(format: "#%02X%02X%02X",
                      Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)),
                      Int(round(c.blueComponent * 255)))
    }
}
