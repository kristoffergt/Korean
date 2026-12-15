import AppKit
import SwiftUI

// The iPhone app's widget views (ios/Shared, linked into this target as
// Shared/) are written against UIKit. These few names let them build for
// the Mac unchanged: the colours follow the Mac's light or dark appearance.

typealias UIColor = NSColor
typealias UIFont = NSFont
typealias UIImage = NSImage

/// What a UIColor's dynamic provider is asked (only the light/dark style).
struct MacTraits {
    enum Style { case light, dark }
    var userInterfaceStyle: Style
}

extension NSColor {
    convenience init(dynamicProvider: @escaping (MacTraits) -> NSColor) {
        self.init(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua, .vibrantDark, .vibrantLight])
            return dynamicProvider(MacTraits(userInterfaceStyle: dark == .darkAqua || dark == .vibrantDark ? .dark : .light))
        }
    }
}

extension NSImage {
    /// The trip cover's copy for the iPhone's widgets (never used on a Mac:
    /// there is no App Group here).
    func jpegData(compressionQuality: CGFloat) -> Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: compressionQuality])
    }
}

final class UIGraphicsImageRendererFormat {
    var scale: CGFloat = 1
    var opaque = false
    static func `default`() -> UIGraphicsImageRendererFormat { UIGraphicsImageRendererFormat() }
}

final class UIGraphicsImageRenderer {
    let size: CGSize
    init(size: CGSize, format: UIGraphicsImageRendererFormat) { self.size = size }
    func image(_ draw: (Any?) -> Void) -> NSImage {
        let img = NSImage(size: size)
        img.lockFocus()
        draw(nil)
        img.unlockFocus()
        return img
    }
}

extension Image {
    init(uiImage: NSImage) { self.init(nsImage: uiImage) }
}
