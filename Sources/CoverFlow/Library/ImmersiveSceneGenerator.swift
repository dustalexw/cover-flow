import CoreGraphics
import Foundation

/// Builds the immersive view's Extend scene without pasting pieces of the cover.
///
/// Patch-based extension (`AlbumSceneGenerator`) copies blocks of the cover around
/// it, which on a detailed cover reads as clone-stamped tiles. Here every pixel
/// outside the cover instead looks back toward the cover along the line to its
/// center and takes the cover's color there, blurred more the farther away it is.
/// Right at the edge that is exactly the cover's own edge pixel, so there is no
/// seam; farther out the cover's edge detail becomes soft light streaming outward,
/// and far away it settles into a heavily blurred, enlarged copy of the whole cover
/// so the backdrop still varies in two dimensions instead of becoming plain rays.
/// A gentle vignette and film grain finish it, so broad gradients don't band.
enum ImmersiveSceneGenerator {
    struct Settings: Equatable {
        /// How far toward the cover's center the streaks look as they move outward
        /// (0 keeps sampling the edge; larger pulls in more of the cover's interior).
        var pull = 0.35
        /// Blur growth per scene pixel of distance from the cover.
        var blur = 0.35
        /// Mip level of the enlarged, blurred cover used far from the cover.
        var backdropLevel = 5.5
        /// The most the far backdrop replaces the streaks.
        var backdropMix = 0.75
        /// Fraction of the scene's long side over which the backdrop fades in.
        var backdropSpan = 0.45
        var saturation = 1.15
        /// Darkening at the scene's outer edges.
        var vignette = 0.35
        /// Peak grain amplitude, in 8-bit levels.
        var grain = 4.0
    }

    /// A scene of `size` with `image` drawn exactly into `coverFrame` and the cover
    /// continued seamlessly around it. Returns nil for an invalid size or frame.
    static func generate(from image: CGImage, size: CGSize, coverFrame: CGRect, seed: UInt64,
                         settings: Settings = .init()) -> CGImage? {
        guard size.width.isFinite, size.height.isFinite, size.width >= 16, size.height >= 16,
              size.width <= 4096, size.height <= 4096,
              coverFrame.minX.isFinite, coverFrame.minY.isFinite,
              coverFrame.width.isFinite, coverFrame.height.isFinite,
              coverFrame.width >= 8, coverFrame.height >= 8,
              CGRect(origin: .zero, size: size).contains(coverFrame) else { return nil }
        let width = Int(size.width), height = Int(size.height)
        let ax = Int(coverFrame.minX), ay = Int(coverFrame.minY)
        let sw = Int(coverFrame.width), sh = Int(coverFrame.height)
        guard ax + sw <= width, ay + sh <= height,
              let source = ScenePixels(image: image, width: sw, height: sh) else { return nil }
        let levels = Pyramid(source)
        if Task.isCancelled { return nil }

        let cx = Double(ax) + Double(sw) / 2, cy = Double(ay) + Double(sh) / 2
        let hw = Double(sw) / 2, hh = Double(sh) / 2
        let span = Double(max(width, height))
        // The backdrop is the whole cover enlarged to fill the scene.
        let fill = max(Double(width) / Double(sw), Double(height) / Double(sh))
        let s = settings
        let topLevel = Double(levels.count - 1)

        var output = ScenePixels(width: width, height: height)
        output.bytes.withUnsafeMutableBufferPointer { buffer in
            guard let out = buffer.baseAddress else { return }
            DispatchQueue.concurrentPerform(iterations: height) { y in
                let py = Double(y) + 0.5
                for x in 0..<width {
                    let oi = (y * width + x) * 4
                    if x >= ax, x < ax + sw, y >= ay, y < ay + sh {
                        let si = ((y - ay) * sw + x - ax) * 4
                        out[oi] = source.bytes[si]; out[oi + 1] = source.bytes[si + 1]
                        out[oi + 2] = source.bytes[si + 2]; out[oi + 3] = 255
                        continue
                    }
                    let px = Double(x) + 0.5
                    let ox = max(Double(ax) - px, px - Double(ax + sw), 0)
                    let oy = max(Double(ay) - py, py - Double(ay + sh), 0)
                    let distance = (ox * ox + oy * oy).squareRoot()
                    let dx = px - cx, dy = py - cy
                    // How many cover half-sizes out this pixel is, measured as a box so the
                    // projection lands exactly on the cover's edge.
                    let outward = max(abs(dx) / hw, abs(dy) / hh, 1)
                    let reach = (1 / outward) * (1 - s.pull * smoothstep(distance / (span * 0.5)))
                    let ray = levels.sample(u: hw + dx * reach, v: hh + dy * reach,
                                            level: log2(1 + distance * s.blur).clamped(0, topLevel))
                    let backdrop = levels.sample(u: (px - Double(width) / 2) / fill + hw,
                                                 v: (py - Double(height) / 2) / fill + hh,
                                                 level: s.backdropLevel.clamped(0, topLevel))
                    let mix = Float(s.backdropMix * smoothstep(distance / (span * s.backdropSpan)))
                    var color = ray * (1 - mix) + backdrop * mix
                    let luminance = color.x * 0.2126 + color.y * 0.7152 + color.z * 0.0722
                    color = SIMD3(repeating: luminance) + (color - SIMD3(repeating: luminance)) * Float(s.saturation)
                    let edge = min(min(px, Double(width) - px) / (Double(width) / 2),
                                   min(py, Double(height) - py) / (Double(height) / 2))
                    let shade = 1 - s.vignette * (1 - smoothstep(edge / 0.6)) * smoothstep(distance / (span * 0.08))
                    color *= Float(shade)
                    let grain = Float(noise(x: x, y: y, width: width, seed: seed) * s.grain * smoothstep(distance / 40))
                    out[oi] = UInt8((color.x + grain).rounded().clamped(0, 255))
                    out[oi + 1] = UInt8((color.y + grain).rounded().clamped(0, 255))
                    out[oi + 2] = UInt8((color.z + grain).rounded().clamped(0, 255))
                    out[oi + 3] = 255
                }
            }
        }
        if Task.isCancelled { return nil }
        return output.image
    }

    static func smoothstep(_ value: Double) -> Double {
        let t = value.clamped(0, 1)
        return t * t * (3 - 2 * t)
    }

    /// Deterministic monochrome noise in -1...1, so a saved scene regenerates identically.
    static func noise(x: Int, y: Int, width: Int, seed: UInt64) -> Double {
        var h = UInt64(truncatingIfNeeded: y * width + x) &+ seed &* 0x9E3779B97F4A7C15
        h ^= h >> 33; h = h &* 0xff51afd7ed558ccd
        h ^= h >> 33; h = h &* 0xc4ceb9fe1a85ec53
        h ^= h >> 33
        return Double(h & 0xffff) / 32767.5 - 1
    }

    /// A box-filtered mip pyramid of the cover, sampled trilinearly in level-0 pixels.
    struct Pyramid {
        struct Level { let width: Int; let height: Int; let data: [Float] }
        let levels: [Level]
        var count: Int { levels.count }

        init(_ pixels: ScenePixels, maxLevels: Int = 12) {
            var base = [Float](repeating: 0, count: pixels.width * pixels.height * 3)
            for i in 0..<(pixels.width * pixels.height) {
                base[i * 3] = Float(pixels.bytes[i * 4])
                base[i * 3 + 1] = Float(pixels.bytes[i * 4 + 1])
                base[i * 3 + 2] = Float(pixels.bytes[i * 4 + 2])
            }
            var levels = [Level(width: pixels.width, height: pixels.height, data: base)]
            while levels.count < maxLevels {
                let previous = levels[levels.count - 1]
                let pw = previous.width, ph = previous.height
                guard pw > 1 || ph > 1 else { break }
                let w = max(1, (pw + 1) / 2), h = max(1, (ph + 1) / 2)
                var data = [Float](repeating: 0, count: w * h * 3)
                for y in 0..<h {
                    let y0 = min(ph - 1, y * 2), y1 = min(ph - 1, y * 2 + 1)
                    for x in 0..<w {
                        let x0 = min(pw - 1, x * 2), x1 = min(pw - 1, x * 2 + 1)
                        for c in 0..<3 {
                            data[(y * w + x) * 3 + c] = (previous.data[(y0 * pw + x0) * 3 + c]
                                + previous.data[(y0 * pw + x1) * 3 + c]
                                + previous.data[(y1 * pw + x0) * 3 + c]
                                + previous.data[(y1 * pw + x1) * 3 + c]) * 0.25
                        }
                    }
                }
                levels.append(Level(width: w, height: h, data: data))
            }
            self.levels = levels
        }

        func sample(u: Double, v: Double, level: Double) -> SIMD3<Float> {
            let k = Int(level), t = Float(level - Double(k))
            let color = sample(u: u, v: v, at: k)
            guard t > 0, k + 1 < levels.count else { return color }
            return color * (1 - t) + sample(u: u, v: v, at: k + 1) * t
        }

        private func sample(u: Double, v: Double, at index: Int) -> SIMD3<Float> {
            let level = levels[index]
            let scale = Double(1 << index)
            let fu = (u / scale - 0.5).clamped(0, Double(level.width - 1))
            let fv = (v / scale - 0.5).clamped(0, Double(level.height - 1))
            let x0 = Int(fu), y0 = Int(fv)
            let x1 = min(level.width - 1, x0 + 1), y1 = min(level.height - 1, y0 + 1)
            let fx = Float(fu - Double(x0)), fy = Float(fv - Double(y0))
            func at(_ px: Int, _ py: Int) -> SIMD3<Float> {
                let i = (py * level.width + px) * 3
                return SIMD3(level.data[i], level.data[i + 1], level.data[i + 2])
            }
            let top = at(x0, y0) * (1 - fx) + at(x1, y0) * fx
            let bottom = at(x0, y1) * (1 - fx) + at(x1, y1) * fx
            return top * (1 - fy) + bottom * fy
        }
    }
}
