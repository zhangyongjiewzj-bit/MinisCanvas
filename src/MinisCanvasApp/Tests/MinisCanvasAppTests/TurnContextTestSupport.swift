import Foundation
import MinisCore
@testable import MinisCanvasApp

/// Per-turn context (recalled memory, selected skill bodies, environment, notices) is attached
/// to the latest user message of the outgoing request, after a fixed marker; the system prompt
/// stays stable across turns so the provider's prompt cache keeps hitting.
enum TurnContextTestSupport {
    static let marker = "\n\n<turn_context>\n"

    /// The user's own text of a request message, without the app-attached turn context.
    static func userText(_ content: String) -> String {
        guard let range = content.range(of: marker) else { return content }
        return String(content[..<range.lowerBound])
    }

    /// The app-attached turn context of a request message ("" when none).
    static func turnContext(_ content: String) -> String {
        guard let range = content.range(of: marker) else { return "" }
        return String(content[range.lowerBound...])
    }

    /// AgentLoop may append a trailing user message that only carries a `<system_reminder>`;
    /// the turn context belongs to the latest real user message before it.
    static func isReminderOnly(_ content: String) -> Bool { content.hasPrefix("<system_reminder>") }

    /// Everything the model receives as instructions and context for the turn: the system prompt
    /// followed by the turn context attached to the latest user message.
    static func outgoingPrompt(systemPrompt: String?, messages: [LLMMessage]) -> String {
        let context = messages.last(where: { $0.role == .user && !isReminderOnly($0.content) })
            .map { turnContext($0.content) } ?? ""
        return (systemPrompt ?? "") + context
    }

    /// Same as above for a chat-engine history.
    static func outgoingPrompt(systemPrompt: String?, history: [ChatMessageUI]) -> String {
        let context = history.last(where: { $0.role == .user && !isReminderOnly($0.content) })
            .map { turnContext($0.content) } ?? ""
        return (systemPrompt ?? "") + context
    }

    /// True when any message other than the latest real user message carries a turn context
    /// (it must never be stored, so older history must never carry one).
    static func hasMisplacedTurnContext(_ messages: [LLMMessage]) -> Bool {
        let latest = messages.lastIndex(where: { $0.role == .user && !isReminderOnly($0.content) })
        return messages.indices.contains { $0 != latest && messages[$0].content.contains("<turn_context>") }
    }

    /// The whole request as text (system prompt plus every message), for "must not appear anywhere" checks.
    static func fullRequest(systemPrompt: String?, messages: [LLMMessage]) -> String {
        ([systemPrompt ?? ""] + messages.map(\.content)).joined(separator: "\n")
    }

    /// Same as above for a chat-engine history.
    static func fullRequest(systemPrompt: String?, history: [ChatMessageUI]) -> String {
        ([systemPrompt ?? ""] + history.map(\.content)).joined(separator: "\n")
    }
}

extension LLMMessage {
    /// The user's own text, without the app-attached turn context.
    var userTextExcludingTurnContext: String { TurnContextTestSupport.userText(content) }

    /// The same message as the session stores it: identical except for the request-only turn context.
    var excludingTurnContext: LLMMessage {
        LLMMessage(role: role, content: userTextExcludingTurnContext, images: images, audios: audios,
                   toolCallID: toolCallID, toolCalls: toolCalls, legacyToolOutputSummary: legacyToolOutputSummary)
    }
}

extension ChatMessageUI {
    /// The user's own text, without the app-attached turn context.
    var userTextExcludingTurnContext: String { TurnContextTestSupport.userText(content) }
}
