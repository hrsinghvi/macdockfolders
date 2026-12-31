import Foundation
import SwiftUI

/// Ready-made folders for the apps in the Dock. Changes nothing until one is accepted.
struct SuggestionsView: View {
    let coordinator: Coordinator
    /// Called with a folder that was just made.
    let onCreate: (UUID) -> Void

    var body: some View { Text("Suggested") }
}
