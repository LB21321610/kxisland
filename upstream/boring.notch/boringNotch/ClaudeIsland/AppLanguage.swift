//
//  AppLanguage.swift
//  boringNotch
//
//  kxisland: the app's own interface language (English / Chinese), chosen in
//  Settings > General. English unless the user picks Chinese.
//
//  The choice is written into this app's `AppleLanguages` before any UI is
//  built, so SwiftUI, `String(localized:)`, AppKit menus and alerts all follow
//  it. Changing it relaunches the app (this copy, by path) and reopens Settings.
//

import AppKit
import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case chinese = "zh-Hans"

    var id: String { rawValue }

    /// Always shown in its own language so either reader can find it.
    var nativeName: String {
        switch self {
        case .english: return "English"
        case .chinese: return "中文"
        }
    }

    static let key = "kxisland.appLanguage"
    private static let reopenSettingsKey = "kxisland.reopenSettingsAfterLanguageChange"

    static var current: AppLanguage {
        UserDefaults.standard.string(forKey: key).flatMap(AppLanguage.init(rawValue:)) ?? .english
    }

    /// Call first thing at launch, before any view or menu is created.
    static func applyAtLaunch() {
        UserDefaults.standard.set([current.rawValue], forKey: "AppleLanguages")
    }

    /// Saves the choice and relaunches so every string is reloaded.
    static func switchTo(_ language: AppLanguage) {
        guard language != current else { return }
        let defaults = UserDefaults.standard
        defaults.set(language.rawValue, forKey: key)
        defaults.set([language.rawValue], forKey: "AppleLanguages")
        defaults.set(true, forKey: reopenSettingsKey)
        defaults.synchronize()
        relaunch()
    }

    /// Opens Settings once after a language change relaunch.
    static func reopenSettingsIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: reopenSettingsKey) else { return }
        defaults.removeObject(forKey: reopenSettingsKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            SettingsNavigator.shared.go(to: .app) // the page with the language setting
            SettingsWindowController.shared.showWindow()
        }
    }

    /// Relaunches this copy of the app (not whichever copy owns the bundle id:
    /// the dev build and the installed app share it). Waits for this process to
    /// exit first so the bridge socket is free.
    private static func relaunch() {
        let appPath = Bundle.main.bundleURL.path
        let pid = ProcessInfo.processInfo.processIdentifier
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            // LaunchServices can refuse (-600) right after the old copy exits: retry.
            "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /bin/sleep 0.5; "
                + "for i in 1 2 3 4 5 6 7 8 9 10; do /usr/bin/open \"$0\" && exit 0; /bin/sleep 1; done",
            appPath,
        ]
        do {
            try process.run()
        } catch {
            ClaudeIslandModel.logger.error("language: relaunch failed \(error.localizedDescription, privacy: .public)")
            return
        }
        NSApp.terminate(nil)
    }
}

/// Looks a runtime string up in Localizable.xcstrings (for labels built in
/// code, such as enum raw values and menu titles). Unknown keys come back as is.
func L(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: nil)
}

/// Shows the English text Open Island Core builds (permission titles, session
/// summaries, phase names) in the chosen language. Claude's own words (prompts,
/// replies, commands) are left alone; unknown text is returned unchanged.
enum ClaudeCoreText {
    static func localized(_ text: String) -> String {
        guard AppLanguage.current == .chinese, !text.isEmpty else { return text }
        if let exact = exact[text] { return exact }
        for rule in rules {
            let range = NSRange(text.startIndex..., in: text)
            guard let match = rule.regex.firstMatch(in: text, range: range) else { continue }
            return fill(rule.template, with: match, in: text)
        }
        return text
    }

    /// Puts the matched groups into `$1`…`$9` of the template in one pass, so
    /// a group's own text (a command or tool output with "$1" in it) is never
    /// substituted again.
    static func fill(_ template: String, with match: NSTextCheckingResult, in text: String) -> String {
        var output = ""
        var rest = template[...]
        while let dollar = rest.firstIndex(of: "$") {
            output.append(contentsOf: rest[..<dollar])
            let next = rest.index(after: dollar)
            guard next < rest.endIndex, let index = rest[next].wholeNumberValue,
                  index >= 1, index < match.numberOfRanges else {
                output.append("$")
                rest = rest[next...]
                continue
            }
            let group = Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            output.append(group == "a tool" ? "工具" : group)
            rest = rest[rest.index(after: next)...]
        }
        output.append(contentsOf: rest)
        return output
    }

    private static let exact: [String: String] = [
        "Allow": "允许",
        "Allow Once": "允许一次",
        "Other": "其他",
        "Approve": "批准",
        "Deny": "拒绝",
        "Running": "运行中",
        "Needs approval": "等待批准",
        "Needs answer": "等待回答",
        "Completed": "已完成",
        "Exit plan mode": "退出计划模式",
        "Answer Claude's questions": "回答 Claude 的问题",
        "Allow Claude tool": "允许 Claude 工具",
        "Run Bash command": "运行 Bash 命令",
        "Claude wants to exit plan mode and start implementation.": "Claude 想退出计划模式，开始动手实现。",
        "Permission approved.": "已允许。",
        "Permission denied in Open Island.": "已在 Open Island 中拒绝。",
        "Permission denied in the notch.": "已在刘海中拒绝。",
        "Permission request is no longer active.": "这个权限请求已失效。",
        "Approval was handled outside Open Island.": "已在别处处理这个请求。",
        "Answered the question.": "已回答问题。",
        "Declined to answer.": "已拒绝回答。",
        "Hook process disconnected.": "Hook 进程已断开。",
    ]

    /// Agent names are short capitalised words ("Claude Code"); tool names have
    /// no spaces ("Bash", "mcp__x__y"). Keeping the groups narrow avoids
    /// rewriting Claude's own sentences.
    private static let agent = "([A-Z][A-Za-z]*(?: [A-Z][A-Za-z]*){0,2})"
    private static let tool = "([A-Za-z][A-Za-z0-9_\\-]*)"

    private static let rules: [(regex: NSRegularExpression, template: String)] = [
        ("^Allow \(tool)$", "允许 $1"),
        ("^Prompt: (.*)$", "提示词：$1"),
        ("^Answered: (.*)$", "已回答：$1"),
        ("^Running \(agent) tool$", "正在运行 $1 工具"),
        ("^Running \(tool): (.*)$", "正在运行 $1：$2"),
        ("^Running \(tool)$", "正在运行 $1"),
        ("^Permission approved for \(tool)\\.$", "已允许 $1。"),
        ("^Recovered \(agent) session in (.+)\\.$", "已恢复 $2 中的 $1 会话。"),
        ("^Started \(agent) session in (.+)\\.$", "已在 $2 开始 $1 会话。"),
        ("^Resumed \(agent) session in (.+)\\.$", "已在 $2 恢复 $1 会话。"),
        ("^Cleared \(agent) context in (.+)\\.$", "已清空 $2 中的 $1 上下文。"),
        ("^Compacted \(agent) context in (.+)\\.$", "已压缩 $2 中的 $1 上下文。"),
        ("^\(agent) received a new prompt in (.+)\\.$", "$1 在 $2 收到了新的提示词。"),
        ("^\(agent) is preparing (a tool|\(tool)) in (.+)\\.$", "$1 正在 $4 准备 $2。"),
        ("^\(agent) started a subagent in (.+)\\.$", "$1 在 $2 启动了子代理。"),
        ("^\(agent) finished a subagent in (.+)\\.$", "$1 在 $2 完成了子代理。"),
        ("^\(agent) finished (a tool|\(tool)) in (.+)\\.$", "$1 在 $4 完成了 $2。"),
        ("^\(agent) hit a tool error in (.+)\\.$", "$1 在 $2 遇到工具错误。"),
        ("^\(agent) needs approval in (.+)\\.$", "$1 在 $2 等待批准。"),
        ("^\(agent) permission was denied in (.+)\\.$", "$1 在 $2 的权限请求被拒绝。"),
        ("^\(agent) sent a notification in (.+)\\.$", "$1 在 $2 发来通知。"),
        ("^\(agent) completed a turn in (.+)\\.$", "$1 在 $2 完成了一轮。"),
        ("^\(agent) failed to finish a turn in (.+)\\.$", "$1 在 $2 没能完成这一轮。"),
        ("^\(agent) is compacting the conversation in (.+)\\.$", "$1 正在 $2 压缩对话。"),
        ("^\(agent) is compacting the conversation\\.$", "$1 正在压缩对话。"),
        ("^\(agent) session ended in (.+)\\.$", "$1 在 $2 的会话已结束。"),
        ("^\(agent) session ended\\.$", "$1 会话已结束。"),
        ("^\(agent) wants to run \(tool)\\.$", "$1 想运行 $2。"),
        ("^\(agent) needs permission to continue\\.$", "$1 需要权限才能继续。"),
        ("^\(agent) captured your answers\\.$", "$1 已收到你的回答。"),
        ("^\(agent) completed the turn\\.$", "$1 完成了这一轮。"),
        ("^\(agent) failed to finish the turn\\.$", "$1 没能完成这一轮。"),
        ("^\(agent) tool failed\\.$", "$1 工具出错。"),
        ("^\(agent) permission was denied\\.$", "$1 的权限请求被拒绝。"),
        ("^Started \(agent) subagent\\.$", "已启动 $1 子代理。"),
        ("^Finished \(agent) subagent\\.$", "已完成 $1 子代理。"),
        ("^Answered \(agent)'s questions\\.$", "已回答 $1 的问题。"),
        ("^Declined to answer \(agent)'s questions\\.$", "已拒绝回答 $1 的问题。"),
        ("^\(agent)'s questions were answered\\.$", "$1 的问题已回答。"),
        ("^Bash finished: (.*)$", "Bash 已完成：$1"),
        ("^\(tool) finished: (.*)$", "$1 已完成：$2"),
        ("^\(tool) finished\\.$", "$1 已完成。"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
}
