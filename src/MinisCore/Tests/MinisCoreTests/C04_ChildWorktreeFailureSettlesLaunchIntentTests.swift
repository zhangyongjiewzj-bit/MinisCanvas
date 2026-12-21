import Foundation
import Testing
@testable import MinisCore

/// C04：子任务工作树准备失败（含创建之后的步骤抛错）时，启动意图不能停在 admitted，
/// 否则下一轮同 taskID 的启动会被 previousEffectRequiresReview 拒绝。
@Suite("C04 工作树准备失败结算启动意图", .serialized)
struct C04_ChildWorktreeFailureSettlesLaunchIntentTests {
    private struct SyntheticPostCreateFailure: Error {}

    @Test("准备工作树抛错后，启动意图被结算为未放行，下一轮同 ID 可再启动")
    func failedIsolationSettlesIntentAndAllowsRetryOfSameTask() async throws {
        let formal = try #require(FormalTestIsolationPaths.currentOrFail())
        let root = formal.rootDirectory.appendingPathComponent("c04-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try AgentTaskStore(persistenceURL: root.appendingPathComponent("tasks.json"))
        let governor = ChildConcurrencyGovernor(policy: .init(globalHardCeiling: 2))
        let controller = TurnController()
        let calls = IsolationCallCounter()

        func run(_ handle: TurnController.TurnHandle) async -> [SubAgentReport] {
            let parent = ParentRuntimeIdentity(sessionID: "c04-session", conversationID: "c04-session",
                turnID: "turn-handle:\(handle.turnID)", taskID: "c04-parent", actorID: "c04-owner")
            let orchestrator = AgentOrchestrator(
                provider: ProbeLLMProvider(probe: OrchestrationProbe()), toolExecutor: NoopToolExecutor(),
                childTimeout: 10, currentConversationID: parent.conversationID, taskStore: store,
                parentID: parent.taskID,
                parentBinding: ParentContextSnapshotV1(providerID: "Probe", modelID: LLMModel.claudeHaiku45.id,
                    configurationFingerprint: "c04-frozen", conversationID: parent.conversationID),
                parentRuntimeIdentity: parent,
                parentGoal: GoalEnvelope(scopeID: "c04-root", allowedCapabilities: ["orchestrate"],
                    budget: 100, deadline: Date().addingTimeInterval(60), autonomyLevel: .l3),
                parentTurnHandle: handle, runtimeMode: .production,
                capabilityPolicy: AgentCapabilityPolicy(allowedCapabilities: [.streaming],
                    allowedToolNames: [], allowedMCPToolNames: []),
                parentCapabilities: [.streaming],
                prepareChildIsolation: { _ in
                    await calls.increment()
                    throw SyntheticPostCreateFailure()
                },
                childGovernor: governor)
            return await orchestrator.orchestrate(tasks: [
                SubAgentTask(id: "c04-task", title: "隔离任务", instructions: "synthetic", isolation: .worktree)
            ])
        }

        let first = await controller.beginTurn()
        let firstReports = await run(first)
        await first.finish()
        guard case .failed(let error) = try #require(firstReports.first).result else {
            Issue.record("first launch must fail closed"); return
        }
        #expect(error.contains("WORKTREE_ISOLATION_UNAVAILABLE"))
        let intents = store.childLaunchIntents().filter { $0.intent.taskID == "c04-task" }
        #expect(intents.count == 1)
        #expect(intents.allSatisfy { $0.status != .admitted }, "启动意图不得停在 admitted：\(intents.map(\.status))")
        #expect(await governor.checkpoint().globalActive == 0)

        // 同一个 taskID 在下一轮再启动：不得被上一轮悬挂的 admitted 意图拒绝。
        let second = await controller.beginTurn()
        let secondReports = await run(second)
        await second.finish()
        if case .failed(let secondError) = try #require(secondReports.first).result {
            #expect(!secondError.contains("CHILD_CHECKPOINT_UNAVAILABLE"),
                    "下一轮同 ID 启动被悬挂意图拒绝：\(secondError)")
        }
        #expect(await calls.value == 2, "两轮都应真正走到工作树准备")
    }
}

private actor IsolationCallCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}
