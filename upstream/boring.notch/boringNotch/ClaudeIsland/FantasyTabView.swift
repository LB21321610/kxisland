//
//  FantasyTabView.swift
//  boringNotch
//
//  kxisland: the Fantasy page of the Scores tab: this round's matchups, one
//  row each so that the whole league is seen at once, and the standings. A
//  team or a matchup opens in the same place (FantasyRosterView.swift).
//

import SwiftUI

struct FantasyTabView: View {
    let now: Date
    @ObservedObject private var model = FantasyModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Kept here so that they outlast a change of screen.
    @State private var span = FantasySpan.today
    @State private var order = FantasyOrder.round
    /// The screens Back goes through.
    @State private var path: [FantasyRoute] = []

    var body: some View {
        ZStack {
            let board = model.phase == .ready ? model.board : nil
            if let board, case let .team(id) = model.route {
                FantasyTeamView(now: now, board: board, teamID: id, span: $span, open: open, back: back)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else if let board, case let .matchup(id) = model.route {
                FantasyMatchupView(now: now, board: board, matchupID: id, span: $span, open: open, back: back)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else {
                FantasyHomeView(now: now, order: $order, open: open)
                    .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.28), value: model.route)
        // Takes the height it is given: longer lists scroll and never make the notch grow.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity)
        // For the page, not for each list: its header counts too.
        .sportsScrollArea()
        .onChange(of: model.route) { if model.route == .home { path = [] } }
    }

    private func open(_ route: FantasyRoute) {
        // Going to where Back leads is going back: the path must not grow in circles.
        if path.last == route { path.removeLast() } else { path.append(model.route) }
        model.open(route)
    }

    private func back() { model.open(path.popLast() ?? .home) }
}

/// What the standings are sorted by.
enum FantasyOrder: CaseIterable {
    case round, season

    var title: LocalizedStringKey { self == .round ? "This round" : "Season" }
}

// MARK: - Home

private struct FantasyHomeView: View {
    enum Screen: String, CaseIterable {
        case matchups, standings

        var title: LocalizedStringKey { self == .matchups ? "Matchups" : "Standings" }
    }

    let now: Date
    @Binding var order: FantasyOrder
    let open: (FantasyRoute) -> Void
    @ObservedObject private var model = FantasyModel.shared
    @ObservedObject private var account = FantasyAccount.shared
    @AppStorage("kxisland.fantasy.home") private var screen = Screen.matchups

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            SportsPageSwitch()
            if model.phase == .ready, let board = model.board {
                line
                FantasySwitch(items: Screen.allCases, selection: $screen, title: \.title)
                if screen == .standings {
                    line
                    FantasySwitch(items: FantasyOrder.allCases, selection: $order, title: \.title)
                }
                // No room beside two switches and "Sign in again".
                if screen == .matchups || model.lastError != .refused {
                    Text(verbatim: board.name)
                        .font(.system(size: 10))
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                        .help(Text(verbatim: board.name))
                        .padding(.leading, 4)
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Text(verbatim: updated)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                    if model.lastError == .refused {
                        Button { account.signIn() } label: {
                            Text("Sign in again")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.9))
                                .contentShape(Rectangle().inset(by: -4))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .padding(.leading, 4)
                    }
                    FantasyRefreshButton { model.refresh() }
                }
                .layoutPriority(1)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(height: 16)
    }

    private var line: some View {
        Rectangle().fill(.white.opacity(0.2)).frame(width: 1, height: 10)
    }

    private var updated: String {
        guard let updatedAt = model.updatedAt else {
            return model.lastError == nil ? "" : String(localized: "Update failed")
        }
        let ago = ClaudeRelativeTime.text(updatedAt, now: now)
        return model.lastError == nil ? String(localized: "updated \(ago)") : String(localized: "Update failed · \(ago)")
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .starting:
            Color.clear.accessibilityLabel(Text("Loading"))
        case .signedOut:
            signIn(String(localized: "Sign in to ESPN to see your fantasy league"), button: String(localized: "Sign in"))
        case .noLeague:
            SportsMessage(text: String(localized: "Choose a league in Settings"),
                          button: String(localized: "Open Settings"), symbol: "arrow.up.forward", action: SportsModel.openSettings)
        case .loading:
            FantasyPlaceholder()
        case .failed(.refused):
            signIn(FantasyFailure.refused, button: String(localized: "Sign in again"))
        case .failed(.notFound):
            SportsMessage(text: String(localized: "This league was not found on ESPN"),
                          button: String(localized: "Open Settings"), symbol: "arrow.up.forward", action: SportsModel.openSettings)
        case .failed:
            SportsMessage(text: String(localized: "Can't read the league right now"),
                          button: String(localized: "Try again"), symbol: "arrow.clockwise") { model.refresh() }
        case .unsupported:
            let url = account.selected.flatMap { FantasyLink.league($0.leagueID, season: $0.season) }
            SportsMessage(text: String(localized: "Only head-to-head points leagues are shown for now"),
                          button: url == nil ? nil : String(localized: "Open on ESPN"), symbol: "arrow.up.forward") {
                if let url { NSWorkspace.shared.open(url) }
            }
        case .ready:
            if let board = model.board {
                if screen == .matchups {
                    FantasyMatchupRows(board: board, open: open)
                } else {
                    FantasyStandingRows(board: board, order: order, open: open)
                }
            }
        }
    }

    @ViewBuilder
    private func signIn(_ text: String, button: String) -> some View {
        if account.isSigningIn {
            SportsMessage(text: String(localized: "Finish signing in to ESPN in the window that opened"),
                          button: String(localized: "Show window"), symbol: "macwindow") { account.signIn() }
        } else {
            SportsMessage(text: text, button: button, symbol: "arrow.up.forward") { account.signIn() }
        }
    }
}

// MARK: - Matchups

private struct FantasyMatchupRows: View {
    let board: FantasyBoard
    let open: (FantasyRoute) -> Void

    private struct Pair {
        let left: FantasyTeam
        var right: FantasyTeam?
        var matchupID: Int?
    }

    /// The user's own first with their team on the left, then ESPN's order. A
    /// team ESPN lists in no matchup still gets a row: everyone is on this screen.
    private var pairs: [Pair] {
        var pairs = board.matchups.compactMap { matchup -> Pair? in
            var ids = matchup.sides.map(\.teamID)
            if ids.last == board.myTeamID { ids.reverse() }
            let teams = ids.compactMap(board.team)
            return teams.first.map { Pair(left: $0, right: teams.dropFirst().first, matchupID: matchup.id) }
        }
        if let mine = pairs.firstIndex(where: { $0.left.id == board.myTeamID }) { pairs.insert(pairs.remove(at: mine), at: 0) }
        return pairs + board.teams.filter { board.matchup(of: $0.id) == nil }.map { Pair(left: $0) }
    }

    var body: some View {
        let pairs = pairs
        FantasyRows(count: pairs.count) { index in
            row(pairs[index])
        }
    }

    private func row(_ pair: Pair) -> some View {
        let left = board.points(pair.left.id)
        let right = pair.right.flatMap { board.points($0.id) }
        return HStack(spacing: 0) {
            side(pair.left, points: left, weight: FantasyStyle.weight(left, right), isLeft: true)
            Button { open(pair.right == nil ? .team(pair.left.id) : pair.matchupID.map(FantasyRoute.matchup) ?? .home) } label: {
                HStack(spacing: 6) {
                    score(left, weight: FantasyStyle.weight(left, right))
                        .frame(width: 54, alignment: .trailing)
                    Text(verbatim: ":")
                        .foregroundStyle(.white.opacity(0.5))
                        .opacity(pair.right == nil ? 0 : 1)
                    score(right, weight: FantasyStyle.weight(right, left))
                        .opacity(pair.right == nil ? 0 : 1)
                        .frame(width: 54, alignment: .leading)
                }
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(FantasyRowButton())
            .help(Text(verbatim: [pair.left.name, pair.right?.name].compactMap { $0 }.joined(separator: " : ")))
            .accessibilityLabel(Text(verbatim: FantasyStyle.spoken(pair.left, left, against: pair.right, right)))
            if let team = pair.right {
                side(team, points: right, weight: FantasyStyle.weight(right, left), isLeft: false)
            } else {
                Text("No opponent")
                    .font(.system(size: 11))
                    .foregroundStyle(.gray)
                    .padding(.trailing, 8)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .background(FantasyStyle.highlight(pair.left.id == board.myTeamID))
        .padding(.vertical, 1)
    }

    private func score(_ points: Double?, weight: Double) -> some View {
        Text(verbatim: points.map(FantasyText.points) ?? "–")
            .foregroundStyle(.white.opacity(weight))
            .lineLimit(1)
            .fixedSize()
    }

    /// Name outside, record next to the score.
    private func side(_ team: FantasyTeam, points: Double?, weight: Double, isLeft: Bool) -> some View {
        Button { open(.team(team.id)) } label: {
            HStack(spacing: 6) {
                if !isLeft { record(team, isLeft) }
                Text(verbatim: team.name)
                    .font(.system(size: 12, weight: team.id == board.myTeamID ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(0.95 * weight))
                    .frame(maxWidth: .infinity, alignment: isLeft ? .leading : .trailing)
                if isLeft { record(team, isLeft) }
            }
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(FantasyRowButton())
        .help(Text(verbatim: team.name))
        .accessibilityLabel(Text(verbatim: FantasyStyle.spoken(team, points)))
    }

    private func record(_ team: FantasyTeam, _ isLeft: Bool) -> some View {
        Text(verbatim: team.record.map(FantasyText.record) ?? "")
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.gray)
            .frame(width: 44, alignment: isLeft ? .trailing : .leading)
    }
}

// MARK: - Standings

private struct FantasyStandingRows: View {
    let board: FantasyBoard
    let order: FantasyOrder
    let open: (FantasyRoute) -> Void

    private struct Entry {
        let team: FantasyTeam
        let place: Int?
        let points: Double?
    }

    var body: some View {
        let entries = order == .round ? round : season
        let rows = (entries.count + 1) / 2
        FantasyRows(count: rows) { index in
            HStack(spacing: 16) {
                row(entries[index])
                if entries.indices.contains(rows + index) { row(entries[rows + index]) } else { Color.clear }
            }
        }
    }

    /// Without a matchup last and with no place.
    private var round: [Entry] {
        let playing = board.teams.compactMap { team in board.points(team.id).map { (team, $0) } }.sorted { $0.1 > $1.1 }
        let idle = board.teams.filter { board.points($0.id) == nil }
        return playing.map { team, points in Entry(team: team, place: 1 + playing.filter { $0.1 > points }.count, points: points) }
            + idle.map { Entry(team: $0, place: nil, points: nil) }
    }

    /// ESPN's places; by wins, then points while it gives none.
    private var season: [Entry] {
        if board.teams.allSatisfy({ $0.rank != nil }) {
            return board.teams.sorted { ($0.rank ?? 0) < ($1.rank ?? 0) }.map { Entry(team: $0, place: $0.rank, points: $0.record?.pointsFor) }
        }
        func isAhead(_ a: FantasyTeam, _ b: FantasyTeam) -> Bool {
            (a.record?.wins ?? -1, a.record?.pointsFor ?? 0) > (b.record?.wins ?? -1, b.record?.pointsFor ?? 0)
        }
        return board.teams.sorted(by: isAhead).map { team in
            Entry(team: team, place: team.record == nil ? nil : 1 + board.teams.filter { isAhead($0, team) }.count, points: team.record?.pointsFor)
        }
    }

    private func row(_ entry: Entry) -> some View {
        let isMine = entry.team.id == board.myTeamID
        return Button { open(.team(entry.team.id)) } label: {
            HStack(spacing: 8) {
                Text(verbatim: entry.place.map(String.init) ?? "–")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.gray)
                    .frame(width: 16, alignment: .trailing)
                Text(verbatim: entry.team.name)
                    .font(.system(size: 12, weight: isMine ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(0.95))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if order == .season, let record = entry.team.record {
                    Text(verbatim: FantasyText.record(record))
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.gray)
                        .fixedSize()
                }
                Text(verbatim: entry.points.map(FantasyText.points) ?? "–")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .fixedSize()
                    .frame(width: 52, alignment: .trailing)
            }
            .lineLimit(1)
            .padding(.leading, 4)
            .padding(.trailing, 8)
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(FantasyRowButton())
        .background(FantasyStyle.highlight(isMine))
        .padding(.vertical, 1)
        .help(Text(verbatim: entry.team.name))
        .accessibilityLabel(Text(verbatim: (entry.place.map { "\($0). " } ?? "") + FantasyStyle.spoken(entry.team, entry.points)))
    }
}

// MARK: - Shared parts

enum FantasyStyle {
    /// The side behind steps back; level scores are both bright.
    static func weight(_ points: Double?, _ other: Double?) -> Double {
        guard let points, let other, points < other else { return 1 }
        return 0.55
    }

    /// The user's own team.
    static func highlight(_ isMine: Bool) -> some View {
        RoundedRectangle(cornerRadius: 5).fill(.white.opacity(isMine ? 0.13 : 0))
    }

    static func spoken(_ team: FantasyTeam, _ points: Double?) -> String {
        spoken(team.name, team.record.map(FantasyText.record), points)
    }

    /// "Name 1132 points, Other 1098 points"
    static func spoken(_ team: FantasyTeam, _ points: Double?, against other: FantasyTeam?, _ otherPoints: Double?) -> String {
        guard let points, let other, let otherPoints else { return spoken(team, points) }
        return String(localized: "\(team.name) \(FantasyText.points(points)) points, \(other.name) \(FantasyText.points(otherPoints)) points")
    }

    /// "Name, 9-4, 1132 points"
    static func spoken(_ name: String, _ details: String?, _ points: Double?) -> String {
        let start = [name, details].compactMap { $0 }.joined(separator: ", ")
        return points.map { String(localized: "\(start), \(FantasyText.points($0)) points") } ?? start
    }
}

enum FantasyFailure {
    static var refused: String {
        String(localized: "ESPN did not show this league. The sign-in may have run out, or this account is not in the league.")
    }
}

/// Rows that share the height, so that a whole league is seen at once. They
/// scroll only when they would get too low to read.
private struct FantasyRows<Row: View>: View {
    let count: Int
    @ViewBuilder let row: (Int) -> Row

    var body: some View {
        GeometryReader { area in
            let share = (area.size.height / CGFloat(max(count, 1)) * 2).rounded(.down) / 2
            // 19 cuts the last row in view, which shows that there is more.
            let height = share < 17 ? 19 : min(share, 24)
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(0..<count, id: \.self) { row($0).frame(height: height) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// A part of a row that opens something: lights up under the pointer.
struct FantasyRowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Lit(configuration: configuration) }

    private struct Lit: View {
        let configuration: Configuration
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(configuration.isPressed ? 0.2 : isHovering ? 0.12 : 0)))
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
                .animation(.easeOut(duration: 0.15), value: isHovering)
        }
    }
}

/// Looks like SportsPageSwitch.
struct FantasySwitch<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> LocalizedStringKey

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items, id: \.self) { item in
                Button { selection = item } label: {
                    Text(title(item))
                        .font(.system(size: 10, weight: selection == item ? .semibold : .regular))
                        .foregroundStyle(selection == item ? Color.white.opacity(0.9) : .gray)
                        .contentShape(Rectangle().inset(by: -4))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == item ? .isSelected : [])
            }
        }
        .fixedSize()
    }
}

struct FantasyPlaceholder: View {
    var body: some View {
        VStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.05)).frame(maxHeight: 22)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement()
        .accessibilityLabel(Text("Loading"))
    }
}

private struct FantasyRefreshButton: View {
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turns = 0.0

    var body: some View {
        Button {
            action()
            if !reduceMotion { withAnimation(.easeInOut(duration: 0.8)) { turns += 1 } }
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.gray)
                .rotationEffect(.degrees(turns * 360))
                .frame(width: 18, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Refresh now"))
    }
}
