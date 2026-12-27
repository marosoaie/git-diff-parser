/// One input line as the splitter hands it on.
struct RawLine: Sendable {
    /// The line without its terminator or trailing `\r`, cut to the cap.
    var bytes: ArraySlice<UInt8>
    var endsWithCarriageReturn: Bool
    /// Whether the line, without its `\r`, was longer than the cap.
    var isTruncated: Bool
    /// False only for a final line that has no `\n`.
    var isTerminated: Bool
}
