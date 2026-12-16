import AppKit
import UniformTypeIdentifiers

enum IconProvider {
    /// Finder menu display size (points). Keep this at 16 so rows stay standard height.
    static let menuSize = NSSize(width: 16, height: 16)
    /// Single bitmap sent over Finder XPC. 64px is sharp at 16pt without the old multi-rep stall.
    static let menuRasterPixels = 64
    static let rowSize = NSSize(width: 24, height: 24)

    private static let cache = NSCache<NSString, NSImage>()

    static func fileIcon(fileName: String, size: NSSize = menuSize) -> NSImage {
        let key = "file:\(fileName):\(Int(size.width)):\(menuRasterPixels)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        DebugLog.mark("IconProvider.fileIcon miss \(fileName)")

        let ext: String
        if fileName.hasPrefix("."), !fileName.dropFirst().contains(".") {
            ext = String(fileName.dropFirst())
        } else {
            ext = (fileName as NSString).pathExtension
        }

        let image: NSImage
        if let type = UTType(filenameExtension: ext), !ext.isEmpty {
            image = NSWorkspace.shared.icon(for: type)
        } else {
            image = NSWorkspace.shared.icon(for: .data)
        }
        let result = prepared(image, size: size, template: false)
        cache.setObject(result, forKey: key)
        return result
    }

    static func appIcon(for item: AppItem, size: NSSize = menuSize) -> NSImage {
        let key = cacheKey(for: item, size: size)
        if let cached = cache.object(forKey: key) { return cached }
        DebugLog.mark("IconProvider.appIcon miss \(item.name)")

        let source = workspaceAppIcon(for: item)
            ?? runningAppIcon(for: item)
            ?? diskIcon(for: item)
            ?? (AppLocator.isInstalled(item) ? NSWorkspace.shared.icon(for: .application) : nil)

        // Not cached under this app's key, so installing it later shows its icon.
        guard let source else { return symbol("app.dashed", size: size) }
        let result = prepared(source, size: size, template: false)
        persistToDisk(source, for: item)
        cache.setObject(result, forKey: key)
        return result
    }

    static func prefetchAppIcons(_ items: [AppItem]) {
        for item in items {
            _ = appIcon(for: item, size: rowSize)
        }
    }

    static func invalidateMemory() {
        cache.removeAllObjects()
    }

    private static func cacheKey(for item: AppItem, size: NSSize) -> NSString {
        "app:\(item.id):\(item.customPath ?? ""):\(Int(size.width)):v2" as NSString
    }

    /// Launch Services URL + `icon(forFile:)` is how Finder itself gets the artwork.
    private static func workspaceAppIcon(for item: AppItem) -> NSImage? {
        guard let url = AppLocator.url(for: item) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private static func runningAppIcon(for item: AppItem) -> NSImage? {
        for id in item.bundleIdentifiers {
            if let icon = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.icon {
                return icon
            }
        }
        return nil
    }

    private static let iconCacheVersion = "v2"

    private static var iconsDirectory: URL {
        SharedConfig.supportDirectory.appendingPathComponent("Icons", isDirectory: true)
    }

    private static func diskIconURL(for item: AppItem) -> URL {
        iconsDirectory.appendingPathComponent("\(item.id)-\(iconCacheVersion).png")
    }

    private static func diskIcon(for item: AppItem) -> NSImage? {
        let url = diskIconURL(for: item)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return NSImage(contentsOf: url)
    }

    private static func persistToDisk(_ icon: NSImage, for item: AppItem) {
        let url = diskIconURL(for: item)
        if FileManager.default.fileExists(atPath: url.path) { return }
        let png = flattened(icon, pointSize: NSSize(width: 64, height: 64), pixels: 128, template: false)
        guard let tiff = png.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:])
        else { return }
        do {
            try SharedConfig.ensureSupportDirectory()
            try FileManager.default.createDirectory(at: iconsDirectory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("MacRightClick: failed to cache icon for \(item.name): \(error.localizedDescription)")
        }
    }

    static func actionIcon(kind: ActionKind, size: NSSize = menuSize) -> NSImage {
        symbol(kind.symbolName, size: size)
    }

    static func scriptIcon(size: NSSize = menuSize) -> NSImage {
        symbol("terminal", size: size)
    }

    static func symbol(_ name: String, size: NSSize) -> NSImage {
        let key = "sym:\(name):\(Int(size.width)):\(menuRasterPixels)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let raw = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "questionmark.square", accessibilityDescription: nil)
            ?? NSImage()
        let configured = raw.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: size.height, weight: .regular)
        ) ?? raw
        let result = prepared(configured, size: size, template: true)
        cache.setObject(result, forKey: key)
        return result
    }

    /// Always rasterize. Changing `NSImage.size` on a workspace icon leaves
    /// Settings rows blank for apps that are not currently running.
    static func prepared(_ image: NSImage, size: NSSize, template: Bool) -> NSImage {
        let pixels = max(menuRasterPixels, Int(size.width.rounded(.up)) * 2)
        return flattened(image, pointSize: size, pixels: pixels, template: template)
    }

    static func scaledToFit(_ image: NSImage, in size: NSSize, template: Bool) -> NSImage {
        let source = image.size.width > 0 && image.size.height > 0 ? image.size : pixelSize(of: image)
        guard source.width > 0, source.height > 0 else {
            let copy = image.copy() as? NSImage ?? image
            copy.isTemplate = template
            return copy
        }
        let scale = min(size.width / source.width, size.height / source.height)
        let copy = image.copy() as? NSImage ?? image
        copy.size = NSSize(width: source.width * scale, height: source.height * scale)
        copy.isTemplate = template
        return copy
    }

    static func flattened(_ image: NSImage, pointSize: NSSize, pixels: Int, template: Bool) -> NSImage {
        let pixels = max(1, pixels)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            let copy = image.copy() as? NSImage ?? image
            copy.size = pointSize
            copy.isTemplate = template
            return copy
        }
        rep.size = pointSize
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSColor.clear.set()
        NSRect(origin: .zero, size: pointSize).fill()
        // Fit, never fill: SF Symbols are often not square and would stretch.
        let target = aspectFittedRect(of: image, in: pointSize)
        let draw = image.copy() as? NSImage ?? image
        draw.size = target.size
        draw.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        let out = NSImage(size: pointSize)
        out.addRepresentation(rep)
        out.isTemplate = template
        return out
    }

    static func aspectFittedRect(of image: NSImage, in pointSize: NSSize) -> NSRect {
        let source = image.size.width > 0 && image.size.height > 0 ? image.size : pixelSize(of: image)
        guard source.width > 0, source.height > 0 else {
            return NSRect(origin: .zero, size: pointSize)
        }
        let scale = min(pointSize.width / source.width, pointSize.height / source.height)
        let fitted = NSSize(width: source.width * scale, height: source.height * scale)
        return NSRect(
            x: (pointSize.width - fitted.width) / 2,
            y: (pointSize.height - fitted.height) / 2,
            width: fitted.width,
            height: fitted.height
        )
    }

    private static func pixelSize(of image: NSImage) -> NSSize {
        let best = image.representations.max(by: { $0.pixelsWide < $1.pixelsWide })
        if let best, best.pixelsWide > 0, best.pixelsHigh > 0 {
            return NSSize(width: best.pixelsWide, height: best.pixelsHigh)
        }
        return image.size
    }
}
