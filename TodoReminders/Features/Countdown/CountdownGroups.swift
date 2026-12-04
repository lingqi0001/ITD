import Foundation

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
