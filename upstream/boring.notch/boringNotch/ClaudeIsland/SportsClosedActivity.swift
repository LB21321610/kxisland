//
//  SportsClosedActivity.swift
//  boringNotch
//
//  kxisland: a score in the closed notch, one side each side of the camera,
//  where the album art and the audio bars are while music plays:
//  "TOR 98 [camera] 102 WSH". Period and clock sit under the names in small
//  type and never make the notch wider. A race or golf tournament shows the
//  leader and the lap or round.
//

import Defaults
import SwiftUI

extension BoringViewCoordinator {
    /// The volume or brightness bar has the first row to itself (ContentView's test).
    var isInlineHUDShowing: Bool {
        sneakPeek.show && Defaults[.inlineHUD] && sneakPeek.type != .music && sneakPeek.type != .battery
    }
}

enum SportsStyle {
    static let live = Color(.sRGB, red: 1, green: 0.42, blue: 0.36, opacity: 1)

    static func colour(_ side: SportsSide) -> Color {
        guard let colour = side.colour else { return .white.opacity(0.5) }
        let (r, g, b) = SportsColour.channels(colour)
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }

    /// The side that lost steps back; both are bright until the game is over.
    static func weight(_ game: SportsGame, _ index: Int) -> Double {
        guard let winner = game.winner else { return 1 }
        return winner == index ? 1 : 0.55
    }

    static func symbol(_ sport: String) -> String {
        switch sport {
        case "basketball": return "basketball.fill"
        case "soccer": return "soccerball"
        case "hockey", "field-hockey": return "hockey.puck.fill"
        case "football": return "football.fill"
        case "rugby", "rugby-league", "australian-football": return "rugbyball.fill"
        case "baseball": return "baseball.fill"
        case "volleyball": return "volleyball.fill"
        case "tennis": return "tennisball.fill"
        case "cricket": return "cricket.ball.fill"
        case "racing": return "flag.checkered"
        case "golf": return "figure.golf"
        case "mma": return "figure.boxing"
        case "water-polo": return "figure.waterpolo"
        case "lacrosse": return "figure.lacrosse"
        default: return "sportscourt.fill"
        }
    }
}

/// Texts and width of the two halves. The halves are equally wide, so the
/// camera stays in the middle; ContentView's hover area uses the same width.
struct SportsClosedLayout: Equatable {
    struct Half: Equatable {
        var name: String
        var score: String?
        /// Period, clock, or how old the score is.
        var note: String?
    }

    let left: Half
    let right: Half

    static let nameSize: CGFloat = 11
    static let scoreSize: CGFloat = 14
    static let noteSize: CGFloat = 8
    static let barWidth: CGFloat = 3
    static let gap: CGFloat = 5
    /// Below this height only the score row fits.
    static let minimumHeightForNotes: CGFloat = 30

    init(_ shown: SportsClosedModel.Shown, now: Date) {
        let game = shown.game
        let live = SportsText.live(game)
        var notes: (String?, String?) = (live.period, live.clock)
        if game.state == .final { notes = (SportsText.final(game), nil) }
        if shown.isOld { notes = (ClaudeRelativeTime.text(shown.fetchedAt, now: now), nil) }
        if game.sides.count == 2 {
            left = Half(name: game.sides[0].abbreviation, score: game.sides[0].score, note: notes.0)
            right = Half(name: game.sides[1].abbreviation, score: game.sides[1].score, note: notes.1)
        } else {
            let leader = game.entries.first
            let unit = shown.isOld ? notes.0 ?? "" : game.state == .final ? SportsText.final(game) : SportsText.period(game.period, of: game)
            left = Half(name: leader?.familyName ?? "", score: leader.map { String($0.position) }, note: game.league.short)
            right = Half(name: unit, score: leader?.value?.replacingOccurrences(of: "-", with: "\u{2212}"), note: nil)
        }
    }

    private static func width(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)]).width
    }

    private static func width(_ half: Half) -> CGFloat {
        var row = barWidth + gap + width(half.name, nameSize, .semibold)
        if let score = half.score { row += gap + width(score, scoreSize, .bold) }
        return row
    }

    /// One half. The small notes shrink to fit instead of asking for more.
    var halfWidth: CGFloat { (max(Self.width(left), Self.width(right)) + 1).rounded(.up) }

    /// Room for the usage gauges between the halves and the camera.
    func quotaRoom(notchWidth: CGFloat) -> CGFloat {
        QuotaClosedLayout.room(beside: 2 * halfWidth + notchWidth - cornerRadiusInsets.closed.top)
    }
}

struct SportsClosedActivity: View {
    let shown: SportsClosedModel.Shown
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var model = SportsClosedModel.shared
    @ObservedObject private var claude = ClaudeIslandModel.shared

    private var side: CGFloat { max(0, vm.effectiveClosedNotchHeight - 12) }

    var body: some View {
        // Only the age of an old score changes with time.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(SportsClosedLayout(shown, now: context.date))
        }
    }

    private func content(_ layout: SportsClosedLayout) -> some View {
        // Both halves or neither, so the two scores stay level.
        let hasNotes = vm.effectiveClosedNotchHeight >= SportsClosedLayout.minimumHeightForNotes
            && (layout.left.note != nil || layout.right.note != nil)
        let room = layout.quotaRoom(notchWidth: vm.closedNotchSize.width)
        return HStack {
            ClaudeQuotaMirrorSpacer(room: room)

            half(layout.left, index: 0, width: layout.halfWidth, hasNotes: hasNotes)
                // Claude at work: the mark the album art carries, on the edge.
                .overlay(alignment: .bottomLeading) {
                    ClaudeAlbumBadge(artSide: side)
                        .offset(x: -side * 0.5, y: -side * 0.15)
                }
                .animation(.easeInOut(duration: 0.3), value: claude.closedActivityMode)

            ClaudeQuotaGaugeSlot(position: .left, room: room)

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width + -cornerRadiusInsets.closed.top)

            ClaudeQuotaGaugeSlot(position: .right, room: room)

            half(layout.right, index: 1, width: layout.halfWidth, hasNotes: hasNotes)
        }
        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: SportsText.spoken(shown.game, now: Date(), timeZone: .current)))
    }

    private func half(_ half: SportsClosedLayout.Half, index: Int, width: CGFloat, hasNotes: Bool) -> some View {
        let game = shown.game
        let isLeft = index == 0
        let team = game.sides.indices.contains(index) ? game.sides[index] : nil
        let weight = SportsStyle.weight(game, index)
        return VStack(alignment: isLeft ? .leading : .trailing, spacing: 0) {
            HStack(spacing: SportsClosedLayout.gap) {
                if isLeft { bar(team) }
                if isLeft { name(half.name, weight) } else { score(half.score, weight) }
                Spacer(minLength: 0)
                if isLeft { score(half.score, weight) } else { name(half.name, weight) }
                if !isLeft { bar(team) }
            }
            .frame(height: 16)
            .modifier(SportsHighlight(flash: flash(for: index), tint: team.map(SportsStyle.colour) ?? .white))
            if hasNotes {
                Text(verbatim: half.note ?? " ")
                    .font(.system(size: SportsClosedLayout.noteSize, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(isLeft ? .leading : .trailing, SportsClosedLayout.barWidth + SportsClosedLayout.gap)
                    .frame(height: 9)
            }
        }
        .frame(width: width)
        .animation(.smooth(duration: 0.3), value: width)
        .opacity(shown.isOld ? 0.45 : 1)
    }

    /// The highlight meant for this half, if any.
    private func flash(for index: Int) -> UUID? {
        guard let flash = model.flash, flash.gameID == shown.game.id, flash.side == nil || flash.side == index else { return nil }
        return flash.id
    }

    private func bar(_ side: SportsSide?) -> some View {
        Capsule()
            .fill(side.map(SportsStyle.colour) ?? .white.opacity(0.5))
            .frame(width: SportsClosedLayout.barWidth, height: 12)
    }

    private func name(_ text: String, _ weight: Double) -> some View {
        Text(verbatim: text)
            .font(.system(size: SportsClosedLayout.nameSize, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.85 * weight))
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder
    private func score(_ text: String?, _ weight: Double) -> some View {
        if let text {
            Text(verbatim: text)
                .font(.system(size: SportsClosedLayout.scoreSize, weight: .bold).monospacedDigit())
                .foregroundStyle(.white.opacity(weight))
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.numericText(value: Double(text) ?? 0))
                .animation(.snappy, value: text)
        }
    }
}

/// News about the game on screen: the score grows a little and glows in the
/// team's colour. With reduced motion it only glows.
private struct SportsHighlight: ViewModifier {
    let flash: UUID?
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Values {
        var scale: CGFloat = 1
        var glow: Double = 0
    }

    func body(content: Content) -> some View {
        // `flash` also changes when the news is about the other half: no glow then.
        let grows = flash != nil && !reduceMotion
        let glows = flash != nil
        return content.keyframeAnimator(initialValue: Values(), trigger: flash) { view, values in
            view
                .scaleEffect(grows ? values.scale : 1)
                .shadow(color: tint.opacity(glows ? values.glow : 0), radius: 2 + 4 * values.glow)
                .shadow(color: .white.opacity(glows ? values.glow * 0.5 : 0), radius: 1)
        } keyframes: { _ in
            KeyframeTrack(\.scale) {
                SpringKeyframe(1.14, duration: 0.25, spring: .bouncy)
                SpringKeyframe(1, duration: 0.5, spring: .smooth)
            }
            KeyframeTrack(\.glow) {
                CubicKeyframe(1, duration: 0.3)
                CubicKeyframe(0.3, duration: 0.5)
                CubicKeyframe(1, duration: 0.5)
                CubicKeyframe(0, duration: 1.2)
            }
        }
    }
}
