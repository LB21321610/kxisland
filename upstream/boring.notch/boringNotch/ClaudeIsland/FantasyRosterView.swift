//
//  FantasyRosterView.swift
//  boringNotch
//
//  kxisland: the players behind a fantasy score: one team with everyone's
//  numbers, or both teams of a matchup side by side. The bench and the injured
//  sit below a line, because their points do not go into the total.
//

import SwiftUI

// MARK: - One team

struct FantasyTeamView: View {
    let now: Date
    let board: FantasyBoard
    let teamID: Int
    @Binding var span: FantasySpan
    let open: (FantasyRoute) -> Void
    let back: () -> Void
    @ObservedObject private var model = FantasyModel.shared

    var body: some View {
        let team = board.team(teamID)
        VStack(alignment: .leading, spacing: 4) {
            FantasyDetailHeader(now: now, board: board, teamID: team?.id, span: $span, back: back) {
                if let team { title(team) }
            }
            Group {
                if team == nil {
                    SportsMessage(text: String(localized: "This team is no longer in the league"))
                } else if let roster = model.rosters[teamID] {
                    if let text = FantasyEmpty.text([roster], span) {
                        SportsMessage(text: text)
                    } else if span == .today {
                        today(roster.today)
                    } else {
                        round(roster.round)
                    }
                } else {
                    FantasyRosterGap(error: model.rostersError)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private func title(_ team: FantasyTeam) -> some View {
        Text(verbatim: team.name)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .help(Text(verbatim: team.name))
        if let record = team.record {
            Text(verbatim: FantasyText.record(record))
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.gray)
                .fixedSize()
        }
        Spacer(minLength: 0)
        if let matchup = board.matchup(of: team.id), let side = matchup.side(team.id) {
            if let other = matchup.opponent(of: team.id) {
                Button { open(.matchup(matchup.id)) } label: { FantasyTotals(left: side.points, right: other.points) }
                    .buttonStyle(FantasyRowButton())
                    .help(Text(verbatim: "\(team.name) : \(board.team(other.teamID)?.name ?? "")"))
                    .accessibilityLabel(Text(verbatim: FantasyStyle.spoken(team, side.points, against: board.team(other.teamID), other.points)))
            } else {
                FantasyTotals(left: side.points, right: nil)
            }
        }
    }

    /// The same short names in every language.
    private static let columns: [(title: String, width: CGFloat, text: (FantasyPlayer.Line) -> String)] = [
        ("PTS", 24, { "\($0.points)" }), ("REB", 24, { "\($0.rebounds)" }), ("AST", 24, { "\($0.assists)" }),
        ("STL", 24, { "\($0.steals)" }), ("BLK", 24, { "\($0.blocks)" }), ("TO", 20, { "\($0.turnovers)" }),
        ("FG", 38, { "\($0.fieldGoals)/\($0.fieldGoalAttempts)" }), ("FT", 38, { "\($0.freeThrows)/\($0.freeThrowAttempts)" }),
        ("3PM", 24, { "\($0.threes)" })
    ]

    private func today(_ players: [FantasyPlayer]) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(players.filter(\.counts)) { row($0) }
                    let rest = players.filter { !$0.counts }
                    if !rest.isEmpty {
                        FantasyBenchLine()
                        ForEach(rest) { row($0) }
                    }
                } header: {
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        ForEach(Self.columns, id: \.title) { Text(verbatim: $0.title).frame(width: $0.width, alignment: .trailing) }
                        Text(verbatim: "FPTS").frame(width: 40, alignment: .trailing)
                    }
                    .font(.system(size: 9.5))
                    .foregroundStyle(.gray)
                    .padding(.trailing, 8)
                    .frame(height: 13)
                    .background(.black)
                    .accessibilityHidden(true)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func row(_ player: FantasyPlayer) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: player.slot?.name ?? "")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.gray)
                .minimumScaleFactor(0.8)
                .frame(width: 30, alignment: .leading)
            FantasyPlayerName(player: player)
            Spacer(minLength: 0)
            if let line = player.line {
                ForEach(Self.columns, id: \.title) { Text(verbatim: $0.text(line)).frame(width: $0.width, alignment: .trailing) }
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(player.counts ? .white.opacity(0.75) : .gray)
            }
            FantasyPlayerPoints(player: player)
                .frame(width: 40, alignment: .trailing)
        }
        .lineLimit(1)
        .padding(.trailing, 8)
        .frame(height: 17)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: FantasyPlayerText.spoken(player)))
        .accessibilityAddTraits(.isStaticText)
    }

    /// Names and points only, so two columns: down the left one, then the right.
    private func round(_ players: [FantasyPlayer]) -> some View {
        let rows = (players.count + 1) / 2
        return ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(0..<rows, id: \.self) { index in
                    HStack(spacing: 24) {
                        roundCell(players[index])
                        if players.indices.contains(rows + index) { roundCell(players[rows + index]) } else { Color.clear }
                    }
                    .frame(height: 17)
                }
            }
            .padding(.trailing, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func roundCell(_ player: FantasyPlayer) -> some View {
        HStack(spacing: 6) {
            FantasyPlayerName(player: player)
            Spacer(minLength: 0)
            FantasyPlayerPoints(player: player)
        }
        .lineLimit(1)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: FantasyPlayerText.spoken(player)))
        .accessibilityAddTraits(.isStaticText)
    }
}

// MARK: - Two teams

struct FantasyMatchupView: View {
    let now: Date
    let board: FantasyBoard
    let matchupID: Int
    @Binding var span: FantasySpan
    let open: (FantasyRoute) -> Void
    let back: () -> Void
    @ObservedObject private var model = FantasyModel.shared

    /// One line: the players in the same place of both lineups.
    private struct Pair: Identifiable {
        let id: String
        var slot: FantasySlot?
        var left: FantasyPlayer?
        var right: FantasyPlayer?
    }

    /// The user's own team on the left, as on the matchups screen.
    private var sides: [FantasyMatchup.Side] {
        let sides = board.matchups.first { $0.id == matchupID }?.sides ?? []
        return sides.last?.teamID == board.myTeamID ? sides.reversed() : sides
    }

    var body: some View {
        let sides = sides
        VStack(alignment: .leading, spacing: 4) {
            FantasyDetailHeader(now: now, board: board, teamID: sides.first?.teamID, span: $span, back: back) {
                Spacer(minLength: 0)
            }
            // Over the middle column, whatever is beside it.
            .overlay {
                if let left = sides.first { FantasyTotals(left: left.points, right: sides.dropFirst().first?.points) }
            }
            Group {
                let rosters = sides.compactMap { model.rosters[$0.teamID] }
                if sides.isEmpty {
                    SportsMessage(text: String(localized: "This matchup is not in the current round"))
                } else if rosters.isEmpty {
                    FantasyRosterGap(error: model.rostersError)
                } else if let text = FantasyEmpty.text(rosters, span) {
                    SportsMessage(text: text)
                } else {
                    lineups(sides)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func lineups(_ sides: [FantasyMatchup.Side]) -> some View {
        let left = sides.first.flatMap { model.rosters[$0.teamID] }?.players(span) ?? []
        let right = sides.dropFirst().first.flatMap { model.rosters[$0.teamID] }?.players(span) ?? []
        let starters = pairs(left.filter(\.counts), right.filter(\.counts))
        let rest = pairs(left.filter { !$0.counts }, right.filter { !$0.counts })
        return ScrollView(.vertical) {
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(starters) { row($0) }
                    if !rest.isEmpty {
                        FantasyBenchLine()
                        ForEach(rest) { row($0) }
                    }
                } header: {
                    HStack(spacing: 34) {
                        name(sides.first, isLeft: true)
                        name(sides.dropFirst().first, isLeft: false)
                    }
                    .frame(height: 18)
                    .background(.black)
                }
            }
            .padding(.horizontal, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// By place in the lineup, so that a team with an empty place does not
    /// shift against the other. Over a round there are no places.
    private func pairs(_ left: [FantasyPlayer], _ right: [FantasyPlayer]) -> [Pair] {
        var pairs: [Pair] = []
        let slots = Set((left + right).map(\.slot)).sorted { ($0?.id ?? .max) < ($1?.id ?? .max) }
        for slot in slots {
            let left = left.filter { $0.slot == slot }, right = right.filter { $0.slot == slot }
            for index in 0..<max(left.count, right.count) {
                pairs.append(Pair(id: "\(slot?.id ?? -1)#\(index)", slot: slot,
                                  left: left.indices.contains(index) ? left[index] : nil,
                                  right: right.indices.contains(index) ? right[index] : nil))
            }
        }
        return pairs
    }

    /// The team's name, and its points over the chosen time.
    @ViewBuilder
    private func name(_ side: FantasyMatchup.Side?, isLeft: Bool) -> some View {
        if let side, let team = board.team(side.teamID) {
            let points = span == .round ? side.points : model.rosters[team.id].flatMap { side.days[$0.day] }
            Button { open(.team(team.id)) } label: {
                HStack(spacing: 6) {
                    if !isLeft { total(points) }
                    Text(verbatim: team.name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: isLeft ? .leading : .trailing)
                    if isLeft { total(points) }
                }
                .lineLimit(1)
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(FantasyRowButton())
            .help(Text(verbatim: team.name))
            .accessibilityLabel(Text(verbatim: FantasyStyle.spoken(team.name, nil, points)))
        } else {
            Text("No opponent")
                .font(.system(size: 11))
                .foregroundStyle(.gray)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func total(_ points: Double?) -> some View {
        Text(verbatim: points.map(FantasyText.points) ?? "–")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .fixedSize()
    }

    private func row(_ pair: Pair) -> some View {
        HStack(spacing: 0) {
            cell(pair.left, isLeft: true)
            Text(verbatim: pair.slot?.name ?? "")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.gray)
                .minimumScaleFactor(0.8)
                .frame(width: 34)
                .accessibilityHidden(true)
            cell(pair.right, isLeft: false)
        }
        .lineLimit(1)
        .frame(height: 17)
    }

    @ViewBuilder
    private func cell(_ player: FantasyPlayer?, isLeft: Bool) -> some View {
        if let player {
            HStack(spacing: 6) {
                if !isLeft { FantasyPlayerPoints(player: player) }
                if !isLeft { Spacer(minLength: 0) }
                FantasyPlayerName(player: player)
                if isLeft { Spacer(minLength: 0) }
                if isLeft { FantasyPlayerPoints(player: player) }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .help(Text(verbatim: FantasyPlayerText.line(player) ?? player.name))
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: FantasyPlayerText.spoken(player)))
            .accessibilityAddTraits(.isStaticText)
        } else {
            Color.clear.frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Shared parts

/// Back, what the screen is about, "Today | This round", the page on ESPN.
private struct FantasyDetailHeader<Title: View>: View {
    let now: Date
    let board: FantasyBoard
    /// Whose page the link opens; nil leaves out the link and the switch.
    let teamID: Int?
    @Binding var span: FantasySpan
    let back: () -> Void
    @ViewBuilder let title: Title
    @ObservedObject private var model = FantasyModel.shared

    /// Nil while all is well, and when FantasyRosterGap says it below.
    private var failure: String? {
        guard model.lastError != nil || model.rostersError != nil,
              model.rostersError == nil || !model.rosters.isEmpty else { return nil }
        // As old as the oldest numbers on screen: the players can be behind the totals.
        let times = model.rosters.isEmpty ? [model.updatedAt] : [model.updatedAt, model.rostersAt]
        guard !times.contains(nil), let oldest = times.compactMap({ $0 }).min() else { return String(localized: "Update failed") }
        return String(localized: "Update failed · \(ClaudeRelativeTime.text(oldest, now: now))")
    }

    var body: some View {
        let failure = failure
        HStack(spacing: 8) {
            Button(action: back) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold))
                    Text("Back").font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.85))
                .frame(height: 20)
                .contentShape(Rectangle().inset(by: -4))
            }
            .buttonStyle(.plain)
            .fixedSize()
            // On this side, because the totals of two teams are in the middle
            // and the other half is full. A long team name gives way.
            if let failure {
                Text(verbatim: failure)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.gray)
                    .fixedSize()
            }
            title
            if let teamID {
                FantasySwitch(items: FantasySpan.allCases, selection: $span) { $0 == .today ? "Today" : "This round" }
                if failure != nil, model.lastError == .refused || model.rostersError == .refused {
                    Button { FantasyAccount.shared.signIn() } label: {
                        Text("Sign in again")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .contentShape(Rectangle().inset(by: -4))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .padding(.leading, 4)
                } else if let url = FantasyLink.matchup(board.leagueID, season: board.season, round: board.round, teamID: teamID) {
                    Link(destination: url) {
                        HStack(spacing: 3) {
                            Text("Open on ESPN")
                            Image(systemName: "arrow.up.forward").font(.system(size: 8, weight: .semibold))
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(.gray)
                    }
                    .fixedSize()
                    .padding(.leading, 4)
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(height: 20)
    }
}

/// This round's points, "1132 : 1098".
private struct FantasyTotals: View {
    let left: Double
    let right: Double?

    var body: some View {
        HStack(spacing: 5) {
            Text(verbatim: FantasyText.points(left)).foregroundStyle(.white.opacity(FantasyStyle.weight(left, right)))
            if let right {
                Text(verbatim: ":").foregroundStyle(.white.opacity(0.5))
                Text(verbatim: FantasyText.points(right)).foregroundStyle(.white.opacity(FantasyStyle.weight(right, left)))
            }
        }
        .font(.system(size: 14, weight: .semibold).monospacedDigit())
        .fixedSize()
        .padding(.horizontal, 5)
        .accessibilityElement(children: .combine)
    }
}

/// No players to show: still reading, or it failed.
private struct FantasyRosterGap: View {
    let error: FantasyError?

    var body: some View {
        if error == .refused {
            SportsMessage(text: FantasyFailure.refused, button: String(localized: "Sign in again"), symbol: "arrow.up.forward") {
                FantasyAccount.shared.signIn()
            }
        } else if error != nil {
            SportsMessage(text: String(localized: "Can't read the players right now"),
                          button: String(localized: "Try again"), symbol: "arrow.clockwise") { FantasyModel.shared.refresh() }
        } else {
            FantasyPlaceholder()
        }
    }
}

private enum FantasyEmpty {
    /// Nil when there is something to list.
    static func text(_ rosters: [FantasyRoster], _ span: FantasySpan) -> String? {
        guard rosters.allSatisfy({ $0.players(span).isEmpty }) else { return nil }
        return span == .round && rosters.contains { !$0.today.isEmpty }
            ? String(localized: "No points yet this round") : String(localized: "No players yet")
    }
}

private struct FantasyBenchLine: View {
    var body: some View {
        HStack(spacing: 8) {
            Text("Doesn't count toward the total")
                .font(.system(size: 9.5))
                .foregroundStyle(.gray)
                .fixedSize()
            Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
        }
        .frame(height: 17)
    }
}

/// Name and, when hurt, ESPN's word for it in short.
private struct FantasyPlayerName: View {
    let player: FantasyPlayer

    var body: some View {
        HStack(spacing: 5) {
            Text(verbatim: player.name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(player.counts ? .white.opacity(0.95) : .gray)
                .truncationMode(.tail)
            if let injury = player.injury {
                Text(verbatim: FantasyPlayerText.tag(injury))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(SportsStyle.live)
                    .fixedSize()
            }
        }
    }
}

private struct FantasyPlayerPoints: View {
    let player: FantasyPlayer

    var body: some View {
        Text(verbatim: FantasyPlayerText.hasPlayed(player) ? FantasyText.points(player.points) : "–")
            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(player.counts ? .white : .gray)
            .fixedSize()
    }
}

private enum FantasyPlayerText {
    /// A place in the lineup but no numbers: no game that day, or not started.
    /// (Over a round there is no place, only points.)
    static func hasPlayed(_ player: FantasyPlayer) -> Bool {
        player.line != nil || player.slot == nil || player.points != 0
    }

    static func tag(_ injury: String) -> String {
        ["DAY_TO_DAY": "DTD", "INJURY_RESERVE": "IR", "SUSPENSION": "SUSP", "QUESTIONABLE": "Q", "DOUBTFUL": "D", "PROBABLE": "P"][injury]
            ?? injury.replacingOccurrences(of: "_", with: " ")
    }

    /// "39 PTS 7 REB 15 AST …"
    static func line(_ player: FantasyPlayer) -> String? {
        player.line.map {
            "\($0.points) PTS  \($0.rebounds) REB  \($0.assists) AST  \($0.steals) STL  \($0.blocks) BLK  \($0.turnovers) TO  "
                + "\($0.fieldGoals)/\($0.fieldGoalAttempts) FG  \($0.freeThrows)/\($0.freeThrowAttempts) FT  \($0.threes) 3PM"
        }
    }

    static func spoken(_ player: FantasyPlayer) -> String {
        let status = hasPlayed(player) ? line(player) : String(localized: "No game, or not started")
        let details = [player.slot?.name, player.injury.map(tag), status].compactMap { $0 }
        return FantasyStyle.spoken(player.name, details.isEmpty ? nil : details.joined(separator: ", "), hasPlayed(player) ? player.points : nil)
    }
}
