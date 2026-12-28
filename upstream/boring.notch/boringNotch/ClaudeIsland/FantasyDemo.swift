//
//  FantasyDemo.swift
//  boringNotch
//
//  kxisland: a made-up fantasy league for looking at the screens, with the
//  awkward cases in it. No real league, team or member is in here.
//

#if DEBUG
import Foundation

enum FantasyDemo {
    static let board = made.board
    static let rosters = made.rosters

    private static let made = make()
    /// Four days of the round, today the last one.
    private static let days = 63...66

    private static let teams: [(name: String, short: String, record: FantasyTeam.Record)] = [
        ("Rim Rattlers", "RIM", .init(wins: 7, losses: 2, ties: 0, pointsFor: 11284)),
        ("The Team Whose Name Was Far Too Long for Any Scoreboard", "LONG", .init(wins: 6, losses: 3, ties: 0, pointsFor: 10973)),
        ("三分雨下个不停", "SFY", .init(wins: 5, losses: 3, ties: 1, pointsFor: 10890)),
        ("Bucket Brigade 🏀🔥", "BKT", .init(wins: 5, losses: 4, ties: 0, pointsFor: 10411)),
        ("Glass Cleaners", "GLS", .init(wins: 5, losses: 4, ties: 0, pointsFor: 10212)),
        ("Paint Patrol", "PNT", .init(wins: 4, losses: 4, ties: 1, pointsFor: 9987)),
        ("Corner Threes Only", "CTO", .init(wins: 4, losses: 5, ties: 0, pointsFor: 9874)),
        ("Hardwood Hopefuls", "HOP", .init(wins: 3, losses: 6, ties: 0, pointsFor: 9420)),
        ("Backcourt Bandits", "BCB", .init(wins: 3, losses: 6, ties: 0, pointsFor: 9105)),
        ("Nobody Set a Lineup", "NIL", .init(wins: 2, losses: 7, ties: 0, pointsFor: 7316))
    ]

    /// Ten starters, three on the bench; the last of them is in the injured place on some teams.
    private static let slots = [0, 1, 2, 3, 4, 5, 6, 11, 11, 11, 12, 12, 12].map(FantasySlot.init)

    private static let players = """
    Nikola Jokić, Shai Gilgeous-Alexander, Luka Dončić, Victor Wembanyama, Giannis Antetokounmpo, Anthony Edwards, Jayson Tatum, Cade Cunningham, Karl-Anthony Towns, Anthony Davis
    Tyrese Haliburton, Trae Young, Devin Booker, Donovan Mitchell, Stephen Curry, LeBron James, Kevin Durant, Domantas Sabonis, Jalen Brunson, James Harden
    Cooper Flagg, Paolo Banchero, Evan Mobley, Alperen Şengün, Bam Adebayo, Scottie Barnes, Jalen Johnson, Amen Thompson, Jaylen Brown, Tyrese Maxey
    De'Aaron Fox, LaMelo Ball, Ja Morant, Damian Lillard, Pascal Siakam, Franz Wagner, Chet Holmgren, Jalen Williams, Joel Embiid, Zion Williamson
    Jamal Murray, Desmond Bane, Lauri Markkanen, Julius Randle, Jaren Jackson Jr., Kyrie Irving, Kawhi Leonard, Paul George, Jimmy Butler, Zach LaVine
    DeMar DeRozan, Derrick White, Austin Reaves, Josh Giddey, Dyson Daniels, Trey Murphy III, Walker Kessler, Ivica Zubac, Jarrett Allen, Nikola Vučević
    Myles Turner, Rudy Gobert, Jalen Duren, Deandre Ayton, Mikal Bridges, OG Anunoby, Josh Hart, Coby White, Tyler Herro, Norman Powell
    Darius Garland, Immanuel Quickley, RJ Barrett, Brandon Ingram, Jakob Poeltl, Miles Bridges, Brandon Miller, Mark Williams, Alex Sarr, Bilal Coulibaly
    Nickeil Alexander-Walker, Kentavious Caldwell-Pope, Onyeka Okongwu, Dejounte Murray, Herbert Jones, CJ McCollum, Jordan Poole, Fred VanVleet, Jabari Smith Jr., Tari Eason
    Stephon Castle, Devin Vassell, Keldon Johnson, Jeremy Sochan, Naz Reid, Jaden McDaniels, Donte DiVincenzo, Mike Conley, Keegan Murray, Malik Monk
    Toumani Camara, Deni Avdija, Shaedon Sharpe, Scoot Henderson, Donovan Clingan, Collin Sexton, Keyonte George, John Collins, Isaiah Hartenstein, Luguentz Dort
    Cason Wallace, Aaron Gordon, Michael Porter Jr., Christian Braun, Cameron Johnson, Nic Claxton, Cam Thomas, Payton Pritchard, Al Horford, Kristaps Porziņģis
    Jalen Suggs, Wendell Carter Jr., Anfernee Simons, Bobby Portis, Gary Trent Jr., Andrew Nembhard, Bennedict Mathurin, Obi Toppin, Zach Edey, Santi Aldama
    """.split(whereSeparator: { $0 == "," || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }

    /// The same numbers every time.
    private struct Dice {
        var seed: UInt32 = 20261224
        mutating func roll(_ range: ClosedRange<Int>) -> Int {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return range.lowerBound + Int(seed >> 16) % range.count
        }
    }

    /// `strength` 0 to 12, the best player of a team first.
    private static func line(_ dice: inout Dice, strength: Int) -> FantasyPlayer.Line {
        var line = FantasyPlayer.Line()
        line.fieldGoalAttempts = dice.roll(6...20) - strength / 2
        line.fieldGoals = line.fieldGoalAttempts * dice.roll(35...65) / 100
        line.threes = min(line.fieldGoals, dice.roll(0...4))
        line.freeThrowAttempts = dice.roll(0...9)
        line.freeThrows = line.freeThrowAttempts * dice.roll(60...100) / 100
        line.points = 2 * line.fieldGoals + line.threes + line.freeThrows
        line.rebounds = dice.roll(1...12)
        line.assists = dice.roll(0...9)
        line.steals = dice.roll(0...3)
        line.blocks = dice.roll(0...2)
        line.turnovers = dice.roll(0...4)
        return line
    }

    /// Any rule does: ESPN's own counting is never repeated in the app.
    private static func points(_ line: FantasyPlayer.Line) -> Double {
        Double(line.points + line.rebounds + 2 * line.assists + 4 * line.steals + 4 * line.blocks - 2 * line.turnovers
            + 3 * line.fieldGoals - line.fieldGoalAttempts + line.freeThrows - line.freeThrowAttempts + line.threes)
    }

    private static func make() -> (board: FantasyBoard, rosters: [Int: FantasyRoster]) {
        var dice = Dice()
        var rosters: [Int: FantasyRoster] = [:]
        var sides: [Int: FantasyMatchup.Side] = [:]
        for team in teams.indices {
            let id = team + 1
            let isIdle = id == teams.count
            var today: [FantasyPlayer] = []
            var round: [FantasyPlayer] = []
            var perDay: [Int: Double] = [:]
            for place in slots.indices {
                // The best thirteen names go round the teams, like a draft.
                let number = place * teams.count + team
                var slot = slots[place]
                if place == 12, id % 3 == 1 { slot = .injured }
                // A starter who is hurt, one without a game, and an idle bench player now and then.
                let isOut = slot == .injured || (id == 1 && place == 3)
                let plays = !isIdle && !isOut && !(place == 6 && id % 2 == 1) && !(place == 11 && id % 3 == 0)
                let line = plays ? line(&dice, strength: place) : nil
                let player = FantasyPlayer(id: 1000 + number, name: players[number], slot: slot, points: line.map(points) ?? 0,
                                           injury: isOut ? "OUT" : place == 8 && id % 2 == 1 ? "DAY_TO_DAY" : nil, line: line)
                today.append(player)
                guard slot.counts, !isIdle else { continue }
                perDay[days.upperBound, default: 0] += player.points
                var sum = player.points
                for day in days.dropLast() {
                    let points = points(self.line(&dice, strength: place))
                    perDay[day, default: 0] += points
                    sum += points
                }
                round.append(FantasyPlayer(id: player.id, name: player.name, slot: nil, points: sum, injury: player.injury, line: nil))
            }
            rosters[id] = FantasyRoster(teamID: id, day: days.upperBound, today: today, round: round.sorted { $0.points > $1.points })
            sides[id] = .init(teamID: id, points: perDay.values.reduce(0, +), days: perDay)
        }
        // Teams 6 and 7 are level: the difference goes to the last player of 7, on the first day.
        if let level = sides[6]?.points, var side = sides[7], var roster = rosters[7], let last = roster.round.indices.last {
            let gap = level - side.points
            side.points += gap
            side.days[days.lowerBound, default: 0] += gap
            roster.round[last].points += gap
            roster.round.sort { $0.points > $1.points }
            sides[7] = side
            rosters[7] = roster
        }
        // The user's team is neither first nor at home.
        let pairs = [(3, 2), (4, 1), (6, 7), (8, 5), (9, 10)]
        let board = FantasyBoard(
            leagueID: 1, season: 2027, name: "Made-up League", format: .headToHeadPoints, round: 10, day: days.upperBound,
            teams: teams.enumerated().map { index, team in
                FantasyTeam(id: index + 1, name: team.name, abbreviation: team.short, record: team.record, rank: index + 1)
            },
            matchups: pairs.enumerated().compactMap { index, pair in
                sides[pair.0].map { FantasyMatchup(id: 46 + index, home: $0, away: sides[pair.1]) }
            },
            myTeamID: 1)
        return (board, rosters)
    }
}
#endif
