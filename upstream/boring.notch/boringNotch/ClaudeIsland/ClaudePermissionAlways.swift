//
//  ClaudePermissionAlways.swift
//  boringNotch
//
//  kxisland: words for the permission card's "don't ask again" button. Claude
//  Code sends its own suggestions with each permission request (the second
//  option of its terminal prompt); the button applies exactly those, so it is
//  never broader than what Claude Code itself offers.
//

import Foundation
import OpenIslandCore

enum ClaudePermissionAlways {
    /// Short button text, e.g. "Always allow Bash(npm test:*)", or nil when
    /// Claude Code suggested nothing.
    static func buttonTitle(_ updates: [ClaudePermissionUpdate]) -> String? {
        guard let first = updates.first else { return nil }
        switch first {
        case let .addRules(_, rules, .allow), let .replaceRules(_, rules, .allow):
            let text = shortened(rules.map(ruleText).joined(separator: ", "))
            return text.isEmpty ? nil : String(localized: "Always allow \(text)")
        case let .setMode(_, mode):
            return mode == .acceptEdits ? String(localized: "Accept edits from now on") : nil
        case let .addDirectories(_, directories):
            let names = shortened(directories.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))
            return names.isEmpty ? nil : String(localized: "Always allow in \(names)")
        default:
            return nil
        }
    }

    /// Tooltip: every change and where Claude Code keeps it.
    static func detail(_ updates: [ClaudePermissionUpdate]) -> String {
        updates.compactMap { update -> String? in
            switch update {
            case let .addRules(destination, rules, behavior), let .replaceRules(destination, rules, behavior):
                guard behavior == .allow else { return nil }
                let text = rules.map(ruleText).joined(separator: ", ")
                return String(localized: "Allow \(text) without asking (\(where_(destination)))")
            case let .setMode(destination, mode):
                return String(localized: "Switch to \(mode.rawValue) mode (\(where_(destination)))")
            case let .addDirectories(destination, directories):
                return String(localized: "Allow access to \(directories.joined(separator: ", ")) (\(where_(destination)))")
            default:
                return nil
            }
        }
        .joined(separator: "\n")
    }

    /// Keeps the button short: long rules lose their middle ("…"); the
    /// tooltip has the whole text.
    static func shortened(_ text: String, limit: Int = 32) -> String {
        guard text.count > limit else { return text }
        let head = (limit - 1) / 2
        return String(text.prefix(head)) + "…" + String(text.suffix(limit - 1 - head))
    }

    static func ruleText(_ rule: ClaudePermissionRuleValue) -> String {
        guard let content = rule.ruleContent, !content.isEmpty else { return rule.toolName }
        return "\(rule.toolName)(\(content))"
    }

    private static func where_(_ destination: ClaudePermissionUpdateDestination) -> String {
        switch destination {
        case .session, .cliArg: return String(localized: "this session only")
        case .localSettings: return String(localized: "saved for this project, on this Mac")
        case .projectSettings: return String(localized: "saved in the project's settings")
        case .userSettings: return String(localized: "saved for all your projects")
        }
    }
}
