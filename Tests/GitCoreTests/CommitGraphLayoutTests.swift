import Foundation
import Testing
@testable import GitCore

struct CommitGraphLayoutTests {
    private func commit(_ sha: String, _ parents: String...) -> Commit {
        Commit(sha: sha, parents: parents, authorName: "", authorEmail: "", authorDate: .now, subject: sha, refs: [])
    }

    @Test func linearHistoryStaysInOneLane() {
        var layout = CommitGraphLayout()
        let rows = [commit("c", "b"), commit("b", "a"), commit("a")].map { layout.add($0) }
        #expect(rows.map(\.lane) == [0, 0, 0])
        #expect(rows.map(\.laneCount) == [1, 1, 1])
        // Tip: no line from above. Root: no line below.
        #expect(rows[0].lines.contains { $0.fromAnchor == .top } == false)
        #expect(rows[2].lines.contains { $0.toAnchor == .bottom } == false)
    }

    @Test func mergeOpensASecondLaneThatConverges() {
        // M merges B into A; both come from C.
        var layout = CommitGraphLayout()
        let rows = [commit("M", "A", "B"), commit("A", "C"), commit("B", "C"), commit("C")].map { layout.add($0) }

        #expect(rows.map(\.lane) == [0, 0, 1, 0])
        #expect(rows[0].isMerge)
        #expect(rows[0].lines.contains(GraphLine(fromLane: 0, fromAnchor: .center, toLane: 1, toAnchor: .bottom,
                                                 colorIndex: 1)))
        // C receives both lanes.
        #expect(rows[3].lines.contains { $0.fromLane == 1 && $0.fromAnchor == .top && $0.toLane == 0 })
        #expect(rows[3].lines.contains { $0.fromLane == 0 && $0.fromAnchor == .top && $0.toLane == 0 })
    }

    @Test func pagingContinuesTheSameLayout() async {
        let commits = [commit("M", "A", "B"), commit("A", "C"), commit("B", "C"), commit("C")]
        var whole = CommitGraphLayout()
        let expected = commits.map { whole.add($0) }

        let first = await CommitGraphLayout.layout(Array(commits.prefix(2)), continuing: CommitGraphLayout())
        let second = await CommitGraphLayout.layout(Array(commits.suffix(2)), continuing: first.state)
        #expect(first.rows + second.rows == expected)
    }

    @Test func freedLanesAreReused() {
        // Two independent tips (X, Y) that end; a later tip reuses lane 0.
        var layout = CommitGraphLayout()
        let rows = [commit("X"), commit("Y"), commit("Z")].map { layout.add($0) }
        #expect(rows.map(\.lane) == [0, 0, 0])
    }
}
