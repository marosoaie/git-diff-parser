import Foundation
import Testing
@testable import GitDiffKit

@Suite("Streaming")
struct StreamingTests {
    /// A diff exercising several files, hunks, a new file, a deletion,
    /// a quoted path, and tricky content lines.
    static let fixture: String = {
        var diff = #"""
            diff --git a/Sources/App/Foo.swift b/Sources/App/Foo.swift
            --- a/Sources/App/Foo.swift
            +++ b/Sources/App/Foo.swift
            @@ -10,6 +10,7 @@ struct Foo {
                 let a = 1
            -    let b = 2
            +    let b = 22
            +    let c = 3
                 let d = 4
                 tail
                 tail
                 tail
            diff --git a/Gone.swift b/Gone.swift
            --- a/Gone.swift
            +++ /dev/null
            @@ -1,2 +0,0 @@
            -bye
            -bye
            diff --git "a/sp\303\266cial.swift" "b/sp\303\266cial.swift"
            --- "a/sp\303\266cial.swift"
            +++ "b/sp\303\266cial.swift"
            @@ -1,2 +1,4 @@
             first
            +++ plus-prefixed content
            +@@ not a hunk
             last

            """#
        // A big generated new file so runs collapse into a single range.
        diff += """
            diff --git a/Big.swift b/Big.swift
            --- /dev/null
            +++ b/Big.swift
            @@ -0,0 +1,5000 @@

            """
        diff += (1...5000).map { "+line \($0) with some ünïcode ✅ padding\n" }.joined()
        return diff
    }()

    static let expected: [String: Set<Int>] = [
        "Sources/App/Foo.swift": [11, 12],
        "spöcial.swift": [2, 3],
        "Big.swift": Set(1...5000),
    ]

    @Test("whole-string parse matches expectations")
    func wholeString() {
        let changes = ChangedLineNumbers(diff: Self.fixture)
        #expect(changes.lineNumberSets == Self.expected)
        // The generated file must collapse to a single range.
        #expect(changes.ranges(in: "Big.swift") == [1...5000])
    }

    @Test(
        "chunked parsing is byte-for-byte equivalent to whole-string parsing",
        arguments: [1, 2, 3, 7, 64, 1000, 1 << 20],
    )
    func chunkedEquivalence(chunkSize: Int) {
        let bytes = Array(Self.fixture.utf8)
        var parser = DiffEventParser(consumer: ChangedLineNumbers.Collector())
        var index = 0
        while index < bytes.count {
            let end = min(index + chunkSize, bytes.count)
            parser.consume(bytes[index..<end])
            index = end
        }
        let changes = parser.finalize().changedLineNumbers
        #expect(changes == ChangedLineNumbers(diff: Self.fixture))
        #expect(changes.lineNumberSets == Self.expected)
    }

    @Test("input without a trailing newline still counts the last line")
    func unterminatedLastLine() {
        // No newline after the final line.
        let diff = """
            diff --git a/f.txt b/f.txt
            --- a/f.txt
            +++ b/f.txt
            @@ -0,0 +1,2 @@
            +one
            +two
            """
        #expect(ChangedLineNumbers(diff: diff).lineNumberSets == ["f.txt": [1, 2]])
    }

    @Test("CRLF line endings parse identically to LF")
    func crlf() {
        let lf = """
            diff --git a/f.txt b/f.txt
            --- a/f.txt
            +++ b/f.txt
            @@ -1,2 +1,3 @@
             ctx
            +added
             ctx

            """
        let crlf = lf.replacingOccurrences(of: "\n", with: "\r\n")
        #expect(ChangedLineNumbers(diff: crlf) == ChangedLineNumbers(diff: lf))
        #expect(ChangedLineNumbers(diff: crlf).lineNumberSets == ["f.txt": [2]])
    }

    @Test("over-long lines truncate uniformly, independent of chunking")
    func giantLineCap() {
        // A 1.5 MiB context line exceeds the 1 MiB cap; hunk accounting and
        // the following added line must be unaffected, whatever the chunking.
        let giant = String(repeating: "g", count: (1 << 20) + (1 << 19))
        let diff = """
            diff --git a/f b/f
            --- a/f
            +++ b/f
            @@ -1,2 +1,2 @@
             \(giant)
            +z

            """
        let whole = ChangedLineNumbers(diff: diff)
        #expect(whole.lineNumberSets == ["f": [2]])

        let bytes = Array(diff.utf8)
        for chunkSize in [1 << 14, (1 << 20) + 37] {
            var parser = DiffEventParser(consumer: ChangedLineNumbers.Collector())
            var index = 0
            while index < bytes.count {
                let end = min(index + chunkSize, bytes.count)
                parser.consume(bytes[index..<end])
                index = end
            }
            #expect(parser.finalize().changedLineNumbers == whole, "chunk size \(chunkSize)")
        }
    }
}
