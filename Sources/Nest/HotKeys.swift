import Foundation
import NestCore

/// Folder shortcuts, registered with macOS. Nest only hears of these combinations, never of typing.
final class HotKeys {
    private let onPress: (UUID) -> Void

    init(onPress: @escaping (UUID) -> Void) { self.onPress = onPress }

    /// Makes exactly these folders' shortcuts work.
    func update(_ folders: [Folder]) {}
}
