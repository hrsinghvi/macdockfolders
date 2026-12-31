import NestCore
import SwiftUI

/// Owns Nest's window, and tells the model whether it is being used.
final class NestWindow: NSObject, NSWindowDelegate {
    let model: WindowModel
    private let onRequestAccess: () -> Void
    private var window: NSWindow?
    private var inspector = NSSplitViewItem()
    private var updates: Task<Void, Never>?

    init(model: WindowModel, onRequestAccess: @escaping () -> Void) {
        self.model = model
        self.onRequestAccess = onRequestAccess
        super.init()
        // Any window: the color panel and sheets take the keyboard while this one is still in use.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyWindowChanged), name: name, object: nil)
        }
    }

    func show() {
        let window = window ?? makeWindow()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// AppKit's split view, not `NavigationSplitView`: in a window made here, that one's minimum
    /// size changes with the inspector, and now and then sends AppKit's layout into an endless loop.
    func makeWindow() -> NSWindow {
        let sidebar = NSSplitViewItem(sidebarWithViewController: host(Sidebar(model: model)))
        sidebar.canCollapse = false
        sidebar.minimumThickness = 190
        sidebar.maximumThickness = 300
        let detail = NSSplitViewItem(
            viewController: host(FolderDetail(model: model, onRequestAccess: onRequestAccess)))
        detail.minimumThickness = 380
        inspector = NSSplitViewItem(
            inspectorWithViewController: host(InspectorPane(model: model)))
        inspector.canCollapse = false
        inspector.minimumThickness = 290
        inspector.maximumThickness = 380
        let split = NSSplitViewController()
        split.splitViewItems = [sidebar, detail, inspector]

        let window = NSWindow(contentViewController: split)
        window.title = "Nest"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let toolbar = NSToolbar(identifier: "Nest")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        // The glow runs up behind the toolbar.
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // Not the name field, where a stray key would rename the folder.
        window.initialFirstResponder = sidebar.viewController.view
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = NSSize(width: 900, height: 480)
        window.setContentSize(NSSize(width: 1100, height: 720))
        window.center()
        window.setFrameAutosaveName("Nest")
        self.window = window

        updateTools(animated: false)
        updates = Task { [weak self, model] in
            let changes = Observations {
                [model.folder != nil, model.folder?.apps.isEmpty == true, model.showsInspector]
            }
            for await _ in changes { self?.updateTools(animated: true) }
        }
        return window
    }

    private func host(_ view: some View) -> NSViewController {
        let host = NSHostingController(rootView: view)
        // The split view decides.
        host.sizingOptions = []
        return host
    }

    /// Without a folder there is nothing to inspect or open.
    private func updateTools(animated: Bool) {
        let folder = model.folder
        let hide = folder == nil || !model.showsInspector
        if inspector.isCollapsed != hide {
            (animated ? inspector.animator() : inspector).isCollapsed = hide
        }
        for item in window?.toolbar?.items ?? [] where Tool(item.itemIdentifier) != nil {
            item.isHidden = folder == nil
            item.isEnabled = item.itemIdentifier != Tool.openAll.id || folder?.apps.isEmpty == false
        }
    }

    func windowWillClose(_: Notification) {
        updates?.cancel()
        window = nil
        model.setInUse(false)
    }

    func windowDidMiniaturize(_: Notification) { model.setInUse(false) }

    @objc private func keyWindowChanged() {
        // Once the next window is key: for a moment there is none.
        DispatchQueue.main.async { [self] in model.setInUse(isInUse) }
    }

    private var isInUse: Bool {
        guard let window, window.isVisible, let key = NSApp.keyWindow else { return false }
        return key === window || key.sheetParent === window || key.parent === window
            || key is NSColorPanel
    }
}

extension NestWindow: NSToolbarDelegate {
    private enum Tool: String, CaseIterable {
        case addApps = "Add Apps"
        case openAll = "Open All"
        case options = "Options"

        var id: NSToolbarItem.Identifier { .init(rawValue) }

        init?(_ id: NSToolbarItem.Identifier) { self.init(rawValue: id.rawValue) }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarDefaultItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .sidebarTrackingSeparator, .flexibleSpace, Tool.addApps.id, Tool.openAll.id,
            .inspectorTrackingSeparator, .flexibleSpace, Tool.options.id,
        ]
    }

    func toolbar(
        _: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar _: Bool
    ) -> NSToolbarItem? {
        guard let tool = Tool(id) else { return nil }
        let (symbol, help, action) =
            switch tool {
            case .addApps: ("plus", "Add apps to the folder", #selector(addApps))
            case .openAll:
                ("arrow.up.forward.app", "Open every app in the folder", #selector(openAll))
            case .options:
                ("sidebar.trailing", "Show or hide the folder's options", #selector(toggleOptions))
            }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = tool.rawValue
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tool.rawValue)
        item.toolTip = help
        item.isBordered = true
        // Set in `updateTools`.
        item.autovalidates = false
        item.target = self
        item.action = action
        return item
    }

    @objc private func addApps() { model.addingApps = true }
    @objc private func openAll() { if let folder = model.folder { AppLauncher.openAll(folder) } }
    @objc private func toggleOptions() { model.showsInspector.toggle() }
}

private struct InspectorPane: View {
    let model: WindowModel

    var body: some View {
        if let folder = model.folder { FolderInspector(model: model, folder: folder) }
    }
}

/// The middle, and everything the window asks or reports.
private struct FolderDetail: View {
    @Bindable var model: WindowModel
    let onRequestAccess: () -> Void

    @State private var trusted = DockInspector.isTrusted

    var body: some View {
        detail
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top) {
                if !trusted { PermissionBanner(onRequestAccess: onRequestAccess) }
            }
            .sheet(isPresented: $model.addingApps) {
                if let folder = model.folder {
                    AppPicker(folder: folder) { model.add($0, to: folder.id) }
                }
            }
            .confirmationDialog(
                "Delete “\(model.deleting?.name ?? "")”?", isPresented: isPresent($model.deleting),
                presenting: model.deleting
            ) { folder in
                Button("Delete Folder", role: .destructive) { model.delete(folder.id) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Its apps stay on your Mac, but they won't go back to the Dock.")
            }
            .alert(model.error ?? "", isPresented: isPresent($model.error)) {}
            .onChange(of: model.coordinator.folders.map(\.id)) { model.selectFallback() }
            .onPermissionChange($trusted)
            .task {
                // macOS doesn't announce when an icon is dragged out of the Dock.
                while !Task.isCancelled {
                    model.coordinator.checkDock()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
    }

    @ViewBuilder private var detail: some View {
        if let folder = model.folder {
            FolderPreview(model: model, folder: folder)
        } else if model.selection == .suggestions {
            SuggestionsView(coordinator: model.coordinator) { model.select($0) }
        } else {
            ContentUnavailableView {
                Label("No Folders Yet", systemImage: "square.grid.2x2")
            } description: {
                Text(
                    """
                    Make a folder here, or drag one app onto another in the Dock and hold \
                    until the folder appears.
                    """)
            } actions: {
                Button("New Folder", action: model.newFolder).buttonStyle(.glassProminent)
            }
        }
    }
}

private struct Sidebar: View {
    @Bindable var model: WindowModel

    var body: some View {
        List(selection: $model.selection) {
            if !model.coordinator.folders.isEmpty {
                Section("Folders") {
                    ForEach(model.coordinator.folders) { folder in
                        row(folder).tag(WindowModel.Item.folder(folder.id))
                    }
                }
            }
            Section {
                Label("Suggested", systemImage: "sparkles").tag(WindowModel.Item.suggestions)
            }
        }
        .listStyle(.sidebar)
        .onDeleteCommand { model.deleting = model.folder }
        .safeAreaInset(edge: .bottom, alignment: .leading) {
            Button("New Folder", systemImage: "plus.circle", action: model.newFolder)
                .buttonStyle(.borderless)
                .keyboardShortcut("n")
                .padding(12)
        }
    }

    private func row(_ folder: Folder) -> some View {
        let inDock = model.coordinator.docked.contains(folder.id)
        let count = folder.apps.count == 1 ? "1 app" : "\(folder.apps.count) apps"
        return HStack(spacing: 8) {
            FolderImage(folder: model.current(folder), size: 32)
                .background {
                    // The glass tile is made for the Dock and hardly shows on a light sidebar.
                    RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.35)).padding(3)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(folder.name).lineLimit(1)
                Text(inDock ? count : "\(count) · Not in Dock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .draggableToDock(folder, coordinator: model.coordinator)
        .contextMenu {
            Button("Rename") {
                model.select(folder.id)
                model.startNaming()
            }
            Button("Open All") { AppLauncher.openAll(folder) }.disabled(folder.apps.isEmpty)
            Divider()
            Button("Delete Folder…", role: .destructive) { model.deleting = folder }
        }
    }
}

/// A folder's Dock icon.
struct FolderImage: View {
    let folder: Folder
    let size: CGFloat

    var body: some View {
        Image(
            nsImage: FolderIcon.render(
                apps: folder.apps.prefix(4).compactMap { $0.resolvedURL() }, style: folder.style,
                size: Int(size * 2))
        )
        .resizable()
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct PermissionBanner: View {
    let onRequestAccess: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Drag to merge is off").font(.headline)
                Text(DockInspector.permissionHelp)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Turn On…", action: onRequestAccess).buttonStyle(.glassProminent)
        }
        .padding(14)
        .glassEffect(in: .rect(cornerRadius: 18))
        .padding([.horizontal, .bottom], 14)
    }
}

extension DockInspector {
    static var permissionHelp: String {
        """
        Nest needs to see where your Dock icons are. In System Settings, open \
        Privacy & Security > \(permissionName) and turn on Nest.
        """
    }
}

extension View {
    /// Keeps `trusted` current: macOS doesn't announce when the permission is granted.
    func onPermissionChange(_ trusted: Binding<Bool>) -> some View {
        task {
            while !Task.isCancelled {
                let now = DockInspector.isTrusted
                if trusted.wrappedValue != now { trusted.wrappedValue = now }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

/// Whether there is a value; setting false removes it.
private func isPresent<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
    Binding {
        value.wrappedValue != nil
    } set: { shown in
        if !shown { value.wrappedValue = nil }
    }
}
