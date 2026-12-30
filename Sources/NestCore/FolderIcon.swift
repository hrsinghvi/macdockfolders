import AppKit
import SwiftUI

/// The Dock icon of a folder: a frosted glass tile holding its first four apps.
public enum FolderIcon {
    /// `size` is in pixels. The tile follows Apple's icon grid: 824 of 1024, centred.
    public static func render(apps: [URL], size: Int) -> NSImage {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        context.imageInterpolation = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
        drawTile(context.cgContext, pixel: 1024 / CGFloat(size))
        for (index, app) in apps.prefix(4).enumerated() {
            // App icons carry the same 100/1024 margin, so neighbours overlap to sit closer.
            let origin = CGPoint(x: index % 2 == 0 ? 143 : 509, y: index < 2 ? 509 : 143)
            // Safari is a symlink; its own icon would carry an alias arrow.
            NSWorkspace.shared.icon(forFile: app.resolvingSymlinksInPath().path)
                .draw(in: CGRect(origin: origin, size: CGSize(width: 372, height: 372)))
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(bitmap)
        return image
    }

    /// Frosted glass, but opaque: macOS shrinks any app icon with a translucent tile and puts it on
    /// a tile of its own.
    private static func drawTile(_ context: CGContext, pixel: CGFloat) {
        let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
        let tile = Path(roundedRect: rect, cornerRadius: 212, style: .continuous).cgPath

        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -10 / pixel), blur: 24 / pixel,
            color: CGColor(gray: 0, alpha: 0.3))
        context.setFillColor(glass(0.7))
        context.addPath(tile)
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(tile)
        context.clip()
        let top = CGPoint(x: 512, y: 924)
        let bottom = CGPoint(x: 512, y: 100)
        fill(context, [glass(0.86), glass(0.62)], from: top, to: bottom)
        // Light caught by the rim: bright at two opposite corners, faint between them.
        context.addPath(tile)
        context.setLineWidth(2 * max(9, pixel))
        context.replacePathWithStrokedPath()
        context.clip()
        fill(
            context, [glass(1, 0.95), glass(1, 0.3), glass(1, 0.7)],
            from: CGPoint(x: 250, y: 924), to: CGPoint(x: 774, y: 100))
        context.restoreGState()
    }

    /// A slightly cool grey.
    private static func glass(_ white: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: white * 0.97, green: white * 0.985, blue: white, alpha: alpha)
    }

    private static func fill(
        _ context: CGContext, _ colors: [CGColor], from start: CGPoint, to end: CGPoint
    ) {
        let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)!
        context.drawLinearGradient(
            gradient, start: start, end: end,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}
