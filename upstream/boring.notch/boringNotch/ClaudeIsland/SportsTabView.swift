//
//  SportsTabView.swift
//  boringNotch
//
//  kxisland: the open notch's Scores tab: one row of cards, about four wide,
//  scrolling sideways. A card is a game, a tournament's current match, a fight
//  night's current bout, or the first three of a race or golf tournament.
//  Clicking one opens its detail in the same place (SportsDetailView.swift).
//

import SwiftUI

struct SportsTabView: View {
    @ObservedObject private var model = SportsModel.shared
    @EnvironmentObject var vm: BoringViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Ages ("3 min ago") and "today" move on by themselves.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ZStack {
                if let game = model.openGame {
                    SportsDetailView(game: game, now: context.date)
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                } else {
                    SportsCardsView(now: context.date)
                        .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                }
            }
            .animation(.smooth(duration: 0.28), value: model.openGame?.id)
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
        // Takes the height it is given: a taller detail scrolls and never makes
        // the notch grow.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity)
        .clipped()
        .onAppear { SportsModel.shared.setTabVisible(true) }
        .onDisappear {
            SportsModel.shared.setTabVisible(false)
            vm.isHoveringClaudeScroll = false
        }
    }
}

// MARK: - Cards

/// What one card shows: a game, or several under one heading.
struct SportsCard: Identifiable, Equatable {
    /// The one drawn large.
    let game: SportsGame
    /// Every match of the tournament or fight night, the drawn one included.
    var group: [SportsGame] = []

    var id: String { game.groupID.map { "\(game.leagueID)#\($0)" } ?? game.id }

    /// Keeps the order of `games`; a group sits where its first match is.
    static func cards(_ games: [SportsGame]) -> [SportsCard] {
        var groups: [String: [SportsGame]] = [:]
        for game in games { if let id = game.groupID { groups["\(game.leagueID)#\(id)", default: []].append(game) } }
        var seen = Set<String>()
        return games.compactMap { game in
            guard let id = game.groupID else { return SportsCard(game: game) }
            let key = "\(game.leagueID)#\(id)"
            guard seen.insert(key).inserted, let group = groups[key] else { return nil }
            let first = group.first(where: \.isLive) ?? group.first { $0.state == .scheduled } ?? group.max { $0.start < $1.start } ?? game
            return SportsCard(game: first, group: group)
        }
    }
}

private struct SportsCardsView: View {
    let now: Date
    @ObservedObject private var model = SportsModel.shared
    @EnvironmentObject var vm: BoringViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var content: some View {
        let cards = SportsCard.cards(model.today + model.upcoming)
        if !cards.isEmpty {
            strip(cards)
        } else if !model.hasChoice {
            SportsMessage(text: String(localized: "Choose leagues or teams to see their scores here"),
                          button: String(localized: "Open Settings"), symbol: "arrow.up.forward", action: SportsModel.openSettings)
        } else if model.status.allFail {
            SportsMessage(text: String(localized: "Can't read the scores right now"),
                          button: String(localized: "Try again"), symbol: "arrow.clockwise") { model.refresh() }
        } else if !model.status.hasAnswer {
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.05))
                }
            }
            .accessibilityLabel(Text("Loading"))
        } else {
            SportsMessage(text: String(localized: "No games today"))
        }
    }

    private func strip(_ cards: [SportsCard]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(cards) { card in
                        SportsCardView(card: card, now: now, oldSince: card.game.isLive ? model.status.old[card.game.leagueID] : nil)
                            .containerRelativeFrame(.horizontal, count: 4, spacing: 8)
                    }
                }
            }
            .overlay { SportsPager(ids: cards.map(\.id), proxy: proxy) }
        }
        // Scrolling here must not pull the notch shut.
        .onHover { vm.isHoveringClaudeScroll = $0 }
        .onDisappear { vm.isHoveringClaudeScroll = false }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("Scores")
                .font(.system(size: 10))
                .foregroundStyle(.gray)
            Spacer(minLength: 6)
            if model.hasChoice || !(model.today + model.upcoming).isEmpty {
                SportsSourceLine(status: model.status, now: now)
                SportsRefreshButton(isRefreshing: model.isRefreshing) { model.refresh() }
            }
        }
        .frame(height: 16)
    }
}

/// "ESPN · updated 3 min ago" (or Tencent Sports, or both), or that it could not be.
private struct SportsSourceLine: View {
    let status: SportsModel.Status
    let now: Date

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.gray)
            .lineLimit(1)
            .help(Text("From the web interface of ESPN or Tencent Sports, a little behind the game."))
    }

    private var text: String {
        let source = (status.sources.isEmpty ? [SportsSource.main] : status.sources).map(\.name).joined(separator: " + ")
        guard let updatedAt = status.updatedAt else {
            return status.hasFailure ? "\(source) · " + String(localized: "Update failed") : source
        }
        let ago = ClaudeRelativeTime.text(updatedAt, now: now)
        return "\(source) · " + (status.hasFailure ? String(localized: "Update failed · \(ago)") : String(localized: "updated \(ago)"))
    }
}

/// Arrows over the ends of the strip, for a mouse that only scrolls up and
/// down. They show while the pointer is over the cards.
private struct SportsPager: View {
    let ids: [String]
    let proxy: ScrollViewProxy
    @State private var first = 0
    @State private var isHovering = false

    private var last: Int { max(0, ids.count - 4) }

    var body: some View {
        HStack {
            arrow("chevron.left", "Earlier cards", isShown: first > 0) { first = max(0, first - 4) }
            Spacer(minLength: 0)
            arrow("chevron.right", "More cards", isShown: first < last) { first = min(last, first + 4) }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .opacity(ids.count > 4 && isHovering ? 1 : 0)
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .onChange(of: ids) { first = min(first, last) }
    }

    private func arrow(_ symbol: String, _ label: LocalizedStringKey, isShown: Bool, move: @escaping () -> Void) -> some View {
        Button {
            move()
            guard ids.indices.contains(first) else { return }
            withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(ids[first], anchor: .leading) }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 34)
                .background(RoundedRectangle(cornerRadius: 7).fill(.black.opacity(0.75)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
    }
}

// MARK: - One card

private struct SportsCardView: View {
    let card: SportsCard
    let now: Date
    /// Last answer, when this live score is out of date.
    let oldSince: Date?
    @State private var isHovering = false

    private var game: SportsGame { card.game }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            Spacer(minLength: 3)
            Group {
                if game.sides.count == 2 {
                    VStack(spacing: 4) {
                        SportsSideRow(game: game, index: 0)
                        SportsSideRow(game: game, index: 1)
                    }
                } else {
                    SportsRankingRows(game: game, count: 3)
                }
            }
            .opacity(oldSince == nil ? 1 : 0.45)
            Spacer(minLength: 3)
            bottom
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(isHovering ? 0.11 : 0.07)))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture { SportsModel.shared.open(game) }
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: SportsText.spoken(game, now: now, timeZone: .current)))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { SportsModel.shared.open(game) }
    }

    /// Where the game stands; its league or tournament is on the last line, so
    /// neither pushes the other out.
    private var top: some View {
        HStack(spacing: 5) {
            if game.isLive, oldSince == nil {
                Circle().fill(SportsStyle.live).frame(width: 4, height: 4)
            }
            Text(verbatim: oldSince.map { ClaudeRelativeTime.text($0, now: now) } ?? SportsText.status(game, now: now, timeZone: .current))
                .foregroundStyle(game.isLive && oldSince == nil ? .white : .gray)
                .layoutPriority(1)
            Spacer(minLength: 4)
            // Session, or how many matches the tournament has today; whole or not at all.
            ViewThatFits(in: .horizontal) {
                Text(verbatim: extra).foregroundStyle(.gray).fixedSize()
                Color.clear.frame(width: 0, height: 1)
            }
        }
        .font(.system(size: 10).monospacedDigit())
        .lineLimit(1)
        .frame(height: 13)
    }

    private var bottom: some View {
        HStack(spacing: 4) {
            Text(verbatim: game.title.isEmpty ? game.league.short : game.title)
                .font(.system(size: 10))
                .foregroundStyle(.gray)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 2)
            SportsClosedButton(game: game, showsTitle: false)
        }
        .frame(height: 16)
    }

    private var extra: String {
        guard card.group.count > 1 else { return game.note ?? "" }
        let live = card.group.filter(\.isLive).count
        return live > 1 ? String(localized: "\(live) in progress") : String(localized: "\(card.group.count) today")
    }
}

/// Colour, short name, sets if any, score.
struct SportsSideRow: View {
    let game: SportsGame
    let index: Int
    var size: CGFloat = 13

    var body: some View {
        let side = game.sides[index]
        let weight = SportsStyle.weight(game, index)
        HStack(spacing: 7) {
            Capsule().fill(SportsStyle.colour(side)).frame(width: 3, height: size + 1)
            Text(verbatim: side.abbreviation)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9 * weight))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 2)
            if game.league.style == .tennis {
                SportsSets(game: game, index: index)
            } else if let score = side.score {
                Text(verbatim: score)
                    .font(.system(size: size + 5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(weight))
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.numericText(value: Double(score) ?? 0))
                    .animation(.snappy, value: score)
            } else if side.isWinner {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .accessibilityLabel(Text("Winner"))
            }
        }
        .frame(height: size + 9)
    }
}

/// Tennis: games per set, the sets won in bright.
struct SportsSets: View {
    let game: SportsGame
    let index: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(game.sides[index].periods.enumerated()), id: \.offset) { _, set in
                Text(verbatim: set.text)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(set.won == false ? 0.5 : 1))
            }
        }
        .fixedSize()
    }
}

struct SportsRankingRows: View {
    let game: SportsGame
    let count: Int

    var body: some View {
        if game.entries.isEmpty {
            Text(verbatim: game.league.displayName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 2) {
                ForEach(Array(game.entries.prefix(count).enumerated()), id: \.offset) { index, entry in
                    HStack(spacing: 6) {
                        Text(verbatim: "\(entry.position)")
                            .foregroundStyle(.gray)
                            .frame(minWidth: 10, alignment: .trailing)
                        Text(verbatim: entry.name)
                            .foregroundStyle(.white.opacity(index == 0 ? 1 : 0.7))
                        Spacer(minLength: 2)
                        if let value = entry.value {
                            Text(verbatim: value.replacingOccurrences(of: "-", with: "\u{2212}")).foregroundStyle(.white.opacity(index == 0 ? 1 : 0.7))
                        }
                    }
                    .font(.system(size: 11.5, weight: index == 0 ? .semibold : .regular).monospacedDigit())
                    .lineLimit(1)
                    .frame(height: 15)
                }
            }
        }
    }
}

// MARK: - Buttons and messages

/// "Show in notch": on while this game is the one in the closed notch, or will
/// be once it starts.
struct SportsClosedButton: View {
    let game: SportsGame
    let showsTitle: Bool
    @ObservedObject private var model = SportsModel.shared
    @ObservedObject private var closed = SportsClosedModel.shared
    @State private var isHovering = false

    /// Over, called off, or a ranking without a lap or round.
    private var isOffered: Bool { !game.isOver && game.canShowClosed || model.closedChoice(game) == .on && !game.isOver }

    var body: some View {
        if isOffered {
            let isOn = model.closedChoice(game) == .on
            let title = isOn ? String(localized: "Showing in notch") : String(localized: "Show in notch")
            Button { SportsModel.shared.toggleClosed(game) } label: {
                HStack(spacing: 4) {
                    Image(systemName: isOn ? "pin.fill" : "pin")
                        .font(.system(size: 9.5, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                    if showsTitle { Text(verbatim: title).font(.system(size: 10.5, weight: .medium)) }
                }
                .foregroundStyle(.white.opacity(isOn ? 1 : isHovering ? 0.9 : 0.5))
                .padding(.horizontal, showsTitle ? 8 : 0)
                .frame(minWidth: 20, minHeight: showsTitle ? 20 : 16)
                .background {
                    if showsTitle { Capsule().fill(.white.opacity(isOn ? 0.2 : isHovering ? 0.12 : 0.08)) }
                }
                .contentShape(Rectangle().inset(by: showsTitle ? 0 : -4))
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: 0.15), value: isHovering)
            .help(Text(verbatim: isOn ? String(localized: "Stop showing this game in the closed notch") : String(localized: "Show this game in the closed notch")))
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}

struct SportsMessage: View {
    let text: String
    var button: String?
    var symbol = ""
    var action: () -> Void = {}
    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 9) {
            Text(verbatim: text)
                .font(.system(size: 12))
                .foregroundStyle(.gray)
                .multilineTextAlignment(.center)
            if let button {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(verbatim: button).font(.system(size: 11, weight: .medium))
                        Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(isHovering ? 1 : 0.75))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .overlay(Capsule().strokeBorder(Color.white.opacity(isHovering ? 0.3 : 0.18), lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { isHovering = $0 }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SportsRefreshButton: View {
    let isRefreshing: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turns = 0.0

    var body: some View {
        Button {
            action()
            // Once for each press: the regular updates every few seconds stay quiet.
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
