import AppKit
import AVFoundation

// WeatherClient.swift asks for the app's language (place names only).
enum AppLanguage { case chinese, english; static var current: AppLanguage { .english } }
// NotchBuddyFigure.swift uses the one of LoopingIndicators.swift.
extension CAAnimation { func loopingForever() -> Self { self } }

var passed = 0, failed = 0
func expect<T: Equatable>(_ got: T, _ want: T, _ what: String, line: Int = #line) {
    if got == want { passed += 1 } else { failed += 1; print("FAIL line \(line): \(what)\n  got  \(got)\n  want \(want)") }
}
func check(_ ok: Bool, _ what: String, line: Int = #line) { expect(ok, true, what, line: line) }

/// The same numbers every run.
struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

var toronto = Calendar(identifier: .gregorian)
toronto.timeZone = TimeZone(identifier: "America/Toronto")!
func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    toronto.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

// MARK: The acts fit together

for act in BuddyAct.allCases { check(act.length >= 1.4 && act.length < 8, "\(act) has a length") }
for pose in BuddyPose.allCases where pose != .standing {
    expect([pose.enter.first?.start, pose.enter.last?.end], [.standing, pose], "into \(pose)")
    expect([pose.leave.first?.start, pose.leave.last?.end], [pose, .standing], "out of \(pose)")
    check(BuddyAct.allCases.contains { $0.start == pose && $0.end == pose }, "something to do while \(pose)")
}
for from in BuddyPose.allCases { // From any pose to any other, one act ends where the next begins.
    for to in BuddyPose.allCases where to != from {
        let way = from.way(to: to)
        expect([way.first?.start, way.last?.end], [from, to], "from \(from) to \(to)")
        check(zip(way, way.dropFirst()).allSatisfy { $0.end == $1.start }, "without a jump")
    }
}
expect(BuddyPose.working.way(to: .jamming), [.jamOn], "puts headphones on at the laptop")
expect(BuddyPose.jamming.way(to: .working), [.jamOff], "takes them off there")
expect(BuddyPose.listening.way(to: .jamming), [.jamOpen], "opens the laptop in headphones")
expect(BuddyPose.jamming.way(to: .listening), [.jamClose], "and shuts it")
for act in BuddyAct.allCases where act.plain != act {
    expect([act.start, act.end, act.plain.start, act.plain.end], [.jamming, .jamming, .working, .working], "\(act): the same, in headphones")
    expect(act.length, act.plain.length, "\(act) takes as long")
}
expect(Set(BuddyAct.allCases.filter { $0.start == .jamming && $0.end == .jamming }.map(\.plain)), Set(BuddyAct.allCases.filter { $0.start == .working && $0.end == .working }), "every act at work also in headphones")

// MARK: The sky

let noon = at(2026, 4, 10, 12, 20)
/// `wet[i]` is mm of rain in the hour that starts `i` hours after 12:00.
func forecast(rain: [Double] = [], snow: [Double] = [], codes: [Int] = [], now code: Int = 3, seenAt: Date = noon,
              feels: Double = 12, gusts: Double = 10, isDay: Bool = true) -> WeatherForecast {
    let hours = (0..<12).map { i in
        WeatherForecast.Hour(time: at(2026, 4, 10, 12 + i), temperature: 12, code: i < codes.count ? codes[i] : 3,
                             precipitationProbability: 80, isDay: isDay, precipitation: nil,
                             rain: i < rain.count ? rain[i] : 0, showers: 0, snowfall: i < snow.count ? snow[i] : 0,
                             windGusts: gusts, apparentTemperature: feels)
    }
    return WeatherForecast(timeZoneID: "America/Toronto", utcOffsetSeconds: -14400,
                           current: .init(time: seenAt, temperature: 12, apparentTemperature: feels, code: code, isDay: isDay, windSpeed: 5, humidity: 50, precipitation: 0),
                           hours: hours, days: [])
}
func sky(_ forecast: WeatherForecast, age: TimeInterval = 600, now: Date = noon) -> BuddySky? {
    BuddySky(forecast, fetchedAt: now.addingTimeInterval(-age), now: now)
}

expect(sky(forecast())?.rain, false, "a dry afternoon")
expect(sky(forecast(rain: [0, 1]))?.rain, true, "rain from 13:00, seen at 12:20")
expect(sky(forecast(rain: [0, 1]))?.isFalling, false, "but not falling yet")
expect(sky(forecast(rain: [0, 0, 1]))?.rain, true, "rain from 14:00, an hour and forty minutes away")
expect(sky(forecast(rain: [0, 0, 0, 1]))?.rain, false, "rain from 15:00 is too far away")
expect(sky(forecast(rain: [0, 0, 1]), now: at(2026, 4, 10, 12, 0))?.rain, false, "exactly two hours away: not yet")
expect(sky(forecast(rain: [0, 0.1]))?.rain, false, "a few drops do not count")
expect(sky(forecast(rain: [1]))?.isFalling, true, "raining this hour")
expect(sky(forecast(now: 61))?.isFalling, true, "raining outside though the forecast says dry")
expect(sky(forecast(now: 61, seenAt: at(2026, 4, 10, 11)))?.rain, false, "but it was raining an hour ago")
expect(sky(forecast(codes: [3, 95]))?.thunder, true, "a thunderstorm next")
expect(sky(forecast(codes: [3, 95]))?.rain, true, "comes with rain")
expect(sky(forecast(snow: [0, 0.5]))?.snow, true, "snow next")
expect(sky(forecast(now: 73))?.snow, true, "snowing outside")
expect(sky(forecast(rain: [1]), age: 4 * 3600), nil, "a forecast from this morning")
expect(sky(forecast(now: 0))?.isSunny, true, "sun")
expect(sky(forecast(now: 0, isDay: false))?.isSunny, false, "stars")
expect(sky(forecast(), now: at(2026, 4, 12)) == nil, true, "a forecast that has run out")

// MARK: What for

func world(_ sky: BuddySky? = nil, minute: Int = 16 * 60, idle: TimeInterval = 0) -> BuddyWorld { BuddyWorld(sky: sky, minute: minute, idle: idle) }
expect(BuddyWorld().reasons, [], "told nothing (its switch is off): no reason for anything")
expect([BuddyWorld().pose == .standing, BuddyWorld().isNight], [true, false], "and wide awake")
expect(world().pose, .standing, "nothing special")
expect(world(BuddySky(rain: true)).pose, .umbrella, "rain")
expect(world(BuddySky(rain: true, snow: true)).pose, .woolly, "sleet: dressed for snow")
expect(world(idle: 299).pose, .standing, "just away")
expect(world(idle: 300).pose, .asleep, "away for five minutes")
expect(world(minute: 23 * 60, idle: 120).pose, .asleep, "tired at night")
expect(world(BuddySky(rain: true), idle: 300).pose, .asleep, "sleeps in the rain")
expect(world().reasons, [], "an ordinary afternoon")
expect(world(BuddySky(feels: -10)).reasons, [.cold], "cold")
expect(world(BuddySky(feels: 30)).reasons, [.heat], "hot")
expect(world(BuddySky(isSunny: true, gusts: 50)).reasons, [.shades, .wind], "sunny and windy")
expect(world(minute: 8 * 60).reasons, [.coffee], "morning")
expect(world(minute: 12 * 60).reasons, [.burger], "lunch")
expect(world(minute: 18 * 60).reasons, [.burger], "dinner")
expect(BuddyWorld(minute: 16 * 60, isBatteryLow: true).reasons, [.lowBattery], "battery")

expect(BuddyWork(quiet: 7.9, isToolRunning: true), .busy, "a tool has just started")
expect(BuddyWork(quiet: 7.9, isToolRunning: false), .busy, "or finished")
expect(BuddyWork(quiet: 8, isToolRunning: true), .waiting, "a command takes its time")
expect(BuddyWork(quiet: 8, isToolRunning: false), .thinking, "nothing runs, nothing happens")
func atWork(_ work: BuddyWork?, for time: TimeInterval = 0, music: Bool = false, sky: BuddySky? = nil, minute: Int = 16 * 60, idle: TimeInterval = 0) -> BuddyWorld {
    BuddyWorld(sky: sky, minute: minute, idle: idle, isMusicOn: music, work: work, workedFor: time)
}
expect(atWork(.busy).pose, .working, "at its laptop")
for work in [BuddyWork.busy, .waiting, .thinking] { expect(atWork(work, music: true).pose, .jamming, "music while it works: both") }
expect(atWork(nil, music: true).pose, .listening, "only music")
expect(atWork(nil, music: true, sky: BuddySky(rain: true)).pose, .listening, "no umbrella in headphones")
expect(atWork(.waiting, sky: BuddySky(snow: true), idle: 3600).pose, .working, "works on in the snow, and while nobody is there")

expect(BuddyWorld.isNewYear(at(2027, 1, 1, 0, 0), calendar: toronto), true, "midnight")
expect(BuddyWorld.isNewYear(at(2026, 12, 31, 18, 59), calendar: toronto), false, "New Year's Eve, too early")
expect(BuddyWorld.isNewYear(at(2026, 12, 31, 19, 0), calendar: toronto), true, "New Year's Eve")
expect(BuddyWorld.isNewYear(at(2027, 1, 2, 12), calendar: toronto), false, "the day after")
expect(BuddyWorld.isNewYear(at(2027, 2, 5, 20), calendar: toronto), true, "lunar New Year's Eve 2027")
expect((5...9).map { BuddyWorld.isNewYear(at(2027, 2, $0, 12), calendar: toronto) }, [false, true, true, true, false], "lunar New Year 2027 is February 6")
expect(BuddyWorld.isChristmas(at(2026, 12, 25), calendar: toronto), true, "Christmas")
expect(BuddyWorld.isChristmas(at(2026, 12, 28), calendar: toronto), false, "after Christmas")

// MARK: The plan

/// Lives through `seconds`, asked once a second as in the app, and writes down what it played and when.
func live(_ planner: inout BuddyPlanner, _ dice: inout Dice, from: Date = noon, seconds: Int, world: (Int) -> BuddyWorld) -> [(second: Int, acts: [BuddyAct])] {
    var played: [(Int, [BuddyAct])] = [], busy = 0
    for second in 0..<seconds where second >= busy {
        guard let acts = planner.next(world(second), now: from.addingTimeInterval(Double(second)), using: &dice) else { continue }
        played.append((second, acts))
        busy = second + Int(acts.reduce(0) { $0 + $1.length }.rounded(.up))
    }
    return played
}
/// Every clip starts on the picture the one before it ended on.
func isSeamless(_ played: [(second: Int, acts: [BuddyAct])], from pose: BuddyPose = .standing) -> Bool {
    var pose = pose
    for act in played.flatMap(\.acts) { if act.start != pose { return false }; pose = act.end }
    return true
}

for seed in 1...20 as ClosedRange<UInt64> {
    var dice = Dice(state: seed), planner = BuddyPlanner()
    let day = live(&planner, &dice, seconds: 4 * 3600) { _ in world() }
    let acts = day.flatMap(\.acts)
    check(isSeamless(day), "seamless")
    let everyday: Set<BuddyAct> = [.pant, .lick, .dangle, .gum, .fly, .yoyo, .yawn, .sneeze, .peek, .dance, .lift, .bungee, .fish]
    expect(Set(acts), everyday, "all of the everyday acts in four hours, and nothing else")
    check(zip(acts, acts.dropFirst()).allSatisfy { $0 != $1 }, "never the same act twice in a row")
    let gaps = zip(day, day.dropFirst()).map { Double($1.second - $0.second) - $0.acts.reduce(0) { $0 + $1.length } }
    check(gaps.allSatisfy { (17...34).contains($0) }, "18 to 32 seconds between acts: \(gaps.min()!)…\(gaps.max()!)")
    let roomy = day.filter { $0.acts.contains(where: \.isRoomy) }.map(\.second)
    check(zip(roomy, roomy.dropFirst()).allSatisfy { $1 - $0 >= 150 }, "leaves the notch at most every two and a half minutes")
}

do { // Rain: the umbrella goes up at once, stays up, and most acts are about the rain.
    var dice = Dice(state: 7), planner = BuddyPlanner()
    let day = live(&planner, &dice, seconds: 2 * 3600) { world($0 < 600 ? nil : $0 < 6600 ? BuddySky(rain: true, isFalling: true) : BuddySky()) }
    check(isSeamless(day), "seamless in the rain")
    let rain = day.filter { (600..<6600).contains($0.second) }
    expect(rain.first?.acts, [.rainIn], "umbrella up")
    check(rain[0].second - 600 < 8, "within seconds")
    expect(day.first { $0.second >= 6600 }?.acts, [.rainOut], "umbrella away")
    let own = rain.dropFirst().filter { $0.acts.count == 1 }, others = rain.dropFirst().filter { $0.acts.count == 3 }
    check(own.allSatisfy { [.rainDrink, .rainBolt].contains($0.acts[0]) }, "acts under the umbrella")
    check(others.allSatisfy { $0.acts[0] == .rainOut && $0.acts[2] == .rainIn }, "anything else without it")
    check(Double(own.count) / Double(rain.count) > 0.5 && !others.isEmpty, "mostly about the rain: \(own.count) of \(rain.count)")
}
do { // Asleep when nobody is there, awake at the first touch, and glad to see them after a while.
    var dice = Dice(state: 3), planner = BuddyPlanner()
    let day = live(&planner, &dice, seconds: 3000) { world(idle: (300..<2400).contains($0) ? Double($0) : 0) }
    check(isSeamless(day), "seamless asleep")
    let asleep = day.filter { (300..<2400).contains($0.second) }
    expect(asleep.first?.acts, [.sleepIn], "nods off")
    check(asleep.dropFirst().allSatisfy { $0.acts == [.sleepDream] } && asleep.count > 5, "only dreams")
    expect(day.first { $0.second >= 2400 }?.acts, [.sleepOut, .wave], "waves after half an hour")
    var short = BuddyPlanner()
    let nap = live(&short, &dice, seconds: 700) { world(BuddySky(snow: true), idle: (300..<500).contains($0) ? 400 : 0) }
    expect(nap.first { $0.second >= 300 }?.acts, [.snowOut, .sleepIn], "takes the beanie off to sleep")
    expect(nap.first { $0.second >= 500 }?.acts, [.sleepOut, .snowIn], "no wave after three minutes")
}
do { // A new reason comes first, once; then it is one of many.
    var dice = Dice(state: 11), planner = BuddyPlanner()
    let day = live(&planner, &dice, seconds: 3 * 3600) { world(BuddySky(isSunny: true), minute: 8 * 60 + ($0 >= 3600 ? 6 * 60 : 0)) }
    expect(Set(day.prefix(2).flatMap(\.acts)), [.shades, .coffee], "sun and coffee first")
    let shades = day.flatMap(\.acts).filter { $0 == .shades }.count
    check(shades > 8 && Double(shades) / Double(day.count) < 0.3, "now and then after that: \(shades) of \(day.count)")
}
do { // Something happens.
    var dice = Dice(state: 5), planner = BuddyPlanner()
    _ = planner.next(world(), now: noon, using: &dice)
    planner.report(.plug, now: noon)
    planner.report(.plug, now: noon)
    planner.report(.flag, now: noon)
    let later = noon.addingTimeInterval(5)
    expect(planner.next(world(), now: later, using: &dice), [.plug], "at once")
    expect(planner.next(world(), now: later.addingTimeInterval(4), using: &dice), [.flag], "then the next, not the same twice")
    planner.report(.music, now: later)
    expect(planner.next(world(), now: later.addingTimeInterval(13), using: &dice), nil, "too late is not at all")
    planner.rest(world(BuddySky(snow: true)), now: later)
    expect(planner.pose, .woolly, "dressed for the snow while nobody looked")
    planner.report(.alarm, now: later.addingTimeInterval(20))
    expect(planner.next(world(BuddySky(snow: true)), now: later.addingTimeInterval(21), using: &dice), [.snowOut, .alarm, .snowIn], "undresses for it")
    planner.rest(world(idle: 900), now: later)
    planner.report(.plug, now: later.addingTimeInterval(60))
    check(planner.next(world(idle: 900), now: later.addingTimeInterval(61), using: &dice) != [.plug], "sleeps through it")
}
do { // The little fish's whole dance takes half a minute: it is broken off for what cannot wait, and for nothing else.
    var dice = Dice(state: 7), planner = BuddyPlanner(), dances = 0
    planner.repertoire = BuddyRepertoire(lengths: BuddyRepertoire.monster.acts.reduce(into: [:]) { $0[$1] = $1 == .dance ? 31 : $1.length })
    var now = noon
    while planner.next(world(), now: now, using: &dice) != [.dance] { now += 1; dances += 1; precondition(dances < 100_000) }
    let middle = now.addingTimeInterval(10)
    expect(planner.next(world(), now: middle, using: &dice), nil, "nothing new while she dances")
    expect(planner.isCalled(world(), now: middle), false, "an ordinary afternoon")
    expect(planner.isCalled(world(BuddySky(rain: true)), now: middle), false, "the rain can wait")
    expect(planner.isCalled(world(idle: 400), now: middle), false, "and so can sleep")
    planner.report(.wave, now: middle, within: 4)
    expect(planner.isCalled(world(), now: middle), false, "somebody comes closer to watch")
    expect(planner.isCalled(atWork(.busy), now: middle), true, "Claude starts to work")
    expect(planner.isCalled(atWork(nil, music: true), now: middle), true, "music")
    var finished = planner
    finished.report(.cheer, now: middle, within: 10)
    expect(finished.isCalled(world(), now: middle), true, "Claude has finished")
    expect(finished.isCalled(world(), now: middle.addingTimeInterval(11)), false, "too late is not at all")
    expect(planner.next(atWork(.busy), now: middle, using: &dice), [.workIn], "straight to the laptop")
}
do { // Comes into view, and wakes up to an event.
    var dice = Dice(state: 9), planner = BuddyPlanner()
    planner.rest(world(), now: noon)
    let first = live(&planner, &dice, seconds: 30) { _ in world() }.first
    expect(first?.second, 4, "looks around before its first act")
    planner.rest(world(idle: 400), now: noon)
    let back = noon.addingTimeInterval(3600)
    planner.report(.wave, now: back)
    expect(planner.next(world(), now: back, using: &dice), [.sleepOut, .wave], "waves after an hour")
    expect(planner.next(world(), now: back.addingTimeInterval(6), using: &dice), nil, "once, not twice")
}
do { // Music: headphones on, dances, headphones off; nothing else meanwhile, whatever the weather and the hour.
    for seed in 1...10 as ClosedRange<UInt64> {
        var dice = Dice(state: seed), planner = BuddyPlanner()
        let day = live(&planner, &dice, seconds: 3 * 3600) { atWork(nil, music: (600..<9000).contains($0), sky: BuddySky(rain: true, isSunny: true), minute: 12 * 60, idle: 1000) }
        check(isSeamless(day), "seamless in headphones")
        let music = day.filter { (600..<9000).contains($0.second) }
        expect(music.first?.acts, [.sleepOut, .tuneIn], "wakes up for the music")
        expect(Set(music.dropFirst().flatMap(\.acts)), [.tuneGuitar, .tuneDJ, .tuneSing], "only dances")
        let dances = music.dropFirst().flatMap(\.acts)
        check(zip(dances, dances.dropFirst()).allSatisfy { $0 != $1 }, "never the same twice in a row")
        let gaps = zip(music.dropFirst(), music.dropFirst(2)).map { Double($1.second - $0.second) - $0.acts.reduce(0) { $0 + $1.length } }
        check(gaps.allSatisfy { (24...52).contains($0) }, "a while of plain groove in between: \(gaps.min()!)…\(gaps.max()!)")
        expect(day.first { $0.second >= 9000 }?.acts, [.tuneOut, .sleepIn], "headphones off")
    }
}
do { // Work: what it does goes with what Claude does, and with how long it has been at it.
    func acts(_ work: BuddyWork, for time: TimeInterval) -> Set<BuddyAct> {
        var all: Set<BuddyAct> = []
        for seed in 1...6 as ClosedRange<UInt64> {
            var dice = Dice(state: seed), planner = BuddyPlanner()
            let day = live(&planner, &dice, seconds: 3600) { _ in atWork(work, for: time) }
            check(isSeamless(day), "seamless at work")
            expect(day.first?.acts, [.workIn], "opens its laptop")
            all.formUnion(day.dropFirst().flatMap(\.acts))
        }
        return all
    }
    expect(acts(.busy, for: 60), [.workSpark], "busy")
    expect(acts(.waiting, for: 60), [.workCoffee, .workDoze], "waiting")
    expect(acts(.thinking, for: 60), [.workScratch, .workIdea], "thinking")
    expect(acts(.busy, for: 301), [.workSpark, .workSweat], "sweats after five minutes")
    expect(acts(.waiting, for: 901), [.workCoffee, .workDoze, .workSweat, .workSmoke], "smokes after fifteen")
}
do { // Both: works in headphones, and never without them.
    func acts(_ work: BuddyWork, for time: TimeInterval) -> Set<BuddyAct> {
        var all: Set<BuddyAct> = []
        for seed in 1...6 as ClosedRange<UInt64> {
            var dice = Dice(state: seed), planner = BuddyPlanner()
            let day = live(&planner, &dice, seconds: 3600) { _ in atWork(work, for: time, music: true) }
            check(isSeamless(day), "seamless with both")
            expect(day.first?.acts, [.tuneIn, .jamOpen], "headphones first, then the laptop")
            all.formUnion(day.dropFirst().flatMap(\.acts))
        }
        return all
    }
    expect(acts(.busy, for: 60), [.jamSpark], "busy, in headphones")
    expect(acts(.waiting, for: 60), [.jamCoffee, .jamDoze], "waiting, in headphones")
    expect(acts(.thinking, for: 60), [.jamScratch, .jamIdea], "thinking, in headphones")
    expect(acts(.waiting, for: 901), [.jamCoffee, .jamDoze, .jamSweat, .jamSmoke], "after fifteen minutes, in headphones")

    var dice = Dice(state: 4), planner = BuddyPlanner(), now = noon
    planner.rest(atWork(.busy), now: now)
    func then(_ world: BuddyWorld) -> [BuddyAct]? { now += 20; return planner.next(world, now: now, using: &dice) }
    expect(then(atWork(.busy, music: true)), [.jamOn], "music starts while it works")
    expect(then(atWork(.busy)), [.jamOff], "music stops, work goes on")
    expect(then(atWork(nil, music: true)), [.workOut, .tuneIn], "one gives way to the other")
    expect(then(atWork(.thinking, music: true)), [.jamOpen], "work starts while music plays")
    expect(then(atWork(nil, music: true)), [.jamClose], "work stops, music goes on")
    expect(then(atWork(.busy, music: true)), [.jamOpen], "and once more")
    expect(then(world()), [.jamClose, .tuneOut], "both stop")
}
do { // Claude finishes.
    var dice = Dice(state: 2)
    func finished(_ before: BuddyWorld, _ after: BuddyWorld) -> [BuddyAct]? {
        var planner = BuddyPlanner()
        planner.rest(before, now: noon)
        planner.report(.cheer, now: noon.addingTimeInterval(100), within: 10)
        return planner.next(after, now: noon.addingTimeInterval(100), using: &dice)
    }
    expect(finished(atWork(.busy), world()), [.workOut, .cheer], "shuts the laptop and celebrates, in one go")
    expect(finished(atWork(.busy), atWork(.busy)), [.workOut, .cheer, .workIn], "one of several: back to work after that")
    expect(finished(atWork(.busy, music: true), atWork(nil, music: true)), [.jamClose, .tuneOut, .cheer, .tuneIn], "with music")
    expect(finished(atWork(.busy, music: true), atWork(.busy, music: true)), [.jamClose, .tuneOut, .cheer, .tuneIn, .jamOpen], "one of several, with music")
    expect(finished(atWork(.busy), atWork(nil, music: true)), [.workOut, .cheer, .tuneIn], "from the laptop to the headphones")
    var planner = BuddyPlanner()
    planner.rest(atWork(.busy), now: noon)
    let done = noon.addingTimeInterval(50)
    expect(planner.next(world(), now: done, using: &dice), [.workOut], "without a word")
    planner.report(.cheer, now: done.addingTimeInterval(1), within: 10)
    expect(planner.next(world(), now: done.addingTimeInterval(3), using: &dice), [.cheer], "the word comes a moment later")
    planner = BuddyPlanner()
    planner.rest(atWork(.busy, idle: 1000), now: noon)
    expect(planner.next(atWork(nil, idle: 1000), now: done, using: &dice), [.workOut, .sleepIn], "nobody there: off to sleep")
    planner.report(.alarm, now: done.addingTimeInterval(1), within: 30)
    planner.report(.cheer, now: done.addingTimeInterval(1), within: 10)
    expect(planner.next(atWork(nil, idle: 1000), now: done.addingTimeInterval(7), using: &dice), [.sleepOut, .cheer, .sleepIn], "gets up to celebrate")
    expect(planner.next(atWork(nil, idle: 1000), now: done.addingTimeInterval(18), using: &dice), nil, "but not for the alarm")
}
do { // How long it has been at work.
    var shift = BuddyShift()
    func at(_ seconds: TimeInterval) -> Date { noon.addingTimeInterval(seconds) }
    shift.update(until: at(900), now: at(0))
    shift.update(until: nil, now: at(100))
    shift.update(until: at(1010), now: at(110))
    expect(shift.since, at(0), "one turn after the other is one piece of work")
    shift.update(until: nil, now: at(200))
    shift.update(until: at(1130), now: at(230))
    expect(shift.since, at(230), "after a break it starts over")
    shift.update(until: at(8900), now: at(8000))
    expect(shift.since, at(8000), "a session that just went quiet is over in the end, too")
}
do { // A new song is news in headphones only; the alarm is news everywhere.
    var dice = Dice(state: 6), planner = BuddyPlanner()
    planner.rest(atWork(nil, music: true), now: noon)
    planner.report(.tuneRecord, now: noon)
    expect(planner.next(atWork(nil, music: true), now: noon, using: &dice), [.tuneRecord], "swallows the record")
    planner.report(.alarm, now: noon.addingTimeInterval(10))
    expect(planner.next(atWork(nil, music: true), now: noon.addingTimeInterval(10), using: &dice), [.tuneOut, .alarm, .tuneIn], "takes them off for the alarm")
    planner.report(.music, now: noon.addingTimeInterval(20))
    expect(planner.next(atWork(nil, music: true), now: noon.addingTimeInterval(20), using: &dice), nil, "connected headphones: it wears some already")
    planner.rest(atWork(.busy, music: true), now: noon)
    planner.report(.tuneRecord, now: noon.addingTimeInterval(1))
    planner.report(.music, now: noon.addingTimeInterval(1))
    expect(planner.next(atWork(.busy, music: true), now: noon.addingTimeInterval(1), using: &dice), nil, "no record at the laptop, and it wears headphones there, too")
    planner.rest(world(), now: noon)
    planner.report(.tuneRecord, now: noon.addingTimeInterval(60))
    planner.report(.plug, now: noon.addingTimeInterval(60))
    expect(planner.next(world(), now: noon.addingTimeInterval(60), using: &dice), [.plug], "not without headphones")
}

// MARK: Round and round

func circles(radius: Double, turns: Double, seconds: Double, wobble: Bool = false) -> Bool {
    var watch = BuddyCircles(), hit = false
    let count = Int(seconds * 60)
    for i in 0...count {
        let part = Double(i) / Double(count), angle = turns * 2 * .pi * part
        let point = wobble ? (x: radius * sin(angle * 3), y: 3 * sin(angle)) : (x: radius * cos(angle), y: radius * sin(angle))
        hit = watch.moved(x: 700 + point.x, y: 400 + point.y, at: seconds * part) || hit
    }
    return hit
}
check(circles(radius: 80, turns: 3.4, seconds: 2), "three quick turns")
check(circles(radius: 80, turns: -3.4, seconds: 2), "the other way round")
check(!circles(radius: 80, turns: 2.5, seconds: 2), "two and a half")
check(!circles(radius: 80, turns: 4, seconds: 8), "slowly")
check(!circles(radius: 200, turns: 6, seconds: 2, wobble: true), "shaking it from side to side")
check(!circles(radius: 0.5, turns: 5, seconds: 2), "a trembling hand")

// MARK: The eyes

func dice(_ seed: UInt64) -> () -> Double {
    var dice = Dice(state: seed)
    return { .random(in: 0..<1, using: &dice) }
}
func near(_ a: BuddyGaze.Way, _ b: BuddyGaze.Way, _ d: Double = 0.02) -> Bool { hypot(a.x - b.x, a.y - b.y) <= d }

let far = BuddyGaze.way(right: 900, up: -900)
check(abs(hypot(far.x, far.y) - BuddyGaze.most) < 1e-9 && far.x > 0 && far.y < 0, "far away: as far as it goes, the right way")
/// The eyes to a point of the canvas, from where they are when it stands.
func eyes(to x: Double, _ y: Double) -> [BuddyGaze.Way] { BuddyGaze.ways([(right: x - 45.1, up: 10.9 - y), (right: x - 53.9, up: 11.3 - y)]) }
let under = eyes(to: 49.5, 40)
check(under[0].x > 0.15 && under[1].x < -0.15 && under[0].y < -0.2, "cross-eyed when the pointer is just below: \(under)")
let away = eyes(to: -500, 700)
check(near(away[0], away[1], 0.02) && away[0].x < 0 && away[0].y < 0, "both the same way when it is far away")
for x in stride(from: -200.0, through: 300, by: 7) {
    for y in stride(from: 33.0, through: 400, by: 11) {
        let ways = eyes(to: x, y), there = [(x - 45.1, 10.9 - y), (x - 53.9, 11.3 - y)]
        check(ways.allSatisfy { hypot($0.x, $0.y) <= BuddyGaze.most + 1e-9 }, "never further than an eye turns")
        check(zip(ways, there).allSatisfy { $0.x * $1.0 + $0.y * $1.1 > 0 }, "always towards it: \(x), \(y)")
    }
}
check(BuddyGaze.way(right: 0, up: 0) == .init(x: 0, y: 0), "right in the eye")

/// Runs the eyes as the app does: frames while something moves, else a nap until `wakes`.
func watch(_ gaze: inout BuddyGaze, from start: Double, to end: Double, each: (Double, BuddyGaze) -> Void = { _, _ in }) -> (frames: Int, naps: Int) {
    var now = start, frames = 0, naps = 0
    while now < end {
        frames += 1
        if gaze.advance(to: now) { now += 1 / 60.0 } else {
            check(gaze.wakes > now, "sleeps until later, not until now")
            naps += 1
            now = max(gaze.wakes, now + 0.001)
        }
        each(now, gaze)
    }
    return (frames, naps)
}
for seed in 1...30 as ClosedRange<UInt64> {
    var gaze = BuddyGaze(random: dice(seed))
    gaze.reset(now: 0)
    let way = BuddyGaze.way(right: 300, up: -500)
    var shut = 0.0, most = 0.0
    // Nobody there: blinks and looks about, and rests in between.
    let idle = watch(&gaze, from: 0, to: 120) { _, gaze in shut = max(shut, gaze.lids[0]); most = max(most, hypot(gaze.eyes[0].x, gaze.eyes[0].y)) }
    check(shut > 0.9 && shut <= 1, "blinks")
    check(most > 0.3 && most < 0.9, "looks about: \(most)")
    check(idle.frames < 120 * 60 / 5, "still at least four fifths of the time: \(idle.frames) frames")
    // The pointer moves for three seconds, then stops.
    var now = 200.0
    _ = gaze.advance(to: now)
    while now < 203 { gaze.look([way, way], isNear: false, now: now); _ = gaze.advance(to: now); now += 1 / 60.0 }
    check(near(gaze.eyes[0], way) && near(gaze.eyes[1], way), "follows it")
    check(gaze.lean > 0.005 && gaze.lean < 0.07, "leans after it")
    var frames = 0
    while now < 204 { frames += gaze.advance(to: now) ? 1 : 0; now += 1 / 60.0 }
    check(near(gaze.eyes[0], way), "keeps looking for a moment")
    while now < 207 { _ = gaze.advance(to: now); now += 1 / 60.0 }
    check(!near(gaze.eyes[0], way), "loses interest")
    // Eyes front for a clip, from wherever they are, also after a rest.
    gaze.look([way, way], isNear: true, now: now)
    for _ in 0..<40 { now += 1 / 60.0; _ = gaze.advance(to: now) }
    now += 0.5
    let before = gaze.eyes[0]
    gaze.settle()
    _ = gaze.advance(to: now)
    let way0 = hypot(BuddyGaze.rest[0].x - before.x, BuddyGaze.rest[0].y - before.y), step = hypot(gaze.eyes[0].x - before.x, gaze.eyes[0].y - before.y)
    check(way0 > 0.5 && step > 0 && step < way0 * 0.45, "no jump after a rest: \(step) of \(way0)")
    let settled = now + BuddyGaze.settleTime
    while now < settled { now += 1 / 60.0; _ = gaze.advance(to: now) }
    check(near(gaze.eyes[0], BuddyGaze.rest[0], 0.04) && near(gaze.eyes[1], BuddyGaze.rest[1], 0.04) && gaze.lids.allSatisfy { $0 < 0.02 }, "eyes front in time")
    check(abs(gaze.lean) < 0.003 && abs(gaze.pupils - 1) < 0.03, "upright again")
    gaze.reset(now: now)
    expect(gaze.eyes, BuddyGaze.rest, "exactly as the clip starts")
}
do { // Heavy lids at night, wide awake for the pointer.
    var gaze = BuddyGaze(random: dice(4))
    gaze.isSleepy = true
    gaze.reset(now: 0)
    _ = watch(&gaze, from: 0, to: 1)
    check(gaze.lids[0] > 0.3, "droops")
    var now = 1.0
    while now < 3 { gaze.look([far, far], isNear: false, now: now); _ = gaze.advance(to: now); now += 1 / 60.0 }
    var open = 1.0
    while now < 3.6 { gaze.look([far, far], isNear: false, now: now); _ = gaze.advance(to: now); open = min(open, gaze.lids[0]); now += 1 / 60.0 }
    check(open < 0.02, "wakes up for the pointer")
}
do { // Another pose: the eyes rest as in its picture, and still follow the pointer.
    let down = [BuddyGaze.Way(x: 0.1, y: -0.5), .init(x: 0, y: -0.5)]
    for seed in 1...10 as ClosedRange<UInt64> {
        var gaze = BuddyGaze(random: dice(seed)), low = 1.0, high = -1.0
        gaze.face(down, hang: 0.46)
        gaze.reset(now: 0)
        expect([gaze.eyes, [.init(x: gaze.lids[0], y: gaze.lids[1])]], [down, [.init(x: 0.46, y: 0.46)]], "exactly as in the picture")
        _ = watch(&gaze, from: 0, to: 60) { _, gaze in low = min(low, gaze.eyes[0].y); high = max(high, gaze.eyes[0].y) }
        check(low > -0.8 && high < -0.2, "glances stay near what it has in front of it: \(low)…\(high)")
        var now = 100.0
        while now < 102 { gaze.look([far, far], isNear: false, now: now); _ = gaze.advance(to: now); now += 1 / 60.0 }
        var open = 1.0
        while now < 102.7 { gaze.look([far, far], isNear: false, now: now); _ = gaze.advance(to: now); open = min(open, gaze.lids[0]); now += 1 / 60.0 }
        check(near(gaze.eyes[0], far) && open < 0.02, "looks up for the pointer")
        gaze.settle()
        let settled = now + BuddyGaze.settleTime
        while now < settled { now += 1 / 60.0; _ = gaze.advance(to: now) }
        check(near(gaze.eyes[0], down[0], 0.05) && abs(gaze.lids[0] - 0.46) < 0.05, "back in time for a clip")
    }
}

// MARK: The beat

/// The bands of a song: a kick on every beat and something softer between two in the bass, a snare on every other beat, and noise.
func song(_ time: Double, bpm: Double, between: Double, noise: Double, _ dice: inout Dice) -> [Double] {
    let beat = 60 / bpm, a = time.truncatingRemainder(dividingBy: beat), b = (time + beat / 2).truncatingRemainder(dividingBy: beat)
    let snare = (time + beat).truncatingRemainder(dividingBy: 2 * beat)
    return [2.2 * exp(-a / 0.09) + between * exp(-b / 0.12), 0.5, 1.4 * exp(-snare / 0.08), 0.8 * exp(-snare / 0.06)]
        .map { pow(10, $0 + noise * .random(in: 0...1, using: &dice)) }
}
func hear(_ beat: inout BuddyBeat, from start: Double, seconds: Double, _ dice: inout Dice, _ sound: (Double, inout Dice) -> [Double]) -> Double {
    var time = start
    while time < start + seconds { beat.hear(sound(time, &dice), at: time); time += 1 / 30.0 + .random(in: -0.004...0.004, using: &dice) }
    return time
}
for bpm in [74, 85, 92, 100, 112.5, 120, 128, 140, 150, 174] {
    for (between, noise) in [(0.0, 0.2), (0.9, 0.5), (1.3, 0.8)] {
        var beat = BuddyBeat(), dice = Dice(state: UInt64(bpm))
        let end = hear(&beat, from: 100, seconds: 12, &dice) { song($0, bpm: bpm, between: between, noise: noise, &$1) }
        guard let pulse = beat.pulse(at: end) else { check(false, "\(bpm) bpm is heard"); continue }
        // Counting in twos or halves is fine.
        let whole = 60 / bpm, part = [0.5, 1, 2].map { $0 * whole }.min { abs($0 - pulse.period) < abs($1 - pulse.period) }!
        check(abs(pulse.period / part - 1) < 0.02, "\(bpm) bpm: \(60 / pulse.period)")
        check(BuddyBeat.periods.contains(pulse.period), "a pace one can dance to")
        let step = min(part, whole), late = (pulse.nearest(to: end) / step - (pulse.nearest(to: end) / step).rounded()) * step
        check(abs(late) < 0.075, "\(bpm) bpm, \(between) between, noise \(noise): \(Int(late * 1000)) ms late")
    }
}
do {
    var beat = BuddyBeat(), dice = Dice(state: 12)
    var end = hear(&beat, from: 0, seconds: 20, &dice) { _, dice in (0..<4).map { _ in pow(10, .random(in: 0...1.5, using: &dice)) } }
    expect(beat.pulse(at: end), nil, "noise has no beat")
    beat = BuddyBeat()
    end = hear(&beat, from: 0, seconds: 3, &dice) { song($0, bpm: 120, between: 0.5, noise: 0.3, &$1) }
    expect(beat.pulse(at: end), nil, "not after three seconds")
    end = hear(&beat, from: end, seconds: 7, &dice) { song($0, bpm: 120, between: 0.5, noise: 0.3, &$1) }
    check(abs((beat.pulse(at: end)?.period ?? 0) - 0.5) < 0.01, "but after ten")
    expect(beat.pulse(at: end + 3.1), nil, "forgotten once it is quiet")
    end = hear(&beat, from: end, seconds: 14, &dice) { song($0, bpm: 90, between: 0.5, noise: 0.3, &$1) }
    do { // A timer that is late once, and on time after that: at whatever moment, and however late.
        for late in stride(from: 0.002, to: 0.1, by: 0.002) {
            var beat = BuddyBeat(), dice = Dice(state: 5)
            for tick in 0..<330 {
                let time = Double(tick) / 30 + (tick == 0 ? 0.005 : tick == 300 ? late : 0)
                // Those it was late for do not come.
                if tick > 300, time <= 10 + late { continue }
                beat.hear(song(time, bpm: 120, between: 0.5, noise: 0.3, &dice), at: time)
            }
            check(abs((beat.pulse(at: 11)?.period ?? 0) - 0.5) < 0.01, "keeps the beat when \(Int(late * 1000)) ms late")
        }
    }
    check(abs((beat.pulse(at: end)?.period ?? 0) - 60 / 90.0) < 0.015, "another song, another tempo: \(60 / (beat.pulse(at: end)?.period ?? 1))")
    let pulse = BuddyBeat.Pulse(period: 0.5, at: 10)
    expect([pulse.nearest(to: 12.2), pulse.nearest(to: 7.8)], [12, 8], "the beat closest by")
}

// MARK: Honor medals

expect(BuddyMedalClass.allCases.flatMap(\.acts).count, 22, "twenty-two single medals")
expect(BuddyMedal.allCases.filter { !$0.isRare }.count, 22, "single medal cases match the acts")
expect(BuddyMedal.allCases.filter(\.isRare).count, 7, "six class medals and the grand one")
for medalClass in BuddyMedalClass.allCases {
    for act in medalClass.acts {
        expect(BuddyMedalBook.medal(for: act)?.rawValue, act.rawValue, "\(act) has a medal")
        expect(BuddyMedal(rawValue: act.rawValue)?.medalClass, medalClass, "\(act) belongs to \(medalClass)")
    }
}
for act in BuddyAct.allCases where BuddyMedalBook.medal(for: act) == nil {
    check(!BuddyMedalClass.allCases.contains { $0.acts.contains(act) }, "\(act) is not a medal act")
}
check(BuddyMedalBook.medal(for: .pant) == nil, "pant is too common")
check(BuddyMedalBook.medal(for: .cheer) == nil, "cheer is too common")
check(BuddyMedalBook.medal(for: .rainIn) == nil, "putting the umbrella up is a transition")
expect([BuddyMedalBook.medal(for: .jamSweat), BuddyMedalBook.medal(for: .jamSmoke)], [.workSweat, .workSmoke], "the same medals in headphones")
check(BuddyMedalBook.medal(for: .jamOn) == nil && BuddyMedalBook.medal(for: .jamSpark) == nil, "no medal for the rest of it")
check(BuddyMedalBook.medal(for: .tuneIn) == nil, "putting headphones on is a transition")

let pictures = URL(fileURLWithPath: CommandLine.arguments[1])
func picture(_ name: String) -> URL { pictures.appendingPathComponent(name) }
extension BuddyRepertoire { static func bundledForTests(_ file: URL) -> BuddyRepertoire { BuddyRepertoire(json: try! Data(contentsOf: file))! } }
struct Loop: Decodable { let canvas, frames, columns, rate: Int; let place: [Int] }
let loops = try! JSONDecoder().decode([String: Loop].self, from: Data(contentsOf: picture("medal_loops.json")))
expect(loops.count, BuddyMedal.allCases.count, "every loop belongs to a medal")
for medal in BuddyMedal.allCases {
    let files = [medal.badgePicture, medal.edgePicture, medal.figurePicture].map { $0 + ".heic" } + [medal.normalsPicture + ".png"]
        + (medal.isRare ? [medal.ribbonPicture + ".heic"] : [])
    for file in files { check(FileManager.default.fileExists(atPath: picture(file).path), "\(medal) has \(file)") }

    let name = medal.figurePicture.replacingOccurrences(of: "medal_", with: "")
    guard let loop = loops[name] else { check(false, "\(medal) has a loop"); continue }
    let seconds = Double(loop.frames) / Double(loop.rate)
    check(seconds >= 1.5 && seconds <= 2, "\(medal) loops in 1.5 to 2 seconds")
    check(loop.place[0] >= 0 && loop.place[1] >= 0 && loop.place[0] + loop.place[2] <= loop.canvas && loop.place[1] + loop.place[3] <= loop.canvas, "\(medal) stays on the canvas")
    // The file holds the frames its entry promises.
    let film = AVURLAsset(url: picture("medal_loop_" + name + ".mov"))
    guard let track = try? await film.loadTracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: film) else {
        check(false, "\(medal) has the film of its loop"); continue
    }
    expect(try? await track.load(.naturalSize), CGSize(width: loop.place[2], height: loop.place[3]), "\(medal) has frames of the promised size")
    let samples = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(samples)
    reader.startReading()
    var frames = 0
    while let sample = samples.copyNextSampleBuffer() { frames += CMSampleBufferGetNumSamples(sample) }
    expect(frames, loop.frames, "\(medal) has every frame")
}

var medals = BuddyMedalBook()
expect(medals.saw(.pant), [], "an everyday act awards nothing")
expect(medals.saw(.fish), [.fish], "fishing awards its medal")
expect(medals.saw(.fish), [], "the same act awards once")
expect(medals.saw(.fly), [.fly], "another any-time act")
expect([medals.progress(of: .anytime).got, medals.progress(of: .anytime).total], [2, 5], "any-time progress")
_ = medals.saw(.yoyo)
_ = medals.saw(.lift)
expect(medals.saw(.bungee), [.bungee, .setAnytime], "the last any-time act awards the class medal")
expect(medals.saw(.bungee), [], "the class medal is not awarded twice")

medals = BuddyMedalBook()
expect(medals.saw(.tuneRecord), [.tuneRecord, .setMusic], "the only music medal also completes the class")
expect(BuddyMedalUnlockTier.highest(in: [.tuneRecord, .setMusic]), .set, "a class unlock outranks a single one")

medals = BuddyMedalBook()
for medalClass in BuddyMedalClass.allCases {
    for act in medalClass.acts.dropLast() { _ = medals.saw(act) }
    let last = medalClass.acts.last!
    let gained = medals.saw(last)
    check(gained.contains(medalClass.medal), "\(medalClass) completes with \(last)")
}
check(medals.has(.grand), "every class medal awards the grand one")
expect(BuddyMedalUnlockTier.highest(in: [.workSmoke, .setWork, .grand]), .grand, "the grand unlock is the highest")
expect(BuddyMedalBook(ids: medals.ids).earned, medals.earned, "saved IDs restore the same medals")
expect(BuddyMedalBook(ids: ["nope", "fish"]).ids, ["fish"], "unknown IDs are ignored")
expect(BuddyMedalBook(ids: BuddyMedalClass.anytime.acts.map(\.rawValue)).has(.setAnytime), true, "singles-only IDs restore the class medal")
expect(BuddyMedalBook(ids: BuddyMedalClass.allCases.flatMap(\.acts).map(\.rawValue)).has(.grand), true, "every single ID restores the grand medal")
check(BuddyMedalBook(ids: medals.persistedIDs).earned == medals.earned, "persisted singles restore class and grand medals")
check(!BuddyMedalRules.shouldAward(playedThrough: false, live: true, seen: true, awardsMedals: true), "a clip that did not play through awards nothing")
check(!BuddyMedalRules.shouldAward(playedThrough: true, live: false, seen: true, awardsMedals: true), "a preview does not award")
check(!BuddyMedalRules.shouldAward(playedThrough: true, live: true, seen: false, awardsMedals: true), "an unseen stage does not award")
check(!BuddyMedalRules.shouldAward(playedThrough: true, live: true, seen: true, awardsMedals: false), "an unlock show does not award")
check(BuddyMedalRules.shouldAward(playedThrough: true, live: true, seen: true, awardsMedals: true), "a live play-through awards")
check(BuddyMedalRules.hasUnseen(earned: ["fish"], seen: []), "a new medal is unseen")
check(!BuddyMedalRules.hasUnseen(earned: ["fish"], seen: ["fish"]), "opening the collection clears unseen")
check(!BuddyMedalRules.hasUnseen(earned: ["fish"], seen: ["fish", "fly"]), "seen IDs may outlive a reset")

MainActor.assumeIsolated {
    let suite = "kxisland.buddy-medal-seen-loop"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defaults.set(["fly"], forKey: BuddyMedalStore.earnedKey)
    defaults.set(["fly"], forKey: BuddyMedalStore.seenKey)

    let store = BuddyMedalStore(defaults: defaults)
    var writes = 0
    let observer = NotificationCenter.default.addObserver(
        forName: UserDefaults.didChangeNotification, object: defaults, queue: nil
    ) { _ in writes += 1 }
    store.markSeen()
    store.markSeen()
    NotificationCenter.default.removeObserver(observer)
    expect(writes, 0, "marking an already seen collection does not rewrite defaults")
    check(!store.hasUnseen, "an already seen collection stays seen")

    defaults.set(["fly", "fish"], forKey: BuddyMedalStore.earnedKey)
    let unseen = BuddyMedalStore(defaults: defaults)
    check(unseen.hasUnseen, "a new medal is unseen until the collection is opened")
    writes = 0
    let unseenObserver = NotificationCenter.default.addObserver(
        forName: UserDefaults.didChangeNotification, object: defaults, queue: nil
    ) { _ in writes += 1 }
    unseen.markSeen()
    expect(writes, 1, "opening the collection writes the seen list once")
    check(!unseen.hasUnseen, "opening the collection clears the unread mark")
    unseen.markSeen()
    expect(writes, 1, "marking seen again does not rewrite defaults")
    NotificationCenter.default.removeObserver(unseenObserver)
    defaults.removePersistentDomain(forName: suite)
}

// MARK: Skins

let arrived = at(2026, 12, 30, 17), day: TimeInterval = 24 * 3600
var wardrobe = BuddyWardrobe()
check(wardrobe.has(.monster) && !wardrobe.has(.gem), "only the little monster at first")
expect(wardrobe.wait(for: .gem, now: arrived), nil, "no wait before the buddy has shown up")
expect(wardrobe.collect(arrived), [], "and nothing is given")
wardrobe.begin(arrived)
wardrobe.begin(arrived + 3600)
expect(wardrobe.since, arrived, "the day begins the first time only")
expect(wardrobe.wait(for: .gem, now: arrived + 3600), day - 3600, "23 hours to go")
expect(wardrobe.collect(arrived + day - 1), [], "not a second early")
expect(wardrobe.collect(arrived + day), [.gem], "given after a day")
expect(wardrobe.collect(arrived + day + 1), [], "only once")
check(wardrobe.has(.gem) && wardrobe.wait(for: .gem, now: arrived) == nil, "and it stays, whatever the clock says")
wardrobe = BuddyWardrobe(since: arrived)
expect(wardrobe.collect(arrived + 9 * day), [.gem], "given late when the app was closed meanwhile")
wardrobe = BuddyWardrobe(since: arrived)
expect(wardrobe.wait(for: .gem, now: arrived - 9 * day), day, "a clock set back does not make the wait longer")
_ = wardrobe.collect(arrived - 9 * day)
expect(wardrobe.collect(arrived - 8 * day), [.gem], "and it goes on from there")
expect(BuddyWardrobe(ids: ["gem", "nope", "monster"]).ids, ["gem"], "only gifts are kept on record")
expect([day, day - 1, 3601, 3600, 61, 60, 1, 0].map(BuddySkinWait.init),
       [.hours(24), .hours(24), .hours(2), .minutes(60), .minutes(2), .minutes(1), .minutes(1), .minutes(1)], "the wait is rounded up")

expect(BuddyRepertoire.monster.acts, Set(BuddyAct.allCases).subtracting(BuddyRepertoire.singers), "the little monster can do everything but sing")
expect(BuddyRepertoire.monster.missing, [], "and lacks nothing")
expect(BuddyRepertoire(json: Data(#"{"lengths": {"pant": 3.5, "moonwalk": 2}}"#.utf8)), BuddyRepertoire(lengths: [.pant: 3.5]), "unknown acts are ignored")
expect(BuddyRepertoire(json: Data("{}".utf8)), nil, "no lengths, no skin")
check(BuddyRepertoire(lengths: [.pant: 2]).missing.isSuperset(of: [.cheer, .tuneIn, .jamOn, .sleepDream]), "one act is not enough to wear it")
for skin in BuddySkin.allCases {
    func has(_ file: String) -> Bool { FileManager.default.fileExists(atPath: picture(file).path) }
    check(has(skin.picture + ".png"), "\(skin) has a picture in the shop")
    let file = skin == .monster ? nil : try? Data(contentsOf: picture(skin.prefix + "skin.json"))
    // Its clips are still to come.
    guard let repertoire = skin == .monster ? .monster : file.flatMap(BuddyRepertoire.init(json:)) else { check(file == nil, "\(skin) can be read"); continue }
    expect(repertoire.missing, [], "\(skin) can do what every skin has to")
    for act in repertoire.acts { check(has(skin.prefix + act.rawValue + ".mov"), "\(skin) has the clip of \(act)") }
    for pose in BuddyPose.allCases where !pose.hasHeadphones && !pose.isAtLaptop { check(has(skin.prefix + pose.rawValue + ".png"), "\(skin) has a picture of \(pose)") }
    check(has(skin.prefix + "reels.json"), "\(skin) has reels")
    for part in ["pupils", "lids"] { check(has(skin.prefix + part + ".png"), "\(skin) has \(part) of its own") }
    for clip in BuddySwap.allCases { check(has(skin.prefix + clip.rawValue + ".mov"), "\(skin) has the clip \(clip) for a change of skins") }
}

do { // What the little fish is drawn from between two clips.
    struct Book: Decodable {
        struct Look: Decodable { let look: [[Double]]; let lid: Double }
        struct Eyes: Decodable { let reach: [Double]; let places: [String: [Double]] }
        let reels: [String: [[Double]]], poses: [String: Look], eyes: Eyes
    }
    let gem = BuddyRepertoire.bundledForTests(picture("gem_skin.json")), monster = try! JSONDecoder().decode(Monster.self, from: Data(contentsOf: picture("buddy_reels.json")))
    struct Monster: Decodable { let reels: [String: [[Double]]] }
    let book = try! JSONDecoder().decode(Book.self, from: Data(contentsOf: picture("gem_reels.json")))
    check(BuddyRepertoire.singers.isSubset(of: gem.acts), "she does what only she can")
    check(!gem.has(.lick) && !gem.has(.yoyo), "and leaves out what needs a long tongue")
    expect(Set(book.reels.keys), Set(monster.reels.keys).union(["stand_idle"]), "the same reels, and one to breathe by")
    for (name, places) in book.reels {
        check(places.allSatisfy { $0.count == 5 && (30...70).contains($0[0]) && $0[2] - $0[0] > 6 && (4...26).contains($0[1]) }, "\(name) knows where her eyes are")
        if let model = monster.reels[name] { expect(places.count, model.count, "\(name) is as long as the little monster's") }
        check(FileManager.default.fileExists(atPath: picture("gem_reel_\(name).png").path), "\(name) has its pictures")
    }
    for pose in [BuddyPose.standing, .umbrella, .woolly] {
        expect(book.eyes.places[pose.rawValue]?.count, 5, "her eyes in \(pose)")
        check(book.poses[pose.rawValue] != nil, "and where they look")
    }
    check(FileManager.default.fileExists(atPath: picture("gem_eyemask.png").path), "her irises are cut to her eyes")

    struct Strings: Decodable { let strings: [String: Entry]; struct Entry: Decodable { let localizations: [String: Unit]? }; struct Unit: Decodable {} }
    let texts = try! JSONDecoder().decode(Strings.self, from: Data(contentsOf: pictures.appendingPathComponent("../../Localizable.xcstrings"))).strings
    for skin in BuddySkin.allCases {
        // The ways in and out, and the acts in headphones, are not in the list in Settings.
        for act in (skin == .gem ? gem : .monster).acts where act.start == act.end && act.plain == act {
            let text = texts[skin.title(of: act)]?.localizations
            check(text?["en"] != nil && text?["zh-Hans"] != nil, "\(skin): \(act) has a name in both languages")
        }
    }
    for title in BuddySkin.allCases.map(\.title) + BuddyPiece.allCases.map(\.title) + BuddySlot.allCases.flatMap({ slot in BuddySkin.allCases.map(slot.title) }) {
        check(texts[title]?.localizations?["en"] != nil && texts[title]?.localizations?["zh-Hans"] != nil, "\(title) in both languages")
    }
}

do { // A skin with few acts, all of them longer.
    let few = BuddyAct.allCases.filter { BuddyRepertoire(lengths: [:]).missing.contains($0) && ![.yoyo, .fish, .wave].contains($0) }
    let small = BuddyRepertoire(lengths: Dictionary(uniqueKeysWithValues: few.map { ($0, 9) }))
    var planner = BuddyPlanner(), dice = Dice(state: 3), now = arrived, played: Set<BuddyAct> = []
    planner.report(.fish, now: now, within: 1e6)
    planner.repertoire = small
    planner.report(.wave, now: now, within: 1e6)
    let worlds = [BuddyWorld(), BuddyWorld(sky: BuddySky(rain: true)), BuddyWorld(idle: 4000), BuddyWorld(isMusicOn: true), BuddyWorld(isMusicOn: true, work: .busy), BuddyWorld(work: .thinking)]
    for step in 0..<60_000 {
        now += 1
        guard let acts = planner.next(worlds[step / 1500 % worlds.count], now: now, using: &dice) else { continue }
        check(!acts.isEmpty && acts.allSatisfy(small.has), "only what the skin can do: \(acts)")
        played.formUnion(acts)
        now += Double(acts.count) * 9
        expect(planner.next(worlds[step / 1500 % worlds.count], now: now, using: &dice), nil, "it rests after a clip, however long that is")
    }
    check(played.count > 20, "and it does do things: \(played.count)")
}

MainActor.assumeIsolated {
    let suite = "kxisland.buddy-skins"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    @MainActor func store(ready: Set<BuddySkin>) -> BuddySkinStore { BuddySkinStore(defaults: defaults) { ready.contains($0) ? .monster : nil } }

    var shop = store(ready: [.monster])
    shop.begin(now: arrived)
    shop.wear(.gem)
    expect(shop.worn, .monster, "what is not owned cannot be worn")
    shop = store(ready: [.monster])
    expect(shop.wardrobe.since, arrived, "the day goes on after a restart")
    expect(shop.collect(now: arrived + day), [.gem], "given after a day")
    check(shop.hasUnseen, "a new skin is unseen")
    shop.wear(.gem)
    expect(shop.worn, .monster, "nor can a skin without clips")
    shop = store(ready: [.monster])
    check(shop.wardrobe.has(.gem) && shop.hasUnseen, "owned and unseen after a restart")

    var writes = 0
    let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: nil) { _ in writes += 1 }
    shop.markSeen()
    shop.markSeen()
    shop.begin(now: arrived + 2 * day)
    shop.collect(now: arrived + 2 * day)
    NotificationCenter.default.removeObserver(observer)
    expect(writes, 1, "writes only what changes")
    check(!shop.hasUnseen, "opening the shop clears the mark")

    shop = store(ready: [.monster, .gem])
    expect(shop.worn, .monster, "a skin is not put on by itself")
    shop.wear(.gem)
    expect(shop.worn, .gem, "owned and ready: it can be worn")
    expect(store(ready: [.monster, .gem]).worn, .gem, "also after a restart")
    expect(store(ready: [.monster]).worn, .monster, "but not in a version without its clips")
    shop.wear(.monster)
    expect(store(ready: [.monster, .gem]).worn, .monster, "and back again")
    defaults.removePersistentDomain(forName: suite)
}

// MARK: The figure changes its skin

MainActor.assumeIsolated {
    /// What there is to see of the eyes: where they are, how far they are tipped, and the pupils and their shape, pixel by pixel.
    func eyes(_ figure: NotchBuddyFigure) -> [String] {
        func pixels(_ contents: Any?) -> Int {
            guard let contents, let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
            context.draw(contents as! CGImage, in: CGRect(x: 0, y: 0, width: 32, height: 32))
            return Data(bytes: context.data!, count: 32 * 128).reduce(5381) { $0 &* 33 &+ Int($1) }
        }
        return figure.layer.sublayers![0].sublayers![2...].map { holder in
            let ball = holder.sublayers![0], lid = holder.sublayers![1], tips = [ball, lid].map { atan2($0.affineTransform().b, $0.affineTransform().a) }
            return "at \(holder.position) tipped \(tips) pupil \(pixels(ball.sublayers![0].contents)) shape \(pixels(ball.mask?.contents))"
        }
    }
    let store = BuddySkinStore.shared, defaults = UserDefaults.standard
    store.begin(now: Date(timeIntervalSinceNow: -48 * 3600))
    store.collect()
    check(store.canWear(.gem), "the pictures of both skins are there")
    store.wear(.monster)
    let monster = eyes(NotchBuddyFigure(.monster)), gem = eyes(NotchBuddyFigure(.gem))
    check(monster != gem, "their eyes differ")

    let live = NotchBuddyFigure(.gem)
    live.run(.waitIn, at: CACurrentMediaTime(), for: 1)
    check(eyes(live) != gem, "her head is tipped while she waits")
    live.show(.standing)
    expect(eyes(live), gem, "the old skin goes on while the new one is worn already, and comes")
    live.skin = .monster
    live.show(.standing)
    expect(eyes(live), monster, "the little monster's eyes are not tipped after hers")

    let preview = NotchBuddyFigure(.monster)
    preview.skin = .gem
    preview.show(.standing)
    expect(eyes(preview), gem, "another skin was put on during a clip in Settings: her own eyes")
    preview.skin = .monster
    preview.show(.standing)
    expect(eyes(preview), monster, "and the little monster's")
    NotchBuddyFigure.forget(allBut: .monster)
    preview.skin = .gem
    preview.show(.standing)
    expect(eyes(preview), gem, "what was forgotten is read again")
    for key in [BuddySkinStore.sinceKey, BuddySkinStore.ownedKey, BuddySkinStore.seenKey, BuddySkinStore.wornKey] { defaults.removeObject(forKey: key) }
}

// MARK: What it has on

do { // Days together.
    let zone = TimeZone(identifier: "America/Toronto")!, east = TimeZone(identifier: "Asia/Tokyo")!
    var days = BuddyDays()
    expect([days.owned(of: .monster).count, days.wait(for: .cap), days.next(of: .monster) == .cap ? 1 : 0], [0, 1, 1], "nothing before the first day")
    check(days.checkIn(at(2026, 12, 30, 23, 59), in: zone), "the first day")
    expect(days.owned(of: .monster), [.cap], "brings the cap")
    expect(days.owned(of: .gem), [.mirror], "and the little fish her sunglasses")
    check(!days.checkIn(at(2026, 12, 30, 23, 59), in: zone), "a day counts once")
    check(days.checkIn(at(2026, 12, 31, 0, 0), in: zone), "a minute later is the next one")
    check(days.checkIn(at(2027, 2, 20), in: zone), "weeks away cost nothing")
    expect([days.count, days.owned(of: .monster).count], [3, 2], "and are not counted")
    check(!days.checkIn(at(2027, 2, 19), in: zone), "the clock was set back")
    check(days.checkIn(at(2027, 2, 20), in: zone), "from there it goes on")
    var far = BuddyDays(count: 5, last: "2099-01-01")
    check(!far.checkIn(at(2027, 1, 1), in: zone), "the clock had been wrong by years")
    check(far.checkIn(at(2027, 1, 2), in: zone), "which does not stop the days")
    var flight = BuddyDays()
    check(flight.checkIn(at(2027, 1, 1, 12), in: east), "on the 2nd in Tokyo")
    check(!flight.checkIn(at(2027, 1, 1, 13), in: zone), "back on the 1st in Toronto")
    expect(flight.count, 1, "one day")
    expect(BuddyDays(count: -4).count, 0, "never less than none")
    for (count, progress) in [(0, 0.0), (1, 0), (2, 0.5), (3, 0), (5, 0.5), (100, 1), (400, 1)] { expect(BuddyDays(count: count).progress(of: .monster), progress, "on the way after \(count) days") }
    expect(BuddyDays(count: 22).progress(of: .gem), 0.5, "the little fish has days of her own")
    for skin in BuddySkin.allCases {
        expect(skin.pieces.map(\.day), skin.pieces.map(\.day).sorted(), "\(skin): in the order they are given")
        expect(BuddyDays(count: 100).next(of: skin), nil, "\(skin): all of it")
        for slot in BuddySlot.allCases { check(skin.pieces.contains { $0.slot == slot }, "\(skin): something for the \(slot)") }
    }
    expect(BuddySkin.allCases.flatMap(\.pieces).count, BuddyPiece.allCases.count, "every piece belongs to one skin")
}

@MainActor func outfit(of skin: BuddySkin) {
    BuddySkinStore.shared.wear(skin)
    expect(BuddySkinStore.shared.worn, skin, "\(skin) is worn")
    let known = BuddyPlaces.of(skin), reels = NotchBuddyReels.of(skin), repertoire = BuddySkinStore.shared.repertoire
    let turns = BuddyAct.allCases.filter(repertoire.has), clock = CALayer(), rounds = BuddyReel.allCases.filter { $0 != .stand || skin == .gem }
    for slot in BuddySlot.allCases {
        // The nightcap and the beanie are hats of its own; glasses stay on.
        let bare: Set<BuddyPose> = slot == .head ? [.woolly, .asleep] : []
        for act in turns {
            let places = known.places(slot, act)
            check(abs(Double(places.count) - repertoire.length(of: act) * 30) <= 1, "\(skin), \(act): a place for every frame")
            expect(places.first.map { $0 == nil }, bare.contains(act.start), "\(skin), \(act) starts as its pose, \(slot)")
            expect(places.last.map { $0 == nil }, bare.contains(act.end), "\(skin), \(act) ends as its pose, \(slot)")
            for piece in skin.pieces where piece.slot == slot {
                if let masks = known.masks(piece, act.rawValue) { expect(masks.count, places.count, "\(act): a mask for every frame of \(piece)") }
            }
        }
        for clip in BuddySwap.allCases { // It keeps on what it wears, comes to stand as it always does, and is out of sight before that or after.
            let places = known.places(slot, clip: clip.rawValue), still = known.place(slot, .standing)!, ends = clip == .out ? [places.first, places.last] : [places.last, places.first]
            expect(places.count, Int((clip.length * 30).rounded()), "\(skin), \(clip): a place for every frame")
            check(places.allSatisfy { $0 != nil }, "\(skin), \(clip): the \(slot) stays on")
            guard let here = ends[0] ?? nil, let gone = ends[1] ?? nil else { continue }
            check(here.view == still.view && abs(here.transform.tx - still.transform.tx) < 0.1 && abs(here.transform.ty - still.transform.ty) < 0.1, "\(skin), \(clip): the \(slot) is where it is while it stands")
            check(gone.transform.ty > 130 || gone.transform.tx > BuddySwap.mist.upperBound + 15, "\(skin), \(clip): the \(slot) is out of sight, \(gone.transform.tx) \(gone.transform.ty)")
        }
        for pose in [BuddyPose.standing, .umbrella, .woolly, .asleep] { expect(known.place(slot, pose) == nil, bare.contains(pose), "\(skin), \(slot) while \(pose)") }
        for reel in rounds {
            let frames = reels.frames(of: reel), places = known.places(slot, reel)
            expect(places.count, frames.count, "\(skin), \(reel): a place for every frame")
            for piece in skin.pieces where piece.slot == slot {
                if let masks = known.masks(piece, reel.rawValue) { expect(masks.count, frames.count, "\(reel): a mask for every frame of \(piece)") }
            }
            for (frame, place) in zip(frames, places) {
                guard let place else { check(false, "\(skin), \(reel): \(slot) in frame \(frame.number)"); continue }
                // Glasses are between the eyes and a hat above them, whatever it does; hers is measured from higher up, and she tips her head further.
                let aside = place.transform.tx - (frame.eyes[0].x + frame.eyes[1].x) / 2, down = 100 - place.transform.ty - (frame.eyes[0].y + frame.eyes[1].y) / 2
                check(abs(aside) < (slot == .face ? 2 : 3) && (slot == .face ? abs(down) < 2 : ((skin == .gem ? -10 : -9) ..< -3).contains(down)), "\(skin), \(reel) \(frame.number): the \(slot) is on it, \(aside) \(down)")
            }
        }
    }
    for piece in skin.pieces {
        guard let figure = BuddyPieceFigure(piece) else { check(false, "\(piece) has pictures"); continue }
        let used = turns.flatMap { known.places(piece.slot, $0) } + rounds.flatMap { known.places(piece.slot, $0) }
        for (_, values) in figure.track(used) { expect(values.count, used.count, "\(piece): one value for every frame") }
        check(used.allSatisfy { ($0?.view ?? 0) < (skin == .monster ? 62 : 100) }, "\(piece) has every picture that is asked for")
        let nods = reels.frames(of: .nodLeft)
        expect(figure.covers(nods).count, nods.count, "\(piece): a mask for every frame of a reel")
        figure.play((skin == .monster ? BuddyAct.lick : .highNote).rawValue, on: clock)
        expect(Set(figure.layer.animationKeys() ?? []), ["contents", "transform", "opacity"], "\(piece) moves with a clip")
        for name in [piece.picture, piece.icon, skin.model] { check(FileManager.default.fileExists(atPath: "\(CommandLine.arguments[1])/\(skin.prefix)\(name).png"), "\(name) for Settings") }
    }
}

@MainActor func outfits() {
    let worn = BuddySkinStore.shared.worn
    for skin in BuddySkin.allCases { outfit(of: skin) }
    BuddySkinStore.shared.wear(worn)
    UserDefaults.standard.removeObject(forKey: BuddySkinStore.wornKey)
    let known = BuddyPlaces.of(.monster)
    check(known.masks(.round, BuddyAct.lick.rawValue)?.contains { $0 != nil } == true, "its tongue passes in front of the glasses")
    check(known.masks(.round, BuddyAct.pant.rawValue) == nil, "nothing does while it only pants")
    let hers = BuddyPlaces.of(.gem)
    check(hers.masks(.mirror, BuddyAct.peek.rawValue)?.contains { $0 != nil } == true, "she hides her sunglasses behind her hands, too")
    check(hers.masks(.veil, BuddyReel.nodLeft.rawValue)?.contains { $0 != nil } == true, "her laptop stands before the veil")

    let name = "kxisland.buddy-outfit", defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    var store = BuddyOutfitStore(defaults: defaults)
    store.toggle(.cap)
    expect(store.outfits, [:], "nothing to put on yet")
    var gifts: [BuddyPiece] = []
    for day in 0..<14 { gifts += store.checkIn(now: at(2027, 1, 1, 12).addingTimeInterval(Double(day) * 86400)) }
    expect(gifts, [.cap, .mirror, .round, .thorns, .straw, .snake, .heart, .veil], "what two weeks bring, each once")
    check(BuddySkin.allCases.allSatisfy(store.hasUnseen), "new things to see")
    store.markSeen(.monster)
    expect(BuddySkin.allCases.map(store.hasUnseen), [false, true], "seen, but not those of the little fish")
    store.markSeen(.gem)
    expect(BuddySkin.allCases.map(store.hasUnseen), [false, false], "all of it seen")
    expect(store.outfits, [:], "nothing is put on by itself")
    store.toggle(.cap)
    store.toggle(.heart)
    store.toggle(.straw)
    store.toggle(.crown)
    store.toggle(.veil)
    store.toggle(.quill)
    expect(store.outfit(of: .monster), [.head: .straw, .face: .heart], "one in each slot, and only what is owned")
    expect(store.outfit(of: .gem), [.head: .veil], "each skin has its own on")
    store = BuddyOutfitStore(defaults: defaults)
    expect([store.days.count, store.outfit(of: .monster).count, store.outfit(of: .gem).count], [14, 2, 1], "all of it is there after a restart")
    check(!BuddySkin.allCases.contains(where: store.hasUnseen), "and still seen")
    store.toggle(.straw)
    expect(BuddyOutfitStore(defaults: defaults).outfit(of: .monster), [.face: .heart], "taken off")
    expect(BuddyOutfitStore(defaults: defaults).outfit(of: .gem), [.head: .veil], "and nothing of the other's")
    defaults.removePersistentDomain(forName: name)
}
outfits()

print(failed == 0 ? "\(passed) passed" : "\(passed) passed, \(failed) FAILED")
exit(failed == 0 ? 0 : 1)
