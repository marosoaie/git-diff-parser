extension DiffEventParser {
    /// Ends the current file and opens a header block at its `diff ` line.
    mutating func startFile(diffLine line: RawLine) {
        endFile()
        var line = line
        // With `color.diff.meta=normal`, a coloured `diff ` line's only
        // code is its closing reset, so it can arrive unstripped. Not a
        // scan for any code: that costs a plain diff about 4%.
        if !isInColouredFile, line.bytes.suffix(3).elementsEqual(DiffSyntax.colourReset) {
            line = removingColour(from: line)
        }
        isInColouredFile = lastLineWithColourCodes == lineNumber
        rawHeader.removeAll(keepingCapacity: true)
        header = HeaderBlock(parser: FileHeaderParser(diffLine: line.bytes))
        appendToHeader(line)
    }

    /// The current line as both the current file and the next one read it.
    /// `prefix` is what it starts with, to at least one of them.
    func sideLine(_ line: RawLine, prefix: [UInt8]) -> SideLine {
        guard let original = lineWithColourCodes else { return SideLine(content: line, isColoured: false) }
        return SideLine(content: line, original: original, isColoured: !original.bytes.starts(with: prefix))
    }

    /// The current line, `line`, as the second of the pair `oldSide` starts,
    /// if they are one. A code before either line makes both lose theirs, so
    /// only here is it clear that `oldSide` is a header line.
    func newSide(in line: RawLine, after oldSide: SideLine) -> SideLine? {
        // Rules out most lines after a deletion for the price of a compare.
        guard line.bytes.first == DiffSyntax.newSidePrefix.first else { return nil }
        let newSide = sideLine(line, prefix: DiffSyntax.newSidePrefix)
        let isColoured = oldSide.isColoured || newSide.isColoured
        guard
            Self.isLine(line, startingWith: DiffSyntax.newSidePrefix, ignoringColour: isColoured),
            Self.isLine(oldSide.content, startingWith: DiffSyntax.oldSidePrefix, ignoringColour: isColoured)
        else { return nil }
        return newSide
    }

    /// Whether `line` starts with `prefix`, or would without its colour codes.
    static func isLine(_ line: RawLine, startingWith prefix: [UInt8], ignoringColour: Bool) -> Bool {
        let bytes = line.bytes
        let start = bytes.startIndex
        // By index, since `zip` and slices cost more, on every deletion.
        let mismatch = prefix.indices.first { $0 >= bytes.count || bytes[start + $0] != prefix[$0] }
        guard let mismatch else { return true }
        // Only a code in the way is worth removing them all.
        return ignoringColour && mismatch < bytes.count && bytes[start + mismatch] == DiffSyntax.escape
            && removingColourCodes(from: bytes).starts(with: prefix)
    }

    /// Ends the current file and opens a plain diff's header block at its
    /// `---`/`+++` pair, whose second line is the current one.
    mutating func startPlainFile(oldSide: SideLine, newSide: SideLine) {
        endFile()
        isInColouredFile = oldSide.isColoured || newSide.isColoured
        rawHeader.removeAll(keepingCapacity: true)
        header = HeaderBlock(parser: FileHeaderParser())
        // The old side was read a line ago, so its damage belongs there.
        lineNumber -= 1
        _ = continueHeader(headerLine(oldSide))
        lineNumber += 1
        _ = continueHeader(headerLine(newSide))
    }

    /// `side` as the file it starts reads it: without codes if either line
    /// of the pair makes the file coloured, and as it came otherwise.
    private mutating func headerLine(_ side: SideLine) -> RawLine {
        isInColouredFile ? removingColour(from: side.content) : side.original ?? side.content
    }

    /// Feeds a line to the open header block. Returns whether the line was
    /// used up: a header line, or a binary marker, which ends the block.
    /// Any other line ends the block and is left to the caller.
    mutating func continueHeader(_ line: RawLine) -> Bool {
        guard let result = header?.parser.consume(line.bytes) else { return false }
        if result != .notHeader {
            if result == .valueIgnored, let block = header, !block.isAbandoned {
                report(.ignoredHeaderValue, file: block.parser.header(isBinary: false, parents: 0))
            }
            appendToHeader(line)
            return true
        }
        let isBinary = DiffSyntax.isBinaryMarker(line.bytes)
        if isBinary {
            appendToHeader(line)
        }
        guard let block = header else { return false }
        header = nil
        deliverHeader(block, isBinary: isBinary, endingAt: line)
        if isBinary, line.bytes.elementsEqual(DiffSyntax.binaryPatchMarker), file.hasBegun {
            binaryPatch = .expectingFirstPart
        }
        return isBinary
    }

    /// Buffers a header block line verbatim, abandoning the file once the
    /// block outgrows its bounds.
    private mutating func appendToHeader(_ line: RawLine) {
        guard let block = header, !block.isAbandoned else { return }
        let size = line.bytes.count + (line.endsWithCarriageReturn ? 1 : 0) + (line.isTerminated ? 1 : 0)
        guard
            !line.isTruncated,
            block.lineCount < DiffSyntax.maximumHeaderLines,
            rawHeader.count + size <= DiffSyntax.maximumHeaderBytes
        else {
            report(.headerTooLarge, file: block.parser.header(isBinary: false, parents: 0))
            header?.isAbandoned = true
            rawHeader.removeAll(keepingCapacity: true)
            return
        }
        header?.lineCount += 1
        rawHeader.append(contentsOf: line.bytes)
        if line.endsWithCarriageReturn {
            rawHeader.append(UInt8(ascii: "\r"))
        }
        if line.isTerminated {
            rawHeader.append(UInt8(ascii: "\n"))
        }
    }

    /// Opens the file a finished header block describes and sends
    /// `beginFile`; `line` is the line that ended the block, if any.
    mutating func deliverHeader(_ block: HeaderBlock, isBinary: Bool, endingAt line: RawLine?) {
        guard !block.isAbandoned else {
            // `.abandoned` counts hunks as `@@` ones, which a combined
            // file's `@@@` hunks aren't: their columns could fake a file.
            file = block.parser.isCombined ? .skippingToNextDiffLine : .abandoned
            return
        }
        let fileHeader: FileHeader
        if block.parser.isCombined {
            let parents = Self.parentCount(of: block.parser, endingAt: line)
            guard parents <= DiffSyntax.maximumParents else {
                report(.tooManyParents, file: block.parser.header(isBinary: isBinary, parents: parents))
                file = .skippingToNextDiffLine
                return
            }
            fileHeader = block.parser.header(isBinary: isBinary, parents: parents)
            file = .combined(fileHeader, parents: parents)
        } else {
            fileHeader = block.parser.header(isBinary: isBinary, parents: 0)
            file = .open(fileHeader)
        }
        let raw = rawHeader
        consumer.beginFile(fileHeader, rawHeader: raw.span)
    }

    /// A combined diff's parent count: one less than the `@` run of the
    /// hunk header that ends its header block, else what its `index` or
    /// `mode` line lists, else 2.
    private static func parentCount(of parser: FileHeaderParser, endingAt line: RawLine?) -> Int {
        // Counting stops past the cap, so a hostile run of `@` costs nothing.
        let atSigns = line?.bytes.prefix(DiffSyntax.maximumParents + 2).prefix { $0 == UInt8(ascii: "@") }.count ?? 0
        if atSigns >= 3 {
            return atSigns - 1
        }
        return parser.parentCountHint ?? 2
    }

    /// Feeds a line to an open `GIT binary patch` block. Returns false, and
    /// closes the block, for a line that doesn't belong to it.
    mutating func continueBinaryPatch(_ line: RawLine) -> Bool {
        guard let position = binaryPatch else { return false }
        let bytes = line.bytes
        let startsPart = bytes.starts(with: DiffSyntax.literalPrefix) || bytes.starts(with: DiffSyntax.deltaPrefix)
        switch position {
        case .expectingFirstPart where startsPart, .betweenParts where startsPart:
            binaryPatch = .inPart
        case .inPart where bytes.isEmpty:
            binaryPatch = .betweenParts
        case .inPart where bytes.first.map(DiffSyntax.isBase85LengthByte) == true:
            break
        default:
            binaryPatch = nil
            if position != .betweenParts {
                report(.malformedBinaryPatch)
            }
            return false
        }
        consumer.binaryPatchLine(bytes.span, endsWithCarriageReturn: line.endsWithCarriageReturn)
        return true
    }
}
