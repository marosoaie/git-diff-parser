/// A `--- ` line, and the `+++ ` line after it, held back until the line
/// after them shows whether they start a plain diff's file or belong to
/// the current one.
struct HeldPair: Sendable {
    var oldSide: RawLine
    var newSide: RawLine?
    /// Whether colour codes were removed from either line.
    var isColoured = false
}
