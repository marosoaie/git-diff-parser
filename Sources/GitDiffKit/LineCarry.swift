/// The start of a line that a chunk boundary split, capped at the line
/// length limit, with what the cap hid: the real last byte and whether
/// bytes were dropped. Both flags therefore come out the same for any
/// chunking.
struct LineCarry: Sendable {
    /// Lines are processed truncated to this many bytes, so one unterminated
    /// or absurd line cannot grow the carry buffer without bound. The cap is
    /// applied to whole and split lines alike.
    let maximumLength: Int
    var bytes: [UInt8] = []
    /// Separate from `bytes.isEmpty`, which a zero cap keeps empty.
    var isPending = false
    var lastByte: UInt8 = 0
    /// Bytes dropped past the cap, saturating at 2: enough to tell a line
    /// whose only excess is its `\r` from a truncated one.
    var droppedBytes = 0

    init(maximumLength: Int) {
        self.maximumLength = max(0, maximumLength)
    }
}
