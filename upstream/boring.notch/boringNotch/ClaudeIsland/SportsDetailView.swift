//
//  SportsDetailView.swift
//  boringNotch
//
//  kxisland: one game in the Scores tab: names and score, the table of
//  periods, and the plays the source gives (goals and cards, scoring plays, or
//  the latest plays). A tournament lists its matches, a race its order. Parts
//  with no data are left out.
//

import SwiftUI

struct SportsDetailView: View {
    let game: SportsGame
    let now: Date
    @ObservedObject private var model = SportsModel.shared

    /// The tournament's or fight night's matches of today.
    private var group: [SportsGame] {
        guard let id = game.groupID else { return [] }
        let all = model.today.filter { $0.groupID == id && $0.leagueID == game.leagueID }
        return all.contains { $0.id == game.id } ? all : [game] + all
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            Group {
                if game.groupID != nil {
                    scroll { ForEach(group) { matchRow($0) } }
                } else if game.sides.count == 2 {
                    teams
                } else {
                    scroll { ForEach(Array(game.entries.enumerated()), id: \.offset) { entryRow($1) } }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Button { SportsModel.shared.open(nil) } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold))
                    Text("Back").font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.85))
                .frame(height: 20)
                .contentShape(Rectangle().inset(by: -4))
            }
            .buttonStyle(.plain)
            Text(verbatim: [game.title.isEmpty ? game.league.displayName : game.title, game.groupID == nil ? game.note : nil]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 10.5))
                .foregroundStyle(.gray)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let page = model.links[game.id], game.state == .scheduled || game.state == .live {
                Link(destination: page) {
                    HStack(spacing: 3) {
                        Image(systemName: "safari").font(.system(size: 8, weight: .semibold))
                        Text(verbatim: SportsExtras.shared.text("watch"))
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                }
                .fixedSize()
                .help(Text(verbatim: SportsExtras.shared.text("watchHelp")))
            }
            if let link = game.link {
                Link(destination: link) {
                    HStack(spacing: 3) {
                        Text("Open on ESPN")
                        Image(systemName: "arrow.up.forward").font(.system(size: 8, weight: .semibold))
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.gray)
                }
                .fixedSize()
            }
            if game.groupID == nil { SportsClosedButton(game: game, showsTitle: true).fixedSize() }
        }
        .frame(height: 20)
    }

    // MARK: Two teams

    /// The table, from the detail when it has one, else from the scoreboard.
    private var periods: [[SportsSide.Period]] {
        if let periods = model.detail?.periods, periods.count == 2, periods.contains(where: { !$0.isEmpty }) {
            // The scoreboard is the more recent of the two.
            if game.sides.allSatisfy({ $0.periods.count >= periods[0].count }) { return game.sides.map(\.periods) }
            return periods
        }
        return game.sides.map(\.periods)
    }

    private var teams: some View {
        let plays = model.detail?.plays ?? []
        return HStack(alignment: .top, spacing: 14) {
            // Fits on most screens; under a tall camera it scrolls.
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 5) {
                    VStack(spacing: 0) {
                        teamRow(0)
                        teamRow(1)
                    }
                    Text(verbatim: statusText)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.gray)
                    table
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: 268)
            .sportsScrollArea()
            if game.source == .tencent, game.state == .live || game.state == .final {
                Text("Tencent Sports gives the score only: no clock, no periods and no plays.")
                    .font(.system(size: 11))
                    .foregroundStyle(.gray)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            } else if !plays.isEmpty || model.detailFailed {
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1).padding(.vertical, 2)
                VStack(alignment: .leading, spacing: 3) {
                    if plays.isEmpty {
                        Text("Can't read the details right now")
                            .font(.system(size: 11))
                            .foregroundStyle(.gray)
                    } else {
                        Text(model.detail?.isLatestOnly == true ? "Latest plays" : "Key moments")
                            .font(.system(size: 10))
                            .foregroundStyle(.gray)
                        scroll { ForEach(plays) { playRow($0) } }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private var statusText: String {
        let status = SportsText.status(game, now: now, timeZone: .current)
        guard game.isLive, let old = model.status.old[game.leagueID] else { return status }
        return status + " · " + String(localized: "updated \(ClaudeRelativeTime.text(old, now: now))")
    }

    private func teamRow(_ index: Int) -> some View {
        let side = game.sides[index]
        let weight = SportsStyle.weight(game, index)
        return HStack(spacing: 8) {
            Capsule().fill(SportsStyle.colour(side)).frame(width: 3, height: 17)
            Text(verbatim: side.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9 * weight))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            if let shootout = side.shootout {
                Text(verbatim: "(\(shootout))")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7 * weight))
            }
            if let score = side.score {
                Text(verbatim: score)
                    .font(.system(size: 21, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(weight))
                    .fixedSize()
                    .contentTransition(.numericText(value: Double(score) ?? 0))
                    .animation(.snappy, value: score)
            }
        }
        .frame(height: 23)
        .opacity(game.isLive && model.status.old[game.leagueID] != nil ? 0.45 : 1)
    }

    @ViewBuilder
    private var table: some View {
        let periods = periods
        let count = periods.map(\.count).max() ?? 0
        if count > 0, periods.count == 2 {
            // Long extra innings: the latest twelve.
            let shown = Array(max(0, count - 12)..<count)
            Grid(horizontalSpacing: count > 6 ? 5 : 12, verticalSpacing: 1) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    ForEach(shown, id: \.self) { index in
                        Text(verbatim: SportsText.column(index, of: game)).foregroundStyle(.gray)
                    }
                }
                ForEach(0..<2, id: \.self) { side in
                    GridRow {
                        Text(verbatim: game.sides[side].abbreviation)
                            .foregroundStyle(.gray)
                            .gridColumnAlignment(.leading)
                        ForEach(shown, id: \.self) { index in
                            let period = periods[side].indices.contains(index) ? periods[side][index] : nil
                            Text(verbatim: period?.text ?? "–")
                                .foregroundStyle(.white.opacity(period?.won == false ? 0.5 : 0.85))
                        }
                    }
                }
            }
            .font(.system(size: 10.5).monospacedDigit())
            .lineLimit(1)
            .fixedSize()
        }
    }

    private func playRow(_ play: SportsPlay) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: play.time)
                .foregroundStyle(.gray)
                .frame(minWidth: 26, alignment: .leading)
            mark(play)
            Text(verbatim: play.text)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let score = play.score, play.mark == .score || model.detail?.isLatestOnly == true {
                Text(verbatim: score).foregroundStyle(.gray)
            }
        }
        .font(.system(size: 10.5).monospacedDigit())
        .padding(.vertical, 2.5)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func mark(_ play: SportsPlay) -> some View {
        switch play.mark {
        case .yellowCard:
            RoundedRectangle(cornerRadius: 1).fill(Color.yellow).frame(width: 6, height: 9).accessibilityLabel(Text("Yellow card"))
        case .redCard:
            RoundedRectangle(cornerRadius: 1).fill(SportsStyle.live).frame(width: 6, height: 9).accessibilityLabel(Text("Red card"))
        case .missed:
            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.gray)
        case .score, .plain:
            let side = play.side.flatMap { game.sides.indices.contains($0) ? game.sides[$0] : nil }
            Circle().fill(side.map(SportsStyle.colour) ?? .white.opacity(0.3)).frame(width: 6, height: 6)
                .accessibilityLabel(Text(verbatim: side?.name ?? ""))
        }
    }

    // MARK: Matches and orders

    private func matchRow(_ match: SportsGame) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: SportsText.status(match, now: now, timeZone: .current))
                    .foregroundStyle(match.isLive ? .white : .gray)
                Text(verbatim: match.note ?? "").foregroundStyle(.gray)
            }
            .font(.system(size: 9.5).monospacedDigit())
            .lineLimit(1)
            .frame(width: 150, alignment: .leading)
            VStack(spacing: 0) {
                SportsSideRow(game: match, index: 0, size: 11).frame(height: 15)
                SportsSideRow(game: match, index: 1, size: 11).frame(height: 15)
            }
            .frame(maxWidth: 260)
            Spacer(minLength: 0)
            SportsClosedButton(game: match, showsTitle: true)
        }
        .padding(.vertical, 4)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
    }

    private func entryRow(_ entry: SportsEntry) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: "\(entry.position)").foregroundStyle(.gray).frame(width: 22, alignment: .trailing)
            Text(verbatim: entry.name).foregroundStyle(.white.opacity(entry.position == 1 ? 1 : 0.85))
            Spacer(minLength: 4)
            if let value = entry.value { Text(verbatim: value.replacingOccurrences(of: "-", with: "\u{2212}")).foregroundStyle(.white) }
        }
        .font(.system(size: 11.5, weight: entry.position == 1 ? .semibold : .regular).monospacedDigit())
        .padding(.vertical, 2)
        .padding(.trailing, 8)
    }

    /// Scrolls inside the notch, without closing it.
    private func scroll(@ViewBuilder _ rows: () -> some View) -> some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) { rows() }
        }
        .scrollIndicators(.automatic)
        .sportsScrollArea()
    }
}
