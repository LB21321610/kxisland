//
//  NotchBuddyDirector.swift
//  boringNotch
//
//  kxisland: tells the notch buddy what to do. Once a second, while the buddy
//  can be seen, it looks at the weather, the clock, the battery and how long
//  the Mac has been idle, and asks BuddyPlanner (BuddyActs.swift) whether an act
//  is due. Headphones, power, a used-up quota, an event and the unlocked screen
//  come in as they happen, and so do a new song and everything Claude does. Also
//  watches the pointer for the eyes and listens to the music for its beat. One
//  for all displays, so every buddy does the same.
//

import AppKit
import Combine
import Defaults
import EventKit
import OpenIslandCore

enum NotchBuddySettings {
    static let followsKey = "kxisland.buddyFollowsPointer"
    static let reactsKey = "kxisland.buddyReacts"
    static let staysKey = "kxisland.buddyStays"

    static var followsPointer: Bool { UserDefaults.standard.object(forKey: followsKey) as? Bool ?? true }
    /// To the weather, the time and the Mac.
    static var reacts: Bool { UserDefaults.standard.object(forKey: reactsKey) as? Bool ?? true }

    /// While music plays and Claude works, in place of the audio bars and the running dots.
    static var stays: Bool { UserDefaults.standard.object(forKey: staysKey) as? Bool ?? true }

    /// The buddy wants the forecast.
    static var usesWeather: Bool { Defaults[.showNotHumanFace] && reacts }
}

@MainActor
final class NotchBuddyDirector {
    static let shared = NotchBuddyDirector()

    private var planner = BuddyPlanner()
    private var dice = SystemRandomNumberGenerator()
    private let stages = NSHashTable<NotchBuddyStage>.weakObjects()
    private var life: Task<Void, Never>?
    /// The clips on show end about then.
    private var busyUntil = Date.distantPast
    /// Until then a long act is on show, which may be broken off.
    private var longUntil = Date.distantPast
    private var world = BuddyWorld()

    private var pointerMonitors: [Any] = []
    private var circles = BuddyCircles()
    private var wavedAt = Date.distantPast
    private var cancellables: Set<AnyCancellable> = []
    private var calendarReadAt = Date.distantPast
    private var knownEvents: Set<String> = []

    private var shift = BuddyShift()
    /// The finished turn it has celebrated last.
    private var celebrated: UUID?
    private var lastStep = Date.distantPast
    private var beat = BuddyBeat()
    private var isHearing = false
    private var tunedInAt = Date.distantFuture
    private var lastRecord = Date.distantPast

    var pose: BuddyPose { planner.pose }
    var work: BuddyWork { world.work ?? .busy }
    var isMusicPlaying: Bool {
        #if DEBUG
        if let debugWorld { return debugWorld.isMusicOn }
        #endif
        return MusicManager.shared.isPlaying
    }
    /// nil: no beat to go by (quiet, or the sound is not to be had).
    var pulse: BuddyBeat.Pulse? { beat.pulse(at: CACurrentMediaTime()) }
    var isNight: Bool { world.isNight }
    var isFalling: Bool { world.sky?.isFalling == true }
    /// Somebody is at the Mac, and there is power to spare: breathing costs a little, and goes on all day.
    /// Not from `world`, which knows of no idle time when the buddy is not to react to it.
    var isWatched: Bool { idle < 60 && !ProcessInfo.processInfo.isLowPowerModeEnabled }
    /// Seconds since any input.
    private var idle: TimeInterval {
        #if DEBUG
        if let debugWorld { return debugWorld.idle }
        #endif
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    private init() {}

    // MARK: Stages

    func enter(_ stage: NotchBuddyStage) {
        if cancellables.isEmpty { listen() }
        stages.add(stage)
        BuddySkinStore.shared.begin()
        if life == nil {
            world = look(at: Date())
            planner.rest(world, now: Date())
            life = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1), tolerance: .seconds(0.3))
                    if !Task.isCancelled { self?.tick() }
                }
            }
        }
        stage.rest()
        watchPointer()
    }

    func leave(_ stage: NotchBuddyStage) {
        stages.remove(stage)
        guard stages.allObjects.isEmpty else { return }
        life?.cancel()
        life = nil
        watchPointer()
        hearMusic(false)
    }

    /// Nothing else until these clips are over; only a long one is broken off for what cannot wait.
    func wait(for acts: [BuddyAct]) {
        busyUntil = Date().addingTimeInterval(acts.reduce(0.5) { $0 + planner.repertoire.length(of: $1) / rate(of: $1) + 0.2 })
        longUntil = acts.contains { planner.repertoire.length(of: $0) > BuddyPlanner.patience } ? busyUntil : .distantPast
    }

    /// Claude has finished. Every display asks for it; `turn` is the same for all of them.
    func celebrate(_ turn: UUID) {
        guard turn != celebrated else { return }
        celebrated = turn
        planner.report(.cheer, now: Date(), within: 10)
        tick()
    }

    /// The act that just earned medals on this play; later stages flash when they finish it too.
    private var flashedAct: BuddyAct?

    /// A clip played through on a live, visible stage.
    /// Preview never comes here, nor does anything under Reduce Motion, which plays
    /// no clips. Unlock shows stay separate: later a clap for one medal, a bigger
    /// show for a class or the set, played with `awardsMedals: false`.
    func finished(_ act: BuddyAct, on stage: NotchBuddyStage) {
        let gained = BuddyMedalStore.shared.sawLive(act)
        if !gained.isEmpty {
            flashedAct = act
            ClaudeIslandModel.logger.info("buddy medal: \(gained.map(\.rawValue).joined(separator: ", "), privacy: .public)")
            // Later: play the unlock show for BuddyMedalUnlockTier.highest(in: gained), with awardsMedals false.
        }
        if flashedAct == act { stage.flashMedal() }
    }

    /// The dances go as fast as the music, within reason.
    func rate(of act: BuddyAct) -> Double {
        guard act.start == .listening, act.end == .listening, let pulse else { return 1 }
        return min(max(BuddyBeat.usual / pulse.period, 0.8), 1.3)
    }

    // MARK: What next

    private func tick() {
        let now = Date()
        world = look(at: now)
        watchPointer()
        giveSkins(now)
        let seen = stages.allObjects.filter(\.isSeen)
        if !seen.isEmpty, idle < 60 { countDay(now) }
        // Those that cannot be seen change without a show.
        defer {
            stages.allObjects.forEach { $0.rest() }
            // Reads the sound for the beat only if the audio bars may read it, too.
            hearMusic(pose.hasHeadphones && !seen.isEmpty && !MascotMotion.isReduced && Defaults[.useMusicVisualizer])
            if !pose.hasHeadphones { tunedInAt = .distantFuture } else if tunedInAt > now { tunedInAt = now }
            if !pose.isOccupied { NotchBuddyReels.of(BuddySkinStore.shared.worn).forget() }
        }
        guard !seen.isEmpty, !MascotMotion.isReduced else { return planner.rest(world, now: now) }
        readCalendar(now)
        guard !seen.contains(where: \.isSwapping) else { return }
        let isWoken = pose == .asleep && world.pose != .asleep, isBusy = now < busyUntil || seen.contains(where: \.isPerforming)
        guard !isBusy || isWoken || (now < longUntil && planner.isCalled(world, now: now)), let acts = planner.next(world, now: now, using: &dice) else { return }
        play(acts, on: seen)
    }

    private func play(_ acts: [BuddyAct], on stages: [NotchBuddyStage]) {
        ClaudeIslandModel.logger.info("buddy: \(acts.map(\.rawValue).joined(separator: ", "), privacy: .public)")
        wait(for: acts)
        flashedAct = nil
        stages.forEach { $0.perform(acts) }
    }

    /// A new skin only flashes, like a medal; the shop in Settings has it.
    private func giveSkins(_ now: Date) {
        let given = BuddySkinStore.shared.collect(now: now)
        guard !given.isEmpty else { return }
        ClaudeIslandModel.logger.info("buddy skin: \(given.map(\.rawValue).joined(separator: ", "), privacy: .public)")
        stages.allObjects.forEach { $0.flashSkin() }
    }

    /// The first time today that somebody is here to see it. What the day brings only flashes, too.
    private func countDay(_ now: Date) {
        let given = BuddyOutfitStore.shared.checkIn(now: now)
        guard !given.isEmpty else { return }
        ClaudeIslandModel.logger.info("buddy day \(BuddyOutfitStore.shared.days.count): \(given.map(\.rawValue).joined(separator: ", "), privacy: .public)")
        stages.allObjects.forEach { $0.flashSkin() }
    }

    /// Another skin was chosen in Settings: where it can be seen, the old one pulls it in.
    private func swap() {
        planner.repertoire = BuddySkinStore.shared.repertoire
        busyUntil = .distantPast
        // The new one begins with what there is to do now: whoever chose it has just woken the old one.
        let now = Date()
        world = look(at: now)
        planner.rest(world, now: now)
        stages.allObjects.forEach { $0.swap(to: BuddySkinStore.shared.worn) }
    }

    /// Something else was put on, or taken off.
    private func dress() {
        planner.repertoire = BuddySkinStore.shared.repertoire
        busyUntil = .distantPast
        stages.allObjects.forEach { $0.dress() }
    }

    private func look(at now: Date) -> BuddyWorld {
        #if DEBUG
        if let debugWorld { return debugWorld }
        #endif
        var world = BuddyWorld()
        if NotchBuddySettings.stays {
            world.work = work(at: now)
            world.workedFor = shift.since.map(now.timeIntervalSince) ?? 0
            // Without the music row, the row it stands in is Claude's.
            let music = MusicManager.shared
            world.isMusicOn = (music.isPlaying || !music.isPlayerIdle) && (BoringViewCoordinator.shared.musicLiveActivityEnabled || world.work == nil)
        }
        guard NotchBuddySettings.reacts else { return world }
        let calendar = Calendar.current, clock = calendar.dateComponents([.hour, .minute], from: now)
        let battery = BatteryStatusViewModel.shared, weather = WeatherModel.shared
        if let forecast = weather.forecast, let fetchedAt = weather.fetchedAt { world.sky = BuddySky(forecast, fetchedAt: fetchedAt, now: now) }
        world.minute = (clock.hour ?? 12) * 60 + (clock.minute ?? 0)
        world.isNewYear = BuddyWorld.isNewYear(now, calendar: calendar)
        world.isChristmas = BuddyWorld.isChristmas(now, calendar: calendar)
        world.isBatteryLow = battery.levelBattery > 0 && Int(battery.levelBattery) <= BuddyWorld.lowBattery && !battery.isPluggedIn
        world.idle = idle
        return world
    }

    /// nil: nobody works, or the closed notch is not to show it.
    private func work(at now: Date) -> BuddyWork? {
        let claude = ClaudeIslandModel.shared
        guard case .running = claude.closedActivityMode else { return nil }
        let isToolRunning = ClaudeIslandModel.runningSessions(in: claude.state).contains { $0.currentToolName != nil }
        return BuddyWork(quiet: now.timeIntervalSince(lastStep), isToolRunning: isToolRunning)
    }

    // MARK: Things that happen

    private func report(_ act: BuddyAct, within: TimeInterval = 12) {
        guard NotchBuddySettings.reacts else { return }
        planner.report(act, now: Date(), within: within)
    }

    private func listen() {
        planner.repertoire = BuddySkinStore.shared.repertoire
        BuddySkinStore.shared.$worn
            .removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.swap() }
            .store(in: &cancellables)
        // What another skin puts on is not seen: this one goes on with what it is doing.
        BuddyOutfitStore.shared.$outfits.zip(BuddyOutfitStore.shared.$outfits.dropFirst())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] before, now in
                let skin = BuddySkinStore.shared.worn
                if before[skin] != now[skin] { self?.dress() }
            }
            .store(in: &cancellables)
        BatteryStatusViewModel.shared.$isPluggedIn
            .removeDuplicates().dropFirst().filter { $0 }
            .sink { [weak self] _ in self?.report(.plug) }
            .store(in: &cancellables)
        DeviceBatteryModel.shared.$banner
            .compactMap { $0 }.filter { $0.reason == .connected && $0.kind == .headphones }.removeDuplicates { $0.id == $1.id }
            .sink { [weak self] _ in self?.report(.music) }
            .store(in: &cancellables)
        ClaudeQuotaAlertModel.shared.$current
            .compactMap { $0 }.filter { $0.level == .exhausted || $0.isUsedUp }.removeDuplicates { $0.id == $1.id }
            .sink { [weak self] _ in self?.report(.flag) }
            .store(in: &cancellables)
        DistributedNotificationCenter.default().publisher(for: Notification.Name("com.apple.screenIsUnlocked"))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.report(.wave) }
            .store(in: &cancellables)
        MusicManager.shared.$songTitle
            .removeDuplicates().dropFirst().debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.newSong() }
            .store(in: &cancellables)
        ClaudeIslandModel.shared.steps
            .sink { [weak self] in self?.stepped() }
            .store(in: &cancellables)
        ClaudeIslandModel.shared.$state
            .sink { [weak self] in self?.workChanged($0) }
            .store(in: &cancellables)
    }

    // MARK: Music and work

    /// Not when the music has only just started, and not for every song of someone looking for one.
    private func newSong() {
        let now = Date()
        guard isMusicPlaying, pose == .listening, now.timeIntervalSince(tunedInAt) > 12, now.timeIntervalSince(lastRecord) > 60 else { return }
        lastRecord = now
        planner.report(.tuneRecord, now: now, within: 8)
    }

    private func hearMusic(_ isWanted: Bool) {
        guard isWanted != isHearing else { return }
        isHearing = isWanted
        MusicRhythmController.shared.hear(isWanted ? { [weak self] powers in self?.beat.hear(powers, at: CACurrentMediaTime()) } : nil)
    }

    /// A tool started or finished, or somebody asked for something.
    private func stepped() {
        lastStep = Date()
        if pose.isAtLaptop { stages.allObjects.forEach { $0.tap() } }
    }

    private func workChanged(_ state: SessionState) {
        let last = ClaudeIslandModel.runningSessions(in: state).map(\.updatedAt).max()
        shift.update(until: last?.addingTimeInterval(ClaudeIslandModel.runningStalenessWindow), now: Date())
    }

    /// An event that starts within five minutes; asked once a minute, and only with access to the calendar.
    private func readCalendar(_ now: Date) {
        guard NotchBuddySettings.reacts, now.timeIntervalSince(calendarReadAt) >= 60,
              EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        calendarReadAt = now
        Task {
            let calendars = CalendarManager.shared
            let events = await calendars.calendarService.events(from: now, to: now.addingTimeInterval(300), calendars: Array(calendars.selectedCalendarIDs))
            let next = events.filter { $0.type.isEvent && $0.type != .event(.declined) && !$0.isAllDay && $0.start > now }
            for event in next where knownEvents.insert("\(event.id) \(event.start.timeIntervalSince1970)").inserted { report(.alarm, within: 30) }
        }
    }

    // MARK: Pointer

    /// Mouse events need no permission. They are watched only while there is a buddy to look at them.
    private func watchPointer() {
        let isWanted = life != nil && NotchBuddySettings.followsPointer && !MascotMotion.isReduced
        guard isWanted == pointerMonitors.isEmpty else { return }
        guard isWanted else {
            pointerMonitors.forEach(NSEvent.removeMonitor)
            pointerMonitors = []
            return
        }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        pointerMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in MainActor.assumeIsolated { self?.pointerMoved() } },
            NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] event in
                MainActor.assumeIsolated { self?.pointerMoved() }
                return event
            },
        ].compactMap { $0 }
    }

    private func pointerMoved() {
        // Up at once.
        guard pose != .asleep else { return tick() }
        let point = NSEvent.mouseLocation
        if circles.moved(x: point.x, y: point.y, at: ProcessInfo.processInfo.systemUptime) {
            planner.report(.dizzy, now: Date(), within: 4)
            tick()
        }
        for stage in stages.allObjects {
            // It says hello when the pointer comes by, but not every time.
            if stage.isNear(point), Date().timeIntervalSince(wavedAt) > 20 * 60 {
                wavedAt = Date()
                planner.report(.wave, now: Date(), within: 4)
            }
            stage.pointerMoved(to: point)
        }
    }

    #if DEBUG
    // MARK: Debug

    private var debugWorld: BuddyWorld?

    /// "buddy:…" (see ClaudeIslandDebugControl).
    func debug(_ command: String) {
        let parts = command.split(separator: ":", maxSplits: 1).map(String.init), argument = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "act": play(argument.split(separator: ",").compactMap { BuddyAct(rawValue: String($0)) }, on: stages.allObjects)
        case "event": if let act = BuddyAct(rawValue: argument) { report(act) }
        case "world": debugWorld = argument == "off" ? nil : Self.world(argument)
        case "look":
            let place = argument.split(separator: ",").compactMap { Double($0) }
            if place.count == 2 { stages.allObjects.forEach { $0.look(at: CGPoint(x: place[0], y: place[1])) } }
        case "pet": NotchBuddyPreview.shared.play(BuddyAct(rawValue: argument) ?? .pant)
        case "step": stepped()
        case "skins":
            let store = BuddySkinStore.shared
            if argument == "reset" { store.reset(since: nil); store.begin() }
            // "since=<hours>": the buddy came that long ago.
            if argument.hasPrefix("since="), let hours = Double(argument.dropFirst(6)) { store.reset(since: Date().addingTimeInterval(-hours * 3600)) }
            if let skin = BuddySkin(rawValue: argument) { store.wear(skin) }
            ClaudeIslandModel.logger.notice("buddy skins: owned=\(store.wardrobe.ids, privacy: .public) worn=\(store.worn.rawValue, privacy: .public) ready=\(BuddySkin.allCases.filter(store.isReady).map(\.rawValue), privacy: .public) wait=\(store.wardrobe.wait(for: .gem, now: Date()) ?? -1) unseen=\(store.hasUnseen)")
        case "days": BuddyOutfitStore.shared.reset(days: Int(argument) ?? 0)
        case "wear": argument.split(separator: ",").compactMap { BuddyPiece(rawValue: String($0)) }.forEach(BuddyOutfitStore.shared.toggle)
        case "medals":
            if argument == "reset" { BuddyMedalStore.shared.reset() }
            let earned = BuddyMedalStore.shared.book.ids.joined(separator: ",")
            ClaudeIslandModel.logger.notice("buddy medals: \(earned.isEmpty ? "none" : earned, privacy: .public) unseen=\(BuddyMedalStore.shared.hasUnseen)")
        default:
            let tempo = pulse.map { String(format: "%.1f bpm", 60 / $0.period) } ?? "none"
            let state = "stages=\(stages.allObjects.count) seen=\(stages.allObjects.filter(\.isSeen).count) pose=\(pose.rawValue) busy=\(max(0, Int(busyUntil.timeIntervalSinceNow))) pointer=\(!pointerMonitors.isEmpty) beat=\(tempo) world=\(world)"
            ClaudeIslandModel.logger.notice("buddy: \(state, privacy: .public)")
        }
    }

    /// "rain,falling,feels=-20,gusts=60,minute=480,idle=400,battery,newyear,christmas,music,busy|waiting|thinking,worked=400"
    private static func world(_ text: String) -> BuddyWorld {
        let pairs = text.split(separator: ",").map { $0.split(separator: "=").map(String.init) }
        let values = Dictionary(pairs.map { ($0[0], $0.count > 1 ? Double($0[1]) ?? 1 : 1) }, uniquingKeysWith: { $1 })
        func has(_ key: String) -> Bool { values[key] != nil }
        return BuddyWorld(
            sky: BuddySky(rain: has("rain"), snow: has("snow"), thunder: has("thunder"), isFalling: has("falling"), isSunny: has("sunny"),
                          feels: values["feels"] ?? 15, gusts: values["gusts"] ?? 0),
            minute: Int(values["minute"] ?? 960), isNewYear: has("newyear"), isChristmas: has("christmas"), isBatteryLow: has("battery"), idle: values["idle"] ?? 0,
            isMusicOn: has("music"), work: has("busy") ? .busy : has("waiting") ? .waiting : has("thinking") ? .thinking : nil, workedFor: values["worked"] ?? 0
        )
    }
    #endif
}
