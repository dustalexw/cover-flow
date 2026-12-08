import AppKit
import XCTest
@testable import CoverFlow

final class CoverFlowThemeTests: XCTestCase {
    func testEveryFixedThemeKeepsTextReadableAgainstBothEndsOfItsBackground() {
        for theme in CoverFlowTheme.allCases {
            guard let colors = CoverFlowThemeColors.fixed(theme) else {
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
        let grouped = CoverFlowTheme.Kind.allCases.flatMap { CoverFlowTheme.themes($0) }
        XCTAssertEqual(Set(grouped), Set(CoverFlowTheme.allCases))
        XCTAssertEqual(CoverFlowTheme.themes(.collection), [.sleek, .minimal, .realistic])
        var seen = Set<CoverFlowTheme>()
        var theme = CoverFlowTheme.standard
        for _ in CoverFlowTheme.allCases { seen.insert(theme); theme = theme.next }
        XCTAssertEqual(seen.count, CoverFlowTheme.allCases.count)
        XCTAssertEqual(theme, .standard)
        XCTAssertTrue(CoverFlowTheme.realistic.hasShelf)
        XCTAssertFalse(CoverFlowTheme.ocean.hasShelf)
        XCTAssertEqual(CoverFlowTheme.standard.reflection, 1)
        XCTAssertGreaterThan(CoverFlowTheme.sleek.reflection, 1)
        XCTAssertEqual(CoverFlowTheme.minimal.reflection, 0)
    }

    func testResponsiveColorsFollowTheCoverAndStayReadable() {
        let dark = CoverFlowThemeColors.responsive(AlbumDetailPalette(background: ThemeRGB(0x1B2E5A),
                                                                      candidates: [ThemeRGB(0xF2B53A)]))
        XCTAssertEqual(dark.top, ThemeRGB(0x1B2E5A))
        XCTAssertEqual(dark.scheme, .dark)
        XCTAssertLessThan(dark.bottom.luminance, dark.top.luminance)
        XCTAssertGreaterThanOrEqual(dark.foreground.contrast(with: dark.top), 4.4)
        XCTAssertGreaterThan(dark.accent.r, dark.accent.b, "accent comes from the cover's yellow")

        let light = CoverFlowThemeColors.responsive(AlbumDetailPalette(background: ThemeRGB(0xF1E9D8)))
        XCTAssertEqual(light.scheme, .light)
        XCTAssertGreaterThanOrEqual(light.foreground.contrast(with: light.bottom), 4.4)
    }
}
