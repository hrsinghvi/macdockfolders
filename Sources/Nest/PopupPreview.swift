import NestCore
import SwiftUI

/// The folder's open popup, drawn in a window by the same views as the real one.
struct PopupPreview: View {
    let folder: Folder
    /// `to` is the app's index after the move.
    let onMove: (_ from: Int, _ to: Int) -> Void
    let onRemove: (AppRef) -> Void

    var body: some View { Text(folder.name) }
}
