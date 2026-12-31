import AppKit
import SwiftUI

/// The Dock icon of a folder: a glass tile holding its first four apps, an emoji or a symbol.
public enum FolderIcon {
    /// The icon at every size the Dock and Finder ask for.
    public static func image(apps: [URL], style: FolderStyle = FolderStyle()) -> NSImage {
        let image = NSImage(size: NSSize(width: 1024, height: 1024))
        for size in [1024, 512, 256, 128, 64, 32] {
            image.addRepresentations(render(apps: apps, style: style, size: size).representations)
        }
        return image
    }

    /// `size` is in pixels. The tile follows Apple's icon grid: 824 of 1024, centred.
    public static func render(
        apps: [URL], style: FolderStyle = FolderStyle(), size: Int
    ) -> NSImage {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        context.imageInterpolation = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
        let symbol = symbol(of: style.icon)
        drawTile(
            context.cgContext, pixel: 1024 / CGFloat(size), style: style, dimmed: symbol != nil)
        if let symbol {
            draw(symbol, in: context.cgContext)
        } else if case .emoji(let text) = style.icon, let emoji = text.first {
            draw(emoji, in: context.cgContext)
        } else {
            draw(apps)
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(bitmap)
        return image
    }

    /// Where dots go that mark open apps, in parts of the icon's size from its bottom left: on
    /// each app that shows, or one for all when the icon doesn't show apps.
    public static func dots(open: [Bool], style: FolderStyle) -> [CGRect] {
        let size: CGFloat = 104
        let corners =
            if style.icon == .apps {
                open.prefix(4).indices.filter { open[$0] }.map { index in
                    // The lower right corner of the app's own tile.
                    CGPoint(x: origin(index).x + 336, y: origin(index).y + 36)
                }
            } else {
                open.contains(true) ? [CGPoint(x: 880, y: 144)] : []
            }
        return corners.map {
            CGRect(
                x: ($0.x - size * 0.7) / 1024, y: ($0.y - size * 0.3) / 1024,
                width: size / 1024, height: size / 1024)
        }
    }

    private static func origin(_ index: Int) -> CGPoint {
        CGPoint(x: index % 2 == 0 ? 143 : 509, y: index < 2 ? 509 : 143)
    }

    private static func draw(_ apps: [URL]) {
        for (index, app) in apps.prefix(4).enumerated() {
            // App icons carry the same 100/1024 margin, so neighbours overlap to sit closer.
            let origin = origin(index)
            // Safari is a symlink; its own icon would carry an alias arrow.
            NSWorkspace.shared.icon(forFile: app.resolvingSymlinksInPath().path)
                .draw(in: CGRect(origin: origin, size: CGSize(width: 372, height: 372)))
        }
    }

    private static func draw(_ emoji: Character, in context: CGContext) {
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: String(emoji),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 520), .foregroundColor: NSColor.white,
                ]))
        // By what is drawn, not by the line it would stand on.
        context.textPosition = .zero
        let bounds = CTLineGetImageBounds(line, context)
        context.textPosition = CGPoint(x: 512 - bounds.midX, y: 512 - bounds.midY)
        CTLineDraw(line, context)
    }

    /// Nil when the icon isn't a symbol, or one this macOS doesn't have.
    private static func symbol(of icon: FolderStyle.Icon) -> NSImage? {
        guard case .symbol(let name) = icon else { return nil }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 400, weight: .semibold))
    }

    private static func draw(_ symbol: NSImage, in context: CGContext) {
        let scale = 500 / max(symbol.size.width, symbol.size.height)
        let size = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
        let rect = CGRect(
            x: 512 - size.width / 2, y: 512 - size.height / 2, width: size.width,
            height: size.height)
        // Shadows ignore the context's scale.
        let pixels = context.ctm.a
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -8 * pixels), blur: 28 * pixels,
            color: CGColor(gray: 0, alpha: 0.4))
        context.beginTransparencyLayer(in: rect.insetBy(dx: -60, dy: -60), auxiliaryInfo: nil)
        symbol.draw(in: rect)
        context.setBlendMode(.sourceIn)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect.insetBy(dx: -60, dy: -60))
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// See-through, so it only looks right as a custom icon (`NSWorkspace.setIcon`): macOS shrinks a
    /// translucent icon that comes from the bundle and puts it on a tile of its own.
    /// `dimmed` darkens a light tile, for something white on it.
    private static func drawTile(
        _ context: CGContext, pixel: CGFloat, style: FolderStyle, dimmed: Bool
    ) {
        let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
        let tile = Path(roundedRect: rect, cornerRadius: 212, style: .continuous).cgPath

        context.saveGState()
        context.addPath(tile)
        context.clip()
        let top = CGPoint(x: 512, y: 924)
        let bottom = CGPoint(x: 512, y: 100)
        let strength = style.strength
        if style.tint == nil, !dimmed {
            fill(
                context,
                [
                    glass(1, blend(strength, 0.12, 0.42, 0.97)),
                    glass(0.85, blend(strength, 0.05, 0.26, 0.93)),
                ], from: top, to: bottom)
        } else {
            let color = style.tint ?? Tint(red: 0.5, green: 0.53, blue: 0.58)
            let shade = dimmed ? dimming(color) : color
            fill(
                context,
                [
                    tinted(shade, light: 0.2, blend(strength, dimmed ? 0.5 : 0.3, 0.75, 0.98)),
                    tinted(shade, light: -0.08, blend(strength, dimmed ? 0.4 : 0.2, 0.65, 0.96)),
                ], from: top, to: bottom)
        }
        // Light caught by the rim: bright at two opposite corners, faint between them.
        context.addPath(tile)
        context.setLineWidth(2 * max(9, pixel))
        context.replacePathWithStrokedPath()
        context.clip()
        fill(
            context, [glass(1, 0.9), glass(1, 0.2), glass(1, 0.6)],
            from: CGPoint(x: 250, y: 924), to: CGPoint(x: 774, y: 100))
        context.restoreGState()
    }

    /// Through three values: at 0, at a half and at 1.
    private static func blend(
        _ strength: Double, _ clear: Double, _ middle: Double, _ frosted: Double
    ) -> Double {
        strength <= 0.5
            ? middle + (clear - middle) * (1 - strength * 2)
            : middle + (frosted - middle) * (strength * 2 - 1)
    }

    /// `light` mixes in white, or black when negative.
    private static func tinted(_ tint: Tint, light: Double, _ alpha: Double) -> CGColor {
        func part(_ value: Double) -> Double {
            value + ((light > 0 ? 1 : 0) - value) * abs(light)
        }
        return CGColor(
            srgbRed: part(tint.red), green: part(tint.green), blue: part(tint.blue), alpha: alpha)
    }

    /// Dark enough for white to stand out. A light tint gets richer first, so that yellow becomes
    /// amber and not olive.
    private static func dimming(_ tint: Tint) -> Tint {
        func brightness(_ tint: Tint) -> Double {
            0.2126 * tint.red + 0.7152 * tint.green + 0.0722 * tint.blue
        }
        let limit = 0.62
        let richness = 1 + max(0, brightness(tint) - limit) * 6
        let shade = Tint(
            red: pow(tint.red, richness), green: pow(tint.green, richness),
            blue: pow(tint.blue, richness))
        let scale = limit / max(brightness(shade), limit)
        return Tint(
            red: shade.red * scale, green: shade.green * scale, blue: shade.blue * scale)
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
