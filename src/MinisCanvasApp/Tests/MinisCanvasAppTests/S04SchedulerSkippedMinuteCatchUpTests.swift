import Foundation
import Testing
import MinisCore
@testable import MinisCanvasApp

@Suite("S04 轮询越过分钟边界要补上漏掉的分钟")
@MainActor
struct S04SchedulerSkippedMinuteCatchUpTests {
    private struct Fixture {
        let defaults: UserDefaults
        let directory: URL
        let store: SchedulerTaskStore
        let suite: String
        func clean() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func fixture(cron: String, createdAt: Date) throws -> Fixture {
        let suite = "s04-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let task = SchedulerTask(name: "s04", cronExpression: cron, timeZoneIdentifier: "UTC",
            command: "synthetic command", createdAt: createdAt, isAuthorized: true,
            targetSessionID: UUID(), targetProjectID: "synthetic-project", targetTurnID: 1)
        defaults.set(try JSONEncoder().encode([task]), forKey: "miniscanvas.scheduler.tasks.v1")
        let store = SchedulerTaskStore(defaults: defaults,
            occurrenceLedgerURL: directory.appendingPathComponent("occurrences.json"))
        return Fixture(defaults: defaults, directory: directory, store: store, suite: suite)
    }

    private func date(_ text: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: text))
    }

    @Test func delayedTickThatSkipsTheScheduledMinuteStillRunsTheTaskOnce() throws {
        let f = try fixture(cron: "30 12 * * *", createdAt: try date("2026-10-20T00:00:00Z"))
        defer { f.clean() }
        var submissions: [SchedulerSubmissionRequest] = []
        let runtime = SchedulerTaskRuntime(store: f.store, submitRequest: { submissions.append($0) })
        runtime.pollNow(at: try date("2026-10-24T12:29:40Z"))
        #expect(f.store.occurrences.isEmpty)
        // 下一次轮询被推迟，直接落在 12:31，12:30 整分钟被越过。
        runtime.pollNow(at: try date("2026-10-24T12:31:10Z"))
        let row = try #require(f.store.occurrences.first, "漏掉的 12:30 必须补上")
        #expect(f.store.occurrences.count == 1)
        #expect(row.scheduledMinute == (try date("2026-10-24T12:30:00Z")))
        #expect(row.isCatchUp)
        #expect(submissions.count == 1)
        runtime.pollNow(at: try date("2026-10-24T12:32:10Z"))
        #expect(f.store.occurrences.count == 1, "之后的轮询不得重复补跑")
    }

    @Test func ordinaryConsecutiveTicksStayNormalAndAreNotMarkedCatchUp() throws {
        let f = try fixture(cron: "30 12 * * *", createdAt: try date("2026-10-20T00:00:00Z"))
        defer { f.clean() }
        let runtime = SchedulerTaskRuntime(store: f.store, submitRequest: { _ in })
        runtime.pollNow(at: try date("2026-10-24T12:29:40Z"))
        runtime.pollNow(at: try date("2026-10-24T12:30:40Z"))
        let row = try #require(f.store.occurrences.first)
        #expect(f.store.occurrences.count == 1)
        #expect(!row.isCatchUp)
    }
}
