import AppKit
import Testing

@testable import NestCore

private let apps = ["Calculator", "Maps", "Music", "Notes"].map {
    URL(filePath: "/System/Applications/\($0).app")
}

private func style(
    tint: Tint? = nil, strength: Double = 0.5, icon: FolderStyle.Icon = .apps
) -> FolderStyle {
    var style = FolderStyle()
    (style.tint, style.strength, style.icon) = (tint, strength, icon)
    return style
}

@MainActor private func bitmap(
    _ style: FolderStyle, apps: [URL] = apps
) throws -> NSBitmapImageRep {
    try #require(
        FolderIcon.render(apps: apps, style: style, size: 128).representations.first
            as? NSBitmapImageRep)
}

@MainActor private func pixels(_ style: FolderStyle, apps: [URL] = apps) throws -> Data {
    try #require(try bitmap(style, apps: apps).tiffRepresentation)
}

/// The glass from before folders had a style: from 42% at the top to 26% at the bottom.
@MainActor @Test func defaultGlassIsUnchanged() throws {
    let tile = try bitmap(FolderStyle(), apps: [])
    for (y, alpha) in [(20, 0.408), (64, 0.34), (108, 0.272)] {
        let color = try #require(tile.colorAt(x: 64, y: y))
        #expect(abs(color.alphaComponent - alpha) < 0.01, "at \(y)")
    }
    #expect(tile.colorAt(x: 2, y: 2)?.alphaComponent == 0)
}

@MainActor @Test func strengthGoesFromClearToFrosted() throws {
    for tint in [nil, Tint.presets[5].tint] {
        let alphas = try [0, 0.25, 0.5, 0.75, 1].map {
            try #require(
                try bitmap(style(tint: tint, strength: $0), apps: []).colorAt(x: 64, y: 64)
            ).alphaComponent
        }
        #expect(alphas == alphas.sorted() && Set(alphas).count == alphas.count)
        #expect(alphas[0] < 0.3 && alphas[4] > 0.9)
    }
}

@MainActor @Test func tintColorsTheGlass() throws {
    let blue = style(tint: Tint.presets[5].tint)
    #expect(try pixels(blue) != pixels(FolderStyle()))
    let color = try #require(try bitmap(blue, apps: []).colorAt(x: 64, y: 64))
    #expect(color.blueComponent > color.redComponent + 0.3)
}

@MainActor @Test func emojiAndSymbolsReplaceTheApps() throws {
    let plain = try pixels(FolderStyle())
    for icon in [FolderStyle.Icon.emoji("🎮"), .symbol("star.fill")] {
        #expect(try pixels(style(icon: icon)) != plain)
        #expect(try pixels(style(icon: icon)) == pixels(style(icon: icon), apps: []))
    }
    let center = try #require(
        try bitmap(style(tint: Tint.presets[2].tint, icon: .symbol("star.fill")))
            .colorAt(x: 64, y: 64))
    #expect(center.redComponent > 0.95 && center.blueComponent > 0.95)
}

@MainActor @Test func iconsThatCannotBeDrawnFallBackToTheApps() throws {
    let plain = try pixels(FolderStyle())
    #expect(try pixels(style(icon: .symbol("no.such.symbol"))) == plain)
    #expect(try pixels(style(icon: .emoji(""))) == plain)
}

@Test func dotsMarkOpenAppsThatShow() {
    let dots = FolderIcon.dots(open: [true, false, false, true, true], style: FolderStyle())
    #expect(dots.count == 2)
    #expect(dots[0].midX < 0.5 && dots[0].midY > 0.5)
    #expect(dots[1].midX > 0.5 && dots[1].midY < 0.5)
    // An emoji shows no apps, so one dot stands for all of them.
    #expect(FolderIcon.dots(open: [false, true, true], style: style(icon: .emoji("🐣"))).count == 1)
    #expect(FolderIcon.dots(open: [false], style: style(icon: .emoji("🐣"))).isEmpty)
}
