//
//  BuddyActs.swift
//  boringNotch
//
//  kxisland: everything the notch buddy can do, and the rules for when it does
//  what: some acts come at random, others when there is a reason (rain on the
//  way, an empty battery, lunch). Plain values and pure functions (Foundation
//  only), so they are tested outside the app: tools/dev/buddy-tests/run.sh.
//

import Foundation

/// How the buddy is between two acts; each has its own picture, `<prefix of the skin><raw value>.png`.
enum BuddyPose: String, CaseIterable {
    case standing
    /// Under its umbrella: rain now or soon.
    case umbrella
    /// In beanie and mittens: snow now or soon.
    case woolly
    /// On the floor in its nightcap: nobody has touched the Mac for a while.
    case asleep
    /// In headphones, moving with the beat: music plays.
    case listening
    /// Behind its laptop: Claude (or another agent) works.
    case working
    /// Behind its laptop in headphones: both at once.
    case jamming

    var hasHeadphones: Bool { self == .listening || self == .jamming }
    var isAtLaptop: Bool { self == .working || self == .jamming }

    /// Has its hands full: only does what belongs to this pose, unless something happens.
    var isOccupied: Bool { self == .asleep || hasHeadphones || isAtLaptop }

    /// The acts that lead here from standing.
    var enter: [BuddyAct] {
        switch self {
        case .standing: []
        case .umbrella: [.rainIn]
        case .woolly: [.snowIn]
        case .asleep: [.sleepIn]
        case .listening: [.tuneIn]
        case .working: [.workIn]
        case .jamming: [.tuneIn, .jamOpen]
        }
    }

    /// The acts that lead back to standing.
    var leave: [BuddyAct] {
        switch self {
        case .standing: []
        case .umbrella: [.rainOut]
        case .woolly: [.snowOut]
        case .asleep: [.sleepOut]
        case .listening: [.tuneOut]
        case .working: [.workOut]
        case .jamming: [.jamClose, .tuneOut]
        }
    }

    /// The acts from here to another pose. Headphones and laptop come and go one without the other.
    func way(to pose: BuddyPose) -> [BuddyAct] {
        switch (self, pose) {
        case (.working, .jamming): [.jamOn]
        case (.jamming, .working): [.jamOff]
        case (.listening, .jamming): [.jamOpen]
        case (.jamming, .listening): [.jamClose]
        default: leave + pose.enter
        }
    }
}

/// One clip, `<prefix of the skin><raw value>.mov`. It starts and ends on the picture of a pose.
enum BuddyAct: String, CaseIterable {
    // Whenever it feels like it.
    case pant, lick, dangle, gum, fly, yoyo, yawn, sneeze, peek, dance, lift, bungee, fish
    // The same, but only the little fish does them (BuddyRepertoire): her goldfish mouth, the long high note, her microphone in the air, …
    case goldfish, highNote = "highnote", toss = "mictoss", oops = "tongue", drink, teapot, beam
    // The weather.
    case rainIn = "rain_in", rainDrink = "rain_drink", rainBolt = "rain_bolt", rainOut = "rain_out"
    case snowIn = "snow_in", snowCatch = "snow_catch", snowHeap = "snow_heap", snowOut = "snow_out"
    case cold, wind, heat, shades
    // The time of day, and the day.
    case sleepIn = "sleep_in", sleepDream = "sleep_dream", sleepOut = "sleep_out"
    case coffee, burger, fireworks, santa
    // The Mac.
    case wave, dizzy, lowBattery = "lowbat", plug, music, flag, alarm
    /// Claude finished; ContentView has it played.
    case cheer
    // Music.
    case tuneIn = "tune_in", tuneGuitar = "tune_guitar", tuneDJ = "tune_dj", tuneSing = "tune_sing", tuneRecord = "tune_record", tuneOut = "tune_out"
    // Claude at work: whenever, while a command runs, while it thinks, after a while, after a long while.
    case workIn = "work_in", workSpark = "work_spark", workCoffee = "work_coffee", workDoze = "work_doze", workScratch = "work_scratch",
         workIdea = "work_idea", workSweat = "work_sweat", workSmoke = "work_smoke", workOut = "work_out"
    // Both: headphones on and off at the laptop, the laptop out and away in headphones; and what it does at work, in headphones.
    case jamOn = "jam_on", jamOff = "jam_off", jamOpen = "jam_open", jamClose = "jam_close"
    case jamSpark = "jam_spark", jamCoffee = "jam_coffee", jamDoze = "jam_doze", jamScratch = "jam_scratch",
         jamIdea = "jam_idea", jamSweat = "jam_sweat", jamSmoke = "jam_smoke"

    /// The same act without headphones.
    var plain: BuddyAct {
        switch self {
        case .jamSpark: .workSpark
        case .jamCoffee: .workCoffee
        case .jamDoze: .workDoze
        case .jamScratch: .workScratch
        case .jamIdea: .workIdea
        case .jamSweat: .workSweat
        case .jamSmoke: .workSmoke
        default: self
        }
    }

    /// Of the little monster's clip, or the little fish's where it has none; other skins have their own (BuddyRepertoire).
    var length: TimeInterval {
        switch self {
        case .jamOff: 1.4
        case .jamClose: 1.5
        case .jamOn: 1.6
        case .workOut: 1.7
        case .jamOpen: 1.9
        case .pant, .tuneOut: 2
        case .tuneIn, .workIn: 2.4
        case .lick, .wave: 2.5
        case .sleepOut, .oops: 2.7
        case .snowOut: 2.8
        case .cheer, .rainIn, .workSpark, .workScratch, .toss: 3
        case .rainOut: 3.1
        case .snowIn: 3.2
        case .workSweat: 3.4
        case .tuneRecord, .workIdea: 3.5
        case .peek, .rainDrink: 3.6
        case .rainBolt, .snowCatch, .snowHeap, .plug: 3.7
        case .yawn: 3.8
        case .dizzy, .alarm, .teapot, .beam: 3.9
        case .sneeze, .sleepIn: 4
        case .sleepDream: 4.1
        case .cold, .shades: 4.3
        case .flag, .workSmoke: 4.4
        case .coffee, .workCoffee: 4.5
        case .yoyo, .wind, .tuneGuitar, .tuneDJ, .tuneSing, .highNote, .drink: 4.6
        case .dangle, .lowBattery: 4.7
        case .dance: 4.75
        case .santa: 4.8
        case .lift, .heat, .burger, .music: 4.9
        case .gum, .fly, .fireworks, .workDoze: 5
        case .bungee: 5.8
        case .goldfish: 6.5
        case .fish: 7.1
        case .jamSpark, .jamCoffee, .jamDoze, .jamScratch, .jamIdea, .jamSweat, .jamSmoke: plain.length
        }
    }

    var start: BuddyPose {
        switch self {
        case .rainDrink, .rainBolt, .rainOut: .umbrella
        case .snowCatch, .snowHeap, .snowOut: .woolly
        case .sleepDream, .sleepOut: .asleep
        case .tuneGuitar, .tuneDJ, .tuneSing, .tuneRecord, .tuneOut, .jamOpen: .listening
        case .workSpark, .workCoffee, .workDoze, .workScratch, .workIdea, .workSweat, .workSmoke, .workOut, .jamOn: .working
        case .jamSpark, .jamCoffee, .jamDoze, .jamScratch, .jamIdea, .jamSweat, .jamSmoke, .jamOff, .jamClose: .jamming
        default: .standing
        }
    }

    var end: BuddyPose {
        switch self {
        case .rainIn, .rainDrink, .rainBolt: .umbrella
        case .snowIn, .snowCatch, .snowHeap: .woolly
        case .sleepIn, .sleepDream: .asleep
        case .tuneIn, .tuneGuitar, .tuneDJ, .tuneSing, .tuneRecord, .jamClose: .listening
        case .workIn, .workSpark, .workCoffee, .workDoze, .workScratch, .workIdea, .workSweat, .workSmoke, .jamOff: .working
        case .jamOn, .jamOpen, .jamSpark, .jamCoffee, .jamDoze, .jamScratch, .jamIdea, .jamSweat, .jamSmoke: .jamming
        default: .standing
        }
    }

    /// Much of it happens outside the notch, over whatever is there; so not too often.
    var isRoomy: Bool {
        switch self {
        case .dangle, .fly, .yoyo, .sneeze, .lift, .bungee, .fish, .wind, .coffee, .fireworks, .beam: true
        default: false
        }
    }
}

/// The weather, as far as the buddy cares.
struct BuddySky: Equatable {
    /// Falling now, or due soon.
    var rain = false
    var snow = false
    var thunder = false
    /// Rain or snow is falling right now.
    var isFalling = false
    var isSunny = false
    /// °C, km/h.
    var feels = 15.0
    var gusts = 0.0

    /// The umbrella goes up this long before the first drop.
    static let ahead: TimeInterval = 2 * 3600

    init(rain: Bool = false, snow: Bool = false, thunder: Bool = false, isFalling: Bool = false,
         isSunny: Bool = false, feels: Double = 15, gusts: Double = 0) {
        self.rain = rain
        self.snow = snow
        self.thunder = thunder
        self.isFalling = isFalling
        self.isSunny = isSunny
        self.feels = feels
        self.gusts = gusts
    }

    /// nil when the forecast is too old to go by.
    init?(_ forecast: WeatherForecast, fetchedAt: Date, now: Date) {
        guard now.timeIntervalSince(fetchedAt) <= WeatherAlertRules.maxForecastAge else { return nil }
        let hours = forecast.hours(from: now, count: 4).filter { $0.time < now.addingTimeInterval(Self.ahead) }
        guard let hour = hours.first, now.timeIntervalSince(hour.time) < 3600 else { return nil }
        func isWet(_ hour: WeatherForecast.Hour) -> Bool {
            [.rain, .thunder, .freezing].contains { WeatherAlertRules.hits(hour, $0, .light) }
        }
        func isSnowy(_ hour: WeatherForecast.Hour) -> Bool { WeatherAlertRules.hits(hour, .snow, .light) }
        // What it is doing outside, not just what was forecast for this hour.
        let seen = now.timeIntervalSince(forecast.current.time) < 3600 ? forecast.current.code : hour.code
        let snowsNow = Self.snowCodes.contains(seen) || isSnowy(hour)
        let rainsNow = Self.rainCodes.contains(seen) || isWet(hour)
        snow = snowsNow || hours.contains(where: isSnowy)
        rain = rainsNow || hours.contains(where: isWet)
        thunder = hours.contains { WeatherAlertRules.hits($0, .thunder, .light) }
        isFalling = snowsNow || rainsNow
        isSunny = hour.isDay && seen <= 1
        feels = hour.apparentTemperature ?? hour.temperature
        gusts = hour.windGusts ?? 0
    }

    /// WMO codes: drizzle, rain, showers, thunderstorms; snow and snow showers.
    private static let rainCodes = Set(51...67).union(80...82).union(95...99)
    private static let snowCodes = Set(71...77).union(85...86)
}

/// What Claude (or another agent) is doing, as far as one can tell from outside.
enum BuddyWork: Equatable {
    /// Tools start and finish.
    case busy
    /// A command has been running for a while.
    case waiting
    /// No tool runs, and nothing has happened for a while.
    case thinking

    static let quietAfter: TimeInterval = 8

    /// `quiet`: seconds since a tool last started or finished.
    init(quiet: TimeInterval, isToolRunning: Bool) {
        self = quiet < Self.quietAfter ? .busy : isToolRunning ? .waiting : .thinking
    }
}

/// Since when somebody works. One turn after the other counts as one piece of work.
struct BuddyShift {
    static let pause: TimeInterval = 20

    private(set) var since: Date?
    private var until = Date.distantPast

    /// `end`: until when those who work now count as working if nothing more is heard of them; nil: nobody works.
    mutating func update(until end: Date?, now: Date) {
        guard let end else { return until = min(until, now) }
        if since == nil || now.timeIntervalSince(until) > Self.pause { since = now }
        until = end
    }
}

/// What goes on around the buddy.
struct BuddyWorld: Equatable {
    /// nil: no weather, or none recent enough.
    var sky: BuddySky?
    /// Minutes after midnight. An ordinary afternoon unless told otherwise: no meal, no coffee.
    var minute = 16 * 60
    var isNewYear = false
    var isChristmas = false
    /// Low and not plugged in.
    var isBatteryLow = false
    /// Seconds since anyone touched the keyboard or the pointer.
    var idle: TimeInterval = 0
    var isMusicOn = false
    /// nil: nobody works.
    var work: BuddyWork?
    /// Seconds since the work began.
    var workedFor: TimeInterval = 0

    static let napAfter: TimeInterval = 5 * 60
    static let napAfterAtNight: TimeInterval = 2 * 60
    static let lowBattery = 20
    static let coldLimit = -10.0
    static let heatLimit = 30.0
    static let gustLimit = 50.0
    static let sweatsAfter: TimeInterval = 5 * 60
    static let smokesAfter: TimeInterval = 15 * 60

    var isNight: Bool { minute >= 23 * 60 || minute < 6 * 60 }

    var pose: BuddyPose {
        // Also when nobody is there: then all the more.
        if work != nil { return isMusicOn ? .jamming : .working }
        if isMusicOn { return .listening }
        if idle >= (isNight ? Self.napAfterAtNight : Self.napAfter) { return .asleep }
        if sky?.snow == true { return .woolly }
        if sky?.rain == true { return .umbrella }
        return .standing
    }

    /// The acts there is a reason for at the moment.
    var reasons: Set<BuddyAct> {
        var acts: Set<BuddyAct> = []
        if let sky {
            if sky.feels <= Self.coldLimit { acts.insert(.cold) }
            if sky.feels >= Self.heatLimit { acts.insert(.heat) }
            if sky.gusts >= Self.gustLimit { acts.insert(.wind) }
            if sky.isSunny { acts.insert(.shades) }
        }
        if (7 * 60..<10 * 60 + 30).contains(minute) || (14 * 60..<15 * 60 + 30).contains(minute) { acts.insert(.coffee) }
        if (11 * 60 + 30..<13 * 60).contains(minute) || (17 * 60 + 30..<19 * 60).contains(minute) { acts.insert(.burger) }
        if isNewYear { acts.insert(.fireworks) }
        if isChristmas { acts.insert(.santa) }
        if isBatteryLow { acts.insert(.lowBattery) }
        return acts
    }

    /// New Year's Eve after dark, New Year's Day, and the first three days of the lunar year (and its eve after dark).
    static func isNewYear(_ now: Date, calendar: Calendar) -> Bool {
        var lunar = Calendar(identifier: .chinese)
        lunar.timeZone = calendar.timeZone
        func day(_ date: Date) -> Bool {
            let sun = calendar.dateComponents([.month, .day], from: date), moon = lunar.dateComponents([.month, .day], from: date)
            return (sun.month == 1 && sun.day == 1) || (moon.month == 1 && moon.isLeapMonth != true && (1...3).contains(moon.day ?? 0))
        }
        return day(now) || (calendar.component(.hour, from: now) >= 19 && day(now.addingTimeInterval(86400)))
    }

    static func isChristmas(_ now: Date, calendar: Calendar) -> Bool {
        let day = calendar.dateComponents([.month, .day], from: now)
        return day.month == 12 && (24...26).contains(day.day ?? 0)
    }
}

/// Decides what the buddy does next. Asked once a second while it can be seen and does nothing.
struct BuddyPlanner {
    /// Seconds of standing about between two acts.
    static let pause: ClosedRange<Double> = 18...32
    static let pauseAsleep: ClosedRange<Double> = 45...90
    /// In headphones and at work it never stands still, so its acts can be further apart.
    static let pauseOccupied: ClosedRange<Double> = 25...50
    /// ... and at least this long after it has come into view.
    static let arrival: TimeInterval = 4
    static let roomyGap: TimeInterval = 150
    /// Gone for longer than this: it waves when it wakes up.
    static let missedAfter: TimeInterval = 15 * 60
    /// What happens waits this long for the act on show. A longer one (the little fish's whole dance) is broken off for it (`isCalled`).
    static let patience: TimeInterval = 10
    /// None of the last few acts comes again.
    private static let memory = 5

    /// What the skin it wears can do. Another skin forgets what only the last one could.
    var repertoire = BuddyRepertoire.monster {
        didSet { events.removeAll { !repertoire.has($0.act) } }
    }
    private(set) var pose: BuddyPose = .standing
    private var due = Date.distantPast
    private var roomyAfter = Date.distantPast
    private var asleepSince: Date?
    private var recent: [BuddyAct] = []
    private var events: [(act: BuddyAct, until: Date)] = []
    /// Reasons already seen, and the ones that are new and have not been played.
    private var known: Set<BuddyAct> = []
    private var news: Set<BuddyAct> = []

    /// Something happened: `act` comes as soon as it can, or not at all.
    mutating func report(_ act: BuddyAct, now: Date, within: TimeInterval = 12) {
        guard repertoire.has(act), !events.contains(where: { $0.act == act }) else { return }
        events.append((act, now.addingTimeInterval(within)))
    }

    /// Something cannot wait for the end of a long act: Claude works, music plays, or an event that would be too late.
    /// Weather and sleep can wait, and so does whoever comes closer to watch.
    func isCalled(_ world: BuddyWorld, now: Date) -> Bool {
        (world.pose != pose && (world.pose.isAtLaptop || world.pose.hasHeadphones))
            || events.contains { $0.until >= now && ![.wave, .dizzy].contains($0.act) }
    }

    /// Nobody can see it: the right pose, without a show.
    mutating func rest(_ world: BuddyWorld, now: Date) {
        move(to: world.pose, now: now)
        due = max(due, now.addingTimeInterval(Self.arrival))
    }

    /// The acts to play now, one after the other, or nil.
    mutating func next(_ world: BuddyWorld, now: Date, using random: inout some RandomNumberGenerator) -> [BuddyAct]? {
        // Connected headphones are no news to someone who wears a pair.
        events.removeAll { $0.until < now || ($0.act == .music && world.pose.hasHeadphones) }
        news.formUnion(world.reasons.subtracting(known))
        news.formIntersection(world.reasons)
        known = world.reasons

        if world.pose != pose {
            // Work is over, and there is something to celebrate: in one go.
            var acts = events.contains { $0.act == .cheer } ? pose.leave + [.cheer] + world.pose.enter : pose.way(to: world.pose)
            if let asleepSince, world.pose == .standing, repertoire.has(.wave), now.timeIntervalSince(asleepSince) >= Self.missedAfter { acts.append(.wave) }
            move(to: world.pose, now: now)
            return start(acts, now: now, pause: 7...12, using: &random)
        }
        let pause = pose == .asleep ? Self.pauseAsleep : pose.isOccupied ? Self.pauseOccupied : Self.pause
        // A new song is only news in headphones; asleep, it only gets up to celebrate.
        if let next = events.firstIndex(where: { pose == .asleep ? $0.act == .cheer : [pose, .standing].contains($0.act.start) }) {
            return start(around(events.remove(at: next).act), now: now, pause: pause, using: &random)
        }
        guard now >= due, let act = pick(world, now: now, using: &random) else { return nil }
        return start(around(act), now: now, pause: pause, using: &random)
    }

    /// How much it feels like doing this now; 0: not at all.
    static func weight(_ act: BuddyAct, in world: BuddyWorld) -> Double {
        switch act {
        case .pant, .goldfish: 3
        case .lick, .highNote: 2
        case .dangle, .gum, .fly, .yoyo, .sneeze, .peek, .dance, .lift, .bungee, .fish, .toss, .oops, .drink, .teapot, .beam: 1
        case .yawn: world.isNight ? 4 : 1
        case .rainDrink, .snowCatch, .snowHeap, .sleepDream: 1
        case .rainBolt: world.sky?.thunder == true ? 3 : 0.5
        case .tuneGuitar, .tuneDJ, .tuneSing: 1
        case .workSpark: world.work == .busy ? 1 : 0
        case .workCoffee, .workDoze: world.work == .waiting ? 1 : 0
        case .workScratch, .workIdea: world.work == .thinking ? 1 : 0
        case .workSweat: world.workedFor >= BuddyWorld.sweatsAfter ? 0.7 : 0
        case .workSmoke: world.workedFor >= BuddyWorld.smokesAfter ? 0.5 : 0
        case .jamSpark, .jamCoffee, .jamDoze, .jamScratch, .jamIdea, .jamSweat, .jamSmoke: weight(act.plain, in: world)
        default: world.reasons.contains(act) ? 3 : 0
        }
    }

    private mutating func move(to pose: BuddyPose, now: Date) {
        asleepSince = pose == .asleep ? asleepSince ?? now : nil
        self.pose = pose
    }

    private mutating func start(_ acts: [BuddyAct], now: Date, pause: ClosedRange<Double> = Self.pause,
                                using random: inout some RandomNumberGenerator) -> [BuddyAct] {
        let end = now.addingTimeInterval(acts.reduce(0) { $0 + repertoire.length(of: $1) })
        due = end.addingTimeInterval(.random(in: pause, using: &random))
        if acts.contains(where: \.isRoomy) { roomyAfter = end.addingTimeInterval(Self.roomyGap) }
        news.subtract(acts)
        events.removeAll { acts.contains($0.act) }
        recent = (recent + acts).suffix(Self.memory)
        return acts
    }

    /// Umbrella and beanie are put away for an act that has nothing to do with them.
    private func around(_ act: BuddyAct) -> [BuddyAct] {
        act.start == pose ? [act] : pose.leave + [act] + pose.enter
    }

    private func pick(_ world: BuddyWorld, now: Date, using random: inout some RandomNumberGenerator) -> BuddyAct? {
        var acts = BuddyAct.allCases.filter { act in
            repertoire.has(act) && Self.weight(act, in: world) > 0 && act.start == act.end && (act.start == pose || (act.start == .standing && !pose.isOccupied))
                && (now >= roomyAfter || !act.isRoomy)
        }
        if acts.contains(where: news.contains) {
            acts.removeAll { !news.contains($0) }
        } else if acts.contains(where: { $0.start == pose }), pose != .standing, !pose.isOccupied {
            // In the rain two out of three acts are about the rain.
            let isOwn = Double.random(in: 0..<3, using: &random) < 2
            let some = acts.filter { ($0.start == pose) == isOwn && (isOwn || !recent.contains($0)) }
            if !some.isEmpty { acts = some }
        } else {
            // With only a few to choose from, at least not the last one again.
            let some = acts.filter { !recent.contains($0) }, others = acts.filter { $0 != recent.last }
            if !some.isEmpty { acts = some } else if !others.isEmpty { acts = others }
        }
        let total = acts.reduce(0) { $0 + Self.weight($1, in: world) }
        guard total > 0 else { return nil }
        var spot = Double.random(in: 0..<total, using: &random)
        return acts.first { spot -= Self.weight($0, in: world); return spot < 0 } ?? acts.last
    }
}

/// Notices when the pointer goes round and round.
struct BuddyCircles {
    static let turns = 3.0
    static let within: TimeInterval = 2.5

    private var last: (x: Double, y: Double)?
    private var heading: Double?
    private var bends: [(time: TimeInterval, angle: Double)] = []

    /// True when the pointer has just made its third turn.
    mutating func moved(x: Double, y: Double, at time: TimeInterval) -> Bool {
        guard let last else { self.last = (x, y); return false }
        let dx = x - last.x, dy = y - last.y
        guard hypot(dx, dy) >= 8 else { return false }
        self.last = (x, y)
        let new = atan2(dy, dx)
        defer { heading = new }
        guard let heading else { return false }
        let bend = (new - heading).remainder(dividingBy: 2 * .pi)
        // Back the way it came: shaking, not circling.
        guard abs(bend) < 2.2 else { bends = []; return false }
        bends.append((time, bend))
        bends.removeAll { $0.time < time - Self.within }
        guard abs(bends.reduce(0) { $0 + $1.angle }) >= Self.turns * 2 * .pi else { return false }
        bends = []
        return true
    }
}
