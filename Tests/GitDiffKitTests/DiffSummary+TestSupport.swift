import Testing
@testable import GitDiffKit

extension DiffSummary {
    /// The summary of `bytes`, fed to a parser in `chunkSize`-byte chunks.
    static func of(_ bytes: [UInt8], chunkSize: Int = .max) -> DiffSummary {
        DiffEventParser.collect(Collector(), from: bytes, chunkSize: chunkSize).summary
    }

    /// The files of `bytes`, fed to a parser in `chunkSize`-byte chunks.
    static func files(in bytes: [UInt8], chunkSize: Int = .max) -> [File] {
        of(bytes, chunkSize: chunkSize).files
    }
}
