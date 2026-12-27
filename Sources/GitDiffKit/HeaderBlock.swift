/// An open header block.
struct HeaderBlock: Sendable {
    var parser: FileHeaderParser
    var lineCount = 0
    /// Over its bounds: its lines are still recognized, so the block ends
    /// where it would have, but no longer buffered.
    var isAbandoned = false
}
