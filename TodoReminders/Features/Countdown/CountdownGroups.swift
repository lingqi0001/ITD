import Foundation
import CoreGraphics

/// Lists inside a countdown section. A section's rows are split into lists at "start" rows: the first row
/// of a section always starts a list, and any row in `starts` starts a new one. A list of one row is a
/// card on its own. All functions are pure: they take a section's row ids (in display order) and return
/// the new start set.
enum CountdownGroups {
    /// Splits rows into lists.
    static func split<T>(_ rows: [T], id: (T) -> String, starts: Set<String>) -> [[T]] {
        var result: [[T]] = []
        for row in rows {
            if result.isEmpty || starts.contains(id(row)) {
                result.append([row])
            } else {
                result[result.count - 1].append(row)
            }
        }
        return result
    }

    /// Pulls `id` out of its list: it becomes a list of one, and the rows after it a list of their own.
    static func detach(_ id: String, section: [String], starts: Set<String>) -> Set<String> {
        guard let i = section.firstIndex(of: id) else { return starts }
        var s = starts
        if i > 0 { s.insert(id) }
        if i + 1 < section.count { s.insert(section[i + 1]) }
        return s
    }

    /// Puts a lone row back into the list above it (or, at the top of the section, the list below it).
    static func merge(_ id: String, section: [String], starts: Set<String>) -> Set<String> {
        guard let i = section.firstIndex(of: id) else { return starts }
        var s = starts
        if i > 0 {
            s.remove(id)
        } else if i + 1 < section.count {
            s.remove(section[i + 1])
        }
        return s
    }

    /// Start set after `source` is dropped before / after `target`.
    /// - `oldSection`: the source's section before the move; `newSection`: the target's section after it.
    /// - `outer`: dropped on the outer band of the target. At a list's top or bottom edge that makes the
    ///   row a list of its own just outside that list (between two lists, above the first or below the
    ///   last); anywhere else the row joins the list it lands in.
    static func afterMove(source: String, target: String, after: Bool, outer: Bool,
                          oldSection: [String], newSection: [String], starts: Set<String>) -> Set<String> {
        var s = starts
        // Lift the row out: if it began a list, the row under it now begins that list.
        if let i = oldSection.firstIndex(of: source) {
            let wasStart = i == 0 || s.contains(source)
            if wasStart, i + 1 < oldSection.count, !s.contains(oldSection[i + 1]) {
                s.insert(oldSection[i + 1])
            }
        }
        s.remove(source)
        guard source != target else { return s }

        // The target's section without the moving row: where the list edges are.
        let rest = newSection.filter { $0 != source }
        guard let t = rest.firstIndex(of: target) else { return s }
        let targetStarts = t == 0 || s.contains(target)
        let targetEnds = t + 1 >= rest.count || s.contains(rest[t + 1])

        if !after && targetStarts {
            // Above the top row of a list.
            s.insert(source)
            if outer {
                s.insert(target)            // its own list, the target's list stays as it was
            } else {
                s.remove(target)            // the new top row of the target's list
            }
        } else if after && targetEnds && outer {
            // Below the bottom row of a list: its own list (the next list keeps its start).
            s.insert(source)
            if t + 1 < rest.count { s.insert(rest[t + 1]) }
        }
        // Otherwise it lands inside a list and simply joins it.
        return s
    }
}

/// Which outer corners of a cell inside a multi-column group card stay rounded.
/// Any corner touching another cell of the same group is square (right-angle) instead.
struct CountdownCellCorners: Equatable {
    let topLeading: Bool
    let topTrailing: Bool
    let bottomLeading: Bool
    let bottomTrailing: Bool
}

struct CountdownPlacedCell: Identifiable, Equatable {
    let id: String
    let groupId: String
    let groupCol: Int
    let groupSpan: Int
    let colInGroup: Int
    let rowInGroup: Int
    let y: CGFloat
    let height: CGFloat
    let corners: CountdownCellCorners
    let topNeighborId: String?
    let leadingNeighborId: String?
}

struct CountdownPlacedGroup: Identifiable, Equatable {
    let id: String
    let col: Int
    let span: Int
    let y: CGFloat
    let height: CGFloat
    let rowHeights: [CGFloat]
    let itemIds: [String]
}

struct CountdownMultiColumnPlan: Equatable {
    let groups: [CountdownPlacedGroup]
    let cells: [CountdownPlacedCell]
    let totalHeight: CGFloat
}

/// Computes multi-column waterfall placement for countdown groups:
/// - Within a group, rows are dealt left-to-right; every cell in the same row shares the row's max height
///   and joins seamlessly with right-angle edges and 0.5 pt hairlines.
/// - Different groups are independent: they waterfall into the shortest columns, and only occupy a narrower
///   shelf beside a taller column when the group fits without extending past that column's bottom edge.
enum CountdownMultiColumnLayout {
    static func plan<T>(
        groups: [[T]],
        id: (T) -> String,
        itemHeight: (T) -> CGFloat,
        columns: Int,
        gap: CGFloat,
        isPixel: Bool,
        pixelCell: CGFloat
    ) -> CountdownMultiColumnPlan {
        guard columns > 0, !groups.isEmpty else {
            return CountdownMultiColumnPlan(groups: [], cells: [], totalHeight: 0)
        }

        var colY = Array(repeating: CGFloat(0), count: columns)
        var placedGroups: [CountdownPlacedGroup] = []
        var placedCells: [CountdownPlacedCell] = []

        func rowHeights(for heights: [CGFloat], span: Int) -> [CGFloat] {
            var rows: [CGFloat] = []
            var idx = 0
            while idx < heights.count {
                let end = min(idx + span, heights.count)
                rows.append(heights[idx..<end].max() ?? 68)
                idx = end
            }
            return rows
        }

        func totalGroupHeight(rowHeights: [CGFloat]) -> CGFloat {
            let rowsSum = rowHeights.reduce(0, +)
            if isPixel {
                let rules = CGFloat(max(0, rowHeights.count - 1)) * pixelCell
                return rowsSum + rules + pixelCell * 5
            }
            return rowsSum
        }

        func bestStart(for span: Int) -> (col: Int, y: CGFloat) {
            var bestCol = 0
            var bestY = CGFloat.greatestFiniteMagnitude
            for c in 0...(columns - span) {
                let y = colY[c..<(c + span)].max() ?? 0
                if y < bestY - 0.5 {
                    bestY = y
                    bestCol = c
                }
            }
            return (bestCol, bestY)
        }

        for group in groups where !group.isEmpty {
            let heights = group.map(itemHeight)
            let count = group.count
            let idealSpan = min(count, columns)
            let ideal = bestStart(for: idealSpan)
            let idealRows = rowHeights(for: heights, span: idealSpan)
            let idealHeight = totalGroupHeight(rowHeights: idealRows)

            var chosenCol = ideal.col
            var chosenSpan = idealSpan
            var chosenY = ideal.y
            var chosenRows = idealRows
            var chosenHeight = idealHeight

            if idealSpan > 1 {
                for span in stride(from: idealSpan - 1, through: 1, by: -1) {
                    let narrow = bestStart(for: span)
                    guard narrow.y < ideal.y - 0.5 else { continue }
                    let rows = rowHeights(for: heights, span: span)
                    let height = totalGroupHeight(rowHeights: rows)
                    let available = ideal.y - gap - narrow.y
                    if height <= available + 0.5 {
                        chosenCol = narrow.col
                        chosenSpan = span
                        chosenY = narrow.y
                        chosenRows = rows
                        chosenHeight = height
                        break
                    }
                }
            }

            let newBottom = chosenY + chosenHeight + gap
            for c in chosenCol..<(chosenCol + chosenSpan) {
                colY[c] = newBottom
            }

            let groupId = id(group[0])
            let ids = group.map(id)
            placedGroups.append(CountdownPlacedGroup(
                id: groupId,
                col: chosenCol,
                span: chosenSpan,
                y: chosenY,
                height: chosenHeight,
                rowHeights: chosenRows,
                itemIds: ids
            ))

            let rowCount = chosenRows.count
            func occupied(_ r: Int, _ c: Int) -> Bool {
                r >= 0 && r < rowCount && c >= 0 && c < chosenSpan && (r * chosenSpan + c) < count
            }

            var rowTop = chosenY
            for r in 0..<rowCount {
                let rowH = chosenRows[r]
                for c in 0..<chosenSpan {
                    let idx = r * chosenSpan + c
                    guard idx < count else { break }
                    let corners = CountdownCellCorners(
                        topLeading: !occupied(r - 1, c) && !occupied(r, c - 1),
                        topTrailing: !occupied(r - 1, c) && !occupied(r, c + 1),
                        bottomLeading: !occupied(r + 1, c) && !occupied(r, c - 1),
                        bottomTrailing: !occupied(r + 1, c) && !occupied(r, c + 1)
                    )
                    placedCells.append(CountdownPlacedCell(
                        id: ids[idx],
                        groupId: groupId,
                        groupCol: chosenCol,
                        groupSpan: chosenSpan,
                        colInGroup: c,
                        rowInGroup: r,
                        y: rowTop,
                        height: rowH,
                        corners: corners,
                        topNeighborId: r > 0 ? ids[(r - 1) * chosenSpan + c] : nil,
                        leadingNeighborId: c > 0 ? ids[r * chosenSpan + (c - 1)] : nil
                    ))
                }
                rowTop += rowH + (isPixel ? pixelCell : 0)
            }
        }

        let maxY = colY.max() ?? 0
        return CountdownMultiColumnPlan(
            groups: placedGroups,
            cells: placedCells,
            totalHeight: maxY > 0 ? maxY - gap : 0
        )
    }
}
