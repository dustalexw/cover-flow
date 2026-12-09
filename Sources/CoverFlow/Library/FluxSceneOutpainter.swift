import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Paints immersive scenes with FLUX.2 [klein] 4B (Apache 2.0) outpainting, so the
/// cover's own scene genuinely continues past its edges: the skyline carries on,
/// the valley widens, the grain and color grade stay the same.
///
/// The model runs in a separate helper, `Flux2CLI` from flux-2-swift-mlx (MIT),
/// which build.command builds from pinned source when the Mac's Xcode can (it
/// needs Swift 6.3+). Keeping it out of process means the app itself still builds
/// with older Xcode and supports macOS 14, and the helper's ~30 GB peak memory is
/// returned to the system as soon as a scene is done. The model weights (about
/// 4.5 GB) download once, on first use, into Application Support.
actor FluxSceneOutpainter {
    static let shared = FluxSceneOutpainter()

    /// The bundled helper, when this build includes it.
    static let helperURL: URL? = {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Flux2/Flux2CLI") else { return nil }
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }()

    /// Peak memory measured on an M4 Max was about 27 GB at 1792 × 1024.
    static let minimumMemory: UInt64 = 32 << 30

    static var isSupported: Bool {
        #if arch(arm64)
        return helperURL != nil
            && ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0))
            && ProcessInfo.processInfo.physicalMemory >= minimumMemory
        #else
        return false
        #endif
    }

    static var unsupportedReason: String {
        if helperURL == nil { return "This build doesn’t include the FLUX.2 painter (building it needs Xcode 26 or later)." }
        return "Painting scenes with FLUX.2 needs an Apple silicon Mac with macOS 15 and at least 32 GB of memory."
    }

    static let enabledKey = "albumView.paintScenesWithFlux"
    static var isEnabled: Bool { isSupported && UserDefaults.standard.bool(forKey: enabledKey) }

    static var modelsDirectory: URL { AppPaths.root.appendingPathComponent("FluxModels", isDirectory: true) }
    static var modelsDownloaded: Bool {
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: modelsDirectory.path)) ?? []
        return !contents.isEmpty
    }

    /// Only the newest request waits; an older waiting request gives up (returns nil)
    /// so skipping through albums never queues minutes of work.
    private var busy = false
    private var latest = 0

    /// Paints `cover` placed at `layout.cover` into a scene of `layout.size`.
    /// Returns nil when the helper is missing, fails, or a newer request replaced this one.
    func paint(cover: CGImage, layout: ImmersiveSceneLayout, prompt: String, seed: UInt64) async -> CGImage? {
        guard let helper = Self.helperURL, let plan = FluxOutpaintPlan.make(layout: layout) else { return nil }
        latest += 1
        let ticket = latest
        while busy {
            try? await Task.sleep(for: .milliseconds(500))
            if latest != ticket { return nil }
        }
        busy = true
        defer { busy = false }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("CoverFlowFlux-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let input = work.appendingPathComponent("cover.png"), output = work.appendingPathComponent("scene.png")
        guard let resized = ScenePixels(image: cover, width: plan.coverWidth, height: plan.coverHeight)?.image,
              Self.writePNG(resized, to: input) else { return nil }
        try? FileManager.default.createDirectory(at: Self.modelsDirectory, withIntermediateDirectories: true)
        let arguments = ["outpaint", "--models-dir", Self.modelsDirectory.path, "--flux-model", "klein-4b",
                         "-i", input.path, "-o", output.path, "-p", prompt,
                         "--left", String(plan.left), "--right", String(plan.right),
                         "--top", String(plan.top), "--bottom", String(plan.bottom),
                         "--steps", "4", "--guidance", "1.0", "--seed", String(seed % 1_000_000_007)]
        guard await Self.run(helper, arguments: arguments, timeout: 20 * 60),
              let source = CGImageSourceCreateWithURL(output as CFURL, nil),
              let painted = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return plan.compose(painted: painted, cover: cover, layout: layout)
    }

    private static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }

    /// Runs the helper, terminating it if the timeout passes. Its log goes to
    /// FluxModels/last-run.log so a failed scene can be diagnosed.
    private static func run(_ executable: URL, arguments: [String], timeout: TimeInterval) async -> Bool {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = executable.deletingLastPathComponent()
        let log = modelsDirectory.appendingPathComponent("last-run.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try? FileHandle(forWritingTo: log)
        process.standardOutput = handle ?? FileHandle.nullDevice
        process.standardError = handle ?? FileHandle.nullDevice
        defer { try? handle?.close() }
        return await withCheckedContinuation { continuation in
            process.terminationHandler = { finished in
                continuation.resume(returning: finished.terminationReason == .exit && finished.terminationStatus == 0)
            }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(returning: false)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
    }

    /// A short scene description from the album's details and the cover's colors.
    /// FLUX also sees the cover itself, so the prompt mostly sets the rules.
    /// With `custom`, the person's description leads and the same rules follow.
    static func prompt(for album: Album, colors: [String], custom: String? = nil) -> String {
        let palette = colors.isEmpty ? "" : " Palette of \(colors.joined(separator: ", "))."
        if let custom {
            return "\(custom) A wide panoramic scene that continues the album cover artwork in the center past its "
                + "edges, with the same film grain, color grade, exposure and photographic texture.\(palette) "
                + "One seamless, coherent image. No text, no letters, no logos, no borders, no frames."
        }
        return "Wide panoramic continuation of the album cover artwork for \"\(album.title)\" by \(album.artist). "
            + "The scene in the center continues naturally beyond its edges on every side: the same place, horizon, "
            + "perspective, lighting, weather and time of day, with the same film grain, color grade, exposure and "
            + "photographic texture.\(palette) One seamless, coherent image. No text, no letters, no logos, no borders, "
            + "no frames, no new people or faces."
    }
}

/// How a scene layout maps onto the FLUX canvas: the cover is scaled so the whole
/// canvas is about 1.8 megapixels (what a 32 GB Mac handles comfortably), its sides
/// and every padding are multiples of 32 as FLUX.2 requires, and the painted result
/// maps back onto the layout exactly.
struct FluxOutpaintPlan: Equatable {
    static let targetPixels = 1_800_000.0

    let scale: Double
    let coverWidth: Int, coverHeight: Int
    let left: Int, right: Int, top: Int, bottom: Int
    var canvasWidth: Int { left + coverWidth + right }
    var canvasHeight: Int { top + coverHeight + bottom }

    static func make(layout: ImmersiveSceneLayout) -> Self? {
        let size = layout.size, cover = layout.cover
        guard size.width >= 64, size.height >= 64, cover.width >= 32, cover.height >= 32,
              CGRect(origin: .zero, size: size).contains(cover) else { return nil }
        let rough = min(1.5, (targetPixels / Double(size.width * size.height)).squareRoot())
        func multiple(_ value: Double) -> Int { max(32, Int((value / 32).rounded()) * 32) }
        func ceiling(_ value: Double) -> Int { Int((value / 32 - 0.001).rounded(.up)) * 32 }
        let coverWidth = multiple(Double(cover.width) * rough)
        let scale = Double(coverWidth) / Double(cover.width)
        let coverHeight = multiple(Double(cover.height) * scale)
        // Rounding can scale the two axes slightly differently; size the paddings
        // with the larger so the canvas always contains the whole layout.
        let padScale = max(scale, Double(coverHeight) / Double(cover.height))
        return Self(scale: scale, coverWidth: coverWidth, coverHeight: coverHeight,
                    left: max(0, ceiling(Double(cover.minX) * padScale)),
                    right: max(0, ceiling(Double(size.width - cover.maxX) * padScale)),
                    top: max(0, ceiling(Double(cover.minY) * padScale)),
                    bottom: max(0, ceiling(Double(size.height - cover.maxY) * padScale)))
    }

    /// The part of the painted canvas that covers the layout, in canvas pixels.
    func crop(for layout: ImmersiveSceneLayout) -> CGRect {
        let sx = Double(coverWidth) / Double(layout.cover.width)
        let sy = Double(coverHeight) / Double(layout.cover.height)
        return CGRect(x: Double(left) - Double(layout.cover.minX) * sx,
                      y: Double(top) - Double(layout.cover.minY) * sy,
                      width: Double(layout.size.width) * sx, height: Double(layout.size.height) * sy)
    }

    /// Crops and scales the painted canvas to the layout, puts the original cover
    /// back exactly, and matches colors across the cover's edges.
    func compose(painted: CGImage, cover: CGImage, layout: ImmersiveSceneLayout) -> CGImage? {
        // The helper may have scaled its output; map through the actual size.
        let rx = Double(painted.width) / Double(canvasWidth), ry = Double(painted.height) / Double(canvasHeight)
        let region = crop(for: layout)
        let scaled = CGRect(x: region.minX * rx, y: region.minY * ry, width: region.width * rx, height: region.height * ry)
            .integral.intersection(CGRect(x: 0, y: 0, width: painted.width, height: painted.height))
        guard !scaled.isEmpty, let cropped = painted.cropping(to: scaled) else { return nil }
        let width = Int(layout.size.width), height = Int(layout.size.height)
        let frame = layout.cover
        guard var scene = ScenePixels(image: cropped, width: width, height: height),
              let original = ScenePixels(image: cover, width: Int(frame.width), height: Int(frame.height)) else { return nil }
        let ax = Int(frame.minX), ay = Int(frame.minY)
        for y in 0..<original.height where ay + y < height {
            for x in 0..<original.width where ax + x < width {
                scene.copyPixel((ay + y) * width + ax + x, from: original, index: y * original.width + x)
            }
        }
        SceneSeams.match(&scene, cover: frame)
        return scene.image
    }
}

/// Hides seams where painted surroundings meet the cover: along each edge, the
/// difference between the cover's edge colors and the painted colors just outside
/// is smoothed along the edge and added back to the painted side, fading out with
/// distance. Painted detail is untouched; only its local color and brightness move.
enum SceneSeams {
    static func match(_ scene: inout ScenePixels, cover: CGRect, band: Int = 10, smoothing: Int = 24) {
        let width = scene.width, height = scene.height
        let x0 = Int(cover.minX), y0 = Int(cover.minY)
        let x1 = min(width, Int(cover.maxX)), y1 = min(height, Int(cover.maxY))
        guard x1 - x0 > band * 2, y1 - y0 > band * 2 else { return }
        let original = scene.bytes

        /// Mean color of `count` pixels stepping from (x, y) by (dx, dy).
        func mean(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int, _ count: Int) -> SIMD3<Float>? {
            var sum = SIMD3<Float>(repeating: 0), n: Float = 0
            for i in 0..<count {
                let px = x + dx * i, py = y + dy * i
                guard px >= 0, py >= 0, px < width, py < height else { break }
                let index = (py * width + px) * 4
                sum += SIMD3(Float(original[index]), Float(original[index + 1]), Float(original[index + 2]))
                n += 1
            }
            return n > 0 ? sum / n : nil
        }
        /// Box-smooths a per-position offset so single rows don't create streaks.
        func smooth(_ values: [SIMD3<Float>]) -> [SIMD3<Float>] {
            guard !values.isEmpty else { return values }
            var prefix = [SIMD3<Float>](repeating: .zero, count: values.count + 1)
            for i in values.indices { prefix[i + 1] = prefix[i] + values[i] }
            return values.indices.map { i in
                let lo = max(0, i - smoothing), hi = min(values.count, i + smoothing + 1)
                return (prefix[hi] - prefix[lo]) / Float(hi - lo)
            }
        }
        // Offsets per row for the left and right edges, per column for top and bottom.
        let rows = Array(y0..<y1), columns = Array(x0..<x1)
        let left = x0 > 0 ? smooth(rows.map { (y: Int) -> SIMD3<Float> in
            guard let inner = mean(x0, y, 1, 0, band), let outer = mean(x0 - 1, y, -1, 0, band) else { return .zero }
            return inner - outer }) : nil
        let right = x1 < width ? smooth(rows.map { (y: Int) -> SIMD3<Float> in
            guard let inner = mean(x1 - 1, y, -1, 0, band), let outer = mean(x1, y, 1, 0, band) else { return .zero }
            return inner - outer }) : nil
        let top = y0 > 0 ? smooth(columns.map { (x: Int) -> SIMD3<Float> in
            guard let inner = mean(x, y0, 0, 1, band), let outer = mean(x, y0 - 1, 0, -1, band) else { return .zero }
            return inner - outer }) : nil
        let bottom = y1 < height ? smooth(columns.map { (x: Int) -> SIMD3<Float> in
            guard let inner = mean(x, y1 - 1, 0, -1, band), let outer = mean(x, y1, 0, 1, band) else { return .zero }
            return inner - outer }) : nil
        // Corrections fade over about a third of the painted margin on that side.
        let reachLeft = Float(max(48, x0 / 3)), reachRight = Float(max(48, (width - x1) / 3))
        let reachTop = Float(max(48, y0 / 3)), reachBottom = Float(max(48, (height - y1) / 3))
        func fade(_ distance: Int, _ reach: Float) -> Float {
            let t = min(1, Float(distance) / reach)
            return 1 - t * t * (3 - 2 * t)
        }
        scene.bytes.withUnsafeMutableBufferPointer { buffer in
            guard let out = buffer.baseAddress else { return }
            DispatchQueue.concurrentPerform(iterations: height) { y in
                let row = min(max(y, y0), y1 - 1) - y0
                for x in 0..<width {
                    let insideX = x >= x0 && x < x1, insideY = y >= y0 && y < y1
                    if insideX && insideY { continue }
                    let column = min(max(x, x0), x1 - 1) - x0
                    var offset = SIMD3<Float>(repeating: 0)
                    if x < x0, let left { offset += left[row] * fade(x0 - x, reachLeft) }
                    if x >= x1, let right { offset += right[row] * fade(x - x1 + 1, reachRight) }
                    if y < y0, let top { offset += top[column] * fade(y0 - y, reachTop) }
                    if y >= y1, let bottom { offset += bottom[column] * fade(y - y1 + 1, reachBottom) }
                    let index = (y * width + x) * 4
                    out[index] = UInt8((Float(original[index]) + offset.x).rounded().clamped(0, 255))
                    out[index + 1] = UInt8((Float(original[index + 1]) + offset.y).rounded().clamped(0, 255))
                    out[index + 2] = UInt8((Float(original[index + 2]) + offset.z).rounded().clamped(0, 255))
                }
            }
        }
    }
}
