import Foundation
import Testing
import MinisCore
@testable import MinisCanvasApp

@Suite("X06 无人值守审批到期要让出展示槽")
@MainActor
struct X06UnattendedApprovalExpiryTests {
    @Test func expiredUnattendedCardReleasesSlotToTheNextInteractiveRequest() async {
        let center = ApprovalPromptCenter()
        let queue = ApprovalQueue()
        let expiring = ApprovalRequest(id: "expiring", toolName: "shell", inputSummary: "synthetic",
            riskLevel: .high, requiresApproval: true, expiresAt: Date().addingTimeInterval(0.4))
        let next = ApprovalRequest(id: "next", toolName: "shell", inputSummary: "synthetic",
            riskLevel: .high, requiresApproval: true)
        var first: Task<ApprovalDecision, Never>?
        await withCheckedContinuation { continuation in
            center.onPendingRequestChanged = { id, _ in if id == "expiring" { continuation.resume() } }
            first = Task { await ApprovalExecutionOriginContext.$current.withValue(.scheduledTask) {
                await queue.present(expiring, in: center)
            } }
        }
        let second = Task { await ApprovalExecutionOriginContext.$current.withValue(.interactive) {
            await queue.present(next, in: center)
        } }
        var promoted = false
        for _ in 0..<50 {
            if center.pendingRequest?.id == "next" { promoted = true; break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        // 无论结果如何都收尾，避免遗留悬挂的审批任务。
        center.resolve(approved: false, confirmed: false, requestID: "expiring")
        let firstDecision = await first?.value
        for _ in 0..<50 where center.pendingRequest?.id != "next" {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        center.resolve(approved: false, confirmed: false, requestID: "next")
        _ = await second.value
        #expect(promoted, "到期的无人值守卡必须让出展示槽，后面的交互审批才能出现")
        #expect(firstDecision?.status == .expired)
    }
}
