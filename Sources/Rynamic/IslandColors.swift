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

    /// The app's "good / done / connected" green: the theme's accent (Santoryu moss),
    /// otherwise a soft sage that reads on light and dark backgrounds.
    static var green: Color { accent ?? Color(hex: "#6FAE6A") }

    /// Quran highlight color: the theme's accent (Santoryu moss), otherwise a soft sage green,
    /// deeper on light islands so it stays readable. `fg` is the island's text color.
    static func quranAccent(fg: Color) -> Color {
        if let accent { return accent }
        let dark = (NSColor(fg).usingColorSpace(.sRGB)?.brightnessComponent ?? 1) < 0.5
        return Color(hex: dark ? "#4F7A42" : "#8CC084")
    }

    /// A status color (system green, red, yellow, blue, orange) in the island's theme:
    /// Santoryu's palette, or a deeper shade on light islands so it stays readable.
    static func themed(_ c: Color, on bg: Color) -> Color {
        guard let rgb = NSColor(c).usingColorSpace(.sRGB) else { return c }
        let hex = String(format: "#%02X%02X%02X", Int(round(rgb.redComponent * 255)),
                         Int(round(rgb.greenComponent * 255)), Int(round(rgb.blueComponent * 255)))
        let lightBG = foreground(for: bg) == .black
        let mode = UserDefaults.standard.string(forKey: modeKey) ?? ""
        if isSantoryu(mode) {
            let light = mode == "santoryu-light"
            switch hex {
            case "#30D158": return santoryuAccent
            case "#FF453A": return Color(hex: light ? "#8E3B45" : "#C96A72")
            case "#FFD60A", "#FF9F0A": return Color(hex: light ? "#98712D" : "#C7A45B")
            case "#0A84FF": return Color(hex: light ? "#285F8A" : "#97C7E0")
            default: return c
            }
        }
        guard lightBG else { return c }
        switch hex {
        case "#30D158": return Color(hex: "#248A3D")
        case "#FF453A": return Color(hex: "#D70015")
        case "#FFD60A": return Color(hex: "#A05A00")
        case "#FF9F0A": return Color(hex: "#C93400")
        case "#0A84FF": return Color(hex: "#0040DD")
        default: return c
        }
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
