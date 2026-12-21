import Foundation
import Testing
@testable import MinisCanvasApp

@Suite("V02 文档阶段模型空回复按失败处理")
struct V02DocumentStageEmptyReplyTests {
    private func run(reply: String) async -> (DocumentPipeline, Error?) {
        var pipeline = DocumentPipeline(stages: [DocumentStage(name: "大纲", promptTemplate: "整理：{{input}}",
            output: "旧结果", status: .done)])
        var thrown: Error?
        do {
            try await DocumentStageRunner.runStage(pipeline: &pipeline, index: 0,
                documentContent: "正文", llm: { _ in reply })
        } catch { thrown = error }
        return (pipeline, thrown)
    }

    @Test func emptyAndBlankRepliesFailAndKeepThePreviousOutput() async {
        for reply in ["", "   ", "  \n\t "] {
            let (pipeline, thrown) = await run(reply: reply)
            #expect(thrown != nil, "空回复必须抛错：\(reply.debugDescription)")
            #expect(pipeline.stages[0].status == .pending)
            #expect(pipeline.stages[0].output == "旧结果")
        }
    }

    @Test func nonEmptyReplyStillWaitsForReview() async {
        let (pipeline, thrown) = await run(reply: "新结果")
        #expect(thrown == nil)
        #expect(pipeline.stages[0].status == .awaitingReview)
        #expect(pipeline.stages[0].output == "新结果")
    }
}
