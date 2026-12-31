import NestCore
import SwiftUI

/// A field that records a key combination while it is focused.
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    /// Why a combination can't be used, such as another folder having it. Nil when it can.
    let conflict: (Shortcut) -> String?

    var body: some View { Text(shortcut?.key ?? "None") }
}
