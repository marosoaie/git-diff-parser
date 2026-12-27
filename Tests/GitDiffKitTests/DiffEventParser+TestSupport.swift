import Testing
@testable import GitDiffKit

extension DiffEventParser {
    /// Feeds `bytes` to a parser in `chunkSize`-byte chunks and returns
    /// the finalized consumer.
    static func collect(
        _ consumer: Consumer,
        from bytes: [UInt8],
        chunkSize: Int = .max,
        options: ParsingOptions = .init(),
    ) -> Consumer {
        collect(consumer, from: bytes, chunkSizes: [chunkSize], options: options)
    }

    /// Feeds `bytes` to a parser in chunks of `chunkSizes`' sizes, cycling
    /// through them, and returns the finalized consumer.
    static func collect(
        _ consumer: Consumer,
        from bytes: [UInt8],
        chunkSizes: [Int],
        options: ParsingOptions = .init(),
    ) -> Consumer {
        var parser = DiffEventParser(consumer: consumer, options: options)
        let chunks = sequence(state: (start: 0, turn: 0)) { state -> Range<Int>? in
            guard state.start < bytes.count else { return nil }
            let end = state.start + min(chunkSizes[state.turn % chunkSizes.count], bytes.count - state.start)
            defer { state = (end, state.turn + 1) }
            return state.start..<end
        }
        // Carry parser state across chunk boundaries.
        for chunk in chunks { parser.consume(bytes[chunk]) }
        return parser.finalize()
    }
}
