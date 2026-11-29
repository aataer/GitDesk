import Foundation

/// One line segment of the commit graph within a single row.
public struct GraphLine: Sendable, Hashable {
    public enum Anchor: Sendable, Hashable { case top, center, bottom }

    public let fromLane: Int
    public let fromAnchor: Anchor
    public let toLane: Int
    public let toAnchor: Anchor
    public let colorIndex: Int
}

/// How to draw the graph for one commit row.
public struct GraphRow: Sendable, Hashable {
    /// Lane (column) of the commit's dot.
    public let lane: Int
    public let colorIndex: Int
    /// Lanes in use on this row; the drawing reserves this many columns.
    public let laneCount: Int
    public let lines: [GraphLine]
    public let isMerge: Bool
}

/// Incremental lane layout (the classic "railway" graph used by gitk / Git Extensions).
///
/// Each lane remembers the commit it is waiting for. A commit takes the lane that expects it (or a
/// free one if it's a branch tip); its first parent continues that lane, other parents get lanes of
/// their own. Lanes that expected the same commit converge into it. Commits must arrive children
/// before parents (`git log --date-order` / `--topo-order`). The state can be kept between pages.
public struct CommitGraphLayout: Sendable {
    private var lanes: [String?] = []
    private var laneColors: [Int] = []
    private var nextColor = 0

    public init() {}

    /// Lays out a page off the main actor and returns the rows plus the state for the next page.
    @concurrent
    public static func layout(_ commits: [Commit], continuing state: CommitGraphLayout)
        async -> (rows: [GraphRow], state: CommitGraphLayout) {
        var layout = state
        let rows = commits.map { layout.add($0) }
        return (rows, layout)
    }

    public mutating func add(_ commit: Commit) -> GraphRow {
        let before = lanes
        let beforeColors = laneColors

        // 1. The commit's lane: the first lane waiting for it, or a free one for a branch tip.
        let lane: Int
        if let waiting = before.firstIndex(of: commit.sha) {
            lane = waiting
        } else {
            lane = allocateLane()
            laneColors[lane] = takeColor()
        }
        let color = laneColors[lane]

        // 2. Upper half: lanes coming in from the row above.
        var lines: [GraphLine] = []
        for (index, expected) in before.enumerated() {
            guard let expected else { continue }
            if expected == commit.sha {
                lines.append(GraphLine(fromLane: index, fromAnchor: .top, toLane: lane, toAnchor: .center,
                                       colorIndex: beforeColors[index]))
                if index != lane { lanes[index] = nil } // converged into this commit
            } else {
                lines.append(GraphLine(fromLane: index, fromAnchor: .top, toLane: index, toAnchor: .center,
                                       colorIndex: beforeColors[index]))
            }
        }

        // 3. Parents: the first continues this lane, the others (merges) join or open lanes.
        lanes[lane] = commit.parents.first
        var mergeLanes: [Int] = []
        for parent in commit.parents.dropFirst() {
            if let existing = lanes.firstIndex(of: parent), existing != lane {
                mergeLanes.append(existing)
            } else {
                let newLane = allocateLane()
                lanes[newLane] = parent
                laneColors[newLane] = takeColor()
                mergeLanes.append(newLane)
            }
        }

        // 4. Lower half: lanes going out to the row below.
        for (index, expected) in lanes.enumerated() where expected != nil {
            if index == lane {
                lines.append(GraphLine(fromLane: lane, fromAnchor: .center, toLane: lane, toAnchor: .bottom,
                                       colorIndex: color))
                continue
            }
            let continuesFromAbove = index < before.count && before[index] != nil && before[index] != commit.sha
            if continuesFromAbove {
                lines.append(GraphLine(fromLane: index, fromAnchor: .center, toLane: index, toAnchor: .bottom,
                                       colorIndex: laneColors[index]))
            }
            if mergeLanes.contains(index) {
                lines.append(GraphLine(fromLane: lane, fromAnchor: .center, toLane: index, toAnchor: .bottom,
                                       colorIndex: laneColors[index]))
            }
        }

        let laneCount = max(before.count, lanes.count, lane + 1)
        while lanes.last == .some(nil) {
            lanes.removeLast()
            laneColors.removeLast()
        }

        return GraphRow(lane: lane, colorIndex: color, laneCount: laneCount, lines: lines,
                        isMerge: commit.parents.count > 1)
    }

    private mutating func allocateLane() -> Int {
        if let free = lanes.firstIndex(of: nil) { return free }
        lanes.append(nil)
        laneColors.append(0)
        return lanes.count - 1
    }

    private mutating func takeColor() -> Int {
        defer { nextColor += 1 }
        return nextColor
    }
}
