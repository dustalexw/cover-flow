import AppKit
import XCTest
@testable import CoverFlow

final class AlbumViewThemeTests: XCTestCase {
    private func album(_ title: String, artist: String, year: Int? = nil) -> Album {
        Album(id: UUID(), groupKey: title, title: title, artist: artist, year: year, genre: nil,
              trackIDs: [], artworkFile: nil, artworkPixelWidth: nil, artworkPixelHeight: nil, artworkVersion: 0,
              tintHex: nil, dateAdded: Date(), lastPlayed: nil, isDemo: false, missingMetadata: false, userEdited: false)
    }

    func testEveryFixedThemeKeepsTextReadableAgainstBothEndsOfItsBackground() {
        for theme in AlbumViewTheme.allCases {
            guard let colors = AlbumViewThemeColors.fixed(theme) else {
                XCTAssertTrue(theme == .standard || theme == .responsive, "\(theme) has no colors")
                continue
            }
            for end in [colors.top, colors.bottom] {
                XCTAssertGreaterThanOrEqual(colors.foreground.contrast(with: end), 4.4, "\(theme) text")
                XCTAssertGreaterThanOrEqual(colors.accent.contrast(with: end), 2.9, "\(theme) accent")
            }
            XCTAssertGreaterThanOrEqual(colors.onAccent.contrast(with: colors.accent), 4.4, "\(theme) text on accent")
        }
    }

    func testThemeGroupsCoverEveryThemeAndCyclingVisitsThemAll() {
        let grouped = AlbumViewTheme.Kind.allCases.flatMap { AlbumViewTheme.themes($0) }
        XCTAssertEqual(Set(grouped), Set(AlbumViewTheme.allCases))
        XCTAssertEqual(AlbumViewTheme.themes(.collection), [.sleek, .minimal, .realistic])
        var seen = Set<AlbumViewTheme>()
        var theme = AlbumViewTheme.standard
        for _ in AlbumViewTheme.allCases { seen.insert(theme); theme = theme.next }
        XCTAssertEqual(seen.count, AlbumViewTheme.allCases.count)
        XCTAssertEqual(theme, .standard)
        XCTAssertTrue(AlbumViewTheme.realistic.showsPhysicalMedia)
        XCTAssertFalse(AlbumViewTheme.ocean.showsPhysicalMedia)
        XCTAssertFalse(AlbumViewTheme.sleek.allowsImmersiveScene)
        XCTAssertTrue(AlbumViewTheme.responsive.allowsImmersiveScene)
    }

    func testResponsiveColorsFollowTheCoverAndStayReadable() {
        let dark = AlbumViewThemeColors.responsive(AlbumDetailPalette(background: ThemeRGB(0x1B2E5A),
                                                                      candidates: [ThemeRGB(0xF2B53A)]))
        XCTAssertEqual(dark.top, ThemeRGB(0x1B2E5A))
        XCTAssertEqual(dark.scheme, .dark)
        XCTAssertLessThan(dark.bottom.luminance, dark.top.luminance)
        XCTAssertGreaterThanOrEqual(dark.foreground.contrast(with: dark.top), 4.4)
        XCTAssertGreaterThan(dark.accent.r, dark.accent.b, "accent comes from the cover's yellow")

        let light = AlbumViewThemeColors.responsive(AlbumDetailPalette(background: ThemeRGB(0xF1E9D8)))
        XCTAssertEqual(light.scheme, .light)
        XCTAssertGreaterThanOrEqual(light.foreground.contrast(with: light.bottom), 4.4)
    }

    func testShelfNeighborsAreAlphabeticalByArtistThenYear() {
        let a = album("Selected Ambient Works", artist: "Aphex Twin", year: 1992)
        let b = album("Music Has the Right", artist: "Boards of Canada", year: 1998)
        let c = album("Geogaddi", artist: "Boards of Canada", year: 2002)
        let d = album("Kid A", artist: "Radiohead", year: 2000)
        let e = album("Endtroducing", artist: "DJ Shadow", year: 1996)
        let library = [d, c, a, e, b]

        let around = AlbumShelfSpines.neighbors(of: c.id, in: library, before: 2, after: 2)
        XCTAssertEqual(around.before.map(\.id), [a.id, b.id])
        XCTAssertEqual(around.after.map(\.id), [e.id, d.id])

        let edge = AlbumShelfSpines.neighbors(of: a.id, in: library, before: 3, after: 1)
        XCTAssertTrue(edge.before.isEmpty)
        XCTAssertEqual(edge.after.map(\.id), [b.id])
        XCTAssertTrue(AlbumShelfSpines.neighbors(of: UUID(), in: library, before: 2, after: 2).after.isEmpty)
    }

    func testRecordStageLeavesRoomForTheRecordToSlideOut() {
        let room = CGSize(width: 900, height: 500)
        let vinyl = AlbumViewMediaStage.fittedSize(.vinyl, in: room, theme: .realistic)
        XCTAssertLessThanOrEqual(vinyl * (1 + AlbumViewMediaStage.overhang(.vinyl)), room.width + 1)
        XCTAssertLessThanOrEqual(vinyl, room.height)
        let sleek = AlbumViewMediaStage.fittedSize(.cd, in: room, theme: .sleek)
        XCTAssertLessThanOrEqual(sleek * 1.22, room.height + 1, "sleek leaves room for the reflection")
    }
}
