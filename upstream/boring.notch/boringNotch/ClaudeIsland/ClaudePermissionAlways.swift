//
//  ClaudePermissionAlways.swift
//  boringNotch
//
//  kxisland: words for the permission card's "don't ask again" button. Claude
//  Code sends its own suggestions with each permission request (the second
//  option of its terminal prompt); the button applies exactly those, so it is
//  never broader than what Claude Code itself offers. The button names the
//  first rule (each rule cut on its own, "+N" for the rest); clicking it
//  first lists every change and where it is saved (`lines`), and only the
//  confirm button applies them.
//

import Foundation
import OpenIslandCore

enum ClaudePermissionAlways {
    /// Short button text, e.g. "Always allow Bash(npm test:*) +3", or nil
    /// when Claude Code suggested nothing the button can name.
    static func buttonTitle(_ updates: [ClaudePermissionUpdate]) -> String? {
        guard let first = updates.first else { return nil }
        var more = updates.count - 1
        let title: String
        switch first {
        case let .addRules(_, rules, .allow), let .replaceRules(_, rules, .allow):
            guard let rule = rules.first else { return nil }
            more += rules.count - 1
            title = String(localized: "Always allow \(shortened(ruleText(rule)))")
        case let .setMode(_, mode):
            guard mode == .acceptEdits else { return nil }
            title = String(localized: "Accept edits from now on")
        case let .addDirectories(_, directories):
            guard let directory = directories.first else { return nil }
            more += directories.count - 1
            title = String(localized: "Always allow in \(shortened((directory as NSString).lastPathComponent))")
        default:
            return nil
        }
        return more > 0 ? "\(title) +\(more)" : title
    }

    /// Every change, one line each, with where Claude Code keeps it (the
    /// list shown before applying, and the tooltip).
    static func lines(_ updates: [ClaudePermissionUpdate]) -> [String] {
        updates.map { update in
            switch update {
            case let .addRules(destination, rules, behavior):
                let text = rules.map(ruleText).joined(separator: ", ")
                switch behavior {
                case .allow: return String(localized: "Allow \(text) without asking (\(where_(destination)))")
                case .deny: return String(localized: "Deny \(text) without asking (\(where_(destination)))")
                case .ask: return String(localized: "Always ask before \(text) (\(where_(destination)))")
                }
            case let .replaceRules(destination, rules, behavior):
                let text = rules.map(ruleText).joined(separator: ", ")
                switch behavior {
                case .allow: return String(localized: "Replace the allow rules with \(text) (\(where_(destination)))")
                case .deny: return String(localized: "Replace the deny rules with \(text) (\(where_(destination)))")
                case .ask: return String(localized: "Replace the ask rules with \(text) (\(where_(destination)))")
                }
            case let .removeRules(destination, rules, _):
                return String(localized: "Remove the rules \(rules.map(ruleText).joined(separator: ", ")) (\(where_(destination)))")
            case let .setMode(destination, mode):
                return String(localized: "Switch to \(mode.rawValue) mode (\(where_(destination)))")
            case let .addDirectories(destination, directories):
                return String(localized: "Allow access to \(directories.joined(separator: ", ")) (\(where_(destination)))")
            case let .removeDirectories(destination, directories):
                return String(localized: "Remove access to \(directories.joined(separator: ", ")) (\(where_(destination)))")
            }
        }
    }

    /// Tooltip: every change and where Claude Code keeps it.
    static func detail(_ updates: [ClaudePermissionUpdate]) -> String {
        lines(updates).joined(separator: "\n")
    }

    /// Keeps one rule short: a long rule loses its end ("…"); the list
    /// shown before applying has the whole text.
    static func shortened(_ text: String, limit: Int = 32) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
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
