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

    func testSpinesPackIntoShelfRowsInOrderWithoutOverflowing() {
        let cd = SpineMetrics.size(for: .cd).width
        let widths = Array(repeating: cd, count: 10)
        let fit = cd * 4 + SpineMetrics.spacing * 3
        let rows = SpineMetrics.rows(widths: widths, available: fit)
        XCTAssertEqual(rows, [0..<4, 4..<8, 8..<10])
        XCTAssertEqual(SpineMetrics.rows(widths: [], available: 100), [])
        // A spine wider than the shelf still gets a row of its own.
        XCTAssertEqual(SpineMetrics.rows(widths: [50, 50], available: 20), [0..<1, 1..<2])
        XCTAssertLessThan(SpineMetrics.size(for: .vinyl).width, cd)
        XCTAssertGreaterThan(SpineMetrics.size(for: .vinyl).height, SpineMetrics.size(for: .cd).height)
        XCTAssertLessThan(SpineMetrics.size(for: .cassette).height, SpineMetrics.size(for: .cd).height)
    }

    func testSpineSizeScalesAndStaysWithinRange() {
        let normal = SpineMetrics.size(for: .cd)
        let big = SpineMetrics.size(for: .cd, scale: 2)
        XCTAssertEqual(big.width, normal.width * 2, accuracy: 1)
        XCTAssertEqual(big.height, normal.height * 2, accuracy: 1)
        XCTAssertEqual(SpineMetrics.clampScale(10), SpineMetrics.scaleRange.upperBound)
        XCTAssertEqual(SpineMetrics.clampScale(0), SpineMetrics.scaleRange.lowerBound)
        XCTAssertEqual(SpineMetrics.size(for: .vinyl, scale: 99), SpineMetrics.size(for: .vinyl, scale: SpineMetrics.scaleRange.upperBound))
    }

    func testSpinesUseRealProportionsAndAScanKeepsItsOwn() {
        let cd = SpineMetrics.size(for: .cd)
        XCTAssertEqual(cd.height / cd.width, 125 / 10.4, accuracy: 0.3, "a jewel case spine is about 1 : 12")
        let scanned = SpineMetrics.size(for: .cd, aspect: 13)
        XCTAssertEqual(scanned.width, cd.width)
        XCTAssertEqual(scanned.height, (cd.width * 13).rounded())
        // An odd scan can't make a spine absurdly short or tall.
        XCTAssertEqual(SpineMetrics.size(for: .cd, aspect: 1).height, (cd.height * 0.6).rounded())
        XCTAssertEqual(SpineMetrics.size(for: .cd, aspect: 100).height, (cd.height * 1.5).rounded())
    }
}
