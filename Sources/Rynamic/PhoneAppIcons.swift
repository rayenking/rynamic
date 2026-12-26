import AppKit
import ScreenCaptureKit

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Icons for apps that aren't installed on this Mac (iPhone apps whose notifications come
/// through iPhone Mirroring). The icon is cut out of the native banner window once, then kept
/// on disk by app name. Works while the banner is hidden off screen (it captures the window).
enum PhoneAppIcons {
    private static var memory: [String: NSImage] = [:]
    private static var inFlight: Set<String> = []

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Rynamic/AppIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func file(_ name: String) -> URL {
        let safe = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }
        return folder.appendingPathComponent(String(safe) + ".png")
    }

    static func icon(for name: String) -> NSImage? {
        guard !name.isEmpty else { return nil }
        if let i = memory[name] { return i }
        if let i = NSImage(contentsOf: file(name)) { memory[name] = i; return i }
        return nil
    }

    /// Cut `iconRect` (screen coordinates) out of the banner's window (`windowFrame`, screen coordinates).
    static func capture(name: String, window: AXUIElement, windowFrame: CGRect, iconRect: CGRect,
                        done: @escaping (NSImage) -> Void) {
        guard !name.isEmpty, !inFlight.contains(name), icon(for: name) == nil,
              windowFrame.width > 0, iconRect.width >= 12 else { return }
        var wid: CGWindowID = 0
        guard _AXUIElementGetWindow(window, &wid) == .success, wid != 0 else {
            Log.once("nowindow-\(name)", "icon: no window id for \(name)")
            return
        }
        inFlight.insert(name)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        Task {
            defer { DispatchQueue.main.async { inFlight.remove(name) } }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard let w = content.windows.first(where: { $0.windowID == wid }) else {
                    Log.once("noshare-\(name)", "icon: window \(wid) not shareable")
                    return
                }
                let config = SCStreamConfiguration()
                config.width = Int(windowFrame.width * scale)
                config.height = Int(windowFrame.height * scale)
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                let shot = try await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: config)
                let px = CGFloat(shot.width) / windowFrame.width
                let rel = CGRect(x: (iconRect.minX - windowFrame.minX) * px, y: (iconRect.minY - windowFrame.minY) * px,
                                 width: iconRect.width * px, height: iconRect.height * px).integral
                guard let cut = shot.cropping(to: rel) else { return }
                if let png = NSBitmapImageRep(cgImage: cut).representation(using: .png, properties: [:]) {
                    try? png.write(to: file(name))
                }
                DispatchQueue.main.async {
                    let img = NSImage(cgImage: cut, size: iconRect.size)
                    memory[name] = img
                    Log.write("icon: captured \(name) \(Int(iconRect.width))pt")
                    done(img)
                }
            } catch {
                Log.once("capture-\(name)", "icon: capture failed for \(name): \(error.localizedDescription)")
            }
        }
    }
}
