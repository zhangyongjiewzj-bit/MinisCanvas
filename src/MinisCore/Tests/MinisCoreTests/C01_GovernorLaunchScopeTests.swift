import Foundation
import Testing
@testable import MinisCore

@Suite("C01/C02 governor 范围上限")
struct C01_GovernorLaunchScopeTests {
    private func admitted(_ decision: ChildConcurrencyDecision) -> Bool {
        if case .admitted = decision { return true }
        return false
    }

    @Test func fullScopeWaitsWithoutBlockingAnotherSessionAndIsGrantedOnRelease() async {
        let governor = ChildConcurrencyGovernor(policy: .init(globalHardCeiling: 8))
        let scope = [ChildLaunchScope(key: "session:A", limit: 1)]
        let first = ChildLaunchRequestID(), second = ChildLaunchRequestID()
        #expect(admitted(await governor.requestLaunch(sessionID: "A", requestID: first, scopes: scope)))
        let waiting = Task { await governor.requestLaunch(sessionID: "A", requestID: second, scopes: scope) }
        for _ in 0..<200 where await governor.checkpoint().queuedSessions.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(await governor.checkpoint().queuedSessions == ["A"])
        // 会话 A 的范围已满：另一会话不被队首挡住。
        #expect(admitted(await governor.requestLaunch(sessionID: "B", scopes: [ChildLaunchScope(key: "session:B", limit: 1)])))
        #expect(await governor.checkpoint().globalActive == 2)
        await governor.releaseLaunch(sessionID: "A", requestID: first)
        #expect(admitted(await waiting.value))
        #expect(await governor.checkpoint().perSessionActive["A"] == 1)
    }

    @Test func cancelledWaiterDoesNotLeakScopeCount() async {
        let governor = ChildConcurrencyGovernor(policy: .init(globalHardCeiling: 8))
        let scope = [ChildLaunchScope(key: "session:A", limit: 1)]
        let first = ChildLaunchRequestID(), second = ChildLaunchRequestID()
        _ = await governor.requestLaunch(sessionID: "A", requestID: first, scopes: scope)
        let waiting = Task { await governor.requestLaunch(sessionID: "A", requestID: second, scopes: scope) }
        for _ in 0..<200 where await governor.checkpoint().queuedSessions.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        await governor.abandonWaiting(requestID: second)
        #expect(await waiting.value == .cancelled)
        await governor.releaseLaunch(sessionID: "A", requestID: first)
        #expect(admitted(await governor.requestLaunch(sessionID: "A", scopes: scope)))
        #expect(await governor.checkpoint().globalActive == 1)
    }

    @Test func requestsWithoutScopesKeepStrictFIFOBehavior() async {
        let governor = ChildConcurrencyGovernor(policy: .init(globalHardCeiling: 1))
        let first = ChildLaunchRequestID()
        #expect(admitted(await governor.requestLaunch(sessionID: "A", requestID: first)))
        let waiting = Task { await governor.requestLaunch(sessionID: "B") }
        for _ in 0..<200 where await governor.checkpoint().queuedSessions.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        await governor.releaseLaunch(sessionID: "A", requestID: first)
        #expect(admitted(await waiting.value))
    }
}
