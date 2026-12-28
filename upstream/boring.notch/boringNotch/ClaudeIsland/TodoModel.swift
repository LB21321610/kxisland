//
//  TodoModel.swift
//  boringNotch
//
//  kxisland: the to-do list on the Home tab. The to-dos are Apple Reminders:
//  nothing is kept here but the text being typed, so whatever is added on the
//  iPhone or by Siri shows up, and the other way round.
//

import Combine
import Defaults
@preconcurrency import EventKit
import SwiftUI
import os

/// What the Home tab shows next to the player.
enum HomeSideMode: String, Defaults.Serializable {
    case calendar, todo

    static var isColumnShown: Bool { Defaults[.showCalendar] || Defaults[.showTodo] }
}

enum TodoAccess: Equatable {
    case notAsked, denied, granted
    /// Allowed, but every reminder list is turned off in Settings.
    case noLists
}

enum TodoError: Error { case noList, notFound }

@MainActor
protocol TodoStore {
    var access: TodoAccess { get }
    /// Every reminder not done yet, in the lists chosen in Settings.
    func open() async -> [TodoItem]
    /// Returns the new reminder's ID.
    func add(_ title: String) throws -> String
    func complete(_ id: String) throws
}

// MARK: - Apple Reminders

@MainActor
struct RemindersTodoStore: TodoStore {
    /// The calendar's own store: one connection, one permission.
    private var store: EKEventStore { CalendarManager.shared.calendarService.store }

    /// IDs of the lists chosen in Settings > Calendar; nil means all.
    private var shown: Set<String>? {
        if case .selected(let ids) = Defaults[.calendarSelectionState] { return ids }
        return nil
    }

    private var lists: [EKCalendar] {
        store.calendars(for: .reminder).filter { shown?.contains($0.calendarIdentifier) ?? true }
    }

    var access: TodoAccess {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: return shown != nil && lists.isEmpty ? .noLists : .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    func open() async -> [TodoItem] {
        let lists = lists
        guard !lists.isEmpty else { return [] }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: lists)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).map(TodoItem.init))
            }
        }
    }

    func add(_ title: String) throws -> String {
        let writable = store.calendars(for: .reminder).filter(\.allowsContentModifications)
        let id = TodoRules.listForNew(defaultID: store.defaultCalendarForNewReminders()?.calendarIdentifier,
                                      writable: writable.map(\.calendarIdentifier), shown: shown)
        guard let list = writable.first(where: { $0.calendarIdentifier == id }) else { throw TodoError.noList }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = list
        try store.save(reminder, commit: true)
        return reminder.calendarItemIdentifier
    }

    func complete(_ id: String) throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { throw TodoError.notFound }
        reminder.isCompleted = true
        try store.save(reminder, commit: true)
    }
}

private extension TodoItem {
    init(_ reminder: EKReminder) {
        let components = reminder.dueDateComponents
        self.init(id: reminder.calendarItemIdentifier,
                  title: reminder.title ?? "",
                  due: components.flatMap(TodoRules.date),
                  hasTime: components?.hour != nil,
                  created: reminder.creationDate)
        if let colour = reminder.calendar?.color?.usingColorSpace(.sRGB) {
            self.colour = Colour(red: colour.redComponent, green: colour.greenComponent, blue: colour.blueComponent)
        }
    }
}

// MARK: - Model

@MainActor
final class TodoModel: ObservableObject {
    static let shared = TodoModel()
    static let logger = Logger(subsystem: "theboringteam.boringnotch", category: "Todo")

    @Published private(set) var access: TodoAccess
    /// False until the first read: an empty list is not "all done" before that.
    @Published private(set) var isLoaded = false
    /// In the order shown. Ticked ones stay until they are saved.
    @Published private(set) var items: [TodoItem] = []
    /// Ticked but not saved yet: another click takes the tick back.
    @Published private(set) var ticked: Set<String> = []
    /// Kept while the notch is closed, so nothing typed is lost.
    @Published var draft = ""
    /// The to-do just added, for the list to scroll to and light up. Forgotten
    /// a moment after it shows, or that would happen on every opening.
    @Published private(set) var addedID: String?
    /// When saving last failed. Ticks are saved late, maybe with the notch
    /// closed, so this stays until the list has shown it (failureSeen).
    @Published private(set) var failedAt: Date?
    var saveFailed: Bool { failedAt != nil }

    private var store: any TodoStore = RemindersTodoStore()
    /// Goes up with every read and save; a read that started before the last
    /// one is dropped, or a row just ticked away would come back for a moment.
    private var generation = 0
    private var saveTask: Task<Void, Never>?
    private var changeTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    /// How long a tick can be taken back.
    static let undoTime: Duration = .seconds(2.5)

    var remaining: Int { items.count - ticked.count }

    func hasLate(now: Date = Date()) -> Bool {
        items.contains { !ticked.contains($0.id) && TodoRules.due($0, now: now).isLate }
    }

    private init() {
        access = store.access
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { TodoModel.shared.remindersChanged() }
            },
            center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { TodoModel.shared.saveTicked() }
            },
        ]
    }

    // MARK: Reading

    func reload() {
        generation += 1
        let current = generation
        access = store.access
        guard access == .granted else {
            items = []
            isLoaded = false
            return
        }
        Task {
            let open = await store.open()
            guard current == generation else { return }
            let visible = TodoRules.visible(open, now: Date())
            let ids = Set(visible.map(\.id))
            withAnimation(isLoaded ? TodoMotion.list : nil) {
                if visible != items { items = visible }
                if !ticked.isSubset(of: ids) { ticked.formIntersection(ids) }
                isLoaded = true
            }
            if let addedID, ids.contains(addedID) { forgetAdded(addedID) }
        }
    }

    private func forgetAdded(_ id: String) {
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if addedID == id { addedID = nil }
        }
    }

    /// Several of these come for one change; read once.
    private func remindersChanged() {
        guard Defaults[.showTodo] else { return }
        changeTask?.cancel()
        changeTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            reload()
        }
    }

    func requestAccess() {
        Task {
            await CalendarManager.shared.checkReminderAuthorization()
            reload()
        }
    }

    // MARK: Writing

    /// Saves the draft as a new to-do. False when it is empty or was not saved
    /// (the draft stays then).
    @discardableResult
    func addDraft() -> Bool {
        guard let title = TodoRules.title(from: draft) else { return false }
        do {
            addedID = try store.add(title)
            draft = ""
            failedAt = nil
            reload()
            return true
        } catch {
            fail("add", error)
            return false
        }
    }

    /// Ticks or unticks. The ticked ones are saved together, a moment after the
    /// last click: until then it can be taken back, a repeating reminder has
    /// not moved on, and no row slides away under the pointer.
    func toggle(_ item: TodoItem) {
        if ticked.remove(item.id) == nil { ticked.insert(item.id) }
        saveTask?.cancel()
        guard !ticked.isEmpty else { return }
        saveTask = Task {
            try? await Task.sleep(for: Self.undoTime)
            guard !Task.isCancelled else { return }
            saveTicked()
        }
    }

    /// Saves the ticked ones now.
    func saveTicked() {
        saveTask?.cancel()
        guard !ticked.isEmpty else { return }
        let ids = ticked
        for id in ids {
            do { try store.complete(id) } catch { fail("complete", error) }
        }
        withAnimation(TodoMotion.list) {
            items.removeAll { ids.contains($0.id) }
            ticked = []
        }
        reload() // brings back what could not be saved, and a repeating one's next date
    }

    private func fail(_ what: String, _ error: Error) {
        Self.logger.error("\(what, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        failedAt = Date()
    }

    /// The message has been on screen long enough.
    func failureSeen() { failedAt = nil }

    #if DEBUG
    func debugUse(_ store: any TodoStore) {
        saveTask?.cancel()
        (items, ticked, isLoaded, addedID, failedAt) = ([], [], false, nil, nil)
        self.store = store
        reload()
    }
    #endif
}
