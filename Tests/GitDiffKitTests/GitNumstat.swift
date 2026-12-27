import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GitDiffKit

/// Independent oracle: per-file added-line counts as computed by git's own
/// patch parser, `git apply --numstat`.
enum GitNumstat {
    static func addedLineCounts(forDiffAt url: URL) throws -> [String: Int] {
        let output = try GitApply.output(of: ["--numstat"], forDiffAt: url)

        var counts: [String: Int] = [:]
        for line in String(decoding: output, as: UTF8.self).split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            // Binary files report "-" for the added count and fail Int().
            guard fields.count == 3, let added = Int(fields[0]), added > 0 else { continue }
            counts[normalize(String(fields[2])), default: 0] += added
        }
        return counts
    }

    /// Unlike `git diff --numstat -M`, `git apply --numstat` always prints
    /// the plain new-side path for renames (verified empirically), so the
    /// only normalization needed is undoing git's C-style path quoting.
    private static func normalize(_ rawPath: String) -> String {
        String(decoding: PathQuoting.unquoted(Array(rawPath.utf8)[...]), as: UTF8.self)
    }
}
