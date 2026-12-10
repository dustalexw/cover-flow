#if os(macOS)
import AppKit
#endif
import CoreText
import ImageIO
import SwiftUI
import Vision

/// Cover Lettering: finds the album's title and artist on its front cover (Vision text
/// recognition), then compares the shape of that lettering with the same words set in
/// each of a range of fonts that ship with macOS, and keeps the closest.
///
/// The comparison works on ink masks: each piece of lettering is cut out, turned into
/// black-and-white, cropped to its ink and squeezed onto a small grid. Fonts are scored
/// on how much their grid overlaps the cover's, how close their width-to-height ratio
/// is, and how heavy their strokes are.
enum CoverLetteringMatcher {
    /// Off by default: Cover Flow's own serif is used.
    static let defaultsKey = "coverFlow.coverLettering"

    /// Below this a font isn't close enough to stand in for the cover's lettering.
    static let minimumSimilarity = 0.4

    /// Fonts installed with macOS (iOS has many of them too), picked to cover the usual looks of record sleeves:
    /// grotesques, geometrics, condensed and heavy display faces, old-style, modern and
    /// slab serifs, typewriters, stencils, scripts and hand lettering. Any that aren't
    /// installed are skipped.
    static let candidateNames: [String] = [
        // Sans
        "HelveticaNeue-UltraLight", "HelveticaNeue-Light", "HelveticaNeue", "HelveticaNeue-Medium",
        "HelveticaNeue-Bold", "HelveticaNeue-CondensedBold", "HelveticaNeue-CondensedBlack",
        "Futura-Medium", "Futura-Bold", "Futura-CondensedMedium", "Futura-CondensedExtraBold",
        "AvenirNext-UltraLight", "AvenirNext-Regular", "AvenirNext-DemiBold", "AvenirNext-Heavy",
        "AvenirNextCondensed-Medium", "AvenirNextCondensed-Bold", "AvenirNextCondensed-Heavy",
        "GillSans-Light", "GillSans", "GillSans-SemiBold", "GillSans-Bold", "GillSans-UltraBold",
        "Optima-Regular", "Optima-Bold", "Optima-ExtraBlack",
        "DINAlternate-Bold", "DINCondensed-Bold", "Impact", "Arial-Black", "ArialNarrow-Bold",
        "TrebuchetMS", "TrebuchetMS-Bold", "Verdana", "Verdana-Bold", "Seravek-Light", "Seravek-Bold",
        "Skia-Regular", "PTSans-NarrowBold", "Avenir-Black",
        "Copperplate-Light", "Copperplate", "Copperplate-Bold",
        "Phosphate-Solid", "Phosphate-Inline", "Herculanum", "Silom", "Krungthep",
        // Serif
        "TimesNewRomanPSMT", "TimesNewRomanPS-BoldMT", "Georgia", "Georgia-Bold",
        "Baskerville", "Baskerville-SemiBold", "Baskerville-Bold",
        "Didot", "Didot-Bold", "BodoniSvtyTwoITCTT-Book", "BodoniSvtyTwoITCTT-Bold",
        "Palatino-Roman", "Palatino-Bold", "HoeflerText-Regular", "HoeflerText-Black",
        "BigCaslon-Medium", "Cochin", "Cochin-Bold", "IowanOldStyle-Roman", "IowanOldStyle-Black",
        "Charter-Roman", "Charter-Black", "Athelas-Regular", "Athelas-Bold",
        "Superclarendon-Regular", "Superclarendon-Black", "Rockwell-Regular", "Rockwell-Bold",
        "Rockwell-ExtraBold", "AmericanTypewriter-Light", "AmericanTypewriter", "AmericanTypewriter-Bold",
        "AmericanTypewriter-CondensedBold", "AcademyEngravedLetPlain", "Kefa-Regular",
        "PlantagenetCherokee", "Luminari-Regular", "Trattatello", "Papyrus",
        // Mono
        "Courier", "Courier-Bold", "CourierNewPS-BoldMT", "Menlo-Regular", "Menlo-Bold", "AndaleMono",
        // Script and hand lettering
        "SnellRoundhand", "SnellRoundhand-Black", "Zapfino", "BradleyHandITCTT-Bold",
        "SignPainter-HouseScript", "SavoyeLetPlain", "Apple-Chancery", "PartyLetPlain",
        "BrushScriptMT", "MarkerFelt-Wide", "ChalkboardSE-Bold", "Chalkduster", "Noteworthy-Bold",
    ]

    /// A piece of lettering reduced to what's compared.
    struct LetteringShape {
        /// log(width / height) of the inked area.
        let aspect: Double
        /// Ink coverage of each cell, gridWidth × gridHeight, row by row.
        let grid: [Float]
        /// Share of the inked area that is ink.
        let density: Double
    }

    static let gridWidth = 96, gridHeight = 24

    /// Line of text read off the cover.
    struct Line {
        let text: String
        /// Normalized, origin at the bottom left (Vision's).
        let box: CGRect
    }

    // MARK: Matching

    /// Matches the cover at `imageURL`. Never fails: a cover without usable lettering
    /// gives a result with no fonts, so it isn't read again until the artwork changes.
    static func match(imageURL: URL, title: String, artist: String, artworkVersion: Int) -> CoverLettering {
        var result = CoverLettering(artworkVersion: artworkVersion, title: nil, artist: nil)
        guard let image = loadImage(imageURL, maxPixels: 1400) else { return result }
        let lines = recognize(image).filter { line in
            // Vertical text (spines, credits up the side) isn't read the right way round.
            line.box.width * CGFloat(image.width) >= line.box.height * CGFloat(image.height)
        }
        guard !lines.isEmpty else { return result }

        let titleLine = bestLine(lines, for: title)
        let artistLine = bestLine(lines, for: artist)
        let titleFont = titleLine.flatMap { matchFont(image: image, line: $0) }
        let artistFont = artistLine.flatMap { matchFont(image: image, line: $0) }
        if titleFont != nil || artistFont != nil {
            // Title and artist are usually set alike; one stands in for the other.
            result.title = titleFont ?? artistFont
            result.artist = artistFont ?? titleFont
            return result
        }
        // Neither was found as written (a different spelling, a logo): the biggest
        // lettering on the cover is the look to follow.
        let biggest = lines
            .filter { $0.text.filter(\.isLetter).count >= 3 }
            .max { $0.box.height < $1.box.height }
        if let font = biggest.flatMap({ matchFont(image: image, line: $0) }) {
            result.title = font
            result.artist = font
        }
        return result
    }

    /// The cover line that best matches `wanted` (title or artist), if any is close.
    static func bestLine(_ lines: [Line], for wanted: String) -> Line? {
        let target = comparable(wanted)
        guard target.count >= 2 else { return nil }
        var best: (Line, Double)?
        for line in lines {
            let score = textSimilarity(comparable(line.text), target)
            if score >= 0.6, score > (best?.1 ?? 0) { best = (line, score) }
        }
        return best?.0
    }

    /// Letters and digits only, lowercased, so "The Man Don't…" and "THE MAN DON’T…" match.
    static func comparable(_ text: String) -> [Character] {
        Array(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// 1 for the same text; also high when a cover line is a large part of the wanted
    /// text (a title broken over two lines) or the wanted text sits inside the line
    /// ("ARTIST — TITLE").
    static func textSimilarity(_ a: [Character], _ b: [Character]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let distance = levenshtein(a, b)
        var score = 1 - Double(distance) / Double(max(a.count, b.count))
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        if short.count >= 4, String(long).contains(String(short)) {
            let share = Double(short.count) / Double(long.count)
            if share >= 0.4 { score = max(score, 0.6 + 0.4 * share) }
        }
        return score
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var row = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            row[0] = i
            for j in 1...b.count {
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&previous, &row)
        }
        return previous[b.count]
    }

    /// The closest font to one line of cover lettering, if it's close enough.
    static func matchFont(image: CGImage, line: Line) -> LetteringFont? {
        guard let crop = cropLine(image, line.box), let mask = inkMask(crop), let target = shape(mask) else { return nil }
        // Set in the cover's own capitals, so a mixed-case font isn't compared with caps.
        let letters = line.text.filter(\.isLetter)
        let uppercase = letters.count >= 2 && letters.allSatisfy { !$0.isLowercase }
        var best: (name: String, score: Double)?
        for name in candidateNames {
            guard let rendered = renderMask(line.text, fontName: name), let candidate = shape(rendered) else { continue }
            let score = similarity(target, candidate)
            if score > (best?.score ?? -.infinity) { best = (name, score) }
        }
        guard let best, best.score >= minimumSimilarity else { return nil }
        let display = (CTFontCopyDisplayName(CTFontCreateWithName(best.name as CFString, 12, nil)) as String)
        return LetteringFont(fontName: best.name, displayName: display, uppercase: uppercase,
                             similarity: min(1, max(0, best.score)), coverText: line.text)
    }

    /// Grid overlap, less the difference in proportions and in stroke weight.
    static func similarity(_ a: LetteringShape, _ b: LetteringShape) -> Double {
        var overlap: Float = 0, union: Float = 0
        for i in 0..<min(a.grid.count, b.grid.count) {
            overlap += min(a.grid[i], b.grid[i])
            union += max(a.grid[i], b.grid[i])
        }
        let iou = union > 0 ? Double(overlap / union) : 0
        return iou - 0.6 * abs(a.aspect - b.aspect) - 1.5 * abs(a.density - b.density)
    }

    // MARK: Reading the cover

    static func loadImage(_ url: URL, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func recognize(_ image: CGImage) -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.02
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return [] }
        return (request.results ?? []).compactMap { observation in
            guard let top = observation.topCandidates(1).first, top.confidence >= 0.3 else { return nil }
            let text = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 2 else { return nil }
            return Line(text: text, box: observation.boundingBox)
        }
    }

    /// The line's area of the cover with a little room around it.
    static func cropLine(_ image: CGImage, _ box: CGRect) -> CGImage? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        var rect = CGRect(x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h)
        rect = rect.insetBy(dx: -rect.height * 0.15, dy: -rect.height * 0.15).integral
            .intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard rect.width >= 8, rect.height >= 6 else { return nil }
        return image.cropping(to: rect)
    }

    /// Black-and-white pixels at a fixed height, true for ink.
    struct Mask {
        var width: Int
        var height: Int
        var ink: [Bool]
    }

    /// Grey levels split at Otsu's threshold; whichever side covers most of the edge is
    /// the background, so light-on-dark and dark-on-light lettering both work.
    static func inkMask(_ image: CGImage, height: Int = 64) -> Mask? {
        let scale = CGFloat(height) / CGFloat(max(1, image.height))
        let width = max(8, min(2048, Int((CGFloat(image.width) * scale).rounded())))
        guard let grey = greyPixels(width: width, height: height, draw: { context in
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }) else { return nil }
        let threshold = otsu(grey)
        var ink = grey.map { $0 > threshold }
        var edge = 0, edgeInk = 0
        for x in 0..<width { for y in [0, height - 1] { edge += 1; if ink[y * width + x] { edgeInk += 1 } } }
        for y in 0..<height { for x in [0, width - 1] { edge += 1; if ink[y * width + x] { edgeInk += 1 } } }
        if edgeInk * 2 > edge { ink = ink.map { !$0 } }
        return Mask(width: width, height: height, ink: ink)
    }

    static func otsu(_ pixels: [UInt8]) -> UInt8 {
        var histogram = [Int](repeating: 0, count: 256)
        for p in pixels { histogram[Int(p)] += 1 }
        let total = Double(pixels.count)
        let sumAll = histogram.enumerated().reduce(0.0) { $0 + Double($1.offset * $1.element) }
        var weightBack = 0.0, sumBack = 0.0, best = -1.0, threshold = 127
        for level in 0..<256 {
            weightBack += Double(histogram[level])
            guard weightBack > 0 else { continue }
            let weightFore = total - weightBack
            guard weightFore > 0 else { break }
            sumBack += Double(level * histogram[level])
            let meanBack = sumBack / weightBack, meanFore = (sumAll - sumBack) / weightFore
            let between = weightBack * weightFore * (meanBack - meanFore) * (meanBack - meanFore)
            if between > best { best = between; threshold = level }
        }
        return UInt8(threshold)
    }

    /// Draws into an 8-bit grey bitmap and returns its pixels, top row first.
    static func greyPixels(width: Int, height: Int, draw: (CGContext) -> Void) -> [UInt8]? {
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        guard let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height)
        // CGContext rows start at the top in memory.
        return Array(UnsafeBufferPointer(start: bytes, count: width * height))
    }

    /// The text set in a font, white on black, as an ink mask. Nil when the font isn't
    /// installed (Core Text would quietly substitute another).
    static func renderMask(_ text: String, fontName: String, size: CGFloat = 64) -> Mask? {
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        guard (CTFontCopyPostScriptName(font) as String) == fontName else { return nil }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let advance = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let pad = size * 0.5
        let width = Int((advance + pad * 2).rounded(.up)), height = Int((ascent + descent + pad * 2).rounded(.up))
        guard width > 0, width <= 8192, height > 0 else { return nil }
        guard let pixels = greyPixels(width: width, height: height, draw: { context in
            context.setFillColor(gray: 1, alpha: 1)
            context.textPosition = CGPoint(x: pad, y: pad + descent)
            CTLineDraw(line, context)
        }) else { return nil }
        return Mask(width: width, height: height, ink: pixels.map { $0 > 127 })
    }

    /// Crops a mask to its ink and reduces it to a LetteringShape.
    static func shape(_ mask: Mask) -> LetteringShape? {
        var minX = mask.width, maxX = -1, minY = mask.height, maxY = -1, count = 0
        for y in 0..<mask.height {
            for x in 0..<mask.width where mask.ink[y * mask.width + x] {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y); count += 1
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let w = maxX - minX + 1, h = maxY - minY + 1
        guard w >= 4, h >= 4 else { return nil }
        var grid = [Float](repeating: 0, count: gridWidth * gridHeight)
        var cells = [Float](repeating: 0, count: gridWidth * gridHeight)
        for y in minY...maxY {
            let gy = min(gridHeight - 1, (y - minY) * gridHeight / h)
            for x in minX...maxX {
                let gx = min(gridWidth - 1, (x - minX) * gridWidth / w)
                cells[gy * gridWidth + gx] += 1
                if mask.ink[y * mask.width + x] { grid[gy * gridWidth + gx] += 1 }
            }
        }
        for i in grid.indices where cells[i] > 0 { grid[i] /= cells[i] }
        return LetteringShape(aspect: log(Double(w) / Double(h)), grid: grid, density: Double(count) / Double(w * h))
    }
}

// MARK: - The title as a logo

extension CoverLetteringMatcher {
    /// The album title's lettering cut out of the front cover as a transparent PNG: the
    /// cover lines that read as the title (or part of it), ink in its own colours and the
    /// background taken away. Nil when the title can't be found on the cover.
    static func titleLogo(imageURL: URL, title: String) -> Data? {
        guard let image = loadImage(imageURL, maxPixels: 2400) else { return nil }
        let target = comparable(title)
        guard target.count >= 2 else { return nil }
        let parts = recognize(image).filter { line in
            line.box.width * CGFloat(image.width) >= line.box.height * CGFloat(image.height)
                && textSimilarity(comparable(line.text), target) >= 0.6
        }
        guard let first = parts.first else { return nil }
        let box = parts.dropFirst().reduce(first.box) { $0.union($1.box) }
        guard let crop = cropLine(image, box) else { return nil }
        return cutOut(crop)
    }

    /// Keeps the ink of a piece of lettering and makes the rest transparent. Edges fade
    /// with how close each pixel is to the ink's grey level, so they stay smooth.
    static func cutOut(_ image: CGImage) -> Data? {
        let width = image.width, height = image.height
        guard width >= 8, height >= 6, width * height <= 6_000_000 else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = rgba.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let count = width * height
        var grey = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            let r = Int(rgba[i * 4]), g = Int(rgba[i * 4 + 1]), b = Int(rgba[i * 4 + 2])
            grey[i] = UInt8((r * 299 + g * 587 + b * 114) / 1000)
        }
        let threshold = otsu(grey)
        var ink = grey.map { $0 > threshold }
        var edge = 0, edgeInk = 0
        for x in 0..<width { for y in [0, height - 1] { edge += 1; if ink[y * width + x] { edgeInk += 1 } } }
        for y in 0..<height { for x in [0, width - 1] { edge += 1; if ink[y * width + x] { edgeInk += 1 } } }
        if edgeInk * 2 > edge { ink = ink.map { !$0 } }

        // Mean grey and colour of the ink, and mean grey of the background.
        var inkGrey = 0.0, paperGrey = 0.0, inkCount = 0.0
        var inkR = 0.0, inkG = 0.0, inkB = 0.0
        for i in 0..<count {
            if ink[i] {
                inkGrey += Double(grey[i]); inkCount += 1
                inkR += Double(rgba[i * 4]); inkG += Double(rgba[i * 4 + 1]); inkB += Double(rgba[i * 4 + 2])
            } else {
                paperGrey += Double(grey[i])
            }
        }
        guard inkCount >= 20, inkCount < Double(count) else { return nil }
        inkGrey /= inkCount; paperGrey /= Double(count) - inkCount
        inkR /= inkCount; inkG /= inkCount; inkB /= inkCount
        let span = inkGrey - paperGrey
        guard abs(span) >= 12 else { return nil }

        var out = [UInt8](repeating: 0, count: count * 4)
        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let t = ((Double(grey[i]) - paperGrey) / span - 0.15) / 0.7
                let alpha = min(1, max(0, t))
                guard alpha > 0.02 else { continue }
                // Solid ink keeps its own colour; soft edges take the ink's average so
                // the background doesn't show as a halo.
                let r = alpha >= 0.98 ? Double(rgba[i * 4]) : inkR
                let g = alpha >= 0.98 ? Double(rgba[i * 4 + 1]) : inkG
                let b = alpha >= 0.98 ? Double(rgba[i * 4 + 2]) : inkB
                out[i * 4] = UInt8(min(255, r * alpha))
                out[i * 4 + 1] = UInt8(min(255, g * alpha))
                out[i * 4 + 2] = UInt8(min(255, b * alpha))
                out[i * 4 + 3] = UInt8(min(255, 255 * alpha))
                if alpha > 0.5 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
            }
        }
        guard maxX > minX, maxY > minY else { return nil }
        let pad = max(2, (maxY - minY) / 12)
        let bounds = CGRect(x: max(0, minX - pad), y: max(0, minY - pad),
                            width: min(width, maxX + pad + 1) - max(0, minX - pad),
                            height: min(height, maxY + pad + 1) - max(0, minY - pad))
        let data = NSMutableData()
        let made: Bool = out.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let whole = context.makeImage(),
                  // Rows are stored top first, as in the source image.
                  let logo = whole.cropping(to: bounds),
                  let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)
            else { return false }
            CGImageDestinationAddImage(destination, logo, nil)
            return CGImageDestinationFinalize(destination)
        }
        return made ? data as Data : nil
    }
}

// MARK: - Showing it

extension LetteringFont {
    /// The font at a size whose capitals stand as tall as Cover Flow's serif at `size`,
    /// so a condensed face and a script look equally big.
    func font(size: CGFloat) -> Font {
        let probe = CTFontCreateWithName(fontName as CFString, 100, nil)
        let capHeight = CTFontGetCapHeight(probe) / 100
        let scale = capHeight > 0.2 ? min(1.35, max(0.75, 0.69 / capHeight)) : 1
        return .custom(fontName, size: (size * scale).rounded())
    }

    func text(_ string: String) -> String { uppercase ? string.uppercased() : string }
}
