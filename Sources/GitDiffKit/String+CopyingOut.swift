extension String {
    /// Creates a string by decoding `span` as UTF-8, replacing invalid
    /// bytes with U+FFFD, the way `String(decoding:as:)` does.
    ///
    /// Two different byte sequences can decode to the same string, so
    /// compare the bytes when identity matters.
    public init(decodingLossily span: Span<UInt8>) {
        if let valid = try? UTF8Span(validating: span) {
            self.init(copying: valid)
        } else {
            self.init(decoding: [UInt8](copying: span), as: UTF8.self)
        }
    }
}
