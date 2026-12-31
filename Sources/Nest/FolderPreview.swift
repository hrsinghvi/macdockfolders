import NestCore
import SwiftUI

/// The folder as it looks in the Dock: the open popup above its icon. Takes apps from Finder.
struct FolderPreview: View {
    let model: WindowModel
    let folder: Folder

    @State private var isTargeted = false
    /// At full size; a small window shows it smaller.
    @State private var size = CGSize.zero
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { space in
            let fit = min(
                space.size.width / max(size.width, 1), space.size.height / max(size.height, 1))
            // Never 0, which AppKit can't undo: the first layout may have no room at all.
            let scale = min(max(fit, 0.1), 1)
            contents
                .fixedSize()
                .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
                .scaleEffect(scale)
                .frame(width: space.size.width, height: space.size.height)
        }
        .background { glow.ignoresSafeArea() }
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(.tint, lineWidth: 3)
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let apps = urls.filter { $0.pathExtension == "app" }
            model.add(apps, to: folder.id)
            return !apps.isEmpty
        } isTargeted: {
            isTargeted = $0
        }
    }

    private var contents: some View {
        VStack(spacing: 14) {
            PopupPreview(
                folder: folder,
                onMove: { model.move(in: folder.id, from: $0, to: $1) },
                onRemove: { model.remove($0, from: folder.id) },
                onDragOut: { model.dragOut($0, of: folder.id, finished: $1) })
            FolderImage(folder: folder, size: 112)
                .padding(6)
                .glassEffect(.clear, in: .rect(cornerRadius: 34))
                .draggableToDock(folder, coordinator: model.coordinator)
                .help(folder.apps.isEmpty ? "" : "Drag into the Dock")
            if folder.apps.isEmpty {
                Button("Add Apps") { model.addingApps = true }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .padding(.top, 4)
            }
        }
        .padding(24)
    }

    private var glow: some View {
        let color = folder.style.tint.map(Color.init) ?? .gray
        return RadialGradient(
            colors: [color.opacity(colorScheme == .dark ? 0.4 : 0.45), color.opacity(0.06)],
            center: .center, startRadius: 0, endRadius: 460
        )
        .animation(.smooth(duration: 0.2), value: folder.style.tint)
    }
}

extension Color {
    init(_ tint: Tint) { self.init(red: tint.red, green: tint.green, blue: tint.blue) }
}
