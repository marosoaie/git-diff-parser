extension Array where Element == UInt8 {
    /// Creates an array holding a copy of the bytes in `span`.
    ///
    /// Event payloads are spans of the parser's buffers, valid only during
    /// the callback; copy them out with this to keep them.
    public init(copying span: Span<UInt8>) {
        self = (0..<span.count).map { span[$0] }
    }
}
