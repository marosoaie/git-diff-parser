import Testing
@testable import GitDiffKit

/// Where a `---`/`+++` pair starts a file, and where it's what a damaged
/// or skipped hunk holds: a deleted line that starts with `-- ` and an
/// added one that starts with `++ `. The answers are `git apply`'s.
extension MalformedInputTests {
    private static let gitHeader = "diff --git a/x b/x\n--- a/x\n+++ b/x\n"
    private static let plainHeader = "--- a/x\n+++ b/x\n"

    private static let pair = "--- a/pair\n+++ b/pair\n"
    private static let nextHunk = "@@ -5,2 +5,3 @@\n five\n+six\n seven\n"
    private static let plainFile = "--- a/plain\n+++ b/plain\n@@ -1 +1,2 @@\n one\n+two\n"
    private static let gitFile = "diff --git a/next b/next\n--- a/next\n+++ b/next\n@@ -1 +1,2 @@\n one\n+two\n"

    private static func paths(in diff: Diff) -> [String?] {
        diff.files.map { $0.header.newPath?.string }
    }

    /// The model of `text`, checked for what any chunking and any colour
    /// keep.
    private static func diff(of text: String, sourceLocation: SourceLocation = #_sourceLocation) -> Diff {
        let diff = Diff.of(Array(text.utf8))
        #expect(Diff.of(Array(text.utf8), chunkSize: 1) == diff, sourceLocation: sourceLocation)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        let coloured = lines.map { "\u{1B}[1m\($0)\u{1B}[m\n" }.joined()
        #expect(Diff(diff: coloured) == diff, sourceLocation: sourceLocation)
        return diff
    }

    // MARK: Rejected hunk headers

    @Test(
        "the lines after a hunk header that git apply rejects aren't a file in a git diff",
        arguments: [
            "@@ -1,4 +1,4 @",
            "@@ -1,x +1,4 @@",
            "@@ -1,4 1,4 @@",
            "@@ -1,99999999999999999999 +1,4 @@",
            "@@ -1,4 +1,999999999999999 @@",
        ],
    )
    func pairAfterRejectedHunkHeader(header: String) throws {
        let hunk = header + "\n one\n" + Self.pair
        let text = Self.gitHeader + hunk + Self.nextHunk + Self.gitFile
        #expect(try GitApply.numstat(ofDiff: text) == nil)
        let diff = Self.diff(of: text)
        #expect(diff.damage.map(\.reason) == [.malformedHunkHeader])
        #expect(diff.damage.map(\.lineNumber) == [4])
        #expect(Self.paths(in: diff) == ["x", "next"])
        #expect(diff.files.first?.leadingLines.map(\.content) == Array(hunk.utf8).split(separator: UInt8(ascii: "\n")))
        #expect(ChangedLineNumbers(diff: text).lineNumberSets == ["x": [6], "next": [2]])
    }

    @Test(
        "a hunk whose start is too large ends where its counts say",
        arguments: [gitHeader, plainHeader],
        ["@@ -9999999999999999,2 +1,3 @@", "@@ -1,2 +9999999999999999,3 @@"],
    )
    func hunkWithTooLargeStart(fileHeader: String, header: String) throws {
        let hunk = header + "\n one\n--- a/pair\n+++ b/pair\n+two\n\\ No newline at end of file\n"
        let text = fileHeader + hunk + Self.nextHunk + Self.plainFile
        // git apply takes the hunk; its lines have no numbers here.
        #expect(try GitApply.numstat(ofDiff: text)?.map(\.description) == ["3\t1\tx", "1\t0\tplain"])
        let diff = Self.diff(of: text)
        #expect(diff.damage.map(\.reason) == [.malformedHunkHeader])
        #expect(Self.paths(in: diff) == ["x", "plain"])
        #expect(diff.files.first?.leadingLines.map(\.content) == Array(hunk.utf8).split(separator: UInt8(ascii: "\n")))
        #expect(ChangedLineNumbers(diff: text).lineNumberSets == ["x": [6], "plain": [2]])
    }

    // MARK: Hunks that declare too few or too many lines

    @Test(
        "after a hunk that declares too few lines, a pair is a file only before a hunk header, as in git apply",
        arguments: [
            // Text and a surplus line both may come between.
            (gitHeader, ""),
            (gitHeader, "text\n"),
            (gitHeader, " two\n"),
            (gitHeader, "+two\n\n"),
            (plainHeader, " two\n"),
            (plainHeader, "-two\n"),
            (plainHeader, "+two\n\n"),
        ],
        ["", " three\n", "text\n"],
    )
    func pairAfterHunkWithTooFewLines(start: (header: String, surplus: String), next: String) throws {
        let hunk = start.header + "@@ -1 +1 @@\n-one\n+One\n" + start.surplus + Self.pair
        let text = hunk + next + Self.gitFile
        let diff = Self.diff(of: text)
        #expect(diff.damage.isEmpty)
        #expect(GitApply.numstat(of: DiffSummary(diff: text).files) == (try GitApply.numstat(ofDiff: text)))
        #expect(Self.paths(in: diff) == ["x", "next"])
        // Before a hunk header, nothing tells it from a file that follows.
        let withHunk = hunk + Self.nextHunk
        #expect(Self.paths(in: Self.diff(of: withHunk)) == ["x", "pair"])
        #expect(GitApply.numstat(of: DiffSummary(diff: withHunk).files) == (try GitApply.numstat(ofDiff: withHunk)))
    }

    @Test("a pair in a git diff's hunk that declares too many lines is content, whatever follows it")
    func pairInGitHunkWithTooManyLines() {
        let text = Self.gitHeader + "@@ -1,9 +1,9 @@\n one\n" + Self.pair + Self.nextHunk + Self.gitFile
        let diff = Self.diff(of: text)
        #expect(diff.damage.map(\.reason) == [.missingLineMarker, .hunkCutShort])
        #expect(Self.paths(in: diff) == ["x", "next"])
        #expect(diff.files.last == Diff(diff: Self.gitFile).files.first)
    }

    @Test(
        "a plain file whose own hunk header is damaged is still found",
        arguments: ["", plainFile, " x | 2 +-\n 1 file changed\n\n", plainFile + "Subject: x\n x | 2 +-\n\n"],
    )
    func plainFileWithDamagedHunkHeader(before: String) {
        let diff = Self.diff(of: before + Self.pair + "@@ -1 +1\n")
        #expect(diff.damage.map(\.reason) == [.malformedHunkHeader])
        #expect(diff.damage.first?.file?.newPath?.string == "pair")
        #expect(Self.paths(in: diff).last == "pair")
    }

    // MARK: Combined diffs

    /// Combined diffs that end in their header, in a hunk, and after one.
    private static let combined: [(diff: String, reasons: [DamageReport.Reason])] = {
        let header = "index 1111111,2222222..3333333\n--- a/m\n+++ b/m\n"
        return [
            ("diff --cc m\n", []),
            ("diff --combined m\n", []),
            // An index line that names one parent.
            ("diff --cc m\nindex 1111111..3333333\n", []),
            ("diff --cc m\n" + header, []),
            ("diff --cc m\n" + header + "@@@ -1 -1 +1 @@@\n- one\n -two\n++three\n", []),
            ("diff --cc m\n" + header + "@@@ -1 -1 +1 @@@\n- one\n -two\n++three\ntext\n", []),
            ("diff --cc m\n" + header + "@@@ -1,9 -1,9 +1,9 @@@\n  one\n", [.hunkCutShort]),
            ("diff --cc m\n" + header + "@@@ -1,2 -1,2 +1 @@@\n  one\n", [.hunkCutShort]),
            ("diff --cc m\n" + header + "@@@ -1 -1 +1\n  one\n", [.malformedHunkHeader]),
            ("diff --cc m\n" + header + String(repeating: "@", count: 66) + "\n", [.tooManyParents]),
            ("diff --cc m\n" + String(repeating: "mode 100644,100644..100644\n", count: 70), [.headerTooLarge]),
        ]
    }()

    @Test("plain files after a combined diff are found, wherever it ends", arguments: combined.indices)
    func plainFilesAfterCombinedDiff(index: Int) throws {
        let (combined, reasons) = Self.combined[index]
        let two = Self.plainFile.replacing("plain", with: "two")
        [Self.gitFile, Self.plainFile].forEach { first in
            let text = first + combined + Self.plainFile + two
            let diff = Self.diff(of: text)
            #expect(diff.damage.map(\.reason) == reasons)
            #expect(Array(diff.files.suffix(2)) == Diff(diff: Self.plainFile + two).files)
        }
        let text = Self.gitFile + combined + Self.plainFile + two
        let files = DiffSummary(diff: text).files.filter { $0.header.format == .git || $0.header.format == .unified }
        #expect(GitApply.numstat(of: files) == (try GitApply.numstat(ofDiff: text)))
    }

    @Test("a combined diff cut short by a plain file is damaged at that file's first line")
    func combinedHunkCutShortByPlainFile() {
        let diff = Self.diff(of: "diff --cc m\n@@@ -1,9 -1,9 +1,9 @@@\n  one\n" + Self.plainFile)
        #expect(diff.damage.map(\.lineNumber) == [4])
        #expect(diff.damage.first?.file?.newPath?.string == "m")
    }

    @Test("a pair in a combined diff's hunk is content, up to its last lines")
    func pairInCombinedHunk() {
        let hunk = "@@@ -1,2 -1,2 +1,2 @@@\n--- old\n+++ new\n  same\n"
        let last = "@@@ -5 -5 +5 @@@\n--- old\n+++ new\n"
        let combined = "diff --cc m\n--- a/m\n+++ b/m\n" + hunk + last
        [combined, combined + last, combined + "\\ No newline at end of file\n", combined + Self.gitFile].forEach {
            let diff = Self.diff(of: $0)
            #expect(diff.damage.isEmpty)
            #expect(Self.paths(in: diff) == ($0.hasSuffix(Self.gitFile) ? ["m", "next"] : ["m"]))
        }
    }
}
