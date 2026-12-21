import Foundation
import Testing
@testable import MinisCore

/// R17：两个工具交替失败时，按同一工具计数的失败计数会不断重置，
/// 需要有不看工具名的连续失败判断，阈值与同工具一致。
@Suite("R17 跨工具连续失败停滞判断")
struct R17_CrossToolFailureStallTests {
    @Test func alternatingFailuresOfTwoToolsStopAtTheLimit() {
        let limit = RepeatedToolFailureCounter.limit
        var counter = RepeatedToolFailureCounter()
        var stop: (tool: String, count: Int)?
        var calls = 0
        while stop == nil && calls < limit * 3 {
            stop = counter.record(tool: calls % 2 == 0 ? "a" : "b", failed: true)
            calls += 1
        }
        #expect(calls == limit)
        #expect(stop?.count == limit)
        #expect(stop?.tool.contains("a") == true)
        #expect(stop?.tool.contains("b") == true)
    }

    @Test func anySuccessResetsTheCrossToolRun() {
        let limit = RepeatedToolFailureCounter.limit
        var counter = RepeatedToolFailureCounter()
        for round in 0..<(limit * 3) {
            // a、b 交替失败，每 limit-1 次失败后任意工具成功一次：永远到不了上限。
            if round % limit == limit - 1 {
                #expect(counter.record(tool: "c", failed: false) == nil)
            } else {
                #expect(counter.record(tool: round % 2 == 0 ? "a" : "b", failed: true) == nil)
            }
        }
    }

    @Test func sameToolStillReportsThatSingleTool() {
        let limit = RepeatedToolFailureCounter.limit
        var counter = RepeatedToolFailureCounter()
        for _ in 1..<limit { #expect(counter.record(tool: "a", failed: true) == nil) }
        let stop = counter.record(tool: "a", failed: true)
        #expect(stop?.tool == "a")
        #expect(stop?.count == limit)
    }
}
