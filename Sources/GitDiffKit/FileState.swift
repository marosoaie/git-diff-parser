/// What the parser does with the current file's lines.
enum FileState: Sendable {
    /// No file yet, or the last one ended.
    case none
    /// `beginFile` was sent; hunks produce events.
    case open(FileHeader)
    /// A combined diff's file: `beginFile` was sent, and hunks are counted
    /// against each parent's budget without events.
    case combined(FileHeader, parents: Int)
    /// A damaged file: hunks are counted, so their content can't start a
    /// file, and every line is dropped until the next file starts.
    case abandoned
    /// A damaged combined file (too many parents, or a header over its
    /// bounds), whose hunks aren't counted: every line is dropped until the
    /// next file starts.
    case skippingCombined

    var header: FileHeader? {
        switch self {
        case .open(let header), .combined(let header, _): header
        case .none, .abandoned, .skippingCombined: nil
        }
    }

    /// Whether `beginFile` was sent, so `endFile` is owed.
    var hasBegun: Bool { header != nil }

    var isCombined: Bool {
        switch self {
        case .combined, .skippingCombined: true
        case .none, .open, .abandoned: false
        }
    }

    var dropsLines: Bool {
        switch self {
        case .abandoned, .skippingCombined: true
        case .none, .open, .combined: false
        }
    }
}
