/// A `---` or `+++` line's value: up to a tab-appended trailer (a
/// timestamp, or git's marker after a path with spaces), then unquoted.
enum HeaderSide: Sendable, Equatable {
    case devNull
    case path([UInt8])

    private static let devNullName = Array("/dev/null".utf8)

    init(_ value: ArraySlice<UInt8>) {
        let bytes = PathQuoting.unquoted(value.prefix { $0 != UInt8(ascii: "\t") })
        self = bytes == Self.devNullName ? .devNull : .path(bytes)
    }

    /// Whether git reads a plain diff's `value` as `/dev/null`: unquoted,
    /// and up to any space.
    static func isNull(_ value: ArraySlice<UInt8>) -> Bool {
        guard let trailer = value.dropping(prefix: devNullName) else { return false }
        return trailer.first.map { $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\t") } ?? true
    }
}
