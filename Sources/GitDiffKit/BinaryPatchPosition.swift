/// Where a `GIT binary patch` block is: a forward part, then optionally a
/// reverse one, each `literal`/`delta` + base85 lines + a blank line.
enum BinaryPatchPosition: Sendable, Equatable {
    case expectingFirstPart
    case inPart
    case betweenParts
}
