/// Byte patterns and bounds of diff syntax, shared by the parser's aspects
/// (a generic type can't hold static stored properties).
enum DiffSyntax {
    static let diffPrefix = Array("diff ".utf8)
    static let oldSidePrefix = Array("--- ".utf8)
    static let newSidePrefix = Array("+++ ".utf8)
    static let hunkPrefix = Array("@@".utf8)
    /// Starts every hunk header but a combined diff's. After a `---`/`+++`
    /// pair, `git apply` looks for no more than this.
    static let plainHunkPrefix = Array("@@ -".utf8)
    static let binaryFilesPrefix = Array("Binary files ".utf8)
    /// GNU diff's wording when it doesn't say "binary"; `git apply` takes it too.
    static let filesPrefix = Array("Files ".utf8)
    static let binaryPatchMarker = Array("GIT binary patch".utf8)
    static let literalPrefix = Array("literal ".utf8)
    static let deltaPrefix = Array("delta ".utf8)
    /// How `\ No newline at end of file` starts in every locale. `git apply`
    /// also rejects a marker under 12 bytes, newline included; the parser
    /// takes any.
    static let noNewlinePrefix = Array("\\ ".utf8)
    /// Starts git's colour codes.
    static let escape: UInt8 = 0x1B
    /// Ends every line git colours.
    static let colourReset = Array("\u{1B}[m".utf8)

    /// A header block past either bound abandons its file. Fixed rather
    /// than tied to the line cap, which a caller may raise to 64 MiB.
    static let maximumHeaderLines = 64
    static let maximumHeaderBytes = 1 << 20

    /// Combined diffs against more parents abandon the file; git's own
    /// octopus merges stay far below it.
    static let maximumParents = 64

    /// A line that ends a header block and belongs to it: the file is binary.
    static func isBinaryMarker(_ line: ArraySlice<UInt8>) -> Bool {
        line.elementsEqual(binaryPatchMarker) || line.starts(with: binaryFilesPrefix) || line.starts(with: filesPrefix)
    }

    /// Whether a hunk's line can start with `byte`, its marker.
    static func isLineMarker(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: " ") || byte == UInt8(ascii: "+") || byte == UInt8(ascii: "-")
    }

    /// The first byte of a base85 line encodes its length as `A`–`Z` (1–26)
    /// or `a`–`z` (27–52).
    static func isBase85LengthByte(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
    }
}
