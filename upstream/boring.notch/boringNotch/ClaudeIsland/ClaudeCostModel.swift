//
//  ClaudeCostModel.swift
//  boringNotch
//
//  kxisland: schedules the Claude Code and Codex log scans for the Usage tab
//  and holds the latest cost summaries. Scans run on a background queue, one
//  at a time: once 10 seconds after launch, then every 60 seconds while the
//  Usage tab is shown (and right away when it opens).
//

import Combine
import Foundation
import OpenIslandCore

/// Which logs the Usage tab's cost page is showing.
enum CostShownAI: String, CaseIterable {
    case claude
    case codex
    case all

    static let key = "kxisland.usageTab.costShown"

    var title: String {
        switch self {
        case .claude: return String(localized: "Claude")
        case .codex: return String(localized: "Codex")
        case .all: return String(localized: "All")
        }
    }
}

@MainActor
final class ClaudeCostModel: ObservableObject {
    static let shared = ClaudeCostModel()

    static let launchDelay: Duration = .seconds(10)
    static let visibleInterval: Duration = .seconds(60)

    /// Nil until the first scan has finished. Claude only, as before.
    @Published private(set) var summary: ClaudeCostSummary?
    @Published private(set) var claudeSummary: ClaudeCostSummary?
    @Published private(set) var codexSummary: ClaudeCostSummary?
    @Published private(set) var combinedSummary: ClaudeCostSummary?
    @Published private(set) var isScanning = false
    @Published private(set) var pricingStatus = ModelsDevCatalogCache.Status(fetchedAt: nil, lastFetchFailed: false)

    private let queue = DispatchQueue(label: "kxisland.cost-scan", qos: .utility)
    /// Only touched on `queue`.
    private nonisolated(unsafe) var scanner = ClaudeCostScanner(
        roots: ClaudeCostModel.claudeRoots(), cacheURL: ClaudeCostScanner.defaultCacheURL
    )
    private nonisolated(unsafe) var codexScanner = CodexCostScanner(
        roots: ClaudeCodeLookup.unique(ClaudeCodeLookup.codexHomes().flatMap(CodexCostScanner.roots(home:))), cacheURL: CodexCostScanner.defaultCacheURL
    )
    private var hasScanned = false
    private var rescanRequested = false
    private var isTabVisible = false
    private var visibleTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var isStarted = false
    private var weekResetsAt: Date?
    private var codexWeekResetsAt: Date?

    private init() {}

    private nonisolated static func claudeRoots() -> [URL] {
        ClaudeCodeLookup.projectFolders()
            + [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/claude/projects", isDirectory: true)]
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        pricingStatus = ModelsDevCatalogCache.shared.status

        NotificationCenter.default.publisher(for: ModelsDevCatalogCache.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { _ in
                MainActor.assumeIsolated { ClaudeCostModel.shared.pricingDidChange() }
            }
            .store(in: &cancellables)

        // The week window follows the 7-day reset time from the quota model.
        ClaudeQuotaModel.shared.$snapshot
            .map { $0?.sevenDay?.resetsAt }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { resetsAt in
                MainActor.assumeIsolated { ClaudeCostModel.shared.weekResetDidChange(resetsAt) }
            }
            .store(in: &cancellables)

        ClaudeQuotaModel.shared.$codexSnapshot
            // Only a weekly window says when the week began; some plans have none.
            .map { $0?.windows.first { $0.windowMinutes == 10_080 }?.resetsAt }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { resetsAt in
                MainActor.assumeIsolated { ClaudeCostModel.shared.codexWeekResetDidChange(resetsAt) }
            }
            .store(in: &cancellables)

        Task { @MainActor in
            try? await Task.sleep(for: Self.launchDelay)
            ClaudeCostModel.shared.scan(reason: "launch")
        }
    }

    /// The Usage tab appeared or went away.
    func setTabVisible(_ visible: Bool) {
        guard visible != isTabVisible else { return }
        isTabVisible = visible
        visibleTask?.cancel()
        visibleTask = nil
        guard visible else { return }
        visibleTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.scan(reason: "usage tab")
                try? await Task.sleep(for: Self.visibleInterval)
            }
        }
    }

    func summary(for shown: CostShownAI) -> ClaudeCostSummary? {
        switch shown {
        case .claude: return claudeSummary
        case .codex: return codexSummary
        case .all: return combinedSummary
        }
    }

    /// Scans the logs and re-sums. Claude files are read from the last offset;
    /// a changed Codex file is parsed again from the start.
    func scan(reason: String) {
        guard !isScanning else {
            rescanRequested = true
            return
        }
        isScanning = true
        let claudeReset = weekResetsAt
        let codexReset = codexWeekResetsAt
        queue.async { [self] in
            let stats = scanner.scan()
            let claude = ClaudeCostScanner.summarize(
                scanner.rows, weekResetsAt: claudeReset, hasNoLogs: stats.rootsFound == 0 || stats.rows == 0
            )
            let codexStats = codexScanner.scan()
            let codex = CodexCostScanner.summarize(
                codexScanner.rows, weekResetsAt: codexReset,
                hasNoLogs: codexStats.rootsFound == 0 || codexStats.rows == 0
            )
            let combined = ClaudeCostSummary.combined(claude, codex)
            ClaudeIslandModel.logger.info("cost: claude \(stats.files, privacy: .public) files (\(stats.changedFiles, privacy: .public) changed, \(stats.newBytes, privacy: .public) new bytes) in \(stats.milliseconds, privacy: .public) ms, \(stats.rows, privacy: .public) rows; codex \(codexStats.files, privacy: .public) files (\(codexStats.changedFiles, privacy: .public) changed) in \(codexStats.milliseconds, privacy: .public) ms, \(codexStats.rows, privacy: .public) rows [\(reason, privacy: .public)]")
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let model = ClaudeCostModel.shared
                    model.hasScanned = true
                    model.publish(claude: claude, codex: codex, combined: combined)
                    model.isScanning = false
                    if model.rescanRequested {
                        model.rescanRequested = false
                        model.scan(reason: "queued")
                    }
                }
            }
        }
    }

    /// Re-sums the last scan's rows (prices or the week window changed).
    private func resummarize() {
        guard hasScanned else { return }
        let claudeReset = weekResetsAt
        let codexReset = codexWeekResetsAt
        let claudeEmpty = claudeSummary?.hasNoLogs ?? false
        let codexEmpty = codexSummary?.hasNoLogs ?? false
        queue.async { [self] in
            let claude = ClaudeCostScanner.summarize(scanner.rows, weekResetsAt: claudeReset, hasNoLogs: claudeEmpty)
            let codex = CodexCostScanner.summarize(codexScanner.rows, weekResetsAt: codexReset, hasNoLogs: codexEmpty)
            let combined = ClaudeCostSummary.combined(claude, codex)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    ClaudeCostModel.shared.publish(claude: claude, codex: codex, combined: combined)
                }
            }
        }
    }

    private func publish(claude: ClaudeCostSummary, codex: ClaudeCostSummary, combined: ClaudeCostSummary) {
        if let claudeSummary, claudeSummary.sameContent(as: claude),
           let codexSummary, codexSummary.sameContent(as: codex),
           let combinedSummary, combinedSummary.sameContent(as: combined) {
            return
        }
        claudeSummary = claude
        summary = claude
        codexSummary = codex
        combinedSummary = combined
    }

    private func pricingDidChange() {
        let status = ModelsDevCatalogCache.shared.status
        if status != pricingStatus { pricingStatus = status }
        resummarize()
    }

    private func weekResetDidChange(_ resetsAt: Date?) {
        weekResetsAt = resetsAt
        resummarize()
    }

    private func codexWeekResetDidChange(_ resetsAt: Date?) {
        codexWeekResetsAt = resetsAt
        resummarize()
    }

    // MARK: - Debug

    #if DEBUG
    /// Scans `root` instead of the real log folders (nil: back to them), with
    /// its own cache file that starts empty.
    func debugSetRoot(_ root: URL?) {
        let cacheURL = root == nil
            ? ClaudeCostScanner.defaultCacheURL
            : ClaudeCostScanner.defaultCacheURL.deletingLastPathComponent().appendingPathComponent("debug-claude-v1.json")
        if root != nil { try? FileManager.default.removeItem(at: cacheURL) }
        queue.async { [self] in
            scanner = ClaudeCostScanner(roots: root.map { [$0] } ?? Self.claudeRoots(), cacheURL: cacheURL)
        }
        ClaudeIslandModel.logger.notice("cost: root \(root?.path ?? "default", privacy: .public)")
        scan(reason: "debug root")
    }

    /// Logs the summary and, for small row counts, every row with its price.
    func debugDump() {
        let resetsAt = weekResetsAt
        queue.async { [self] in
            let rows = scanner.rows
            let summary = ClaudeCostScanner.summarize(rows, weekResetsAt: resetsAt, hasNoLogs: false)
            let logger = ClaudeIslandModel.logger
            func money(_ value: Double) -> String { String(format: "%.6f", value) }
            logger.notice("cost: dump rows=\(rows.count, privacy: .public) today=$\(money(summary.today.cost), privacy: .public)/\(summary.today.tokens, privacy: .public) week=$\(money(summary.weekWindow?.cost ?? -1), privacy: .public)/\(summary.weekWindow?.tokens ?? -1, privacy: .public) 30d=$\(money(summary.last30Days.cost), privacy: .public)/\(summary.last30Days.tokens, privacy: .public) unpriced=\(summary.hasUnpriced, privacy: .public)")
            if rows.count <= 50 {
                for row in rows.sorted(by: { $0.ts < $1.ts }) {
                    let priced = ClaudeModelPricing.rates(for: row.model)
                    let cost = priced.map { ClaudeModelPricing.cost(tokens: row.tokens, rates: $0.rates) }
                    logger.notice("cost: row model=\(row.model, privacy: .public) msg=\(row.msg ?? "-", privacy: .public) in=\(row.input, privacy: .public) out=\(row.output, privacy: .public) cr=\(row.cacheRead, privacy: .public) cw=\(row.cacheCreate, privacy: .public) cw1h=\(row.cacheCreate1h, privacy: .public) inc=\(row.inc, privacy: .public) side=\(row.side, privacy: .public) sub=\(row.sub, privacy: .public) cost=\(cost.map(money) ?? "unpriced", privacy: .public) source=\(priced.map { "\($0.source)" } ?? "-", privacy: .public)")
                }
            }
            var byModel: [String: (tokens: Int, cost: Double?)] = [:]
            for row in rows where !row.inc && Date(timeIntervalSince1970: row.ts) >= (summary.daily.first?.day ?? .distantPast) {
                let cost = ClaudeModelPricing.rates(for: row.model).map { ClaudeModelPricing.cost(tokens: row.tokens, rates: $0.rates) }
                var entry = byModel[row.model] ?? (0, 0)
                entry.tokens += row.tokens.total
                entry.cost = cost.flatMap { c in entry.cost.map { $0 + c } }
                byModel[row.model] = entry
            }
            for (model, entry) in byModel.sorted(by: { $0.key < $1.key }) {
                logger.notice("cost: model \(model, privacy: .public) tokens=\(entry.tokens, privacy: .public) cost=\(entry.cost.map(money) ?? "unpriced", privacy: .public)")
            }
        }
    }
    #endif
}
