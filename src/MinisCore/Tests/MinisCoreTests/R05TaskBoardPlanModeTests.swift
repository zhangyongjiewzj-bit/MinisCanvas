import Foundation
import Testing
@testable import MinisCore

@Suite("R05 计划模式下共享看板只放行 list")
struct R05TaskBoardPlanModeTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func controller(mode: ComposerTaskMode) -> ComposerAuthorizationController {
        ComposerAuthorizationController(
            snapshot: ComposerSubmissionSnapshot(
                mode: mode, approvalScope: .request, effort: .standard, sessionID: "session-1",
                turnID: 7, taskID: "task-1", messageID: "message-1", workspaceID: "workspace-1",
                createdAt: now, policyRevision: "facts-1", grantEpoch: "epoch-0",
                bypassModeConfirmed: mode == .bypassPermission, autonomyCeiling: .l3),
            facts: ComposerPolicyFactSource(
                knownCapabilities: [TaskBoardTool.toolName], grantedCapabilities: [TaskBoardTool.toolName],
                allowedWriteRoots: ["/tmp/workspace"], workspaceID: "workspace-1", revision: "facts-1",
                grantEpoch: "epoch-0", leaseID: "lease-1", expiresAt: now.addingTimeInterval(600),
                autonomyCeiling: .l3),
            now: { now })
    }

    @Test func planModeOnlyExecutesListAndDryRunsEveryWrite() async throws {
        let plan = controller(mode: .plan)
        let list = try ComposerToolInput(["action": "list"])
        #expect(try await plan.authorize(capability: TaskBoardTool.toolName, input: list) == .execute)
        let writes: [[String: Any]] = [
            ["action": "add", "title": "新任务"],
            ["action": "claim", "task_id": "t1"],
            ["action": "update", "task_id": "t1", "status": "done"],
            ["action": "remove", "task_id": "t1"],
        ]
        for write in writes {
            let input = try ComposerToolInput(write)
            #expect(try await plan.authorize(capability: TaskBoardTool.toolName, input: input) == .dryRun,
                    "计划模式不得执行：\(write["action"] ?? "")")
        }
    }

    @Test func outsidePlanModeBoardWritesStayCardFree() async throws {
        let manual = controller(mode: .manual)
        for action in ["list", "add"] {
            let input = try ComposerToolInput(["action": action, "title": "t"])
            #expect(try await manual.authorize(capability: TaskBoardTool.toolName, input: input) == .execute,
                    "非计划模式保持免弹卡：\(action)")
        }
    }
}
