import NestCore
import SwiftUI

/// The folder popup. Fills the screen and draws only the glass, so icons can be dragged off it.
struct PopupView: View {
    @Bindable var model: PopupModel
    /// The app under the pointer.
    @State private var hovered: AppRef?
    @FocusState private var titleFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            popup
            if let drag = model.drag { dragged(drag) }
            if let app = model.launching, !reduceMotion {
                icon(app)
                    .modifier(Launch())
                    .position(model.launchPoint)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .coordinateSpace(.named("popup"))
        .ignoresSafeArea()
        .onChange(of: model.pages) { model.clampPage() }
        .onChange(of: model.naming, initial: true) { titleFocused = model.naming }
        .onChange(of: titleFocused) {
            guard titleFocused else {
                model.commitName()
                return
            }
            // Once the field editor is in place; focusing alone leaves the name unselected.
            DispatchQueue.main.async {
                NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            }
        }
    }

    private var popup: some View {
        let frame = model.frame
        let body = model.body
        let shape = PopupShape(
            edge: model.edge,
            pointer: model.edge == .bottom || model.edge == .top
                ? model.anchorPoint.x - frame.minX : model.anchorPoint.y - frame.minY)
        return VStack(spacing: 0) {
            title.frame(height: PopupLayout.header)
            pages
            if let error = model.error {
                Text(error)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(height: 32)
                    .padding(.horizontal, PopupLayout.inset)
            }
            if model.pages > 1 { dots }
            Spacer(minLength: 0)
        }
        .frame(width: body.width, height: body.height)
        .offset(x: body.minX - frame.minX, y: body.minY - frame.minY)
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .background {
            // Not quite clear: fully clear pixels let clicks through to the windows behind.
            Color.black.opacity(0.001).clipShape(shape).contentShape(shape)
                .onTapGesture { model.clickedBackground() }
                .accessibilityHidden(true)
        }
        .modifier(PopupGlass(shape: shape, style: model.style, solid: reduceTransparency))
        .contextMenu {
            if model.actions.openAll != nil, !model.isEmpty {
                Button("Open All") { model.openAll() }
            }
        }
        // Fades at the icon's end of the way, so it is seen to come out of the icon and go back in.
        .animation(model.shown || reduceMotion ? .easeOut(duration: 0.1) : Self.fadeAway) {
            $0.opacity(model.shown ? 1 : 0)
        }
        .animation(
            model.shown ? .spring(duration: 0.26, bounce: 0.16) : .smooth(duration: Self.closing)
        ) {
            $0.scaleEffect(
                model.shown || reduceMotion ? 1 : model.closedScale, anchor: origin(in: frame))
        }
        .offset(x: frame.minX, y: frame.minY)
        .animation(motion, value: model.apps)
        .animation(motion, value: model.error)
    }

    /// How long closing takes, in seconds.
    static let closing = 0.24
    private static let fadeAway = Animation.easeIn(duration: 0.1).delay(0.1)

    private var motion: Animation? { reduceMotion ? nil : .snappy(duration: 0.28) }

    /// The Dock icon, as seen from the popup: it grows out of the folder and shrinks back in.
    private func origin(in frame: CGRect) -> UnitPoint {
        UnitPoint(
            x: (model.anchorPoint.x - frame.minX) / frame.width,
            y: (model.anchorPoint.y - frame.minY) / frame.height)
    }

    // MARK: Title

    @ViewBuilder private var title: some View {
        if model.naming {
            TextField("Folder name", text: $model.draft)
                .textFieldStyle(.plain)
                .focused($titleFocused)
                .onSubmit { model.commitName() }
                .multilineTextAlignment(.center)
                .font(.title3.weight(.semibold))
                .padding(.vertical, 4)
                .padding(.horizontal, 10)
                .background(.quaternary, in: .capsule)
                .frame(width: min(176, model.layout.width - 2 * PopupLayout.inset))
        } else if model.inWindow {
            name.padding(.horizontal, PopupLayout.inset)
        } else {
            Button {
                model.startNaming()
            } label: {
                name
            }
            .buttonStyle(.plain)
            .padding(.horizontal, PopupLayout.inset)
            .accessibilityHint("Renames the folder")
        }
    }

    private var name: some View {
        Text(model.name)
            .font(.title3.weight(.semibold))
            .lineLimit(1)
            .padding(.vertical, 4)
            .padding(.horizontal, 10)
            .contentShape(.capsule)
    }

    // MARK: Pages

    private var pages: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(0..<model.pages, id: \.self) { _ in
                    Color.clear.frame(width: model.layout.width)
                }
            }
            .scrollTargetLayout()
            .overlay(alignment: .topLeading) {
                // One flat layer, so an app keeps its identity (and its drag) across pages.
                ForEach(model.apps, id: \.self, content: cell)
            }
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $model.page)
        .scrollDisabled(model.pages == 1)
        .animation(motion, value: model.page)
        .frame(height: CGFloat(model.layout.rows(model.apps.count)) * model.layout.cell.height)
        .overlay {
            if model.isEmpty { Text("Drop apps here").foregroundStyle(.secondary) }
        }
        // Clips at the glass sides but leaves room above for the remove badges.
        .mask { Rectangle().padding(.vertical, -12) }
    }

    private var dots: some View {
        HStack(spacing: 0) {
            ForEach(0..<model.pages, id: \.self) { page in
                Button {
                    model.page = page
                } label: {
                    Circle()
                        .fill(Color.primary.opacity(page == (model.page ?? 0) ? 0.8 : 0.25))
                        .frame(width: 7, height: 7)
                        .frame(width: 16, height: 18)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Page \(page + 1) of \(model.pages)")
                .accessibilityAddTraits(page == (model.page ?? 0) ? .isSelected : [])
            }
        }
    }

    // MARK: Apps

    private func cell(_ app: AppRef) -> some View {
        let slot = model.slot(of: app)
        let center = model.layout.iconCenter(slot)
        let missing = model.icon(of: app) == nil
        return Button {
            model.launch(app)
        } label: {
            VStack(spacing: 6) {
                icon(app)
                if model.layout.showsNames {
                    Text(app.name)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(width: model.layout.cell.width - 8)
            .contentShape(.rect)
        }
        .buttonStyle(IconButtonStyle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("popup"))
                .onChanged {
                    model.pressMoved(app, from: $0.startLocation, to: $0.location)
                }
                .onEnded { _ in model.pressEnded() }
        )
        .overlay(alignment: .top) {
            if model.editing || model.inWindow && hovered == app && model.drag == nil {
                removeBadge(app)
                    .offset(x: -model.layout.icon / 2 + 3, y: -6)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .onHover { inside in
            if inside { hovered = app } else if hovered == app { hovered = nil }
        }
        .contextMenu { Button("Remove from Folder") { model.remove(app) } }
        .modifier(Wiggle(active: model.editing && !reduceMotion, seed: slot))
        .opacity(
            model.drag?.app == app || model.launching == app && !reduceMotion
                ? 0 : missing ? 0.5 : 1
        )
        .help(app.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(missing ? "\(app.name), not installed" : app.name)
        .accessibilityAddTraits(.isButton)
        .accessibilitySortPriority(-Double(slot))
        .accessibilityAction { model.launch(app) }
        .accessibilityAction(named: "Remove from folder") { model.remove(app) }
        .offset(
            x: center.x - (model.layout.cell.width - 8) / 2, y: center.y - model.layout.icon / 2
        )
        .animation(motion, value: slot)
        .animation(motion, value: model.editing)
        .animation(motion, value: hovered)
    }

    @ViewBuilder private func icon(_ app: AppRef) -> some View {
        Group {
            if let icon = model.icon(of: app) {
                Image(nsImage: icon).resizable()
            } else {
                Image(nsImage: NSWorkspace.shared.icon(for: .applicationBundle)).resizable()
                    .grayscale(1)
            }
        }
        .frame(width: model.layout.icon, height: model.layout.icon)
    }

    private func removeBadge(_ app: AppRef) -> some View {
        Button {
            model.remove(app)
        } label: {
            Image(systemName: "minus")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.black.opacity(0.75))
                .frame(width: 20, height: 20)
                .background(Color(white: 0.86), in: .circle)
                .shadow(color: .black.opacity(0.2), radius: 1.5, y: 0.5)
                .contentShape(.circle.inset(by: -4))
        }
        .buttonStyle(.plain)
    }

    private func dragged(_ drag: PopupModel.Drag) -> some View {
        icon(drag.app)
            .scaleEffect(drag.dropped ? 1 : 1.12)
            .shadow(color: .black.opacity(drag.dropped ? 0 : 0.3), radius: 10, y: 5)
            .overlay(alignment: .top) {
                if drag.outside, !drag.handedOver {
                    Text("Remove")
                        .font(.callout.weight(.medium))
                        .fixedSize()
                        .padding(.vertical, 4)
                        .padding(.horizontal, 10)
                        .glassEffect(.regular, in: .capsule)
                        .offset(y: -36)
                        .transition(.opacity)
                }
            }
            .position(model.dragCenter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .animation(motion, value: drag.outside)
            .animation(motion, value: drag.dropped)
            .opacity(drag.drawnByDrag ? 0 : 1)
            .task(id: drag.dropped) {
                guard drag.dropped else { return }
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 280))
                if !Task.isCancelled { model.finishDrop() }
            }
    }
}

/// The icon of an app that is being opened comes toward the user and dissolves.
private struct Launch: ViewModifier {
    @State private var gone = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(gone ? 1.7 : 1)
            .opacity(gone ? 0 : 1)
            .onAppear { withAnimation(.easeOut(duration: PopupView.closing)) { gone = true } }
    }
}

/// Darkens the icon while pressed, as the Dock does.
private struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.brightness(configuration.isPressed ? -0.2 : 0)
    }
}

/// The iPhone edit-mode wobble. Pausing keeps the view's identity, so a drag survives it.
private struct Wiggle: ViewModifier {
    let active: Bool
    let seed: Int

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: !active)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let phase = time * 2 * .pi * 3.6 + Double(seed) * 2.1
            content
                .rotationEffect(.degrees(active ? sin(phase) * 1.7 : 0))
                .offset(y: active ? cos(phase * 0.9) * 0.6 : 0)
        }
    }
}

private struct PopupGlass: ViewModifier {
    let shape: PopupShape
    let style: FolderStyle
    let solid: Bool

    func body(content: Content) -> some View {
        if solid {
            content
                .background(fill, in: shape)
                .overlay { shape.stroke(.separator).allowsHitTesting(false) }
        } else {
            // Clear glass alone leaves names hard to read on a busy wallpaper.
            let clear = style.strength < 0.5
            let plain = clear ? 0.1 + style.strength * 0.5 : (style.strength - 0.5) * 1.7
            // The glass's own tint is too faint on something this big.
            let tinted = 0.25 + style.strength * 0.65
            content
                .background(fill.opacity(tint == nil ? plain : tinted), in: shape)
                .glassEffect((clear ? Glass.clear : .regular).tint(tint?.opacity(0.3)), in: shape)
        }
    }

    /// Mostly the window color, so names stay readable in light and dark mode.
    private var fill: Color { tint.map { background.mix(with: $0, by: 0.55) } ?? background }

    private var background: Color { Color(nsColor: .windowBackgroundColor) }

    private var tint: Color? {
        style.tint.map { Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue) }
    }
}

/// A rounded rectangle with a soft pointer on the Dock side, as one outline so it is one glass.
nonisolated struct PopupShape: Shape {
    /// Nil for no pointer.
    let edge: DockEdge?
    /// Distance of the pointer along the Dock side, from the left or the top.
    var pointer: CGFloat

    func path(in rect: CGRect) -> Path {
        guard let edge else {
            return Path(
                roundedRect: rect, cornerRadius: PopupLayout.radius, style: .continuous)
        }
        let tail = PopupLayout.tail
        let half: CGFloat = 17
        let vertical = edge == .bottom || edge == .top
        // Drawn pointing down from (0, 0), then turned toward the Dock.
        var tip = Path()
        tip.move(to: CGPoint(x: -half, y: -1))
        tip.addLine(to: CGPoint(x: -half, y: 0))
        tip.addCurve(
            to: CGPoint(x: 0, y: tail), control1: CGPoint(x: -8, y: 0),
            control2: CGPoint(x: -6, y: tail))
        tip.addCurve(
            to: CGPoint(x: half, y: 0), control1: CGPoint(x: 6, y: tail),
            control2: CGPoint(x: 8, y: 0))
        tip.addLine(to: CGPoint(x: half, y: -1))
        tip.closeSubpath()

        let length = vertical ? rect.width : rect.height
        let limit = PopupLayout.radius + half
        let along = min(max(pointer, limit), length - limit)
        var body = rect
        let turn: CGAffineTransform
        switch edge {
        case .bottom:
            body.size.height -= tail
            turn = CGAffineTransform(translationX: rect.minX + along, y: body.maxY)
        case .left:
            body.origin.x += tail
            body.size.width -= tail
            turn = CGAffineTransform(translationX: body.minX, y: rect.minY + along)
                .rotated(by: .pi / 2)
        case .right:
            body.size.width -= tail
            turn = CGAffineTransform(translationX: body.maxX, y: rect.minY + along)
                .rotated(by: -.pi / 2)
        case .top:
            body.origin.y += tail
            body.size.height -= tail
            turn = CGAffineTransform(translationX: rect.minX + along, y: body.minY)
                .rotated(by: .pi)
        }
        return Path(roundedRect: body, cornerRadius: PopupLayout.radius, style: .continuous)
            .union(tip.applying(turn))
    }
}
