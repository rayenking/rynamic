import AppKit
import SwiftUI

/// Island color mode: opposite of the system, follow the system, or custom (stored hex).
enum IslandColors {
    static let modeKey = "colorMode"          // "reverse" | "system" | "custom"
    static let customKey = "customColor"      // "#RRGGBB"
    static let savedKey = "savedColors"       // "#RRGGBB,#RRGGBB,..."
    static let defaultCustom = "#5E5CE6"

    // Santoryu: ink green, ivory text, moss accent (with gold and burgundy in code).
    // Santoryu Light: the same palette on washi paper, with a deeper moss for contrast.
    static func isSantoryu(_ mode: String) -> Bool { mode == "santoryu" || mode == "santoryu-light" }
    private static var light: Bool { UserDefaults.standard.string(forKey: modeKey) == "santoryu-light" }
    static var santoryuBase: Color { Color(hex: light ? "#EEEAE1" : "#101812") }
    static var santoryuPanel: Color { Color(hex: light ? "#E1DCCD" : "#1B2920") }
    static var santoryuText: Color { Color(hex: light ? "#19231B" : "#F2F0E8") }
    static var santoryuAccent: Color { Color(hex: light ? "#4F7A42" : "#80B96A") }

    /// The theme's accent color, when the island theme has one (Santoryu).
    static var accent: Color? {
        isSantoryu(UserDefaults.standard.string(forKey: modeKey) ?? "") ? santoryuAccent : nil
    }

    static func background(mode: String, custom: String, dark: Bool) -> Color {
        switch mode {
        case "santoryu": return Color(hex: "#101812")
        case "santoryu-light": return Color(hex: "#EEEAE1")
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
