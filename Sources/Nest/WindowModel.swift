import AppKit
import NestCore
import Observation

/// What Nest's window shows and does. Style changes show at once but are saved a moment later,
/// because saving rebuilds the folder app, which is too slow to do while a slider moves.
@Observable
final class WindowModel {
    enum Item: Hashable {
        case folder(UUID)
        case suggestions
    }

    @ObservationIgnored let coordinator: Coordinator
    @ObservationIgnored private let session: DockSession

    var selection: Item? { didSet { if selection != oldValue { flush() } } }
    var showsInspector = true
    /// Asks the inspector to put the cursor in the name.
    var naming = false
    var addingApps = false
    /// The folder the user is asked about.
    var deleting: Folder?
    var error: String?

    /// Only the options that changed, so saving never undoes a change made elsewhere.
    private var styleEdits: [PartialKeyPath<FolderStyle>: (inout FolderStyle) -> Void] = [:]
    /// The name while it is being typed.
    private var typedName: String?
    /// The typed name while it is being saved, which runs the run loop.
    private var savingName: String?
    /// The folder the three above belong to.
    @ObservationIgnored private var editing: UUID?
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(coordinator: Coordinator, session: DockSession) {
        self.coordinator = coordinator
        self.session = session
        selectFallback()
    }

    // MARK: Contents

    /// The selected folder, with changes that are not saved yet.
    var folder: Folder? {
        guard case .folder(let id) = selection, var folder = coordinator.folder(id) else {
            return nil
        }
        if editing == id { for edit in styleEdits.values { edit(&folder.style) } }
        return folder
    }

    var name: String {
        guard let folder else { return "" }
        return (editing == folder.id ? typedName ?? savingName : nil) ?? folder.name
    }

    /// The folder in the sidebar, which keeps its saved name while a new one is typed.
    func current(_ folder: Folder) -> Folder {
        selection == .folder(folder.id) ? self.folder ?? folder : folder
    }

    /// Keeps something selected when the folder went away, for example in the popup.
    func selectFallback() {
        if case .folder(let id) = selection, coordinator.folder(id) != nil { return }
        if selection == .suggestions { return }
        selection = coordinator.folders.first.map { .folder($0.id) }
    }

    // MARK: Changes that wait

    /// Ignored unless the folder is selected: controls that are going away may still report.
    func setStyle<Value>(
        _ option: WritableKeyPath<FolderStyle, Value>, to value: Value, of id: UUID
    ) {
        guard selection == .folder(id) else { return }
        editing = id
        styleEdits[option] = { $0[keyPath: option] = value }
        saving?.cancel()
        saving = Task {
            // Not while a slider is held still either: saving would make it stutter.
            repeat {
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            } while NSEvent.pressedMouseButtons != 0
            saveStyle()
        }
    }

    func typeName(_ name: String, of id: UUID) {
        guard selection == .folder(id) else { return }
        editing = id
        typedName = name
    }

    func discardName() { typedName = nil }

    /// An empty name keeps the old one.
    func saveName() {
        guard let typedName else { return }
        self.typedName = nil
        let name = typedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let editing, !name.isEmpty else { return }
        savingName = name
        defer { savingName = nil }
        edit(editing, "Couldn't rename the folder.") {
            try coordinator.rename(editing, to: name)
        }
    }

    private func saveStyle() {
        saving?.cancel()
        saving = nil
        guard !styleEdits.isEmpty, let editing else { return }
        let edits = styleEdits
        styleEdits = [:]
        guard var style = coordinator.folder(editing)?.style else { return }
        for edit in edits.values { edit(&style) }
        edit(editing, "Couldn't save the folder's look.") {
            try coordinator.setStyle(style, of: editing)
        }
    }

    /// Saves everything that is waiting.
    func flush() {
        saveStyle()
        saveName()
    }

    /// Call as the window starts and stops being used.
    func setInUse(_ inUse: Bool) {
        guard session.windowInUse != inUse else { return }
        if inUse { coordinator.checkDock() } else { flush() }
        session.windowInUse = inUse
    }

    // MARK: Changes that are saved at once

    func newFolder() {
        flush()
        do {
            select(try coordinator.makeEmptyFolder().id)
            startNaming()
        } catch {
            self.error = failureMessage("Couldn't make a folder.", error)
        }
    }

    func select(_ id: UUID) { selection = .folder(id) }

    func startNaming() {
        showsInspector = true
        naming = true
    }

    func add(_ apps: [URL], to id: UUID) {
        guard let before = coordinator.folder(id) else { return }
        edit(id, "Couldn't add the apps.") {
            try coordinator.add(apps, to: id)
            // Folders are kept in the Dock by default; an empty one couldn't be yet.
            if before.apps.isEmpty, coordinator.folder(id)?.apps.isEmpty == false {
                try coordinator.addToDock(id, promptly: false)
            }
        }
    }

    func remove(_ app: AppRef, from id: UUID) {
        edit(id, "Couldn't remove \(app.name).") {
            try coordinator.remove(app, from: id, dissolving: false)
        }
    }

    func dragOut(
        _ app: AppRef, of id: UUID, finished: @escaping ((any Error)?) -> Void
    ) -> Bool {
        flush()
        return session.dragOut(app, of: id, dissolving: false, finished: finished)
    }

    func move(in id: UUID, from: Int, to: Int) {
        edit(id, "Couldn't move the app.") { try coordinator.move(in: id, from: from, to: to) }
    }

    func keepInDock(_ keep: Bool, _ id: UUID) {
        flush()
        edit(id, "Couldn't change the Dock.") {
            if keep { try coordinator.addToDock(id) } else { try coordinator.removeFromDock(id) }
        }
    }

    func delete(_ id: UUID) {
        let index = coordinator.folders.firstIndex { $0.id == id } ?? 0
        edit(id, "Couldn't delete the folder.") { try coordinator.delete(id) }
        guard coordinator.folder(id) == nil, selection == .folder(id) else { return }
        let left = coordinator.folders
        selection = left.isEmpty ? nil : .folder(left[min(index, left.count - 1)].id)
    }

    private func edit(_ id: UUID, _ failure: String, _ change: () throws -> Void) {
        guard coordinator.folder(id) != nil else { return }
        do { try session.edit(id, change) } catch { self.error = failureMessage(failure, error) }
    }
}

/// A plain sentence, plus the error's own explanation when it has a readable one.
func failureMessage(_ sentence: String, _ error: any Error) -> String {
    guard let detail = (error as? any LocalizedError)?.errorDescription else { return sentence }
    return "\(sentence) \(detail)"
}
