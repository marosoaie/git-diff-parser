import Testing
@testable import GitDiffKit

extension ChangedLineNumbers {
    /// Each file's line numbers as a set — convenient for asserting on small fixtures.
    var lineNumberSets: [String: Set<Int>] {
        files.mapValues { Set($0.ranges.flatMap { Array($0) }) }
    }
}
