import Foundation
import Observation
import SwiftUI
import MinisCore

@MainActor @Observable
final class ChatRateLimitWaitController {
    struct Pending {
        let id: UUID
        let sessionID: UUID?
        let deadline: Date
        let reason: LLMRateLimitWaitRequest.Reason
    }
    private(set) var pending: [UUID: Pending] = [:]
    @ObservationIgnored private var continuations: [UUID: CheckedContinuation<Void, any Error>] = [:]
    @ObservationIgnored private var sleeps: [UUID: Task<Void, Never>] = [:]

    func wait(_ request: LLMRateLimitWaitRequest, sessionID: UUID?) async throws {
        let id = UUID()
        let components = request.delay.components
        let seconds = max(0, Double(components.seconds) + Double(components.attoseconds) / 1e18)
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                continuations[id] = continuation
                pending[id] = Pending(id: id, sessionID: sessionID,
                    deadline: Date().addingTimeInterval(seconds), reason: request.reason)
                sleeps[id] = Task { [weak self] in
                    do {
                        try await request.sleep(request.delay)
                        self?.finish(id, cancelled: false)
                    } catch {
                        self?.finish(id, cancelled: true)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(id, cancelled: true) }
        }
    }

    func current(sessionID: UUID?) -> Pending? {
        pending.values.filter { $0.sessionID == sessionID }.sorted { $0.deadline < $1.deadline }.first
    }

    func finish(_ id: UUID, cancelled: Bool) {
        guard let continuation = continuations.removeValue(forKey: id) else { return }
        pending.removeValue(forKey: id)
        sleeps.removeValue(forKey: id)?.cancel()
        if cancelled { continuation.resume(throwing: CancellationError()) }
        else { continuation.resume() }
    }
}

struct ChatRateLimitWaitCard: View {
    let controller: ChatRateLimitWaitController
    let sessionID: UUID?
    let onCancel: () -> Void

    static func message(for reason: LLMRateLimitWaitRequest.Reason, seconds: Int) -> String {
        switch reason {
        case .rateLimited: "请求限流，等待 \(seconds) 秒后重试"
        case .serviceUnavailable: "服务暂时不可用，等待 \(seconds) 秒后重试"
        }
    }

    /// 卡片上只留短原因；完整句子（含秒数）进读屏标签和悬停提示。
    static func shortReason(for reason: LLMRateLimitWaitRequest.Reason) -> String {
        switch reason {
        case .rateLimited: "限流"
        case .serviceUnavailable: "服务不可用"
        }
    }

    var body: some View {
        if let pending = controller.current(sessionID: sessionID) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = max(0, Int(ceil(pending.deadline.timeIntervalSince(context.date))))
                let sentence = Self.message(for: pending.reason, seconds: seconds)
                DSColorReader { ds in
                    HStack(spacing: DS.Spacing.s12) {
                        HStack(spacing: DS.Spacing.s8) {
                            MinisIconView(.retry, size: DS.IconSize.xs)
                                .foregroundPalette(ds.fg.secondary)
                            Text(Self.shortReason(for: pending.reason))
                                .dsText(.caption, .secondary)
                            Text("\(seconds)s")
                                .dsText(.micro, .secondary)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .minisAnimation(.settle, value: seconds)
                                .padding(.horizontal, DS.Spacing.s8)
                                .padding(.vertical, DS.Spacing.s4)
                                .background(Capsule().fill(ds.fill.hover))
                        }
                        .help(sentence)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(sentence)
                        Spacer()
                        Button("立即重试") { controller.finish(pending.id, cancelled: false) }
                        Button("取消", action: onCancel)
                    }
                    .dsFont(.caption)
                    .padding(DS.Spacing.s12)
                    .background(DS.Radius.shape(DS.Radius.md).fill(ds.fill.subtle))
                    .accessibilityIdentifier("chat.rate-limit.wait")
                    .onKeyPress(.escape) {
                        onCancel()
                        return .handled
                    }
                }
            }
        }
    }
}

struct ChatProviderRetryExhaustionCard: View {
    let chat: ChatStore

    let identity: AgentExecutionIdentity
    let messageID: UUID

    var body: some View {
        if chat.activeProviderRetryExhaustion?.identity == identity {
            ChatTranscriptNoticeStrip(
                message: "服务暂不可用，已用完自动重试。可以换模型或稍后再试。",
                alignsToReadingColumn: false
            ) {
                ModelMenuButton(chat: chat)
                Button("稍后") { chat.dismissProviderRetryExhaustion(identity) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .accessibilityIdentifier("chat.rate-limit.exhausted")
        }
    }
}
