import NestCore
import SwiftUI

/// The folder's open popup, drawn in a window by the same views as the real one.
struct PopupPreview: View {
    let folder: Folder
    /// `to` is the app's index after the move.
    let onMove: (_ from: Int, _ to: Int) -> Void
    let onRemove: (AppRef) -> Void
    let onDragOut: (AppRef, _ finished: @escaping ((any Error)?) -> Void) -> Bool

    var body: some View {
        // Another folder starts over on its first page.
        LivePopup(preview: self).id(folder.id)
    }
}

private struct LivePopup: View {
    let preview: PopupPreview
    @State private var source: Source
    @State private var model: PopupModel

    /// What the model reads, so that it stays the same one while the folder changes.
    @Observable final class Source {
        var preview: PopupPreview

        init(_ preview: PopupPreview) { self.preview = preview }
    }

    init(preview: PopupPreview) {
        self.preview = preview
        let source = Source(preview)
        _source = State(initialValue: source)
        _model = State(
            initialValue: PopupModel(
                load: { source.preview.folder },
                actions: .init(
                    launch: { _ in },
                    remove: { source.preview.onRemove($0) },
                    rename: { _ in },
                    move: { source.preview.onMove($0, $1) },
                    dragOut: { app, _, finished in source.preview.onDragOut(app, finished) },
                    close: {})))
    }

    var body: some View {
        let size = model.frame.size
        PopupView(model: model)
            .frame(width: size.width, height: size.height)
            .onChange(of: preview.folder) { source.preview = preview }
    }
}
