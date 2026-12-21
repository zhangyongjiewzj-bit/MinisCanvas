import Foundation
import Testing
@testable import MinisCanvasApp

/// R07 与中断提示 4 处说法不一：被中断的工具调用可能已经生效，
/// 提示不能让模型当作“没执行”或直接“从头重跑”，各处说法要一致。
@MainActor
struct InterruptionGuidanceR07Tests {
    private static let unsafePhrases = ["等于没执行", "等于没做", "从头完整重跑"]

    /// “当作没执行”只允许以“不要当作没执行”的否定形式出现。
    private static func assertsUnexecuted(_ text: String) -> Bool {
        text.components(separatedBy: "当作没执行").dropLast().contains { !$0.hasSuffix("不要") }
    }

    @Test func environmentLineDoesNotCallInterruptedCallsUnexecuted() {
        let text = ChatStore.turnEnvironmentPrompt(now: Date(timeIntervalSince1970: 0), goalObjective: nil,
            projectDirectory: nil, previousTurnInterrupted: true)
        #expect(text.contains("结果不确定"))
        for phrase in Self.unsafePhrases { #expect(!text.contains(phrase), "\(phrase)") }
        #expect(!Self.assertsUnexecuted(text))
    }

    @Test func builtinSkillsAgreeWithTheEnvironmentLine() {
        for entry in DefaultPromptSkills.entries {
            for phrase in Self.unsafePhrases { #expect(!entry.body.contains(phrase), "\(entry.name): \(phrase)") }
            #expect(!Self.assertsUnexecuted(entry.body), "\(entry.name)")
        }
        #expect(DefaultPromptSkills.entries.contains { $0.body.contains("结果不确定") })
        // 改了内置技能正文就要升版本，没改过的老用户才会拿到新版。
        #expect(DefaultPromptSkills.version >= 5)
    }
}
