import Foundation
import GitDiffKit
import Testing

@Suite("One-sided git paths")
struct OneSidedPathTests {
    @Test("additions and deletions keep literal prefix directories", arguments: [
        ("", ""), ("a/", "b/"), ("c/", "i/"), ("i/", "w/"), ("w/", "o/"),
    ])
    func oneSidedPaths(old: String, new: String) throws {
        let directories = ["a", "b", "c", "i", "o", "w"]
        let diff = directories.map { directory in
            """
            diff --git \(old)\(directory)/New.swift \(new)\(directory)/New.swift
            new file mode 100644
            --- /dev/null
            +++ \(new)\(directory)/New.swift
            @@ -0,0 +1 @@
            +new
            diff --git \(old)\(directory)/Old.swift \(new)\(directory)/Old.swift
            deleted file mode 100644
            --- \(old)\(directory)/Old.swift
            +++ /dev/null
            @@ -1 +0,0 @@
            -old

            """
        }.joined()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).diff")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(diff.utf8).write(to: url)
        let expected = try GitApply.numstat(forDiffAt: url, stripping: old.isEmpty ? 0 : 1)
        let files = DiffSummary.files(in: Array(diff.utf8))
        #expect(GitApply.numstat(of: files) == expected)

        let changes = ChangedLineNumbers(diff: diff)
        #expect(!changes.contains(line: 1, in: "New.swift"))
        directories.forEach { directory in
            #expect(changes.contains(line: 1, in: "\(directory)/New.swift"))
        }
    }
}
