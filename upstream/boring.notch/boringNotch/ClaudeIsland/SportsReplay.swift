//
//  SportsReplay.swift
//  boringNotch
//
//  kxisland: Debug only. Plays saved ESPN answers in order instead of asking
//  for them, so a whole game can be watched in a minute: closed notch, alerts
//  and their queue. Not compiled into Release builds.
//
//  sports:play:<league>|<seconds>|<dir>   *.json / *.json.gz of the folder, by name
//  sports:step                            next frame now
//  sports:stop                            back to the network
//  sports:fail:on|off                     every request fails
//  sports:detail-file:<file>              answer for every detail
//  sports:block:<espn,espnWeb,tencent>    these addresses refuse (empty: none)
//

#if DEBUG
import Foundation

@MainActor
final class SportsReplay {
    static let shared = SportsReplay()

    private var league: String?
    private var frames: [URL] = []
    private var index = 0
    private var stepTask: Task<Void, Never>?
    private var isFailing = false
    private var detailFile: URL?

    private init() {}

    private static func log(_ text: String) { ClaudeIslandModel.logger.notice("sports replay: \(text, privacy: .public)") }

    // MARK: Answers

    func scoreboard(_ league: SportsLeague) -> Result<SportsClient.Answer<[SportsGame]>, SportsClientError>? {
        if isFailing { return .failure(.network("replay: failing")) }
        guard league.id == self.league, frames.indices.contains(index) else { return nil }
        do {
            let data = try Self.read(frames[index])
            let games = try SportsESPNParser.games(data, league: league).map(Self.moved)
            return .success(.init(value: games, bytes: data.count))
        } catch {
            return .failure(error as? SportsClientError ?? .network(error.localizedDescription))
        }
    }

    func nextGame(_ team: SportsTeam) -> Result<SportsClient.Answer<SportsGame?>, SportsClientError>? {
        if isFailing { return .failure(.network("replay: failing")) }
        guard team.leagueID == league, case let .success(answer)? = scoreboard(SportsCatalog.league(team.leagueID)) else { return nil }
        return .success(.init(value: answer.value.first { team.plays(in: $0) }, bytes: 0))
    }

    func detail(_ game: SportsGame) -> Result<SportsClient.Answer<SportsDetail>, SportsClientError>? {
        if isFailing { return .failure(.network("replay: failing")) }
        guard let detailFile else { return nil }
        guard let data = try? Self.read(detailFile), let detail = try? SportsESPNParser.detail(data, game: game) else { return .failure(.unreadable) }
        return .success(.init(value: detail, bytes: data.count))
    }

    /// The saved game is being played now.
    private static func moved(_ game: SportsGame) -> SportsGame {
        var game = game
        game.start = Date().addingTimeInterval(game.state == .scheduled ? 5 : -3600)
        return game
    }

    private static func read(_ url: URL) throws -> Data {
        guard url.pathExtension == "gz" else { return try Data(contentsOf: url) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        process.arguments = ["-c", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }

    // MARK: Commands

    /// False when the command is not one of the replay's.
    func handle(_ command: String) -> Bool {
        if command.hasPrefix("play:") {
            let parts = command.dropFirst("play:".count).split(separator: "|").map(String.init)
            guard parts.count == 3, let seconds = Double(parts[1]) else { return true }
            let folder = URL(fileURLWithPath: parts[2], isDirectory: true)
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            frames = files.filter { ["json", "gz"].contains($0.pathExtension) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            league = parts[0]
            index = 0
            SportsModel.shared.debugForget()
            Self.log("\(frames.count) frames, \(parts[1]) s each")
            stepTask?.cancel()
            guard seconds > 0 else { return true }
            stepTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(seconds))
                    guard !Task.isCancelled, let self, self.step() else { return }
                }
            }
        } else if command == "step" {
            step()
        } else if command == "stop" {
            stepTask?.cancel()
            league = nil
            frames = []
            detailFile = nil
            isFailing = false
            SportsModel.shared.debugForget()
            Self.log("stopped")
        } else if command == "fail:on" || command == "fail:off" {
            isFailing = command == "fail:on"
            SportsModel.shared.debugAsk(nil)
        } else if command.hasPrefix("block:") {
            let hosts = Set(command.dropFirst("block:".count).split(separator: ",").compactMap { SportsHost(rawValue: String($0)) })
            Task { @MainActor in
                await SportsFeeds.shared.debugBlock(hosts)
                Self.log("blocked: \(hosts.map(\.rawValue).sorted())")
                SportsModel.shared.debugAsk(nil)
            }
        } else if command.hasPrefix("detail-file:") {
            let path = String(command.dropFirst("detail-file:".count))
            detailFile = path.isEmpty ? nil : URL(fileURLWithPath: path)
        } else {
            return false
        }
        return true
    }

    @discardableResult
    private func step() -> Bool {
        guard index + 1 < frames.count else {
            Self.log("last frame")
            return false
        }
        index += 1
        Self.log("frame \(index + 1)/\(frames.count) \(frames[index].lastPathComponent)")
        SportsModel.shared.debugAsk(league)
        return true
    }
}
#endif
