//
//  ClaudeSessionRestore.swift
//  boringNotch
//
//  kxisland: restores recent Claude sessions at launch. A trimmed, Claude-only
//  port of Open Island's SessionDiscoveryCoordinator startup discovery.
//
//  The Open Island session registry is read but never written: its directory
//  is shared with the official Open Island app until the phase 6 rename.
//

import Foundation
import OpenIslandCore

enum ClaudeSessionRestore {
    /// Result of the launch-time file I/O, collected off the main thread.
    struct Payload: Sendable {
        var registrySessions: [AgentSession]
        var discoveredSessions: [AgentSession]

        var isEmpty: Bool { registrySessions.isEmpty && discoveredSessions.isEmpty }
    }

    static let maxAge: TimeInterval = 86_400

    /// Reads the Open Island Claude registry and recent transcripts (see
    /// `ClaudeCodeLookup.projectFolders`). Blocking; call from a background task.
    static func load(
        now: Date = .now,
        registry: ClaudeSessionRegistry = ClaudeSessionRegistry(),
        discovery: ClaudeTranscriptDiscovery = ClaudeTranscriptDiscovery(rootURLs: ClaudeCodeLookup.projectFolders())
    ) -> Payload {
        let cutoff = now.addingTimeInterval(-maxAge)
        let records = ((try? registry.load()) ?? [])
            .filter { $0.updatedAt >= cutoff && $0.shouldRestoreToLiveState }
        return Payload(
            registrySessions: records.map { normalized($0.restorableSession) },
            discoveredSessions: discovery.discoverRecentSessions(now: now).map(normalized)
        )
    }

    /// Restored sessions are history, not live state: nothing from disk may
    /// show the running indicator or pop a card the hook can no longer answer.
    /// Live hook events move the session back to running if it is still active.
    static func normalized(_ session: AgentSession) -> AgentSession {
        var session = session
        session.attachmentState = .stale
        if session.phase != .completed {
            session.phase = .completed
        }
        session.permissionRequest = nil
        session.questionPrompt = nil
        return session
    }

    /// Merges restored sessions into the current ones: first by session id,
    /// then by Claude transcript path (same rules as Open Island).
    static func merge(_ restored: [AgentSession], into current: [AgentSession]) -> [AgentSession] {
        var mergedByID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })

        for discovered in restored {
            if let existing = mergedByID[discovered.id] {
                mergedByID[discovered.id] = merge(discovered: discovered, into: existing)
            } else if let existingID = sessionID(matchingTranscriptOf: discovered, in: mergedByID),
                      let existing = mergedByID[existingID] {
                mergedByID[existingID] = merge(discovered: discovered, into: existing)
            } else {
                mergedByID[discovered.id] = discovered
            }
        }

        return Array(mergedByID.values)
    }

    private static func sessionID(
        matchingTranscriptOf discovered: AgentSession,
        in sessions: [String: AgentSession]
    ) -> String? {
        guard let path = discovered.claudeMetadata?.transcriptPath, !path.isEmpty else {
            return nil
        }
        return sessions.first(where: { $0.value.claudeMetadata?.transcriptPath == path })?.key
    }

    private static func merge(discovered: AgentSession, into existing: AgentSession) -> AgentSession {
        var merged = existing

        // A session that a live hook event already attached is authoritative:
        // disk data may only fill in missing metadata, never change its phase
        // or drop a pending request.
        let existingIsLive = existing.attachmentState == .attached
        if !existingIsLive, discovered.updatedAt >= existing.updatedAt {
            merged.title = discovered.title
            merged.updatedAt = discovered.updatedAt
            merged.phase = discovered.phase
            merged.summary = discovered.summary
            merged.permissionRequest = discovered.permissionRequest
            merged.questionPrompt = discovered.questionPrompt
        }

        merged.origin = existing.origin ?? discovered.origin
        merged.attachmentState = mergeAttachmentState(existing.attachmentState, discovered.attachmentState)
        merged.jumpTarget = existing.jumpTarget ?? discovered.jumpTarget
        merged.claudeMetadata = mergeClaudeMetadata(existing.claudeMetadata, discovered.claudeMetadata, existingIsLive: existingIsLive)
        return merged
    }

    private static func mergeAttachmentState(
        _ existing: SessionAttachmentState,
        _ discovered: SessionAttachmentState
    ) -> SessionAttachmentState {
        switch (existing, discovered) {
        case (.attached, _), (_, .attached):
            .attached
        case (.stale, _), (_, .stale):
            .stale
        case (.detached, .detached):
            .detached
        }
    }

    private static func mergeClaudeMetadata(
        _ existing: ClaudeSessionMetadata?,
        _ discovered: ClaudeSessionMetadata?,
        existingIsLive: Bool
    ) -> ClaudeSessionMetadata? {
        guard let existing else {
            return discovered?.isEmpty == true ? nil : discovered
        }
        guard let discovered else {
            return existing.isEmpty ? nil : existing
        }

        // Live hook data is newer than the transcript read at launch: disk
        // values only fill in what the live session does not have yet.
        if existingIsLive {
            let merged = ClaudeSessionMetadata(
                transcriptPath: existing.transcriptPath ?? discovered.transcriptPath,
                initialUserPrompt: existing.initialUserPrompt ?? discovered.initialUserPrompt ?? discovered.lastUserPrompt,
                lastUserPrompt: existing.lastUserPrompt ?? discovered.lastUserPrompt,
                lastAssistantMessage: existing.lastAssistantMessage ?? discovered.lastAssistantMessage,
                currentTool: existing.currentTool ?? discovered.currentTool,
                currentToolInputPreview: existing.currentToolInputPreview ?? discovered.currentToolInputPreview,
                model: existing.model ?? discovered.model,
                startupSource: existing.startupSource ?? discovered.startupSource,
                permissionMode: existing.permissionMode ?? discovered.permissionMode,
                agentID: existing.agentID ?? discovered.agentID,
                agentType: existing.agentType ?? discovered.agentType,
                worktreeBranch: existing.worktreeBranch ?? discovered.worktreeBranch,
                activeSubagents: existing.activeSubagents.isEmpty ? discovered.activeSubagents : existing.activeSubagents
            )
            return merged.isEmpty ? nil : merged
        }

        let merged = ClaudeSessionMetadata(
            transcriptPath: discovered.transcriptPath ?? existing.transcriptPath,
            initialUserPrompt: existing.initialUserPrompt ?? discovered.initialUserPrompt ?? discovered.lastUserPrompt,
            lastUserPrompt: discovered.lastUserPrompt ?? existing.lastUserPrompt,
            lastAssistantMessage: discovered.lastAssistantMessage ?? existing.lastAssistantMessage,
            currentTool: discovered.currentTool ?? existing.currentTool,
            currentToolInputPreview: discovered.currentToolInputPreview ?? existing.currentToolInputPreview,
            model: discovered.model ?? existing.model,
            startupSource: discovered.startupSource ?? existing.startupSource,
            permissionMode: discovered.permissionMode ?? existing.permissionMode,
            agentID: discovered.agentID ?? existing.agentID,
            agentType: discovered.agentType ?? existing.agentType,
            worktreeBranch: discovered.worktreeBranch ?? existing.worktreeBranch,
            activeSubagents: existing.activeSubagents.isEmpty ? discovered.activeSubagents : existing.activeSubagents
        )
        return merged.isEmpty ? nil : merged
    }
}
