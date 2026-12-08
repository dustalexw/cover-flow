import XCTest
import AppKit
@testable import CoverFlow

final class SpinesLetteringLogoTests: XCTestCase {
    func testSpinesAreFoundInTheArchiveAndTheAudioDB() throws {
        let index = """
        {"images":[
         {"types":["Front"],"front":true,"image":"http://coverartarchive.org/release/r/1.jpg","thumbnails":{}},
         {"types":["Spine"],"image":"http://coverartarchive.org/release/r/2.jpg","thumbnails":{"250":"http://coverartarchive.org/release/r/2-250.jpg"},"comment":"spine"},
         {"types":["Back","Spine"],"back":true,"image":"http://coverartarchive.org/release/r/3.jpg"}]}
        """
        let archive = try MusicLookupClient.parseCoverCandidates(Data(index.utf8), note: "1997 · GB")
        // A back scan that includes the spine stays a back.
        XCTAssertEqual(archive.map(\.kind), [.front, .spine, .back])
        XCTAssertEqual(archive[1].note, "1997 · GB · spine")
        XCTAssertNil(archive[1].disc)

        let audioDB = """
        {"album":[{"strAlbumThumb":"https://r2.theaudiodb.com/a/front.jpg","strAlbumSpine":"https://r2.theaudiodb.com/a/spine.jpg"}]}
        """
        let adb = try MusicLookupClient.parseAudioDBCandidates(Data(audioDB.utf8))
        XCTAssertEqual(adb.map(\.kind), [.front, .spine])

        let picks = MusicLookupClient.defaultChoices(archive + adb)
        XCTAssertEqual(picks.spine?.source, .coverArtArchive)
        XCTAssertNil(MusicLookupClient.defaultChoices(Array(archive.prefix(1))).spine)
    }

    func testBackCoversAreOfferedAsSpinesToCropFromTheRightEdge() throws {
        let back = ArtCandidate(kind: .back, disc: nil, url: URL(string: "https://i.discogs.com/a.jpg#back")!,
                                previewURL: nil, source: .discogs, note: "1997 · GB")
        let spine = try XCTUnwrap(back.asSpineFromBack)
        XCTAssertEqual(spine.kind, .spine)
        XCTAssertTrue(spine.fromBack)
        XCTAssertEqual(spine.url.fragment, "spine")
        XCTAssertNotEqual(spine.url, back.url)
        XCTAssertNil(spine.asSpineFromBack)
        // Never picked for you: the crop needs a look.
        XCTAssertNil(MusicLookupClient.defaultChoices([spine]).spine)

        // A 400 × 100 image, red on the right-hand 5.5%.
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 400, height: 100).fill()
        NSColor.red.setFill(); NSRect(x: 378, y: 0, width: 22, height: 100).fill()
        NSGraphicsContext.restoreGraphicsState()
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let strip = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(ArtCandidate.crop(png, to: ArtCandidate.defaultSpineCrop))))
        XCTAssertEqual(strip.pixelsWide, 22, accuracy: 1)
        XCTAssertEqual(strip.pixelsHigh, 100)
        XCTAssertGreaterThan(strip.colorAt(x: 10, y: 50)?.redComponent ?? 0, 0.9)
        XCTAssertLessThan(strip.colorAt(x: 10, y: 50)?.greenComponent ?? 1, 0.2)
    }

    func testSpineScansAreStretchedOnlySoFar() {
        let slot = CGSize(width: 17, height: 204)
        // Close to a CD spine's shape: fills the slot.
        XCTAssertEqual(SpineScanView.fit(upright: CGSize(width: 100, height: 1100), in: slot), slot)
        // Much wider (a spine with part of the back): full width, shorter, edge colour above and below.
        let wide = SpineScanView.fit(upright: CGSize(width: 100, height: 400), in: slot)
        XCTAssertEqual(wide.width, 17)
        XCTAssertEqual(wide.height, 17 / (0.25 / SpineScanView.maxDistortion), accuracy: 0.01)
        XCTAssertLessThan(wide.height, 204)
        // Much longer and thinner: full height, narrower.
        let thin = SpineScanView.fit(upright: CGSize(width: 10, height: 1000), in: slot)
        XCTAssertEqual(thin.height, 204)
        XCTAssertLessThan(thin.width, 17)
    }

    func testSpinesAreKeptPerMediaAndOlderLibrariesStillRead() throws {
        var album = Album(id: UUID(), groupKey: "k", title: "T", artist: "A", year: nil, genre: nil, trackIDs: [],
                          artworkFile: nil, artworkPixelWidth: nil, artworkPixelHeight: nil, artworkVersion: 0,
                          tintHex: nil, dateAdded: Date(), lastPlayed: nil, isDemo: false, missingMetadata: false, userEdited: false)
        XCTAssertNil(album.spineImage(for: .cd))
        album.spineImages = [AlbumImage(kind: .spine, file: "cd", disc: nil, pixelWidth: 40, pixelHeight: 1200, format: .cd),
                             AlbumImage(kind: .spine, file: "lp", disc: nil, pixelWidth: 1200, pixelHeight: 20, format: .vinyl)]
        XCTAssertEqual(album.spineImage(for: .cd)?.file, "cd")
        XCTAssertEqual(album.spineImage(for: .auto)?.file, "cd")
        XCTAssertEqual(album.spineImage(for: .vinyl)?.file, "lp")
        XCTAssertNil(album.spineImage(for: .cassette))

        album.artistLogo = AlbumImage(kind: .logo, file: "logo", disc: nil, pixelWidth: 800, pixelHeight: 310)
        album.lettering = CoverLettering(artworkVersion: 0, title: LetteringFont(fontName: "Futura-Bold", displayName: "Futura Bold",
                                                                                 uppercase: true, similarity: 0.8, coverText: "T"), artist: nil)
        XCTAssertEqual(album.shownArtistLogo?.file, "logo")
        album.hidesArtistLogo = true
        XCTAssertNil(album.shownArtistLogo)

        let decoded = try JSONDecoder().decode(Album.self, from: JSONEncoder().encode(album))
        XCTAssertEqual(decoded.spineImages, album.spineImages)
        XCTAssertEqual(decoded.artistLogo, album.artistLogo)
        XCTAssertEqual(decoded.hidesArtistLogo, true)
        XCTAssertEqual(decoded.lettering, album.lettering)
        // Spines, logos and lettering live under keys of their own, so the lists older
        // versions read are untouched.
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(album)) as? [String: Any])
        XCTAssertNil(object["extraImages"])
        XCTAssertNil(object["formatImages"])
    }

    func testCoverTextIsMatchedToTitleAndArtist() {
        let c = CoverLetteringMatcher.comparable
        XCTAssertEqual(CoverLetteringMatcher.textSimilarity(c("THE MAN DON’T GIVE A F***"), c("The Man Don't Give A F***")), 1)
        // A title broken over two lines still finds its first line.
        XCTAssertGreaterThanOrEqual(CoverLetteringMatcher.textSimilarity(c("The Man Don't"), c("The Man Don't Give A F***")), 0.6)
        // "ARTIST — TITLE" on one line.
        XCTAssertGreaterThanOrEqual(CoverLetteringMatcher.textSimilarity(c("SUPER FURRY ANIMALS · RADIATOR"), c("Super Furry Animals")), 0.6)
        XCTAssertLessThan(CoverLetteringMatcher.textSimilarity(c("Parental Advisory"), c("Radiator")), 0.6)
        XCTAssertEqual(CoverLetteringMatcher.levenshtein(Array("kitten"), Array("sitting")), 3)
    }

    func testLetteringIsMatchedToTheFontItWasSetIn() throws {
        // Lettering set in a candidate font is matched back to that font.
        for name in ["Futura-CondensedExtraBold", "Didot-Bold", "SnellRoundhand-Black", "AmericanTypewriter"] {
            guard let rendered = CoverLetteringMatcher.renderMask("Radiator", fontName: name),
                  let target = CoverLetteringMatcher.shape(rendered) else { continue }   // not installed
            var best: (String, Double)?
            for other in CoverLetteringMatcher.candidateNames {
                guard let mask = CoverLetteringMatcher.renderMask("Radiator", fontName: other),
                      let shape = CoverLetteringMatcher.shape(mask) else { continue }
                let score = CoverLetteringMatcher.similarity(target, shape)
                if score > (best?.1 ?? -.infinity) { best = (other, score) }
            }
            XCTAssertEqual(best?.0, name)
            XCTAssertGreaterThan(best?.1 ?? 0, CoverLetteringMatcher.minimumSimilarity)
        }
        XCTAssertNil(CoverLetteringMatcher.renderMask("x", fontName: "No-Such-Font-Anywhere"))
    }

    func testDarkOnLightAndLightOnDarkGiveTheSameInk() throws {
        let image = try XCTUnwrap(lettering(ink: .black, paper: .white))
        let inverted = try XCTUnwrap(lettering(ink: .white, paper: .systemRed))
        let a = try XCTUnwrap(CoverLetteringMatcher.inkMask(image).flatMap(CoverLetteringMatcher.shape))
        let b = try XCTUnwrap(CoverLetteringMatcher.inkMask(inverted).flatMap(CoverLetteringMatcher.shape))
        XCTAssertGreaterThan(CoverLetteringMatcher.similarity(a, b), 0.8)
        XCTAssertLessThan(a.density, 0.6)
    }

    func testTitleLetteringIsCutOutWithATransparentBackground() throws {
        let image = try XCTUnwrap(lettering(ink: .systemYellow, paper: .black))
        let png = try XCTUnwrap(CoverLetteringMatcher.cutOut(image))
        let logo = try XCTUnwrap(NSBitmapImageRep(data: png))
        // Cropped to the lettering, with clear corners and solid yellow-ish ink inside.
        XCTAssertLessThan(logo.pixelsWide, 420)
        XCTAssertLessThan(logo.pixelsHigh, 90)
        XCTAssertEqual(logo.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0, accuracy: 0.05)
        var solid = 0
        for x in 0..<logo.pixelsWide { for y in 0..<logo.pixelsHigh where (logo.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.9 { solid += 1 } }
        XCTAssertGreaterThan(solid, 200)
        // Nothing to cut from a blank image.
        XCTAssertNil(CoverLetteringMatcher.cutOut(try XCTUnwrap(lettering(ink: .black, paper: .black))))
    }

    func testArtistLogosAreParsed() throws {
        let adb = """
        {"artists":[{"strArtist":"Someone Else","strArtistLogo":"https://r2.theaudiodb.com/x.png"},
                    {"strArtist":"Super Furry Animals","strArtistLogo":"https://r2.theaudiodb.com/images/media/artist/logo/sfa.png",
                     "strMusicBrainzID":"A1B2C3D4-0000-0000-0000-000000000000"}]}
        """
        let found = try MusicLookupClient.parseAudioDBArtistLogos(Data(adb.utf8), artist: "SUPER FURRY ANIMALS")
        XCTAssertEqual(found.logos.map(\.url.lastPathComponent), ["sfa.png"])
        XCTAssertEqual(found.musicBrainzID, "a1b2c3d4-0000-0000-0000-000000000000")
        XCTAssertTrue(try MusicLookupClient.parseAudioDBArtistLogos(Data(#"{"artists":null}"#.utf8), artist: "x").logos.isEmpty)

        let fanart = """
        {"musiclogo":[{"url":"https://assets.fanart.tv/fanart/music/a/musiclogo/1.png","likes":"9"}],
         "hdmusiclogo":[{"url":"https://assets.fanart.tv/fanart/music/a/hdmusiclogo/2.png","likes":"1"},
                        {"url":"https://assets.fanart.tv/fanart/music/a/hdmusiclogo/3.png","likes":"4"},
                        {"url":"https://evil.example.com/4.png","likes":"99"}]}
        """
        let logos = try MusicLookupClient.parseFanartArtistLogos(Data(fanart.utf8))
        XCTAssertEqual(logos.map(\.url.lastPathComponent), ["3.png", "2.png", "1.png"])
        XCTAssertEqual(logos[0].previewURL?.absoluteString, "https://assets.fanart.tv/preview/music/a/hdmusiclogo/3.png")
    }

    /// "RADIATOR" drawn in Helvetica Bold.
    private func lettering(ink: NSColor, paper: NSColor) -> CGImage? {
        let size = NSSize(width: 420, height: 90)
        let image = NSImage(size: size)
        image.lockFocus()
        paper.setFill()
        NSRect(origin: .zero, size: size).fill()
        let font = NSFont(name: "Helvetica-Bold", size: 56) ?? .boldSystemFont(ofSize: 56)
        NSAttributedString(string: "RADIATOR", attributes: [.font: font, .foregroundColor: ink]).draw(at: NSPoint(x: 20, y: 14))
        image.unlockFocus()
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
