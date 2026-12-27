import Foundation
import Testing
@testable import GitDiffKit

@Suite("LineRangeSet")
struct LineRangeSetTests {
    @Test("in-order inserts merge into runs")
    func inOrderMerging() {
        var ranges = LineRangeSet()
        for line in [1, 2, 3, 7, 8, 20] {
            ranges.insert(line)
        }
        #expect(ranges.ranges == [1...3, 7...8, 20...20])
        #expect(ranges.lineCount == 6)
        #expect(ranges.allLineNumbers == [1, 2, 3, 7, 8, 20])
    }

    @Test("duplicate and out-of-order inserts normalize")
    func outOfOrderInserts() {
        var ranges = LineRangeSet()
        for line in [10, 11, 3, 10, 5, 4, 30, 12] {
            ranges.insert(line)
        }
        #expect(ranges.ranges == [3...5, 10...12, 30...30])
    }

    @Test("range insert swallows everything it overlaps or touches")
    func rangeInsertMerging() {
        var ranges = LineRangeSet([1...2, 5...6, 9...10, 20...20])
        ranges.insert(3...9)
        #expect(ranges.ranges == [1...10, 20...20])
    }

    @Test("ranges touching Int extremes never trap")
    func intExtremes() {
        var ranges = LineRangeSet()
        ranges.insert(Int.max...Int.max)
        ranges.insert(5...6)                       // out-of-order below a maxed tail
        ranges.insert((Int.max - 1)...Int.max)     // merges into the tail
        ranges.insert(8...9)
        #expect(ranges.ranges == [5...6, 8...9, (Int.max - 1)...Int.max])
        #expect(ranges.contains(Int.max))
        #expect(!ranges.contains(7))
        #expect(ranges.contains(7, tolerance: 1))

        var negatives = LineRangeSet()
        negatives.insert(Int.min...Int.min)
        // Distance from -1 is exactly Int.max; from 0 it is Int.max + 1.
        #expect(negatives.contains(-1, tolerance: Int.max))
        #expect(!negatives.contains(0, tolerance: Int.max))
    }

    @Test("creating a set from ranges in any order normalizes them as inserting them does")
    func initNormalizes() {
        let ranges = [Int.max...Int.max, 8...9, 5...6, (Int.max - 1)...Int.max, 7...7, 20...30, 25...26, 1...1]
        let inserted = ranges.reduce(into: LineRangeSet()) { $0.insert($1) }
        #expect(LineRangeSet(ranges) == inserted)
        #expect(LineRangeSet(ranges).ranges == [1...1, 5...9, 20...30, (Int.max - 1)...Int.max])
        #expect(LineRangeSet([Int.min...0, Int.min...Int.min, 1...1]).ranges == [Int.min...1])
    }

    @Test("lineCount saturates instead of trapping on uncountable ranges")
    func lineCountSaturation() {
        #expect(LineRangeSet([Int.min...Int.max]).lineCount == Int.max)
        #expect(LineRangeSet([0...(Int.max - 1)]).lineCount == Int.max)
        #expect(LineRangeSet([1...3, (Int.max - 2)...Int.max]).lineCount == 6)
    }

    @Test("contains uses binary search with optional tolerance")
    func contains() {
        let ranges = LineRangeSet([5...7, 100...200, 500...500])
        #expect(ranges.contains(5))
        #expect(ranges.contains(7))
        #expect(ranges.contains(150))
        #expect(!ranges.contains(4))
        #expect(!ranges.contains(8))
        #expect(!ranges.contains(499))
        #expect(ranges.contains(4, tolerance: 1))
        #expect(ranges.contains(8, tolerance: 1))
        #expect(ranges.contains(503, tolerance: 3))
        #expect(!ranges.contains(504, tolerance: 3))
    }
}
