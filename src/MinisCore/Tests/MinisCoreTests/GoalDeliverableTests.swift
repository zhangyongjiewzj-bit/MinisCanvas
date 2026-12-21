import Foundation
import Testing
@testable import MinisCore

/// Current line (no per-goal tool receipts): a text answer needs no files; files
/// named with `file:` evidence are registered by hash and re-read at review.
/// Requiring registration or a check after a write is not available here.
struct GoalDeliverableTests {
    private struct Workspace {
        let root: URL
        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("goal-deliverable-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        func write(_ path: String, _ text: String) throws {
            try Data(text.utf8).write(to: root.appendingPathComponent(path))
        }
        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private static let three = ["greet.txt", "farewell.txt", "README.txt"]

    private func makeStore() throws -> (SessionStore, URL, UUID) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("goal-store-" + UUID().uuidString)
        let store = SessionStore(directory: directory)
        let sessionID = UUID()
        _ = try store.createSession(id: sessionID.uuidString)
        return (store, directory, sessionID)
    }

    @Test func textAnswerCompletesWithoutFiles() throws {
        let (store, directory, sessionID) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let goal = try store.startConversationGoal(sessionID: sessionID, objective: "解释这个项目的结构")
        let submitted = try store.recordConversationGoalReport(
            sessionID: sessionID, goalID: goal.id, report: .completion(evidence: ["答复: 已在对话中说明三层结构"]))
        #expect(submitted.status == .awaitingReview)
        #expect(submitted.artifacts.isEmpty)
        let reviewID = try #require(submitted.reviewID)
        let done = try store.recordConversationGoalReview(expected: submitted, reviewID: reviewID, accepted: true)
        #expect(done.status == .completed)
    }

    /// Files the objective names must each be registered; an objective that names
    /// no files cannot be enforced on this line and is left to the reviewer.
    @Test func namedFilesMustBeRegisteredOtherwiseTheReviewerJudges() throws {
        let (store, directory, sessionID) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let goal = try store.startConversationGoal(sessionID: sessionID, objective: "写 greet.txt")
        #expect(goal.expectedFiles == ["greet.txt"])
        #expect(throws: SessionStore.ConversationGoalError.invalidTransition) {
            try store.recordConversationGoalReport(
                sessionID: sessionID, goalID: goal.id, report: .completion(evidence: ["说明: 已写好"]))
        }
        let (other, otherDirectory, otherID) = try makeStore()
        defer { try? FileManager.default.removeItem(at: otherDirectory) }
        let unnamed = try other.startConversationGoal(sessionID: otherID, objective: "写一个问候文件")
        let submitted = try other.recordConversationGoalReport(
            sessionID: otherID, goalID: unnamed.id, report: .completion(evidence: ["说明: 已写好"]))
        #expect(submitted.status == .awaitingReview)
        #expect(submitted.artifacts.isEmpty)
    }

    /// D1: the six objectives from the round-two review. A file named only for
    /// reading or reference is not a deliverable; a verb written directly
    /// against a name is not part of it.
    @Test func chineseObjectivesSeparateDeliverablesFromReferences() {
        let three = ["README.txt", "farewell.txt", "greet.txt"]
        let cases: [(String, [String])] = [
            ("解释项目结构", []),
            ("只用文字解释 README.md 的用途，不改文件", []),
            ("请交付 greet.txt、farewell.txt、README.txt。", three),
            ("请交付greet.txt、farewell.txt、README.txt。", three),
            ("请修改greet.txt并保存", ["greet.txt"]),
            ("修改 greet.txt 和 farewell.txt，参考 README.txt", ["farewell.txt", "greet.txt"]),
        ]
        for (objective, expected) in cases {
            #expect(ConversationGoalArtifact.namedPaths(in: objective) == expected, "\(objective)")
        }
        #expect(ConversationGoalState(sessionID: UUID(), objective: "只用文字解释 README.md 的用途，不改文件")?.expectedFiles == nil)
    }

    /// With the verb written against the first name, leaving a file out is still refused.
    @Test func aGluedVerbStillRefusesAMissingFile() throws {
        let workspace = try Workspace()
        defer { workspace.remove() }
        for path in Self.three { try workspace.write(path, path) }
        let goal = try #require(ConversationGoalState(sessionID: UUID(), objective: "请交付greet.txt、farewell.txt、README.txt。"))
        let one = try ConversationGoalArtifact.register(paths: ["greet.txt"], workspaceRoot: workspace.root)
        #expect(goal.completionGap(artifacts: one) == .missingFiles(["README.txt", "farewell.txt"]))
        let all = try ConversationGoalArtifact.register(paths: Self.three, workspaceRoot: workspace.root)
        #expect(goal.completionGap(artifacts: all) == nil)
    }

    /// Without per-goal checks, only small text files can be verified by the reviewer
    /// reading them; a larger or binary file keeps the goal pending verification.
    @Test func unreviewableFilesStayPendingVerification() throws {
        let workspace = try Workspace()
        defer { workspace.remove() }
        let (store, directory, sessionID) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data(repeating: 0x41, count: ConversationGoalArtifact.reviewTextBytes + 1)
            .write(to: workspace.root.appendingPathComponent("report.txt"))
        let goal = try store.startConversationGoal(sessionID: sessionID, objective: "交付 report.txt")
        let files = try ConversationGoalArtifact.register(paths: ["report.txt"], workspaceRoot: workspace.root)
        let submitted = try store.recordConversationGoalReport(
            sessionID: sessionID, goalID: goal.id, report: .completion(evidence: ["file:report.txt: 已写"], artifacts: files))
        #expect(ConversationGoalArtifact.reviewText(for: files[0]) == nil)
        let reviewID = try #require(submitted.reviewID)
        let after = try store.recordConversationGoalReview(
            expected: submitted, reviewID: reviewID, result: .init(outcome: .passed),
            currentArtifacts: ConversationGoalArtifact.current(files))
        #expect(after.status == .active)
        #expect(after.lastReview?.outcome == .rejected)
        #expect(after.lastReview?.reason?.hasPrefix("待核验") == true)
    }

    @Test func unreadableAndOversizedFilesAreNotRegistered() throws {
        let workspace = try Workspace()
        defer { workspace.remove() }
        try FileManager.default.createDirectory(at: workspace.root.appendingPathComponent("greet.txt"),
                                                withIntermediateDirectories: true)
        #expect(throws: ConversationGoalArtifact.RegistrationError.unreadable(["greet.txt"])) {
            try ConversationGoalArtifact.register(paths: ["greet.txt"], workspaceRoot: workspace.root)
        }
        let big = workspace.root.appendingPathComponent("big.bin")
        FileManager.default.createFile(atPath: big.path, contents: nil)
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(ConversationGoalArtifact.maximumBytes + 1))
        try handle.close()
        #expect(throws: ConversationGoalArtifact.RegistrationError.tooLarge("big.bin", ConversationGoalArtifact.maximumBytes + 1)) {
            try ConversationGoalArtifact.register(paths: ["big.bin"], workspaceRoot: workspace.root)
        }
    }

    @Test func registrationRejectsMissingAndOutsideFiles() throws {
        let workspace = try Workspace()
        defer { workspace.remove() }
        try workspace.write("greet.txt", "Hello")
        #expect(throws: ConversationGoalArtifact.RegistrationError.missing(["farewell.txt"])) {
            try ConversationGoalArtifact.register(paths: ["greet.txt", "farewell.txt"], workspaceRoot: workspace.root)
        }
        #expect(throws: ConversationGoalArtifact.RegistrationError.invalidPath("../outside.txt")) {
            try ConversationGoalArtifact.register(paths: ["../outside.txt"], workspaceRoot: workspace.root)
        }
        #expect(throws: ConversationGoalArtifact.RegistrationError.invalidPath("/etc/hosts")) {
            try ConversationGoalArtifact.register(paths: ["/etc/hosts"], workspaceRoot: workspace.root)
        }
        #expect(ConversationGoalArtifact.paths(fromEvidenceKeys: ["file:b.txt", "说明", "FILE: a.txt"]) == ["a.txt", "b.txt"])
    }

    /// 04 的普通三文件例：A 交件被退回 → 只改三处成 B → 检查 → 登记 B；
    /// 迟到的 A 判决无效；B 只凭当前文件与本版检查通过；交件后再改文件使通过失效；
    /// 重复的 B 判决、停止后的判决、重启后的判决都不能报成完成。
    /// 04 的普通三文件例（现役无回执账，不含“改后须检查”）：A 交件被退回 → 只改三处成 B → 登记 B；
    /// 迟到的 A 判决无效；B 只凭当前文件与本版检查通过；交件后再改文件使通过失效；
    /// 重复的 B 判决、停止后的判决、重启后的判决都不能报成完成。
    @Test func threeFileHandoffBindsReviewToTheSubmittedVersion() throws {
        let workspace = try Workspace()
        defer { workspace.remove() }
        let (store, directory, sessionID) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let goal = try store.startConversationGoal(
            sessionID: sessionID, objective: "交付 greet.txt、farewell.txt、README.txt：问候、告别、用法")
        let a = ["hello", "bye", "usage"]
        for (index, path) in Self.three.enumerated() {
            try workspace.write(path, a[index])
        }
        let aFiles = try ConversationGoalArtifact.register(paths: Self.three, workspaceRoot: workspace.root)
        let evidence = Self.three.map { "file:\($0): 已登记" }
        let submittedA = try store.recordConversationGoalReport(
            sessionID: sessionID, goalID: goal.id, report: .completion(evidence: evidence, artifacts: aFiles))
        let reviewA = try #require(submittedA.reviewID)
        #expect(submittedA.artifacts == aFiles)
        let returned = try store.recordConversationGoalReview(
            expected: submittedA, reviewID: reviewA,
            result: .init(outcome: .rejected, reason: "问候语大小写、告别语标点、README 缺用法"),
            currentArtifacts: ConversationGoalArtifact.current(submittedA.artifacts))
        #expect(returned.status == .active)
        #expect(returned.artifacts.isEmpty)

        // Exactly three edits make B.
        let b = ["Hello", "Bye.", "用法：node --test"]
        for (index, path) in Self.three.enumerated() {
            try workspace.write(path, b[index])
        }
        let bFiles = try ConversationGoalArtifact.register(paths: Self.three, workspaceRoot: workspace.root)
        #expect(bFiles != aFiles)
        let submittedB = try store.recordConversationGoalReport(
            sessionID: sessionID, goalID: goal.id, report: .completion(evidence: evidence, artifacts: bFiles))
        let reviewB = try #require(submittedB.reviewID)
        // A's late verdict cannot settle B.
        #expect(throws: SessionStore.ConversationGoalError.invalidTransition) {
            try store.recordConversationGoalReview(expected: submittedB, reviewID: reviewA, accepted: true)
        }
        // B is settled only on the files as they stand: an outside edit after
        // submission turns a pass into a return.
        try workspace.write("greet.txt", "Hello!!")
        let changed = try store.recordConversationGoalReview(
            expected: submittedB, reviewID: reviewB, result: .init(outcome: .passed),
            currentArtifacts: ConversationGoalArtifact.current(submittedB.artifacts))
        #expect(changed.status == .active)
        #expect(changed.lastReview?.outcome == .rejected)

        // Restore B, resubmit and pass on the current version.
        try workspace.write("greet.txt", "Hello")
        let resubmitted = try store.recordConversationGoalReport(
            sessionID: sessionID, goalID: goal.id,
            report: .completion(evidence: evidence,
                                artifacts: ConversationGoalArtifact.register(paths: Self.three, workspaceRoot: workspace.root)))
        // The reviewer reads B itself, at exactly the registered version.
        #expect(resubmitted.artifacts.map { ConversationGoalArtifact.reviewText(for: $0) } == ["用法：node --test", "Bye.", "Hello"])
        let reviewB2 = try #require(resubmitted.reviewID)
        let done = try store.recordConversationGoalReview(
            expected: resubmitted, reviewID: reviewB2, result: .init(outcome: .passed),
            currentArtifacts: ConversationGoalArtifact.current(resubmitted.artifacts))
        #expect(done.status == .completed)
        #expect(done.artifacts.map(\.path) == Self.three.sorted())
        // A duplicate B verdict and a duplicate B submission change nothing.
        #expect(throws: SessionStore.ConversationGoalError.invalidTransition) {
            try store.recordConversationGoalReview(expected: done, reviewID: reviewB2, accepted: true)
        }
        #expect(throws: SessionStore.ConversationGoalError.invalidTransition) {
            try store.recordConversationGoalReport(
                sessionID: sessionID, goalID: goal.id, report: .completion(evidence: evidence, artifacts: bFiles))
        }
        #expect(SessionStore(directory: directory).loadSession(id: sessionID.uuidString)?.goal?.status == .completed)
    }

    @Test func stopAndRestartDuringReviewAreNotSuccess() throws {
        let workspace = try Workspace()
        defer { workspace.remove() }
        for stopFirst in [true, false] {
            let (store, directory, sessionID) = try makeStore()
            defer { try? FileManager.default.removeItem(at: directory) }
            let goal = try store.startConversationGoal(sessionID: sessionID, objective: "交付 greet.txt")
            try workspace.write("greet.txt", "Hello")
            let files = try ConversationGoalArtifact.register(paths: ["greet.txt"], workspaceRoot: workspace.root)
            let submitted = try store.recordConversationGoalReport(
                sessionID: sessionID, goalID: goal.id,
                report: .completion(evidence: ["file:greet.txt: 已登记"], artifacts: files))
            let reviewID = try #require(submitted.reviewID)
            let settled: ConversationGoalState
            if stopFirst {
                settled = try store.controlConversationGoal(sessionID: sessionID, goalID: goal.id, action: .stop)
                #expect(settled.status == .stopped)
            } else {
                // New process: the app pauses a goal it finds awaiting review.
                let relaunched = SessionStore(directory: directory)
                let restored = try #require(relaunched.loadSession(id: sessionID.uuidString)?.goal)
                #expect(restored.artifacts == files)
                settled = try relaunched.pauseConversationGoalForInterruptedTurn(expected: restored, reason: .unsettledFailure)
                #expect(settled.status == .paused)
            }
            #expect(settled.artifacts.isEmpty)
            #expect(throws: SessionStore.ConversationGoalError.invalidTransition) {
                try store.recordConversationGoalReview(
                    expected: settled, reviewID: reviewID, result: .init(outcome: .passed),
                    currentArtifacts: ConversationGoalArtifact.current(files))
            }
        }
    }

    @Test func goalsSavedBeforeArtifactsStillDecode() throws {
        var goal = try #require(ConversationGoalState(sessionID: UUID(), objective: "旧目标"))
        let reported = goal.reportCompletion(evidence: ["旧证据"])
        let review = try #require(reported)
        let encoded = try JSONEncoder().encode(goal)
        let json = try JSONSerialization.jsonObject(with: encoded)
        var object = try #require(json as? [String: Any])
        object.removeValue(forKey: "artifacts")
        let data = try JSONSerialization.data(withJSONObject: object)
        var restored = try ConversationGoalState.reopen(data, for: goal.sessionID)
        #expect(restored.artifacts.isEmpty)
        let recorded = restored.recordReview(id: review, accepted: true)
        #expect(recorded)
        #expect(restored.status == .completed)
    }
}
