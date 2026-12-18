import AppKit
import ImageIO
import UniformTypeIdentifiers

/// The picture macOS draws on one screen's desktop, drawn the same way, for
/// Show desktop's cover (DesktopCover). Only a still picture qualifies: a
/// dynamic or moving wallpaper would turn still under the cover, so it gets
/// no cover (his ask, 18 Dec: "cant we just have a thing that checks if it's
/// a dynamic wallpaper and only do it if it's not then?").
/// Kept free of the rest of Desk, so a test can draw it to a file.
struct Wallpaper {
    let image: CGImage
    let scaling: NSImageScaling
    let clipping: Bool
    let fill: NSColor
    /// The screen's pixels per point (Centre draws one picture pixel per screen pixel).
    let screenScale: CGFloat

    /// A screen's wallpaper, or why there is none to draw.
    static func load(for screen: NSScreen) -> (wallpaper: Wallpaper?, why: String) {
        let ws = NSWorkspace.shared
        return load(url: ws.desktopImageURL(for: screen), options: ws.desktopImageOptions(for: screen) ?? [:],
                    size: screen.frame.size, scale: screen.backingScaleFactor)
    }

    static func load(url: URL?, options: [NSWorkspace.DesktopImageOptionKey: Any], size: CGSize, scale: CGFloat) -> (wallpaper: Wallpaper?, why: String) {
        guard let url else { return (nil, "no wallpaper file") }
        if let why = movingReason(url) { return (nil, why) }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return (nil, "unreadable \(url.lastPathComponent)") }
        let scaling = NSImageScaling(rawValue: (options[.imageScaling] as? NSNumber)?.uintValue ?? NSImageScaling.scaleProportionallyUpOrDown.rawValue) ?? .scaleProportionallyUpOrDown
        let clipping = (options[.allowClipping] as? NSNumber)?.boolValue ?? true
        let fill = (options[.fillColor] as? NSColor) ?? .black
        // Decoded with its orientation (a phone photo is stored on its side)
        // and no bigger than the screen needs.
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        var w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        var h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        if let o = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue, o >= 5 { swap(&w, &h) }
        guard w > 0, h > 0 else { return (nil, "unreadable \(url.lastPathComponent) (no size)") }
        let need = needScale(CGSize(width: w, height: h), screen: CGSize(width: size.width * scale, height: size.height * scale), scaling: scaling, clipping: clipping)
        let longest = max(w, h) * min(1, need)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(longest.rounded(.up)),
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return (nil, "unreadable \(url.lastPathComponent) (no picture)")
        }
        return (Wallpaper(image: img, scaling: scaling, clipping: clipping, fill: fill, screenScale: scale), "still \(url.lastPathComponent)")
    }

    /// Why a wallpaper file is not one still picture, or nil when it is:
    /// a missing or unreadable file, a moving one (.madesktop), anything
    /// not a picture, a file with several pictures (a dynamic .heic), or a
    /// .heic with Apple's dynamic desktop data (sun position, light/dark).
    /// Folders macOS guards with a permission prompt.
    static func guardedPlace(_ url: URL) -> String? {
        let path = url.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for (folder, label) in [("Desktop", "Desktop"), ("Documents", "Documents"), ("Downloads", "Downloads"), ("Library/Mobile Documents", "iCloud Drive"), ("Library/CloudStorage", "a cloud drive")] {
            if path == home + "/" + folder || path.hasPrefix(home + "/" + folder + "/") { return label }
        }
        if path.hasPrefix("/Volumes/") { return "another volume" }
        return nil
    }

    static func movingReason(_ url: URL) -> String? {
        let name = url.lastPathComponent
        guard url.isFileURL else { return "not a file (\(url.scheme ?? "?"))" }
        let ext = url.pathExtension.lowercased()
        if ext == "madesktop" { return "moving wallpaper \(name)" }
        // Never a permission prompt (his rule, 18 Dec: "if it has to ask, then
        // it also shouldnt do it"): a wallpaper kept where macOS asks before
        // an app may read (Desktop, Documents, Downloads, iCloud Drive, another
        // volume) is not touched, not even to see whether it is there.
        if let place = guardedPlace(url) { return "kept in \(place), not read (macOS would ask)" }
        guard FileManager.default.fileExists(atPath: url.path) else { return "missing file \(name)" }
        if let t = UTType(filenameExtension: ext), !t.conforms(to: .image) { return "not a picture \(name)" }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(src) else { return "unreadable \(name)" }
        if let t = UTType(type as String), !t.conforms(to: .image) { return "not a picture \(name)" }
        let n = CGImageSourceGetCount(src)
        if n == 0 { return "unreadable \(name)" }
        if n > 1 { return "dynamic wallpaper \(name) (\(n) pictures)" }
        if let meta = CGImageSourceCopyMetadataAtIndex(src, 0, nil),
           let tags = CGImageMetadataCopyTags(meta) as? [CGImageMetadataTag] {
            for tag in tags {
                let prefix = (CGImageMetadataTagCopyPrefix(tag) as String?) ?? ""
                let ns = (CGImageMetadataTagCopyNamespace(tag) as String?) ?? ""
                let key = (CGImageMetadataTagCopyName(tag) as String?) ?? ""
                if prefix == "apple_desktop" || ns == "http://ns.apple.com/namespace/1.0/" && ["solar", "h24", "apr"].contains(key) {
                    return "dynamic wallpaper \(name) (\(prefix):\(key))"
                }
            }
        }
        return nil
    }

    /// How much the picture's pixels are scaled to the screen's pixels.
    static func needScale(_ img: CGSize, screen: CGSize, scaling: NSImageScaling, clipping: Bool) -> Double {
        let kx = screen.width / img.width, ky = screen.height / img.height
        switch scaling {
        case .scaleProportionallyUpOrDown: return clipping ? max(kx, ky) : min(kx, ky)
        case .scaleProportionallyDown: return min(1, min(kx, ky))
        case .scaleAxesIndependently: return max(kx, ky)
        default: return 1
        }
    }

    /// Where the picture goes in a screen of this size (points, bottom-left
    /// origin), centred: Fill Screen = proportional with clipping, Fit to
    /// Screen = proportional without, Stretch = both axes, Centre = as is.
    func rect(in size: CGSize) -> CGRect {
        let iw = Double(image.width), ih = Double(image.height)
        let px = CGSize(width: size.width * screenScale, height: size.height * screenScale)
        if scaling == .scaleAxesIndependently { return CGRect(origin: .zero, size: size) }
        let k = Self.needScale(CGSize(width: iw, height: ih), screen: px, scaling: scaling, clipping: clipping) / screenScale
        let w = iw * k, h = ih * k
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// Drawn into a context whose units are the screen's points.
    func draw(in ctx: CGContext, size: CGSize) {
        ctx.setFillColor((fill.usingColorSpace(.sRGB) ?? fill).cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: rect(in: size))
    }

    /// Testing: the cover's picture for a screen of this size, as a PNG.
    func png(size: CGSize) -> Data? {
        let w = Int(size.width * screenScale), h = Int(size.height * screenScale)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: screenScale, y: screenScale)
        draw(in: ctx, size: size)
        guard let out = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])
    }
}
