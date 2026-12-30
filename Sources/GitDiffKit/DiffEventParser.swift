/// Streaming parser that turns a diff into ``DiffEventConsumer`` events.
///
/// Feed it the diff in byte chunks of any size, split anywhere — even
/// inside a line or a UTF-8 character — and call `finalize()` once at the
/// end. The events are the same for any chunking. Working memory is
/// bounded by the line cap (``ParsingOptions/maximumLineLength``) and the
/// header bound (64 lines, 1 MiB), not by the size of the input.
///
/// ```swift
/// var parser = DiffEventParser(consumer: MyCollector())
/// while let chunk = readSomeBytes() { parser.consume(chunk) }
/// let collector = parser.finalize()
/// ```
///
/// It reads `git diff`/`git show` output with git's extended headers,
/// plain `diff -u`/`diff -ruN` output, and streams such as `git log -p` or
/// `git format-patch` mail, whose commit text arrives as unrecognized lines.
/// Line endings are `\n`; a `\r` before it is stripped and flagged, so CRLF
/// input parses like LF input, and a last line without `\n` is flagged by
/// `noNewlineAtEndOfInput()`.
///
/// Combined diffs of merges (`diff --cc`, `diff --combined`) are
/// recognized and skipped: each file gets `beginFile` (format `.combined`)
/// and `endFile`, but its hunks produce no events. For the lines a merge
/// changed, diff it against its first parent (`--diff-merges=first-parent`).
///
/// Coloured output (`--color`, or `color.ui=always`) parses as plain
/// output does. Git's colour codes (SGR escape sequences) are removed from
/// lines that start with one and from every line of a file whose `diff `
/// line starts or ends with one, or whose plain diff's `---` or `+++` line
/// starts with one, along with any codes the content holds, so a
/// coloured diff renders back plain. Commit text before the first file
/// keeps codes that don't start its lines, such as a `--stat` graph's.
///
/// Damaged input never traps or throws: the parser recovers locally or
/// abandons the damaged file, and reports either through `damage(_:)`.
public struct DiffEventParser<Consumer: DiffEventConsumer>: ByteLineConsumer {
    /// The consumer receiving the events.
    public var consumer: Consumer

    var carry: LineCarry
    /// The 1-based number of the line being processed.
    var lineNumber = 0
    /// The open header block, if any.
    var header: HeaderBlock?
    /// The open header block's lines, verbatim; reused across files.
    var rawHeader: [UInt8] = []
    var heldPair: HeldPair?
    var file: FileState = .none
    /// Whether the current file started at a `diff --git` line.
    var isInGitFile = false
    /// Where a `GIT binary patch` block is, while one is open.
    var binaryPatch: BinaryPatchPosition?
    var hunk = HunkState()
    var hunkGap = HunkGap.text
    /// Whether `git apply` rejects a hunk of the current file with lines
    /// on both sides (see `FileHeaderParser.isOneSided`).
    var isInOneSidedFile = false
    /// Whether the open file's first line, or either line of a plain
    /// diff's `---`/`+++` pair, held colour codes; or the hunk header right
    /// after that pair did, and the file before it was coloured.
    var isInColouredFile = false
    /// The number of the last line colour codes were removed from. Not a
    /// flag on each line: a wider `RawLine` slows every plain line.
    var lastLineWithColourCodes = 0
    /// Whether the input ended with colour codes alone after its last
    /// newline, which are dropped, so it ends at that newline.
    var endsWithColourCodesAlone = false

    /// Creates a parser that sends its events to `consumer`.
    public init(consumer: Consumer, options: ParsingOptions = .init()) {
        self.consumer = consumer
        carry = LineCarry(maximumLength: options.maximumLineLength)
    }

    // MARK: Input

    /// Feeds the next chunk of the diff; it may end mid-line.
    public mutating func consume(_ chunk: ArraySlice<UInt8>) {
        let lastLine = lineNumber
        consumeChunk(chunk)
        // Lines held back outlive the chunk. Without a new line they're
        // copies already, and copying them for each byte would add up.
        if lineNumber != lastLine {
            heldPair?.oldSide.detach()
            heldPair?.newSide?.detach()
        }
    }

    /// Feeds the next chunk of the diff; it may end mid-line.
    public mutating func consume(_ chunk: [UInt8]) {
        consume(chunk[...])
    }

    /// Feeds the next chunk of the diff as UTF-8 text; it may end mid-line.
    public mutating func consume(_ text: String) {
        consume(Array(text.utf8)[...])
    }

    /// Flushes an unterminated final line, ends the open hunk and file, and
    /// returns the consumer.
    public mutating func finalize() -> Consumer {
        let endsMidLine = carry.isPending
        flushPartialLine()
        // A loop: a pair that ends a combined hunk is held again outside it.
        while let pair = heldPair.take() {
            release(pair)
        }
        // Damage found from here on is reported one past the last line.
        lineNumber += 1
        if hunk.isOpen {
            endHunkCutShort()
        }
        endFile()
        lineNumber -= 1
        if endsMidLine, !endsWithColourCodesAlone {
            consumer.noNewlineAtEndOfInput()
        }
        return consumer
    }

    // MARK: Lines

    mutating func processLine(_ line: RawLine) {
        lineNumber += 1
        // Inline, so a plain line pays a compare and no copy.
        if line.bytes.first == DiffSyntax.escape || isInColouredFile {
            dispatchWithoutColour(line)
        } else {
            dispatch(line)
        }
    }

    mutating func dispatch(_ line: RawLine) {
        if hunk.isOpen {
            if hunk.isCombined {
                processCombinedHunkLine(line)
            } else {
                processHunkLine(line)
            }
        } else {
            processOutsideHunk(line)
        }
    }

    /// A line between hunks: a header, a hunk header, or something the
    /// parser passes on unrecognized.
    mutating func processOutsideHunk(_ line: RawLine) {
        if heldPair != nil {
            return settleHeldPair(before: line, asItCame: line)
        }
        let bytes = line.bytes
        if bytes.starts(with: DiffSyntax.diffPrefix) {
            return startFile(diffLine: line)
        }
        let isOldSide = bytes.starts(with: DiffSyntax.oldSidePrefix)
        if isOldSide, isInCombinedFile {
            // Before its header takes the line: a plain file can follow a
            // `diff --cc` line directly.
            heldPair = HeldPair(oldSide: line)
            return
        }
        if continueHeader(line) || continueBinaryPatch(line) {
            return
        }
        if case .skippingCombined = file {
            return
        }
        if isOldSide, hunkGap != .rejectedHunk {
            heldPair = HeldPair(oldSide: line)
        } else if bytes.starts(with: DiffSyntax.hunkPrefix) {
            beginHunk(line)
        } else if bytes.starts(with: DiffSyntax.noNewlinePrefix), takeNoNewlineMarker(line) {
            return
        } else if file.hasBegun, bytes.starts(with: DiffSyntax.noNewlinePrefix) {
            // A duplicate, or one before the first hunk. Outside a file,
            // such a line is text, as in a format-patch commit message.
            report(.misplacedNoNewlineMarker)
            hunkGap = .text
        } else {
            unrecognized(line)
        }
    }

    mutating func unrecognized(_ line: RawLine) {
        let bytes = line.bytes
        if hunkGap == .empty || hunkGap == .leftovers {
            // An empty line can be a context line whose space was stripped.
            let isLeftover = bytes.first.map(DiffSyntax.isLineMarker) ?? (hunkGap == .leftovers)
            hunkGap = isLeftover ? .leftovers : .text
        }
        guard !file.dropsLines else { return }
        consumer.unrecognizedLine(bytes.span, endsWithCarriageReturn: line.endsWithCarriageReturn)
    }

    /// Reports damage at the current line, against `header` or else the
    /// current file; an abandoned file reports nothing more.
    mutating func report(_ reason: DamageReport.Reason, file header: FileHeader? = nil) {
        guard !file.dropsLines else { return }
        consumer.damage(DamageReport(reason: reason, lineNumber: lineNumber, file: header ?? file.header))
    }

    /// Delivers an open header block and ends the current file.
    mutating func endFile() {
        if let block = header {
            header = nil
            deliverHeader(block, isBinary: false, endingAt: nil)
        }
        if let position = binaryPatch {
            binaryPatch = nil
            if position != .betweenParts {
                report(.malformedBinaryPatch)
            }
        }
        if file.hasBegun {
            consumer.endFile()
        }
        file = .none
    }
}

extension DiffEventParser: Sendable where Consumer: Sendable {}
