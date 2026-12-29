/// A line that starts with `--- ` or `+++ `, if only without its colour
/// codes, and is either content of the file it's in or half of the pair that
/// starts a plain diff's next file. The two can read its codes differently.
struct SideLine: Sendable {
    /// The line as the file it's in reads it.
    var content: RawLine
    /// The line as it came, if that differs: a plain file keeps the codes in
    /// its path, even after a coloured file.
    var original: RawLine?
    /// Whether a code was removed before the end of the `--- ` or `+++ `,
    /// which makes the line's file coloured.
    var isColoured: Bool

    /// Gives the lines their own copies of their bytes: as slices, they
    /// keep the caller's whole chunk in memory.
    mutating func detach() {
        content.bytes = Array(content.bytes)[...]
        if let bytes = original?.bytes {
            original?.bytes = Array(bytes)[...]
        }
    }
}
