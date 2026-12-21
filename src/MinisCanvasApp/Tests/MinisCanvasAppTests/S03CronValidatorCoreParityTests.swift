import Foundation
import Testing
import MinisCore
@testable import MinisCanvasApp

@Suite("S03 App 的 cron 校验不得比 Core 宽松")
@MainActor
struct S03CronValidatorCoreParityTests {
    private func coreAccepts(_ expression: String) -> Bool {
        (try? TaskScheduleDefinition(taskID: "s03", cronExpression: expression,
            timeZoneIdentifier: "UTC", pinnedVersion: 1)) != nil
    }

    @Test func everyExpressionTheAppAcceptsCanBeBuiltByCore() {
        let samples = [
            "* * * * *", "*/5 * * * *", "0 9 * * 1-5", "0,30 * * * *", "0-30/10 * * * *", "0 0 1 1 7",
            "* * * * *,", "0/5 * * * *", "1/5 * * * *", "0 0 * * 5/2", ",5 * * * *", "5,,6 * * * *",
            "1-/2 * * * *", "5-1 * * * *", "*/0 * * * *", "60 * * * *", "0 24 * * *", "0 0 0 * *",
            "0 0 * 13 *", "0 0 * * 8", "a * * * *", "* * * *", "* * * * * *", "*/ * * * *",
        ]
        for expression in samples where CronValidator.validate(expression) == nil {
            #expect(coreAccepts(expression), "App 接受但 Core 拒绝：\(expression)")
        }
    }

    @Test func legitimateExpressionsAreStillAccepted() {
        for expression in ["* * * * *", "*/5 * * * *", "0 9 * * 1-5", "0,30 * * * *",
                           "0-30/10 * * * *", "0 0 1 1 7", "15 3 * * 0"] {
            #expect(CronValidator.validate(expression) == nil, "\(expression)")
        }
    }

    @Test func storeRejectsExpressionsCoreCannotRun() throws {
        let suite = "s03-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = SchedulerTaskStore(defaults: defaults,
            occurrenceLedgerURL: directory.appendingPathComponent("occurrences.json"))
        for expression in ["* * * * *,", "0/5 * * * *"] {
            #expect(store.add(name: "s03", cronExpression: expression, command: "synthetic") != nil,
                    "应拒绝保存：\(expression)")
        }
        #expect(store.tasks.isEmpty)
    }
}
