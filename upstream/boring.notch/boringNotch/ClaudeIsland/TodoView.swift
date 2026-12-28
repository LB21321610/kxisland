//
//  TodoView.swift
//  boringNotch
//
//  kxisland: the column next to the player on the Home tab: the calendar, the
//  to-do list, or both with a switch in the corner. The switch stays in one
//  place, so going back and forth needs no aiming.
//

import Defaults
import SwiftUI

struct HomeSideColumn: View {
    @EnvironmentObject private var vm: BoringViewModel
    @Default(.showCalendar) private var showCalendar
    @Default(.showTodo) private var showTodo
    @Default(.homeSideMode) private var savedMode
    /// The page on screen; changed inside an animation (as on the Usage tab).
    @State private var shownMode: HomeSideMode?
    @State private var isTyping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let height: CGFloat = 120
    private static let tallest: CGFloat = 138
    private static let switchSpace = HomeSideSwitch.width + 6

    private var hasSwitch: Bool { showCalendar && showTodo }
    private var mode: HomeSideMode {
        hasSwitch ? shownMode ?? savedMode : showTodo ? .todo : .calendar
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if mode == .todo {
                TodoListView(isTyping: $isTyping, leadingSpace: hasSwitch ? Self.switchSpace : 0)
                    .transition(page(from: 26))
            } else {
                CalendarView(leavesRoomForSwitch: hasSwitch)
                    .transition(page(from: -26))
            }
            if hasSwitch && !isTyping {
                HomeSideSwitch(mode: mode, select: select)
                    .transition(reduceMotion ? .opacity : .todoBlur(x: -10, scale: 0.8))
            }
        }
        // The calendar is as tall as ever; the list also takes the space left
        // under it, where the screen's notch leaves some.
        .frame(minHeight: Self.height, maxHeight: mode == .todo ? Self.tallest : Self.height, alignment: .top)
        .onAppear {
            // Held from the start, so a change in Settings is seen (and animated) as one.
            if shownMode == nil { shownMode = savedMode }
            if showTodo { TodoModel.shared.reload() }
        }
        .onChange(of: savedMode) { _, new in select(new) } // changed in Settings
    }

    private func select(_ new: HomeSideMode) {
        guard new != mode else { return }
        // The calendar shows the same reminders: let it read them as they are now.
        if new == .calendar { TodoModel.shared.saveTicked() }
        isTyping = false
        withAnimation(reduceMotion ? TodoMotion.reduced : TodoMotion.mode) { shownMode = new }
        if savedMode != new { savedMode = new }
    }

    private func page(from x: CGFloat) -> AnyTransition {
        reduceMotion ? .opacity : .todoBlur(x: x)
    }
}

// MARK: - Switch

private struct HomeSideSwitch: View {
    let mode: HomeSideMode
    let select: (HomeSideMode) -> Void
    @ObservedObject private var model = TodoModel.shared
    @Namespace private var space

    static let width: CGFloat = 54
    static let height: CGFloat = 24

    var body: some View {
        HStack(spacing: 0) {
            button(.calendar, symbol: "calendar", label: "Calendar")
            button(.todo, symbol: "checklist", label: "To-dos")
        }
        .padding(2)
        .frame(width: Self.width, height: Self.height)
        .background(Capsule().fill(.white.opacity(0.09)))
    }

    private func button(_ option: HomeSideMode, symbol: String, label: LocalizedStringKey) -> some View {
        let isSelected = option == mode
        return Button { select(option) } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSelected ? .white : .gray)
                .symbolEffect(.bounce, value: isSelected)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(.white.opacity(0.18))
                            .matchedGeometryEffect(id: "marker", in: space)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    // Something is due while the calendar is in front.
                    if option == .todo, !isSelected, model.hasLate() {
                        Circle().fill(TodoStyle.late).frame(width: 5, height: 5).offset(x: -4, y: 2)
                            .transition(.scale)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(Text(label))
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

enum TodoStyle {
    static let late = Color(red: 1, green: 0.45, blue: 0.4)
    static let font = NSFont.systemFont(ofSize: 12)
    static let rowHeight: CGFloat = 22
}

// MARK: - List

struct TodoListView: View {
    @Binding var isTyping: Bool
    let leadingSpace: CGFloat
    @ObservedObject private var model = TodoModel.shared
    @State private var hoveredID: String?
    /// Rows arrive one after the other when the list opens.
    @State private var hasArrived = false
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 5) {
            switch model.access {
            case .granted:
                TodoField(isTyping: $isTyping)
                    .padding(.leading, isTyping ? 0 : leadingSpace)
                content
            case .notAsked:
                TodoNotice(symbol: "checklist", title: "Your reminders, in the notch", button: "Allow access") { model.requestAccess() }
            case .denied:
                TodoNotice(symbol: "lock", title: "No access to Reminders", button: "Open System Settings") {
                    KxislandPermissions.openPrivacy("Privacy_Reminders")
                }
            case .noLists:
                TodoNotice(symbol: "list.bullet", title: "No reminder list is turned on", button: "Choose lists") {
                    SettingsNavigator.shared.go(to: .calendar)
                    SettingsWindowController.shared.showWindow()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? TodoMotion.reduced : TodoMotion.list, value: model.saveFailed)
        .onAppear { withAnimation { hasArrived = true } }
        .onDisappear { isTyping = false }
    }

    @ViewBuilder
    private var content: some View {
        if model.saveFailed {
            Text("Reminders couldn't save that. Try again.")
                .font(.system(size: 10))
                .foregroundStyle(TodoStyle.late)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .transition(.opacity)
                .task(id: model.failedAt) {
                    // Starts over when the notch closes before the time is up.
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { model.failureSeen() }
                }
        }
        if model.isLoaded && model.items.isEmpty {
            TodoAllDone()
                .transition(reduceMotion ? .opacity : .todoBlur(scale: 0.9))
        } else {
            rows
        }
    }

    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        TodoRow(
                            item: item,
                            isDone: model.ticked.contains(item.id),
                            isNew: model.addedID == item.id,
                            highlight: hoveredID == item.id ? highlight : nil
                        )
                        .onHover { inside in
                            withAnimation(TodoMotion.highlight) {
                                if inside { hoveredID = item.id } else if hoveredID == item.id { hoveredID = nil }
                            }
                        }
                        .opacity(hasArrived ? 1 : 0)
                        .offset(y: hasArrived || reduceMotion ? 0 : 10)
                        .animation(TodoMotion.list.delay(0.04 * Double(min(index, 5))), value: hasArrived)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .todoBlur(y: -12, scale: 0.94),
                            removal: .todoBlur(x: 18)
                        ))
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)
            .mask {
                // Rows fade out at the edges instead of being cut. The top one is
                // no taller than the empty part of a row, so the first is whole.
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 6)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
                }
            }
            .onChange(of: model.items.map(\.id)) { _, ids in
                guard let id = model.addedID, ids.contains(id), id != scrolledID else { return }
                scrolledID = id
                withAnimation(reduceMotion ? nil : TodoMotion.list) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    /// The new row already scrolled to: later changes must not pull the list back.
    @State private var scrolledID: String?
}

// MARK: - Row

private struct TodoRow: View {
    let item: TodoItem
    let isDone: Bool
    let isNew: Bool
    /// The namespace of the grey bar under the pointer, for the row that has it.
    let highlight: Namespace.ID?
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = 0.0

    var body: some View {
        HStack(spacing: 5) {
            TodoCheck(isDone: isDone, color: item.colour.color) { TodoModel.shared.toggle(item) }
            Button(action: openInReminders) {
                HStack(spacing: 6) {
                    Text(verbatim: item.title)
                        .font(Font(TodoStyle.font))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .opacity(isDone ? 0.4 : 1)
                        .overlay {
                            TodoScribble(seed: item.id.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF })
                                .trim(from: 0, to: isDone ? 1 : 0)
                                .stroke(.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                                .opacity(isDone ? 1 : 0)
                                .animation(reduceMotion ? nil : .easeInOut(duration: isDone ? 0.45 : 0.2), value: isDone)
                        }
                    Spacer(minLength: 0)
                    TodoDueLabel(item: item)
                        .opacity(isDone ? 0 : 1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: item.title))
        }
        .animation(.easeOut(duration: 0.25), value: isDone)
        .padding(.leading, 3)
        .padding(.trailing, 6)
        .frame(height: TodoStyle.rowHeight)
        .background {
            if let highlight {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.white.opacity(0.08))
                    .matchedGeometryEffect(id: "highlight", in: highlight)
            }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(item.colour.color.opacity(0.35 * glow)))
        .onAppear {
            guard isNew else { return }
            glow = 1
            withAnimation(.easeOut(duration: 1.1).delay(0.25)) { glow = 0 }
        }
    }

    private func openInReminders() {
        guard let id = item.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "x-apple-reminderkit://remcdreminder/\(id)") else { return }
        openURL(url)
    }
}

private struct TodoCheck: View {
    let isDone: Bool
    let color: Color
    let action: () -> Void
    @State private var burst: CGFloat = 1
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            if !isDone && !reduceMotion {
                burst = 0
                withAnimation(.easeOut(duration: 0.5)) { burst = 1 }
            }
            action()
        } label: {
            ZStack {
                Circle().strokeBorder(color, lineWidth: 1.5)
                Circle().fill(color.opacity(isHovering && !isDone ? 0.3 : 0))
                Circle().fill(color).scaleEffect(isDone ? 1 : 0.01).opacity(isDone ? 1 : 0)
                TodoCheckMark()
                    .trim(from: 0, to: isDone ? 1 : 0)
                    .stroke(.white, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    .opacity(isDone ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.22).delay(isDone ? 0.08 : 0), value: isDone)
            }
            .frame(width: 14, height: 14)
            .animation(reduceMotion ? nil : TodoMotion.check, value: isDone)
            .overlay { TodoSparks(progress: burst).stroke(color, style: StrokeStyle(lineWidth: 1.4, lineCap: .round)) }
            .frame(width: 22, height: TodoStyle.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(Text(isDone ? "Mark as incomplete" : "Mark as complete"))
    }
}

private struct TodoDueLabel: View {
    let item: TodoItem

    var body: some View {
        let due = TodoRules.due(item, now: Date())
        if let text = Self.text(due, date: item.due) {
            Text(verbatim: text)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(due.isLate ? TodoStyle.late : .gray)
                .lineLimit(1)
                .fixedSize()
        }
    }

    static func text(_ due: TodoDue, date: Date?) -> String? {
        switch due {
        case .none: return nil
        case .today: return String(localized: "todo.today")
        case .time(let time, _): return time.formatted(date: .omitted, time: .shortened)
        case .overdue(days: 1): return String(localized: "Yesterday")
        case .overdue(let days) where days <= 30: return String(localized: "\(days) days ago")
        case .overdue: return date?.formatted(.dateTime.year(.twoDigits).month(.defaultDigits).day())
        }
    }
}

// MARK: - Field

/// A button until it is clicked. Only then does the notch take the keyboard, so
/// opening the Home tab never steals typing from the app in front.
private struct TodoField: View {
    @Binding var isTyping: Bool
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var model = TodoModel.shared
    @FocusState private var isFocused: Bool
    @State private var window: NSWindow?
    @State private var holdsKeyboard = false
    @State private var trail: CGFloat = 1
    @State private var dust: TodoDust?
    @State private var isHovering = false
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canAdd: Bool { TodoRules.title(from: model.draft) != nil }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isTyping ? Color.effectiveAccent : .gray)
                .rotationEffect(.degrees(isTyping && !reduceMotion ? 90 : 0))
            text
            trailing
        }
        .padding(.leading, 9)
        .padding(.trailing, 4)
        .frame(height: HomeSideSwitch.height)
        .background(Capsule().fill(.white.opacity(isTyping ? 0.13 : isHovering ? 0.12 : 0.08)))
        .overlay(Capsule().strokeBorder(Color.effectiveAccent.opacity(isTyping ? 0.55 : 0), lineWidth: 1))
        .overlay { if trail < 1 { TodoTrail(progress: trail, color: .white) } }
        .contentShape(Capsule())
        .onTapGesture { if !isTyping { begin() } }
        .accessibilityAddTraits(isTyping ? [] : .isButton)
        .onHover { isHovering = $0 }
        .background(TodoWindowReader(window: $window))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            // Another window took over: stop typing, keep the text.
            if holdsKeyboard, note.object as? NSWindow === window { end() }
        }
        .onChange(of: isFocused) { _, focused in if !focused && holdsKeyboard && window?.isKeyWindow == true { end() } }
        .onChange(of: isTyping) { _, typing in if !typing { end() } } // the page was switched
        .onDisappear { end() }
    }

    private var hint: Text { Text("Add a to-do…").foregroundStyle(.gray) }

    private var text: some View {
        ZStack(alignment: .leading) {
            if isTyping {
                // The field's own prompt: it also makes way for what an input
                // method has not committed yet, which `draft` does not have.
                TextField("", text: $model.draft, prompt: dust == nil ? hint : nil)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit(submit)
                    .onExitCommand { end() }
                    .foregroundStyle(.white)
            }
            if !isTyping {
                if model.draft.isEmpty {
                    hint.opacity(dust == nil ? 1 : 0).allowsHitTesting(false)
                } else {
                    Text(verbatim: model.draft).foregroundStyle(.white.opacity(0.8))
                }
            }
            if let dust {
                TodoDustView(dust: dust).frame(height: 16).id(dust.start)
            }
        }
        .font(Font(TodoStyle.font))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GeometryReader { space in
            Color.clear.onAppear { width = space.size.width }.onChange(of: space.size.width) { _, new in width = new }
        })
    }

    @ViewBuilder
    private var trailing: some View {
        if isTyping {
            Button(action: submit) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 17, height: 17)
                    .background(Circle().fill(canAdd ? Color.effectiveAccent : .white.opacity(0.12)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canAdd)
            .animation(TodoMotion.highlight, value: canAdd)
            .accessibilityLabel(Text("Add"))
            .transition(.scale(scale: 0.4).combined(with: .opacity))
        } else if model.remaining > 0 {
            Text(verbatim: "\(model.remaining)")
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(model.hasLate() ? TodoStyle.late : .gray)
                .contentTransition(.numericText(value: Double(model.remaining)))
                .animation(TodoMotion.list, value: model.remaining)
                .padding(.horizontal, 5)
                .accessibilityLabel(Text("\(model.remaining) to do"))
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        }
    }

    // MARK: Typing

    private func begin() {
        guard !holdsKeyboard else { return }
        holdsKeyboard = true
        ClaudeChatKeyboard.allow()
        // As for a menu: the notch stays open while the pointer is elsewhere.
        vm.isTypingTodo = true
        withAnimation(reduceMotion ? TodoMotion.reduced : TodoMotion.mode) { isTyping = true }
        if !reduceMotion {
            trail = 0
            withAnimation(.easeInOut(duration: 1)) { trail = 1 }
        }
        DispatchQueue.main.async {
            guard holdsKeyboard else { return }
            window?.makeKey()
            focus()
        }
    }

    /// Puts the caret after the text. The field selects it all by itself, and
    /// the next key would then replace a draft.
    private func focus() {
        isFocused = true
        DispatchQueue.main.async {
            guard let editor = window?.firstResponder as? NSTextView else { return }
            editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        }
    }

    private func end() {
        guard holdsKeyboard else { return }
        holdsKeyboard = false
        isFocused = false
        ClaudeChatKeyboard.release()
        vm.isTypingTodo = false
        withAnimation(reduceMotion ? TodoMotion.reduced : TodoMotion.mode) { isTyping = false }
    }

    /// Return adds and stays ready for the next one; with nothing typed it ends.
    private func submit() {
        guard canAdd else { return end() }
        let typed = model.draft
        let isAdded = model.addDraft()
        focus()
        guard isAdded else { return }
        guard !reduceMotion, let dust = TodoDust(text: typed, font: TodoStyle.font, width: width) else { return }
        self.dust = dust
        DispatchQueue.main.asyncAfter(deadline: .now() + TodoDust.duration + 0.05) {
            if self.dust == dust { withAnimation(.easeOut(duration: 0.2)) { self.dust = nil } }
        }
    }
}

private struct TodoWindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    final class Reader: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = window
            DispatchQueue.main.async { [onWindow] in onWindow?(window) }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.onWindow = { window = $0 }
        return view
    }

    func updateNSView(_ view: Reader, context: Context) {}
}

// MARK: - Nothing to show

private struct TodoAllDone: View {
    @State private var isDrawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle()
                    .trim(from: 0, to: isDrawn ? 1 : 0)
                    .stroke(Color.green.gradient, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                TodoCheckMark()
                    .trim(from: 0, to: isDrawn ? 1 : 0)
                    .stroke(.green, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.3).delay(0.45), value: isDrawn)
            }
            .frame(width: 26, height: 26)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.55).delay(0.1), value: isDrawn)
            Text("All done")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
                .modifier(TodoShine())
            Text("Nothing left for today")
                .font(.system(size: 10))
                .foregroundStyle(.gray)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { isDrawn = true }
    }
}

private struct TodoNotice: View {
    let symbol: String
    let title: LocalizedStringKey
    let button: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.gray)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Button(action: action) {
                Text(button)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: 22)
                    .background(Capsule().fill(Color.effectiveAccent))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
