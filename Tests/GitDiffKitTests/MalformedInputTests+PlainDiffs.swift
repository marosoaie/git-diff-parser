import Foundation
import Testing
@testable import GitDiffKit

/// Hunks that end before their counts do, in diffs whose files start at a
/// `---` line. Without a `diff ` line to stop at, the counts alone would
/// take the next file's header for the hunk's own content.
extension MalformedInputTests {
    private static let nextFile = """
        --- a/two.txt
        +++ b/two.txt
        @@ -1 +1,2 @@
         three
        +four

        """

    /// A file whose hunk declares `old` and `new` more lines than it has.
    private static func cutShort(old: Int, new: Int) -> String {
        """
        --- a/one.txt
        +++ b/one.txt
        @@ -1,\(1 + old) +1,\(2 + new) @@
         one
        +two

        """
    }

    private static func reasons(in diff: Diff) -> [DamageReport.Reason] {
        diff.damage.map(\.reason)
    }

    /// `git apply`'s counts for `diff`, or nil if it rejects the diff.
    private static func gitNumstat(of diff: String) throws -> [GitApply.NumstatEntry]? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).diff")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(diff.utf8).write(to: url)
        do {
            return try GitApply.numstat(forDiffAt: url)
        } catch let error as FixtureError where error.description.contains("exited with 128 ") {
            // Git's status for a patch it can't read, not for one it can't run.
            return nil
        }
    }

    @Test("a plain file after a hunk with too large counts reads as it does alone", arguments: 0...3, 0...3)
    func plainFileAfterCutShortHunk(missingOld: Int, missingNew: Int) throws {
        let text = Self.cutShort(old: missingOld, new: missingNew) + Self.nextFile
        let diff = Diff.of(Array(text.utf8))
        if let numstat = try Self.gitNumstat(of: text) {
            // Either the counts are right, or both are one too large: then the
            // `---` and `+++` lines complete the hunk, and nothing is damaged.
            #expect(missingOld == missingNew && missingOld < 2)
            #expect(diff.damage.isEmpty)
            #expect(GitApply.numstat(of: DiffSummary(diff: text).files) == numstat)
        } else {
            #expect(Self.reasons(in: diff) == [.hunkCutShort])
            #expect(diff.damage.first?.lineNumber == 6)
            #expect(diff.damage.first?.file?.newPath?.string == "one.txt")
            #expect(diff.files.count == 2)
            #expect(diff.files.last == Diff(diff: Self.nextFile).files.first)
            #expect(ChangedLineNumbers(diff: text).lineNumberSets == ["one.txt": [2], "two.txt": [2]])
        }
        #expect(Diff.of(Array(text.utf8), chunkSize: 1) == diff)
    }

    @Test(
        "a damaged hunk isn't complete even if the next file's header fits its counts",
        arguments: [
            // Subversion's separator is read as two lines of context.
            (3, "Index: two.txt\n=====\n", [DamageReport.Reason.missingLineMarker, .missingLineMarker]),
            // Not a no-newline marker, which starts with a backslash and a space.
            (2, "\\two\n", [.missingLineMarker]),
            (1, "\\ No newline at end of file\n\\ No newline at end of file\n", [.misplacedNoNewlineMarker]),
        ],
    )
    func plainFileAfterDamagedHunk(missing: Int, end: String, reasons: [DamageReport.Reason]) {
        // Before the next file, each hunk lacks one line on each side.
        let diff = Diff(diff: Self.cutShort(old: missing, new: missing) + end + Self.nextFile)
        #expect(Self.reasons(in: diff) == reasons + [.hunkCutShort])
        #expect(diff.files.count == 2)
        #expect(diff.files.last == Diff(diff: Self.nextFile).files.first)
    }

    @Test("damage in one hunk doesn't keep the next file's header from completing a later hunk")
    func plainFileAfterHunkAfterDamagedHunk() {
        let hunks = "@@ -1 +1 @@\njunk\n@@ -5,2 +5,2 @@\n five\n"
        let diff = Diff(diff: "--- a/one.txt\n+++ b/one.txt\n" + hunks + Self.nextFile)
        #expect(Self.reasons(in: diff) == [.missingLineMarker])
        #expect(diff.files.count == 1)
    }

    @Test(
        "the next file's header completes a hunk of a new or deleted file only if git apply takes the hunk",
        arguments: [
            "--- /dev/null\n+++ b/x\n",
            "--- a/x\n+++ /dev/null\n",
            "--- /dev/null x\n+++ b/x\n",
            "--- /dev/null\rx\n+++ b/x\n",
            "--- /dev/nullx\n+++ b/x\n",
            "--- \"/dev/null\"\n+++ b/x\n",
            "--- a/x\n+++ \"/dev/null\"\n",
            "--- a/x\t1970-01-01 00:00:00.000000000 +0000\n+++ b/x\n",
            "--- \"/dev/null\"\t1970-01-01 00:00:00.000000000 +0000\n+++ b/x\n",
            "diff --git a/x b/x\n--- /dev/null\n+++ b/x\n",
            "diff --git a/x b/x\n--- a/x\n+++ /dev/null\n",
            "diff --git a/x b/x\nnew file mode 100644\n--- /dev/null\n+++ b/x\n",
            "diff --git a/x b/x\ndeleted file mode 100644\n--- a/x\n+++ /dev/null\n",
        ],
    )
    func plainFileAfterOneSidedFile(header: String) throws {
        let text = header + "@@ -1 +1 @@\n" + Self.nextFile
        let isTaken = try Self.gitNumstat(of: text) != nil
        let diff = Diff(diff: text)
        #expect(Self.reasons(in: diff) == (isTaken ? [] : [.hunkCutShort]))
        #expect(diff.files.count == (isTaken ? 1 : 2))
        #expect(isTaken || diff.files.last == Diff(diff: Self.nextFile).files.first)
    }

    @Test("a line after a pair is a hunk header only as the next file reads its colour codes")
    func colouredHunkHeaderAfterPlainPair() {
        let pair = "\u{1B}[m--- a/x\n+++ b/x\n@@ -1,2 +1 @@\n--- old\n+++ new\n"
        let text = pair + "@\u{1B}[m@ -5 +5 @@\n-a\n+b\n"
        #expect(Diff(diff: text).files.count == 1)
        #expect(ChangedLineNumbers(diff: text).lineNumberSets == ["x": [1, 5]])
    }

    @Test(
        "a hunk that a pair uses up ends at a hunk header that only its own, coloured file reads as one",
        arguments: ["--- /dev/null\n+++ b/x\n@@ -1 +1 @@\n", "--- a/x\n+++ b/x\n@@ -1 +0,0 @@\n"],
    )
    func colouredHunkHeaderAfterUsedUpHunk(start: String) {
        let text = "\u{1B}[m" + start + "--- old\n+++ new\n@\u{1B}[m@ -5 +5 @@\n-a\n+b\n"
        // An input without damage reads the same once rendered without codes.
        [text, text.replacing("\u{1B}[m", with: "")].forEach {
            #expect(Self.reasons(in: Diff(diff: $0)) == [.hunkCutShort])
        }
    }

    @Test("a plain file is found after a hunk cut short in a git file, in an abandoned file, or in no file")
    func plainFileAfterOtherHunks() {
        let hunk = "@@ -1,5 +1,5 @@\n one\n"
        let longPath = String(repeating: "x", count: ParsingOptions.fullModel.maximumLineLength / 32)
        let damaged: [(start: String, reasons: [DamageReport.Reason])] = [
            ("diff --git a/x b/x\n--- a/x\n+++ b/x\n", [.hunkCutShort]),
            ("--- a/\(longPath)\n+++ b/x\n", [.headerTooLarge]),
            ("", [.hunkWithoutFile]),
        ]
        damaged.forEach { start, reasons in
            let diff = Diff(diff: start + hunk + Self.nextFile)
            #expect(Self.reasons(in: diff) == reasons)
            #expect(diff.files.last == Diff(diff: Self.nextFile).files.first)
        }
    }

    @Test(
        "a plain file after a hunk cut short reads its colour codes as it does after a complete hunk",
        arguments: [
            ColouredDiffTests.coloured.split(separator: "\n").dropFirst(2).joined(separator: "\n"),
            ColouredDiffTests.plainWithCodes[1],
            // Only the hunk header is coloured, which doesn't colour the file.
            ColouredDiffTests.plainWithCodes[1].replacing("@@ -1 +1,2 @@", with: "\u{1B}[36m@@ -1 +1,2 @@\u{1B}[m"),
            // Codes further into the hunk header: a coloured file's go, a plain one's stay.
            "--- a/x\n\u{1B}[1m+++ b/x\n@@ \u{1B}[36m-3 +3 @@\u{1B}[m\n-old\n+new\n",
            "--- a/x\n+++ b/x\n@@ -3 +3 @@ \u{1B}[36mheading\u{1B}[m\n-old\n+new\n",
            "--- a/x\n\u{1B}[1m+++ b/x\n@\u{1B}[m@ -3 +3 @@\n-old\n+new\n",
        ],
    )
    func colouredPlainFile(next: String) {
        [false, true].forEach { isColoured in
            let files = [0, 2].map { missing in
                let first = Self.cutShort(old: missing, new: missing)
                let coloured = first.split(separator: "\n").map { "\u{1B}[1m\($0)\u{1B}[m\n" }.joined()
                let diff = Diff(diff: (isColoured ? coloured : first) + next)
                #expect(Self.reasons(in: diff) == (missing == 0 ? [] : [.hunkCutShort]))
                #expect(diff.files.count == 2)
                return diff.files.last
            }
            #expect(files[0] == files[1])
        }
    }

    @Test("a hunk header ends the hunk even if only the file before it, not the next one, is coloured")
    func hunkHeaderReadAsColoured() {
        let diff = Diff(diff: """
            \u{1B}[m--- a/x
            +++ b/x
            @@ -1 +0,0 @@
            --- a/y
            +++ b/y
            @@ \u{1B}[m-0,0 +1 @@
            +z

            """)
        // The second file isn't coloured, so its hunk header is damaged.
        #expect(Self.reasons(in: diff) == [.hunkCutShort, .malformedHunkHeader])
        #expect(diff.files.map { $0.header.newPath?.string } == ["x", "y"])
        #expect(diff.files.allSatisfy { $0.lines.isEmpty })
    }

    @Test("looking at the line after a coloured deletion and addition doesn't colour the file it starts")
    func lookingAheadKeepsCodes() {
        let next = "--- a/y\t\u{1B}[m\n+++ b/y\n@@ -0,0 +1 @@\n+red\u{1B}[m\n"
        let diff = Diff(diff: "--- a/x\n+++ b/x\n@@ -1,2 +1 @@\n\u{1B}[m--- old\n+++ new\n" + next)
        #expect(diff.damage.map(\.reason) == [.hunkCutShort])
        #expect(diff.damage.map(\.lineNumber) == [6])
        #expect(diff.files.first?.lines.count == 2)
        #expect(diff.files.last == Diff(diff: next).files.first)
    }

    @Test("damage on a held line keeps its line number when only colour codes follow the last newline")
    func trailingCodesAfterHeldLines() {
        let text = "--- a/x\n+++ b/x\n@@ -1,2 +0,0 @@\n--- old\n+++ surplus\n"
        let plain = Diff(diff: text)
        #expect(plain.damage.map(\.lineNumber) == [5])
        #expect(Diff(diff: text + "\u{1B}[m") == plain)
    }

    @Test("a no-newline marker after a held line that ended the hunk early is misplaced")
    func markerAfterSurplusHeldLine() {
        let hunk = "@@ -1,2 +0,0 @@\n--- old\n+++ surplus\n\\ No newline at end of file\n"
        let diff = Diff(diff: "--- a/x\n+++ b/x\n" + hunk)
        #expect(Self.reasons(in: diff) == [.hunkCutShort, .misplacedNoNewlineMarker])
        #expect(diff.damage.map(\.lineNumber) == [5, 6])
    }

    @Test("a line held back to see what follows it doesn't keep its whole chunk in memory")
    func heldLinesAreCopies() {
        var parser = DiffEventParser(consumer: EventRecorder())
        parser.consume("text\n--- a/x\n")
        // A slice of the chunk would keep the chunk's indices.
        #expect(parser.pendingOldSide?.bytes.startIndex == 0)
        parser.consume("+++ b/x\n@@ -1,2 +1,2 @@\n--- old\n+++ new\n")
        #expect(parser.hunk.heldPair?.oldSide.bytes.startIndex == 0)
        #expect(parser.hunk.heldPair?.newSide?.bytes.startIndex == 0)
    }

    @Test("a line that starts with a backslash and no space isn't a no-newline marker right after a hunk either")
    func backslashLineAfterHunk() {
        let text = "--- a/x\n+++ b/x\n@@ -0,0 +1 @@\n+added\n\\two\n"
        let diff = Diff(diff: text)
        #expect(diff.damage.isEmpty)
        #expect([UInt8](rendering: diff) == Array(text.utf8))
    }

    @Test(
        "deleted lines starting '-- ' and added ones starting '++ ' stay content in a complete hunk",
        arguments: [
            // The pair ends its hunk, and the file's next hunk follows.
            ("@@ -1 +1 @@\n--- old\n+++ new\n@@ -5 +5,2 @@\n five\n+six\n", [1, 6]),
            ("@@ -1,2 +1,2 @@\n--- old\n+++ new\n @@ -5 +5 @@\n", [1]),
            ("@@ -1,3 +1,2 @@\n--- old\n--- older\n+++ new\n+++ newer\n-gone\n", [1, 2]),
            ("@@ -1,2 +0,0 @@\n--- old\n-gone\n", []),
            ("@@ -1 +1 @@\n--- old\n+++ new\n\\ No newline at end of file\n", [1]),
            ("@@ -1 +1 @@\n--- old\n\\ No newline at end of file\n+++ new\n", [1]),
            ("@@ -1 +1 @@\n--- old\n+++ new", [1]),
            ("@@ -1 +0,0 @@\n--- old", []),
        ],
    )
    func headerLikeContent(hunks: String, added: [Int]) throws {
        let text = "--- a/one.txt\n+++ b/one.txt\n" + hunks
        let bytes = Array(text.utf8)
        let diff = Diff.of(bytes)
        #expect(diff.damage.isEmpty)
        #expect([UInt8](rendering: diff) == bytes)
        #expect(ChangedLineNumbers(diff: text).files["one.txt"]?.allLineNumbers ?? [] == added)
        // git takes a last line without a newline for a truncated one.
        let numstat = try #require(try Self.gitNumstat(of: text.hasSuffix("\n") ? text : text + "\n"))
        #expect(GitApply.numstat(of: DiffSummary(diff: text).files) == numstat)
        #expect(Diff.of(bytes, chunkSize: 1) == diff)
    }
}
