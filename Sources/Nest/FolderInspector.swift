import NestCore
import SwiftUI

/// Every option of one folder.
struct FolderInspector: View {
    @Bindable var model: WindowModel
    let folder: Folder

    @AppStorage(AppLauncher.hidingKey) private var hidesByDefault = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        Form {
            Section {
                TextField("Name", text: name)
                    .focused($nameFocused)
                    .onSubmit(model.saveName)
                    .onExitCommand(perform: model.discardName)
                    // A new field, so text typed for one folder can't end up in the next.
                    .id(folder.id)
            }
            Section("Look") {
                tint
                Slider(value: option(\.strength), in: 0...1) {
                    Text("Glass")
                } minimumValueLabel: {
                    Text("Clear").font(.caption)
                } maximumValueLabel: {
                    Text("Frosted").font(.caption)
                }
            }
            Section("Icon") { IconOptions(icon: option(\.icon)) }
            Section("Popup") {
                LabeledContent("Grid") {
                    Picker("Grid", selection: option(\.grid)) {
                        ForEach(FolderStyle.grids, id: \.self) { Text("\($0)×\($0)") }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                LabeledContent("App icons") {
                    Picker("App icons", selection: option(\.iconSize)) {
                        ForEach(FolderStyle.IconSize.allCases, id: \.self) { size in
                            Text(size.rawValue.prefix(1).capitalized)
                                .accessibilityLabel(size.rawValue.capitalized)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Toggle("Show app names", isOn: option(\.showsNames))
            }
            .pickerStyle(.segmented)
            Section {
                Toggle(isOn: keptInDock) {
                    Text("Keep in Dock")
                    if folder.apps.isEmpty { Text("Add an app to the folder first.") }
                }
                .disabled(folder.apps.isEmpty)
                Toggle(isOn: hidesOpenApps) {
                    Text("Hide open apps")
                    Text(
                        """
                        Apps opened from this folder get no Dock icon of their own. They also \
                        have no menus at the top of the screen and are not in Command-Tab.
                        """)
                }
                LabeledContent("Shortcut") {
                    ShortcutRecorder(shortcut: option(\.shortcut), conflict: conflict)
                }
            }
            Section {
                Button("Open All") { AppLauncher.openAll(folder) }.disabled(folder.apps.isEmpty)
                Button("Delete Folder…", role: .destructive) { model.deleting = folder }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.naming, initial: true) {
            guard model.naming else { return }
            model.naming = false
            nameFocused = false
            Task {
                // The field may still be on its way into the window, and can't be focused before.
                for _ in 0..<20 where !nameFocused {
                    try? await Task.sleep(for: .milliseconds(25))
                    nameFocused = true
                    await Task.yield()
                }
            }
        }
        .onChange(of: nameFocused) { if !nameFocused { model.saveName() } }
    }

    private var tint: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                Swatch(name: "No tint", tint: nil, selection: option(\.tint))
                ForEach(Tint.presets, id: \.name) { preset in
                    Spacer(minLength: 2)
                    Swatch(name: preset.name, tint: preset.tint, selection: option(\.tint))
                }
            }
            ColorPicker("Custom tint", selection: customTint, supportsOpacity: false)
                .id(folder.id)
        }
    }

    // MARK: Bindings

    private func option<Value>(_ option: WritableKeyPath<FolderStyle, Value>) -> Binding<Value> {
        Binding {
            folder.style[keyPath: option]
        } set: { value in
            model.setStyle(option, to: value, of: folder.id)
        }
    }

    private var name: Binding<String> {
        Binding {
            model.name
        } set: { name in
            // A field that is only focused also reports its text.
            if name != model.name { model.typeName(name, of: folder.id) }
        }
    }

    private var customTint: Binding<Color> {
        Binding {
            folder.style.tint.map(Color.init) ?? .white
        } set: { color in
            guard let color = NSColor(color).usingColorSpace(.sRGB) else { return }
            let tint = Tint(
                red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
            model.setStyle(\.tint, to: tint, of: folder.id)
        }
    }

    private var keptInDock: Binding<Bool> {
        Binding {
            model.coordinator.docked.contains(folder.id)
        } set: { keep in
            model.keepInDock(keep, folder.id)
        }
    }

    private var hidesOpenApps: Binding<Bool> {
        Binding {
            folder.style.hidesOpenApps ?? hidesByDefault
        } set: { hides in
            model.setStyle(\.hidesOpenApps, to: hides, of: folder.id)
        }
    }

    private func conflict(_ shortcut: Shortcut) -> String? {
        if let reason = shortcut.takenByOthers { return reason }
        return model.coordinator.folders.first {
            $0.id != folder.id && $0.style.shortcut?.keyCode == shortcut.keyCode
                && $0.style.shortcut?.modifiers == shortcut.modifiers
        }.map { "“\($0.name)” already uses this shortcut." }
    }
}

private struct Swatch: View {
    let name: String
    let tint: Tint?
    @Binding var selection: Tint?

    var body: some View {
        let selected = selection == tint
        Button {
            selection = tint
        } label: {
            Circle()
                .fill(tint.map { AnyShapeStyle(Color($0)) } ?? AnyShapeStyle(.background))
                .overlay { Circle().strokeBorder(.primary.opacity(0.2)) }
                .overlay {
                    if tint == nil {
                        Image(systemName: "line.diagonal").foregroundStyle(.red)
                    }
                }
                .frame(width: 20, height: 20)
                .padding(3)
                .overlay {
                    if selected { Circle().strokeBorder(.tint, lineWidth: 2) }
                }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// App icons, an emoji or a symbol.
private struct IconOptions: View {
    @Binding var icon: FolderStyle.Icon

    private enum Kind { case apps, emoji, symbol }

    @State private var typed = ""
    @State private var search = ""
    @FocusState private var emojiFocused: Bool

    var body: some View {
        Picker("Show", selection: kind) {
            Text("Apps").tag(Kind.apps)
            Text("Emoji").tag(Kind.emoji)
            Text("Symbol").tag(Kind.symbol)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        switch icon {
        case .apps: EmptyView()
        case .emoji(let emoji):
            LabeledContent("Emoji") {
                TextField("Emoji", text: $typed)
                    .labelsHidden()
                    .focused($emojiFocused)
                    .multilineTextAlignment(.center)
                    .frame(width: 44)
                Button("Choose Emoji", systemImage: "face.smiling") {
                    emojiFocused = true
                    // Once the field has the cursor: the palette types into it.
                    DispatchQueue.main.async { NSApp.orderFrontCharacterPalette(nil) }
                }
                .labelStyle(.iconOnly)
                .help("Choose Emoji")
            }
            .onChange(of: emoji, initial: true) { typed = emoji }
            .onChange(of: typed) {
                // The new one, wherever the cursor was. Anything else is refused.
                let new = typed.last { $0.isEmoji && String($0) != emoji }.map(String.init)
                if let new { icon = .emoji(new) }
                if !typed.isEmpty || !emojiFocused { typed = new ?? emoji }
            }
            .onChange(of: emojiFocused) { if !emojiFocused { typed = emoji } }
        case .symbol(let current):
            TextField("Search symbols", text: $search, prompt: Text("Search symbols"))
                .labelsHidden()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 32), spacing: 4)], spacing: 4) {
                ForEach(Symbols.matching(search), id: \.name) { symbol in
                    symbolButton(symbol, selected: symbol.name == current)
                }
            }
        }
    }

    private func symbolButton(_ symbol: Symbols.Symbol, selected: Bool) -> some View {
        Button {
            icon = .symbol(symbol.name)
        } label: {
            Image(systemName: symbol.name)
                .font(.system(size: 15))
                .frame(width: 32, height: 32)
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(
                    selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary.opacity(0.5)),
                    in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(symbol.label)
        .accessibilityLabel(symbol.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var kind: Binding<Kind> {
        Binding {
            switch icon {
            case .apps: .apps
            case .emoji: .emoji
            case .symbol: .symbol
            }
        } set: { kind in
            guard kind != self.kind.wrappedValue else { return }
            icon =
                switch kind {
                case .apps: .apps
                case .emoji: .emoji("⭐️")
                case .symbol: .symbol("star.fill")
                }
        }
    }
}

extension Character {
    /// Digits and # count as emoji to Unicode, but only with a second scalar.
    nonisolated var isEmoji: Bool {
        guard let first = unicodeScalars.first?.properties else { return false }
        return first.isEmojiPresentation || (first.isEmoji && unicodeScalars.count > 1)
    }
}

/// Symbols that suit a folder.
enum Symbols {
    struct Symbol {
        let name: String
        /// What it is called, then more words to find it by.
        let words: String
        var label: String { words.components(separatedBy: ",")[0] }
    }

    static func matching(_ search: String) -> [Symbol] {
        let search = search.trimmingCharacters(in: .whitespaces)
        return search.isEmpty
            ? all
            : all.filter {
                $0.words.localizedStandardContains(search)
                    || $0.name.localizedStandardContains(search)
            }
    }

    static let all = [
        ("star.fill", "Star, favorite"),
        ("heart.fill", "Heart, health, love"),
        ("briefcase.fill", "Briefcase, work, office, business"),
        ("house.fill", "House, home"),
        ("graduationcap.fill", "Graduation cap, school, study, university"),
        ("book.fill", "Book, reading"),
        ("pencil", "Pencil, writing, notes"),
        ("doc.text.fill", "Document, text, file"),
        ("folder.fill", "Folder, files"),
        ("tray.fill", "Tray, inbox"),
        ("calendar", "Calendar, date, schedule"),
        ("clock.fill", "Clock, time"),
        ("checkmark.circle.fill", "Checkmark, tasks, done, to do"),
        ("envelope.fill", "Envelope, mail, email"),
        ("message.fill", "Message, chat"),
        ("phone.fill", "Phone, call"),
        ("video.fill", "Video, call, meeting"),
        ("person.2.fill", "People, social, friends, family"),
        ("globe", "Globe, web, internet, browser"),
        ("cloud.fill", "Cloud, storage, weather"),
        ("gamecontroller.fill", "Game controller, games, play"),
        ("music.note", "Music, audio, song"),
        ("headphones", "Headphones, audio, podcast"),
        ("play.rectangle.fill", "Player, video, streaming"),
        ("film.fill", "Film, movies"),
        ("tv.fill", "TV, shows"),
        ("camera.fill", "Camera, photo"),
        ("photo.fill", "Photo, picture, image"),
        ("paintbrush.fill", "Paintbrush, design, art, creative"),
        ("paintpalette.fill", "Palette, design, art, color"),
        ("hammer.fill", "Hammer, developer, build, tools"),
        ("wrench.and.screwdriver.fill", "Tools, utilities, settings"),
        ("terminal.fill", "Terminal, developer, code"),
        ("chevron.left.forwardslash.chevron.right", "Code, developer, programming"),
        ("gearshape.fill", "Gear, settings, system"),
        ("lock.fill", "Lock, security, password"),
        ("cart.fill", "Cart, shopping, store"),
        ("creditcard.fill", "Card, money, bank, payment"),
        ("chart.bar.fill", "Chart, finance, data, numbers"),
        ("airplane", "Airplane, travel, flight"),
        ("map.fill", "Map, travel, navigation"),
        ("fork.knife", "Fork and knife, food, cooking"),
        ("dumbbell.fill", "Dumbbell, fitness, sport"),
        ("leaf.fill", "Leaf, nature"),
        ("sparkles", "Sparkles, AI, magic"),
        ("bolt.fill", "Bolt, fast, energy"),
    ].map(Symbol.init)
}
