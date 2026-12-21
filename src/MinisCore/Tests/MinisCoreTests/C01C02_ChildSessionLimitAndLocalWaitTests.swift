import Foundation
import Testing
@testable import MinisCore

// C01：同一会话的多次后台编排，合计不能超过每会话并发上限。
// C02：等本地门闩的任务不能先占住全局名额，挤掉别的会话。
// 只用公开入口 orchestrate + 共享 governor 的检查点计数，不 sleep 计时。

private func c01Task(_ id: String) -> SubAgentTask {
    SubAgentTask(id: id, title: "任务 \(id)", instructions: "执行 \(id) 的指令")
}

private func c01Selection(_ effective: Int) throws -> ChildConcurrencySelection {
    try ChildConcurrencySelection(userSelected: effective, recommended: effective, effective: effective)
}

private func c01Eventually(_ predicate: @escaping @Sendable () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while ContinuousClock.now < deadline {
        if await predicate() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await predicate()
}

/// 子任务的 provider 调用停在这里，直到测试放开；放开后晚到的调用直接通过。
actor C01Gate {
    private(set) var arrivals = 0
    private var held: [CheckedContinuation<Void, Never>] = []
    private var open = false
    func arriveAndHold() async {
        arrivals += 1
        if open { return }
        await withCheckedContinuation { held.append($0) }
    }
    func waitUntilArrivals(atLeast count: Int) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while arrivals < count && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        return arrivals >= count
    }
    func openAll() {
        open = true
        let pending = held
        held = []
        for continuation in pending { continuation.resume() }
    }
}

final class C01HoldingProvider: LLMProvider {
    var name: String { "C01Holding" }
    var model: LLMModel = .claudeHaiku45
    private let gate: C01Gate
    init(gate: C01Gate) { self.gate = gate }
    func sendMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int,
                     temperature: Double?) async throws -> LLMResponse {
        await gate.arriveAndHold()
        return LLMResponse(text: "子任务完成", stopReason: nil, usage: nil)
    }
    func streamMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int,
                       temperature: Double?) async throws -> AsyncThrowingStream<LLMStreamChunk, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

@Suite("C01/C02 子任务并发名额", .serialized)
struct C01C02_ChildSessionLimitAndLocalWaitTests {
    private func orchestrator(selection: ChildConcurrencySelection, session: String,
                              gate: C01Gate, governor: ChildConcurrencyGovernor) -> AgentOrchestrator {
        AgentOrchestrator(
            childConcurrencySelection: selection,
            provider: C01HoldingProvider(gate: gate),
            toolExecutor: NoopToolExecutor(),
            currentConversationID: session,
            childGovernor: governor)
    }

    @Test("C01 同一会话两次并发编排合计不超过每会话上限")
    func twoOrchestrationsOfOneSessionShareThePerSessionLimit() async throws {
        let governor = ChildConcurrencyGovernor(policy: .init(globalHardCeiling: 8))
        let gate = C01Gate()
        let orch = orchestrator(selection: try c01Selection(2), session: "c01-session", gate: gate, governor: governor)
        let first = Task { await orch.orchestrate(tasks: (1...4).map { c01Task("a\($0)") }, strategy: .parallel) }
        let second = Task { await orch.orchestrate(tasks: (1...4).map { c01Task("b\($0)") }, strategy: .parallel) }
        // 两次调用的 8 个子任务都已向 governor 报到：要么被放行，要么排队。
        let settled = await c01Eventually {
            let checkpoint = await governor.checkpoint()
            return checkpoint.globalActive + checkpoint.queuedSessions.count >= 8
                || checkpoint.perSessionActive["c01-session", default: 0] > 2
        }
        #expect(settled)
        let checkpoint = await governor.checkpoint()
        #expect(checkpoint.perSessionActive["c01-session", default: 0] <= 2,
                "同一会话实际在跑的子任务不得超过每会话上限 2：\(checkpoint.perSessionActive)")
        await gate.openAll()
        _ = await first.value
        _ = await second.value
        #expect(await governor.checkpoint().globalActive == 0)
    }

    @Test("C02 等本地门闩的任务不占全局名额，另一会话的任务能启动")
    func localGateWaitersDoNotStarveAnotherSession() async throws {
        let governor = ChildConcurrencyGovernor(policy: .init(globalHardCeiling: 8))
        let gateA = C01Gate()
        let gateB = C01Gate()
        let orchA = orchestrator(selection: try c01Selection(4), session: "c02-A", gate: gateA, governor: governor)
        let orchB = orchestrator(selection: try c01Selection(4), session: "c02-B", gate: gateB, governor: governor)
        let a = Task { await orchA.orchestrate(tasks: (1...8).map { c01Task("a\($0)") }, strategy: .parallel) }
        #expect(await gateA.waitUntilArrivals(atLeast: 4))
        let b = Task { await orchB.orchestrate(tasks: [c01Task("b1")], strategy: .parallel) }
        // 修复前：A 的 8 个任务把全局 8 个名额占满，B 只能排队，等不到 provider 调用。
        let bEntered = await gateB.waitUntilArrivals(atLeast: 1)
        #expect(bEntered, "另一会话的任务应能在 A 的 4 个运行中任务旁边启动")
        let checkpoint = await governor.checkpoint()
        #expect(checkpoint.perSessionActive["c02-A", default: 0] <= 4)
        await gateA.openAll()
        await gateB.openAll()
        _ = await a.value
        _ = await b.value
        #expect(await governor.checkpoint().globalActive == 0)
    }

    @Test("C02 编排自带并发数小于会话上限时，也不让多余任务占全局名额")
    func strategyLimitBelowSessionLimitDoesNotHoldGlobalSlots() async throws {
        let governor = ChildConcurrencyGovernor(policy: .init(globalHardCeiling: 4))
        let gateA = C01Gate()
        let gateB = C01Gate()
        let orchA = orchestrator(selection: try c01Selection(4), session: "c02-A2", gate: gateA, governor: governor)
        let orchB = orchestrator(selection: try c01Selection(4), session: "c02-B2", gate: gateB, governor: governor)
        let a = Task { await orchA.orchestrate(tasks: (1...4).map { c01Task("a\($0)") },
                                               strategy: .parallelWithLimit(limit: 2)) }
        #expect(await gateA.waitUntilArrivals(atLeast: 2))
        let b = Task { await orchB.orchestrate(tasks: [c01Task("b1")], strategy: .parallel) }
        #expect(await gateB.waitUntilArrivals(atLeast: 1), "A 只跑 2 个，B 应能拿到剩下的全局名额")
        await gateA.openAll()
        await gateB.openAll()
        _ = await a.value
        _ = await b.value
        #expect(await governor.checkpoint().globalActive == 0)
    }
}
