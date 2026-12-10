import CoreGraphics
import Foundation

/// Spine proportions and row packing.
enum SpineMetrics {
    static let spacing: CGFloat = 1.5
    static let margin: CGFloat = 24
    /// How far a hovered spine is drawn forward (up), kept clear above each row.
    static let pullOut: CGFloat = 10
    static let shelfClearance: CGFloat = 34
    static let scaleKey = "spines.scale"
    static let scaleRange: ClosedRange<Double> = 0.5...2.5
    static let scaleStep = 0.15

    static func clampScale(_ value: Double) -> Double { value.clamped(scaleRange.lowerBound, scaleRange.upperBound) }

    /// Real proportions: a CD jewel case spine is 10.4 × 125 mm (1 : 12), a cassette case's
    /// 17 × 109 mm; an LP jacket's 3 × 315 mm is widened so its lettering stays readable.
    /// A scanned spine keeps its own proportions (`aspect` is its height over width, within
    /// reason), so the whole scan shows instead of being cropped to fit.
    static func size(for media: PhysicalMedia, scale: Double = 1, aspect: CGFloat? = nil) -> CGSize {
        let s = CGFloat(clampScale(scale))
        let base: CGSize
        switch media {
        case .vinyl: base = CGSize(width: 13, height: 250)
        case .cassette: base = CGSize(width: 22, height: 141)
        default: base = CGSize(width: 17, height: 204)
        }
        var height = base.height
        if let aspect, aspect.isFinite, aspect > 0 {
            height = (base.width * aspect).clamped(base.height * 0.6, base.height * 1.5)
        }
        return CGSize(width: (base.width * s).rounded(), height: (height * s).rounded())
    }

    /// A per-spine height for scanned spines: none, so the shelf stays uniform.
    static func scanAspect(_ album: Album, _ media: PhysicalMedia) -> CGFloat? {
        // Every spine of a media stands the same height; a scan is stretched to it
        // (SpineScanView) rather than given its own.
        nil
    }

    /// Splits spines into shelf rows that fit `available` points, in order.
    static func rows(widths: [CGFloat], available: CGFloat) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var start = 0
        var used: CGFloat = 0
        for (i, w) in widths.enumerated() {
            let needed = used == 0 ? w : used + spacing + w
            if needed > available && i > start {
                rows.append(start..<i)
                start = i
                used = w
            } else {
                used = needed
            }
        }
        if start < widths.count { rows.append(start..<widths.count) }
        return rows
    }

    /// How far a scanned spine may be stretched out of proportion, either way.
    static let maxScanDistortion: CGFloat = 1.35

    /// The size to draw an upright scan of `natural` proportions in `slot`: the slot
    /// itself when that's within maxScanDistortion of the scan's shape, otherwise as close as
    /// allowed, filling the slot's width (a scan that's too short) or height (too thin).
    static func fit(upright natural: CGSize, in slot: CGSize) -> CGSize {
        guard natural.width > 0, natural.height > 0, slot.width > 0, slot.height > 0 else { return slot }
        let scan = natural.width / natural.height, target = slot.width / slot.height
        let shown = min(max(target, scan / maxScanDistortion), scan * maxScanDistortion)
        if shown < target { return CGSize(width: slot.height * shown, height: slot.height) }
        if shown > target { return CGSize(width: slot.width, height: slot.width / shown) }
        return slot
    }
}
