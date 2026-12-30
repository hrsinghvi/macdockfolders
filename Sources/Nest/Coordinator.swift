import AppKit
import NestCore
import Observation

/// The only place that changes folders, folder apps and the Dock together.
/// Bodies are filled in during integration; signatures are the contract.
@Observable
final class Coordinator {
    private(set) var folders: [Folder] = []

    func folder(_ id: UUID) -> Folder? { folders.first { $0.id == id } }

    @discardableResult
    func makeFolder(target: URL, dragged: URL) throws -> Folder { fatalError("integration") }
    @discardableResult
    func makeFolder(name: String, apps: [URL]) throws -> Folder { fatalError("integration") }
    func add(_ apps: [URL], to id: UUID) throws { fatalError("integration") }
    /// Returns the app to the Dock beside the folder. Dissolves the folder at one app left.
    func remove(_ app: AppRef, from id: UUID) throws { fatalError("integration") }
    func rename(_ id: UUID, to name: String) throws { fatalError("integration") }
    func move(in id: UUID, from: Int, to: Int) throws { fatalError("integration") }
    func restoreDock() throws { fatalError("integration") }
}
