import Foundation
import GitCore
import Testing
@testable import GitDesk

struct AskPassTests {
    @Test(arguments: [
        ("Password for 'https://ada@github.com': ", AskPass.Kind.secret),
        ("Enter passphrase for key '/Users/ada/.ssh/id_ed25519': ", .secret),
        ("Username for 'https://github.com': ", .text),
        ("Are you sure you want to continue connecting (yes/no/[fingerprint])? ", .confirmation),
    ] as [(String, AskPass.Kind)])
    func classifiesPrompts(prompt: String, kind: AskPass.Kind) {
        #expect(AskPass.kind(of: prompt) == kind)
    }
}

struct CommitMessageSuggesterTests {
    @Test func parsesSummaryAndBodyAndStripsFences() {
        let parsed = CommitMessageSuggester.parse("```\n\"Add login screen\"\n\nExplains why.\n```", note: nil)
        #expect(parsed.summary == "Add login screen")
        #expect(parsed.description == "Explains why.")
    }

    @Test func readsTextBlocksAndTreatsRefusalAsError() throws {
        let answer = #"{"content": [{"type": "thinking", "thinking": ""}, {"type": "text", "text": "Fix crash"}], "stop_reason": "end_turn"}"#
        #expect(try ClaudeClient.text(from: Data(answer.utf8)) == "Fix crash")
        let refusal = #"{"content": [], "stop_reason": "refusal"}"#
        #expect(throws: SuggestionError.self) { try ClaudeClient.text(from: Data(refusal.utf8)) }
    }

    @Test func promptSaysWhenChangesWereLeftOut() {
        let changes = StagedChangesSummary(stat: "a | 1 +\nb | 1 +", patch: "diff --git a/a b/a", includedFiles: 1, totalFiles: 2)
        let prompt = CommitMessageSuggester.makePrompt(changes, recentSubjects: ["feat: x"])
        #expect(prompt.contains("Only 1 of 2 files"))
        #expect(prompt.contains("<recent_commit_titles>\nfeat: x"))
    }
}
