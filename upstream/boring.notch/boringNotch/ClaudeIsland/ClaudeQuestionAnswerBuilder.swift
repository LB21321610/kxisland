//
//  ClaudeQuestionAnswerBuilder.swift
//  boringNotch
//
//  kxisland: turns user choices into the QuestionPromptResponse that the bridge
//  sends back to Claude's AskUserQuestion tool (answers keyed by question text,
//  multi-select values joined with ", ", matching Open Island).
//

import Foundation
import OpenIslandCore

enum ClaudeQuestionAnswerBuilder {
    /// The questions to show, falling back to the flat `options` list.
    static func questions(for prompt: QuestionPrompt?) -> [QuestionPromptItem] {
        guard let prompt else { return [] }
        if !prompt.questions.isEmpty { return prompt.questions }
        guard !prompt.options.isEmpty else { return [] }
        return [
            QuestionPromptItem(
                question: prompt.title,
                header: prompt.title,
                options: prompt.options.map { QuestionOption(label: $0) }
            ),
        ]
    }

    /// Builds a response from per-question selected labels (question text -> labels).
    static func response(
        questions: [QuestionPromptItem],
        selections: [String: [String]]
    ) -> QuestionPromptResponse {
        var answers: [String: String] = [:]
        for question in questions {
            let values = (selections[question.question] ?? []).filter { !$0.isEmpty }
            if !values.isEmpty {
                answers[question.question] = values.joined(separator: ", ")
            }
        }
        return QuestionPromptResponse(answers: answers)
    }

    /// Answers every question of the session's prompt with `text`; used by the
    /// debug control and for prompts without structured questions.
    static func response(for session: AgentSession, choosing text: String) -> QuestionPromptResponse {
        let items = questions(for: session.questionPrompt)
        guard !items.isEmpty else { return QuestionPromptResponse(answer: text) }
        var selections: [String: [String]] = [:]
        for item in items { selections[item.question] = [text] }
        return response(questions: items, selections: selections)
    }
}
