import Observation
import SwiftUI

// MARK: - Spatial controller focus for ordinary screens
//
// A screen puts `.padFocusScope(...)` on its root and `.padFocusable(...)` (or one of the row helpers) on each control.
// While the scope is on screen it holds a ControllerManager handler: the d-pad and stick move to the nearest control in
// that direction (by the controls' frames on screen), A runs the focused control, B runs the screen's back action.
// The ring shows while a controller is connected, or after the first controller or keyboard command on this screen, so
// touch use looks exactly as before. A ScrollView inside the scope scrolls the focused control into view.
// Sheets get their own scope: it pushes its handler when it appears, so the newest sheet is on top of the stack.

/// Asks the control `id` to handle `command` (A, or a direction it keeps for itself, such as left and right on a slider).
struct PadFocusRequest: Equatable {
    let id: String
    let command: PadCommand
    let serial: Int
}

/// The scroll target id of a focusable control (`ScrollViewReader.scrollTo`).
struct PadFocusID: Hashable {
    let id: String
    /// The marker `padScrollTop()` puts at the top of a scroll view's content.
    static let scrollTop = "__scrollTop"
}

private struct PadScrollsToTopModifier: ViewModifier {
    let ids: Set<String>
    @Environment(\.padFocusScope) private var scope

    func body(content: Content) -> some View {
        content
            .onAppear { scope?.scrollTopIDs.formUnion(ids) }
            .onDisappear { scope?.scrollTopIDs.subtract(ids) }
    }
}

/// One screen's focus: which control is focused and where every control is.
@Observable
final class PadFocusScope {
    struct Entry {
        var frame: CGRect
        var captures: Set<PadCommand>
        /// False after the control left the screen (a List row scrolled away): it is still reachable, after the ones on
        /// screen, at the place it was last seen.
        var live: Bool
    }

    /// The focused control.
    var focused: String?
    /// A command for the focused control; each one has a new serial so the same press twice is seen twice.
    private(set) var request: PadFocusRequest?
    /// Set by the first command on this screen, so a hardware keyboard shows the ring too.
    var padUsed = false
    /// Mirrors `ControllerManager.isConnected` (set by the scope modifier).
    var connected = false

    var ringVisible: Bool { connected || padUsed }

    @ObservationIgnored private(set) var entries: [String: Entry] = [:]
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var autoPicked = false
    /// The control to focus first, as soon as it reports where it is.
    @ObservationIgnored var preferred: String?
    /// Alerts, menus and system pickers this screen shows that a controller can't drive: commands are ignored meanwhile
    /// (B would otherwise close the screen under them).
    @ObservationIgnored private var suspensions: Set<String> = []
    @ObservationIgnored var back: () -> Void = {}
    /// Screen-wide extras (such as Y for Favorite); returns true when it used the command.
    @ObservationIgnored var extra: ((PadCommand) -> Bool)?
    /// Controls in the screen's top row: focusing one scrolls the page all the way back to its top (`padScrollTop`),
    /// not just far enough to show the control, so nothing above it stays cut off.
    @ObservationIgnored var scrollTopIDs: Set<String> = []

    init(preferred: String?) {
        self.preferred = preferred
    }

    func register(_ id: String, frame: CGRect, captures: Set<PadCommand>) {
        entries[id] = Entry(frame: frame, captures: captures, live: true)
        guard focused == nil || autoPicked else { return }
        if let preferred {
            if id == preferred { focused = id; autoPicked = false }
        } else {
            // Until the player moves, the first control is the top-left one of those seen so far.
            let first = topLeft()
            if first != focused { focused = first }
            autoPicked = true
        }
    }

    func hide(_ id: String) {
        entries[id]?.live = false
    }

    func suspend(_ key: String, _ on: Bool) {
        if on { suspensions.insert(key) } else { suspensions.remove(key) }
    }

    private func send(_ command: PadCommand, to id: String) {
        serial &+= 1
        request = PadFocusRequest(id: id, command: command, serial: serial)
    }

    private func topLeft() -> String? {
        let pool = entries.filter { $0.value.live }
        return (pool.isEmpty ? entries : pool).min { a, b in
            let fa = a.value.frame, fb = b.value.frame
            if abs(fa.minY - fb.minY) > 8 { return fa.minY < fb.minY }
            return fa.minX < fb.minX
        }?.key
    }

    func handle(_ command: PadCommand) {
        guard suspensions.isEmpty else { return }
        let wasHidden = !ringVisible
        padUsed = true
        if let extra, extra(command) { return }
        // A focus that went away (its control was removed) starts again at the top.
        if focused.map({ entries[$0] == nil }) ?? true {
            focused = preferred.flatMap { entries[$0] != nil ? $0 : nil } ?? topLeft()
            if command != .back && command != .confirm { return }
        }
        switch command {
        case .back:
            back()
        case .confirm:
            if let focused { send(.confirm, to: focused) }
        case .up, .down, .left, .right:
            guard let focused, let current = entries[focused] else { return }
            // The first press on a screen without a connected controller only shows where the focus is.
            if wasHidden { return }
            autoPicked = false
            if current.captures.contains(command) {
                send(command, to: focused)
            } else if let next = nearest(from: current.frame, command, excluding: focused) {
                self.focused = next
            }
        default:
            if let focused, entries[focused]?.captures.contains(command) == true { send(command, to: focused) }
        }
    }

    /// The closest control in that direction: overlapping controls in the other axis win over ones off to the side.
    private func nearest(from origin: CGRect, _ direction: PadCommand, excluding id: String) -> String? {
        func score(_ frame: CGRect) -> CGFloat? {
            let gap: CGFloat, side: CGFloat, centre: CGFloat
            switch direction {
            case .down:
                guard frame.midY > origin.midY + 1, frame.minY > origin.minY + 1 else { return nil }
                gap = max(0, frame.minY - origin.maxY)
                side = max(0, max(frame.minX, origin.minX) - min(frame.maxX, origin.maxX))
                centre = abs(frame.midX - origin.midX)
            case .up:
                guard frame.midY < origin.midY - 1, frame.maxY < origin.maxY - 1 else { return nil }
                gap = max(0, origin.minY - frame.maxY)
                side = max(0, max(frame.minX, origin.minX) - min(frame.maxX, origin.maxX))
                centre = abs(frame.midX - origin.midX)
            case .right:
                guard frame.midX > origin.midX + 1, frame.minX > origin.minX + 1 else { return nil }
                gap = max(0, frame.minX - origin.maxX)
                side = max(0, max(frame.minY, origin.minY) - min(frame.maxY, origin.maxY))
                centre = abs(frame.midY - origin.midY)
            case .left:
                guard frame.midX < origin.midX - 1, frame.maxX < origin.maxX - 1 else { return nil }
                gap = max(0, origin.minX - frame.maxX)
                side = max(0, max(frame.minY, origin.minY) - min(frame.maxY, origin.maxY))
                centre = abs(frame.midY - origin.midY)
            default:
                return nil
            }
            return gap + side * 3 + centre * 0.05
        }
        func best(live: Bool) -> String? {
            entries.compactMap { element -> (String, CGFloat)? in
                let entry = element.value
                guard element.key != id, entry.live == live, entry.frame.width > 0, entry.frame.height > 0,
                      let value = score(entry.frame) else { return nil }
                return (element.key, value)
            }
            .min { $0.1 < $1.1 }?.0
        }
        return best(live: true) ?? best(live: false)
    }
}

private struct PadFocusScopeKey: EnvironmentKey {
    static var defaultValue: PadFocusScope? { nil }
}

extension EnvironmentValues {
    /// The nearest enclosing `padFocusScope`, or nil.
    var padFocusScope: PadFocusScope? {
        get { self[PadFocusScopeKey.self] }
        set { self[PadFocusScopeKey.self] = newValue }
    }
}

// MARK: - Scope

private struct PadFocusScopeModifier: ViewModifier {
    let name: String
    let suspended: Bool
    let back: () -> Void
    let extra: ((PadCommand) -> Bool)?
    /// False while the screen is built but not in use (the home behind the grid): it holds no handler then.
    var active = true
    @Environment(ControllerManager.self) private var pad
    @State private var scope: PadFocusScope
    /// Unique per screen, so two screens with the same name never remove each other's handler.
    @State private var handlerID: String

    init(name: String, initial: String?, suspended: Bool, active: Bool = true, back: @escaping () -> Void,
         extra: ((PadCommand) -> Bool)?) {
        self.name = name
        self.suspended = suspended
        self.active = active
        self.back = back
        self.extra = extra
        _scope = State(initialValue: PadFocusScope(preferred: initial))
        _handlerID = State(initialValue: name + "-" + UUID().uuidString)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        // The latest closures, so the handler never runs a stale copy of the screen.
        let _ = { scope.back = back; scope.extra = extra }()
        ScrollViewReader { proxy in
            content
                .environment(\.padFocusScope, scope)
                .onChange(of: scope.focused) { _, id in
                    guard let id, scope.ringVisible else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        if scope.scrollTopIDs.contains(id) {
                            proxy.scrollTo(PadFocusID(id: PadFocusID.scrollTop), anchor: .top)
                        } else {
                            proxy.scrollTo(PadFocusID(id: id))
                        }
                    }
                }
        }
        .onChange(of: pad.isConnected, initial: true) { _, connected in scope.connected = connected }
        .onChange(of: suspended, initial: true) { _, on in scope.suspend("screen", on) }
        .onAppear { if active { pushHandler() } }
        .onChange(of: active) { _, on in if on { pushHandler() } else { pad.pop(handlerID) } }
        .onDisappear { pad.pop(handlerID) }
    }

    private func pushHandler() {
        let target = scope
        pad.push(handlerID) { command in target.handle(command) }
    }
}

private struct PadSuspendModifier: ViewModifier {
    let on: Bool
    @Environment(\.padFocusScope) private var scope
    @State private var key = UUID().uuidString

    func body(content: Content) -> some View {
        content
            .onChange(of: on, initial: true) { _, value in scope?.suspend(key, value) }
            .onDisappear { scope?.suspend(key, false) }
    }
}

// MARK: - Focusable controls

enum PadFocusStyle {
    /// The brand ring around the control (cards and buttons).
    case ring(cornerRadius: CGFloat)
    /// A tinted row background (List and Form rows).
    case row
}

private struct PadFocusableModifier: ViewModifier {
    let id: String
    let style: PadFocusStyle
    let captures: Set<PadCommand>
    let handle: (PadCommand) -> Void
    @Environment(\.padFocusScope) private var scope

    @ViewBuilder
    func body(content: Content) -> some View {
        if let scope {
            let focused = scope.focused == id && scope.ringVisible
            styled(content.id(PadFocusID(id: id)), focused: focused)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    scope.register(id, frame: frame, captures: captures)
                }
                .onDisappear { scope.hide(id) }
                .onChange(of: scope.request) { _, request in
                    if let request, request.id == id { handle(request.command) }
                }
        } else {
            content
        }
    }

    @ViewBuilder
    private func styled(_ view: some View, focused: Bool) -> some View {
        switch style {
        case .ring(let radius):
            view.focusRing(focused, cornerRadius: radius, scale: 1.03, lineWidth: 3)
                .zIndex(focused ? 1 : 0)
        case .row:
            view.listRowBackground(focused ? Theme.brand.opacity(0.16) : nil)
        }
    }
}

extension View {
    /// Makes this view a controller focus scope (see the top of PadFocus.swift). `initial` is focused first; `back` is
    /// B; `suspended` ignores the controller while an alert or a system picker of this screen is up.
    func padFocusScope(_ name: String, initial: String? = nil, suspended: Bool = false, active: Bool = true,
                       back: @escaping () -> Void, extra: ((PadCommand) -> Bool)? = nil) -> some View {
        modifier(PadFocusScopeModifier(name: name, initial: initial, suspended: suspended, active: active, back: back,
                                       extra: extra))
    }

    /// Marks the top of a scroll view's content, for `padScrollsToTop`.
    func padScrollTop() -> some View {
        background(alignment: .top) {
            Color.clear.frame(height: 1).id(PadFocusID(id: PadFocusID.scrollTop))
        }
    }

    /// These controls sit in the top row: focusing one scrolls back to `padScrollTop`, so the page returns to where it
    /// started instead of stopping just above the control.
    func padScrollsToTop(_ ids: Set<String>) -> some View {
        modifier(PadScrollsToTopModifier(ids: ids))
    }

    /// Ignores the controller in the enclosing scope while `on` (an alert, a menu or a file picker a pad can't drive).
    func padSuspended(_ on: Bool) -> some View {
        modifier(PadSuspendModifier(on: on))
    }

    /// A control the controller can focus: A runs `action`.
    func padFocusable(_ id: String, cornerRadius: CGFloat = 18, action: @escaping () -> Void) -> some View {
        modifier(PadFocusableModifier(id: id, style: .ring(cornerRadius: cornerRadius), captures: []) { command in
            if command == .confirm { action() }
        })
    }

    /// A focusable control that also keeps some directions for itself (`captures`); `handle` gets A and those.
    func padFocusable(_ id: String, style: PadFocusStyle, captures: Set<PadCommand> = [],
                      handle: @escaping (PadCommand) -> Void) -> some View {
        modifier(PadFocusableModifier(id: id, style: style, captures: captures, handle: handle))
    }

    /// A List or Form row: A runs `action`.
    func padRow(_ id: String, action: @escaping () -> Void) -> some View {
        padFocusable(id, style: .row) { command in
            if command == .confirm { action() }
        }
    }

    /// A toggle row: A flips it, right turns it on, left turns it off.
    func padToggleRow(_ id: String, isOn: Binding<Bool>) -> some View {
        padFocusable(id, style: .row, captures: [.left, .right]) { command in
            switch command {
            case .confirm: isOn.wrappedValue.toggle()
            case .left: isOn.wrappedValue = false
            case .right: isOn.wrappedValue = true
            default: break
            }
        }
    }

    /// A picker: left and right step through `values`, A steps forward and wraps around.
    func padPicker<Value: Equatable>(_ id: String, style: PadFocusStyle = .row, selection: Binding<Value>,
                                     values: [Value]) -> some View {
        padFocusable(id, style: style, captures: [.left, .right]) { command in
            guard !values.isEmpty else { return }
            let index = values.firstIndex(of: selection.wrappedValue) ?? 0
            switch command {
            case .left: selection.wrappedValue = values[max(index - 1, 0)]
            case .right: selection.wrappedValue = values[min(index + 1, values.count - 1)]
            case .confirm: selection.wrappedValue = values[(index + 1) % values.count]
            default: break
            }
        }
    }

    /// A slider or stepper: left and right move it by `step` within `range`.
    func padSlider<Value: BinaryFloatingPoint>(_ id: String, value: Binding<Value>, in range: ClosedRange<Value>,
                                               step: Value) -> some View {
        padFocusable(id, style: .row, captures: [.left, .right]) { command in
            switch command {
            case .left: value.wrappedValue = max(range.lowerBound, value.wrappedValue - step)
            case .right: value.wrappedValue = min(range.upperBound, value.wrappedValue + step)
            default: break
            }
        }
    }

    /// An integer stepper: left and right move it by one within `range`.
    func padStepper(_ id: String, value: Binding<Int>, in range: ClosedRange<Int>) -> some View {
        padFocusable(id, style: .row, captures: [.left, .right]) { command in
            switch command {
            case .left: value.wrappedValue = max(range.lowerBound, value.wrappedValue - 1)
            case .right: value.wrappedValue = min(range.upperBound, value.wrappedValue + 1)
            default: break
            }
        }
    }
}

// MARK: - Menus a controller can use

/// One choice in a `PadMenu`. Titles are shown as given: pass them already localized.
struct PadMenuItem: Identifiable {
    let id = UUID()
    var title: String
    var systemImage: String?
    var checked = false
    var destructive = false
    let action: () -> Void
}

/// A SwiftUI `Menu` or confirmation dialog can't be opened or driven with a controller, so A on such a control opens
/// the same choices as a small sheet with focusable rows instead (`padMenu`). Touch still opens the real menu.
struct PadMenu: Identifiable {
    let id = UUID()
    var title: String
    var message: String?
    var items: [PadMenuItem]
}

private struct PadMenuSheet: View {
    let menu: PadMenu
    /// Closes the sheet; the chosen action runs once it has gone, so it can present something of its own.
    let choose: ((() -> Void)?) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(menu.items) { item in
                        Button { choose(item.action) } label: {
                            HStack {
                                if let symbol = item.systemImage {
                                    Label(item.title, systemImage: symbol)
                                } else {
                                    Text(verbatim: item.title)
                                }
                                Spacer()
                                if item.checked { Image(systemName: "checkmark").foregroundStyle(Theme.v) }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(item.destructive ? Color.red : Color.primary)
                        .padRow(item.id.uuidString) { choose(item.action) }
                    }
                } footer: {
                    if let message = menu.message { Text(verbatim: message) }
                }
            }
            .navigationTitle(menu.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { choose(nil) } } }
            .padFocusScope("pad-menu", initial: menu.items.first?.id.uuidString, back: { choose(nil) })
        }
        .tint(Theme.v)
        .presentationDetents([.medium, .large])
    }
}

private struct PadMenuPresenter: ViewModifier {
    @Binding var menu: PadMenu?
    @State private var pending: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .sheet(item: $menu, onDismiss: {
                let run = pending
                pending = nil
                run?()
            }) { shown in
                PadMenuSheet(menu: shown) { action in
                    pending = action
                    menu = nil
                }
                .texelEnvironment()
            }
    }
}

extension View {
    /// Shows `menu` as a sheet of focusable choices while it is set.
    func padMenu(_ menu: Binding<PadMenu?>) -> some View {
        modifier(PadMenuPresenter(menu: menu))
    }
}
