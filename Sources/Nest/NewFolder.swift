import AppKit
import NestCore

/// "New Folder…", shared by the menu and the settings window.
enum NewFolder {
    /// Asks for apps and makes the folder. Returns what to tell the user if it could not.
    static func run(_ coordinator: Coordinator) -> String? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.message = "Choose two or more apps for the folder."
        panel.prompt = "Make Folder"
        NSApp.activate()
        guard panel.runModal() == .OK else { return nil }
        guard panel.urls.count >= 2 else { return "Choose at least two apps to make a folder." }
        do {
            try coordinator.makeFolder(name: "Folder", apps: panel.urls)
            return nil
        } catch {
            return failureMessage("Couldn't make the folder.", error)
        }
    }
}

/// A plain sentence, plus the error's own explanation when it has a readable one.
func failureMessage(_ sentence: String, _ error: any Error) -> String {
    guard let detail = (error as? any LocalizedError)?.errorDescription else { return sentence }
    return "\(sentence) \(detail)"
}
