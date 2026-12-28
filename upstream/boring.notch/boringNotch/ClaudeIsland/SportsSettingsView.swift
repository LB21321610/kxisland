//
//  SportsSettingsView.swift
//  boringNotch
//
//  kxisland: Settings > Scores: leagues, followed teams and their order, the
//  closed notch and alert switches, ESPN Fantasy (FantasySettingsView.swift),
//  and where the data comes from. Team lists are asked for only once a team is
//  searched.
//

import SwiftUI

struct SportsSettingsView: View {
    @ObservedObject private var model = SportsModel.shared
    @ObservedObject private var tabs = NotchTabsModel.shared
    @AppStorage(SportsSettings.showsClosedKey) private var showsClosed = true
    @AppStorage(SportsSettings.alertsKey) private var alerts = true
    @ObservedObject private var extras = SportsExtras.shared
    @AppStorage(SportsSettings.findLinksKey) private var findsLinks = true
    @AppStorage(SportsSettings.openLinksKey) private var opensLinks = false
    @AppStorage(SportsSettings.sourceKey) private var source = SportsSource.espn

    var body: some View {
        SettingsSection("In the notch") {
            SettingsToggle("Scores tab in the open notch", isOn: Binding(
                get: { tabs.layout.isShown(.sports) },
                set: { tabs.setShown(.sports, $0) }
            ), detail: "Its place among the tabs is set under Appearance.")
            SettingsToggle("Show scores while the notch is closed", isOn: $showsClosed,
                           detail: "Your teams' games once they start, or any game you pin in the Scores tab.",
                           info: "The score takes the place of the album art and audio bars and gives it back ten minutes after the game. Music keeps playing. One game shows at a time: a pinned one first, then your teams in the order below. The pin on one of your teams' games also takes that game out of the closed notch.")
            SettingsToggle("Score alerts", isOn: $alerts,
                           detail: "For your teams and the pinned game: start, goals and scores, breaks and the final score.",
                           info: "In basketball, volleyball and other sports with many points, only the start, the end of each period and the final score. Baseball innings, tennis, MMA, racing and golf have no alerts for now. If the game is already in the closed notch, its score lights up; otherwise a line slides out under the camera.")
            if extras.pack != nil {
                SettingsToggle("sports.findLinks", title: Text(verbatim: extras.text("find")), isOn: $findsLinks,
                               detail: Text(verbatim: extras.text("findDetail")))
                SettingsToggle("sports.openLinks", title: Text(verbatim: extras.text("open")), isOn: $opensLinks,
                               detail: Text(verbatim: extras.text("openDetail")))
                    .disabled(!findsLinks)
                if extras.isNotKept {
                    SettingsNote("The password could not be saved in the Keychain. It lasts until kxisland quits.", tint: .orange)
                }
            }
        }
        SportsLeagueSettings()
        SportsTeamSettings()
        FantasySettingsSection()
        SettingsSection("Data source", info: "Scores come from the web interfaces behind ESPN's and Tencent Sports' own pages. They are not public services, so they can change or stop without notice. Only the leagues, teams and games you chose are asked for, with no account and nothing about you. ESPN Fantasy above is separate: it uses your own sign-in.") {
            SettingsRow("Scores from", detail: "If it does not answer, the other one takes over until it does.",
                        info: "ESPN has every league, with the clock, the score of each period and the key moments. Tencent Sports answers faster in China, but has the score and the period only, for the best known leagues such as the NBA, the NFL and the big football leagues. The other leagues, and some cup games, always come from ESPN. kxisland has no connection with either.") {
                SettingsChoice(selection: $source, options: SportsSource.allCases) { Text(verbatim: $0.name) }
            }
        }
    }
}

// MARK: - Leagues

private struct SportsLeagueSettings: View {
    @ObservedObject private var model = SportsModel.shared
    @State private var query = ""

    private static let limit = 12

    /// Chosen ones first; without a search, the best known of the others.
    private var shown: (leagues: [SportsLeague], more: Int) {
        let found = SportsCatalog.search(query)
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            let chosen = model.leagues.map(SportsCatalog.league)
            let others = found.filter { !model.leagues.contains($0.id) }.prefix(max(4, Self.limit - chosen.count))
            return (chosen + others, 0)
        }
        return (Array(found.prefix(Self.limit)), max(0, found.count - Self.limit))
    }

    var body: some View {
        let shown = shown
        SettingsSection("Leagues") {
            TextField("Search for a league", text: $query, prompt: Text("NBA, 英超, Formula 1…"))
                .textFieldStyle(.roundedBorder)
                .padding(.vertical, 9)
                #if DEBUG
                .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kxisland.debugSportsLeagueSearch"))) { note in
                    query = note.object as? String ?? ""
                }
                #endif
            ForEach(shown.leagues) { league in
                SportsLeagueRow(league: league, isOn: model.leagues.contains(league.id))
            }
            if !query.isEmpty, shown.leagues.isEmpty {
                SettingsNote("No leagues found")
            } else if shown.more > 0 {
                SettingsNote("\(shown.more) more; type more to narrow them down.")
            } else if query.isEmpty {
                SettingsNote("Search to find the rest of the \(SportsCatalog.all.count) leagues.")
            }
        }
    }
}

private struct SportsLeagueRow: View {
    let league: SportsLeague
    let isOn: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: SportsStyle.symbol(league.sport))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(verbatim: league.displayName).font(.system(size: 13))
            Spacer(minLength: 0)
            Toggle(isOn: Binding(
                get: { isOn },
                set: { on in withAnimation(SettingsMotion.select) { SportsModel.shared.setLeague(league.id, on) } }
            )) { Text(verbatim: league.displayName) }
                .settingsSwitch()
        }
        .frame(minHeight: 34)
    }
}

// MARK: - Teams

/// Team lists already read, for as long as the app runs.
@MainActor
private final class SportsTeamDirectory: ObservableObject {
    static let shared = SportsTeamDirectory()

    @Published private(set) var lists: [String: [SportsTeam]] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var hasFailure = false

    /// Searched when no league with teams is chosen.
    private static let usual = ["basketball/nba", "football/nfl", "baseball/mlb", "hockey/nhl", "soccer/eng.1", "soccer/esp.1",
                                "soccer/ita.1", "soccer/ger.1", "soccer/fra.1", "soccer/usa.1", "soccer/chn.1"]

    static func leagues(chosen: [String]) -> [String] {
        let own = chosen.filter { SportsCatalog.league($0).hasTeams }
        return own.isEmpty ? usual : own
    }

    func load(_ ids: [String]) async {
        let missing = ids.filter { lists[$0] == nil }
        guard !missing.isEmpty else { return }
        isLoading = true
        hasFailure = false
        // One after the other: this is a list to pick from, not a race.
        for id in missing {
            guard !Task.isCancelled else { break }
            switch await SportsFeeds.shared.teams(SportsCatalog.league(id)) {
            case let .success(answer): lists[id] = answer.value
            case let .failure(error):
                hasFailure = true
                ClaudeIslandModel.logger.info("sports: teams of \(id, privacy: .public) failed: \(error.reason, privacy: .public)")
            }
        }
        isLoading = false
    }

    func matches(_ query: String, in ids: [String]) -> [SportsTeam] {
        let terms = SportsSearch.terms(query)
        guard !terms.isEmpty else { return [] }
        var seen = Set<String>()
        return ids.flatMap { lists[$0] ?? [] }.filter { team in
            let text = SportsSearch.fold("\(team.name) \(team.abbreviation)")
            guard terms.allSatisfy(text.contains) else { return false }
            // A club is in its league's list and in the cup's: once is enough.
            let sport = SportsCatalog.league(team.leagueID).sport
            return seen.insert(SportsLeague.sharesTeams(sport) ? "\(sport)#\(team.teamID)" : team.id).inserted
        }
    }
}

private struct SportsTeamSettings: View {
    @ObservedObject private var model = SportsModel.shared
    @ObservedObject private var directory = SportsTeamDirectory.shared
    @State private var query = ""

    private var leagues: [String] { SportsTeamDirectory.leagues(chosen: model.leagues) }

    var body: some View {
        SettingsSection("Your teams", info: "Their games come first in the Scores tab, show in the closed notch once they start and bring alerts, cup games included. If two of them play at the same time, the one higher in the list is shown.") {
            ForEach(Array(model.teams.enumerated()), id: \.element.id) { index, team in
                row(team, index: index)
            }
            VStack(alignment: .leading, spacing: 8) {
                TextField("Search for a team", text: $query, prompt: Text(verbatim: "Raptors, Arsenal…"))
                    .textFieldStyle(.roundedBorder)
                results
            }
            .padding(.vertical, 9)
            // Also when another league is chosen: its teams are not read yet.
            .task(id: [query] + leagues) {
                guard query.trimmingCharacters(in: .whitespaces).count >= 2 else { return }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                // Not cancelled by the next letter: the lists serve that search too.
                let ids = leagues
                await Task { await directory.load(ids) }.value
            }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kxisland.debugSportsTeamSearch"))) { note in
                query = note.object as? String ?? ""
            }
            #endif
            SettingsNote("Searches the leagues chosen above, or the best known ones if none is. Team names are in English.")
        }
    }

    private func row(_ team: SportsTeam, index: Int) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: "\(index + 1)")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 20)
            Text(verbatim: team.name).font(.system(size: 13))
            Text(verbatim: SportsCatalog.league(team.leagueID).displayName)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Group {
                button("chevron.up", "Move up", team) { model.moveTeam(team, by: -1) }.disabled(index == 0)
                button("chevron.down", "Move down", team) { model.moveTeam(team, by: 1) }.disabled(index == model.teams.count - 1)
                button("minus.circle", "Remove", team) { model.setTeam(team, false) }
            }
            .buttonStyle(.borderless)
        }
        .frame(minHeight: 36)
    }

    private func button(_ symbol: String, _ label: String, _ team: SportsTeam, action: @escaping () -> Void) -> some View {
        Button { withAnimation(SettingsMotion.select) { action() } } label: { Image(systemName: symbol) }
            .help(Text(LocalizedStringKey(label)))
            .accessibilityLabel(Text(verbatim: "\(team.name), \(L(label))"))
    }

    @ViewBuilder
    private var results: some View {
        let found = directory.matches(query, in: leagues)
        ForEach(found.prefix(10)) { team in
            let isFollowed = model.teams.contains { $0.teamID == team.teamID && ($0.leagueID == team.leagueID || $0.plays(in: probe(team))) }
            Button {
                withAnimation(SettingsMotion.select) { model.setTeam(team, true) }
                query = ""
            } label: {
                HStack(spacing: 8) {
                    Capsule().fill(SportsStyle.colour(team)).frame(width: 3, height: 13)
                    Text(verbatim: team.name)
                    Text(verbatim: SportsCatalog.league(team.leagueID).displayName).foregroundStyle(.secondary)
                    Spacer()
                    if isFollowed { Image(systemName: "checkmark").foregroundStyle(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isFollowed)
        }
        if directory.isLoading {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Searching…").foregroundStyle(.secondary)
            }
        } else if query.trimmingCharacters(in: .whitespaces).count >= 2, found.isEmpty {
            Text(directory.hasFailure ? "Couldn't read the team lists" : "No teams found").foregroundStyle(.secondary)
        }
    }

    /// Any game of the team, to ask whether a followed one is the same club.
    private func probe(_ team: SportsTeam) -> SportsGame {
        SportsGame(id: "", leagueID: team.leagueID, eventID: "", start: .distantPast, state: .scheduled,
                   sides: [SportsSide(id: team.teamID, abbreviation: "", name: "")])
    }
}

extension SportsStyle {
    static func colour(_ team: SportsTeam) -> Color {
        colour(SportsSide(id: team.teamID, abbreviation: team.abbreviation, name: team.name, colour: team.colour))
    }
}

// MARK: - Preview at the top of Settings

/// A made-up game in the closed notch.
struct StageSports: View {
    var body: some View {
        StageClosedRow {
            half("TOR", "98", "Q4", colour: 0xD91244, isAhead: false)
        } trailing: {
            half("WSH", "102", "5:20", colour: 0x3D6DB5, isAhead: true)
        }
    }

    private func half(_ name: String, _ score: String, _ note: String, colour: UInt32, isAhead: Bool) -> some View {
        let isLeft = !isAhead
        let (r, g, b) = SportsColour.channels(colour)
        return VStack(alignment: isLeft ? .leading : .trailing, spacing: 0) {
            HStack(spacing: 5) {
                if isLeft { Capsule().fill(Color(.sRGB, red: r, green: g, blue: b, opacity: 1)).frame(width: 3, height: 11) }
                Text(verbatim: isLeft ? name : score).font(.system(size: isLeft ? 10 : 13, weight: isLeft ? .semibold : .bold))
                Text(verbatim: isLeft ? score : name).font(.system(size: isLeft ? 13 : 10, weight: isLeft ? .bold : .semibold))
                if !isLeft { Capsule().fill(Color(.sRGB, red: r, green: g, blue: b, opacity: 1)).frame(width: 3, height: 11) }
            }
            .foregroundStyle(.white.opacity(isAhead ? 1 : 0.6))
            Text(verbatim: note)
                .font(.system(size: 7, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .padding(.horizontal, 8)
        }
        .monospacedDigit()
    }
}
