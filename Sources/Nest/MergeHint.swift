import AppKit
import NestCore
import SwiftUI

/// The folder that forms under the pointer once letting go would merge, as on iPhone.
/// Sits above the Dock and below the icon being dragged.
final class MergeHint {
    private var panel: NSPanel?
    private var shownFor: URL?

    func show(_ target: DockItem?, with dragged: URL) {
        guard let target else { return hide() }
        guard shownFor != target.url else { return }
        hide()
        shownFor = target.url

        // Dock items are taller than their icon, with the blank part on top.
        let side = target.frame.width
        let icon = CGRect(
            x: target.frame.minX, y: target.frame.minY, width: side, height: side)
        let isFolder = target.url.path.hasPrefix(NestPaths.folderApps.path)
        let image =
            isFolder
            ? NSWorkspace.shared.icon(forFile: target.url.path)
            : FolderIcon.render(apps: [target.url, dragged], size: 512)

        let panel = NSPanel(
            contentRect: icon.insetBy(dx: -side * 0.3, dy: -side * 0.3),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: Bubble(image: image, side: side))
        panel.orderFrontRegardless()
        self.panel = panel
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    func hide() {
        shownFor = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private struct Bubble: View {
        let image: NSImage
        let side: CGFloat
        @State private var grown = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            Image(nsImage: image)
                .resizable()
                .frame(width: side, height: side)
                .scaleEffect(grown || reduceMotion ? 1.3 : 0.8)
                .opacity(grown ? 1 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear {
                    withAnimation(.spring(duration: 0.3, bounce: 0.35)) { grown = true }
                }
        }
    }
}
