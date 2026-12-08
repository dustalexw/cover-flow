import AppKit
import XCTest
@testable import CoverFlow

final class ImmersiveSceneTests: XCTestCase {
    func testImmersiveStylePersistsIndependentlyAndOlderSettingsKeepTheirBehavior() throws {
        var appearance = AlbumAppearance()
        XCTAssertNil(appearance.immersiveRequestedRefinement)
        XCTAssertEqual(appearance.immersiveStyle, .extend)
        appearance.sceneRefinement = true
        appearance.refinementStyle = .ornate
        // Existing albums used Extend in immersive view, regardless of panel style.
        let oldData = try JSONEncoder().encode(appearance)
        let old = try JSONDecoder().decode(AlbumAppearance.self, from: oldData)
        XCTAssertNil(old.immersiveRefinementStyle)
        XCTAssertEqual(old.immersiveRequestedRefinement, .extend)
        let panelKey = appearance.key
        let immersiveKey = appearance.immersiveKey
        appearance.immersiveRefinementStyle = .subtle
        let restored = try JSONDecoder().decode(AlbumAppearance.self, from: JSONEncoder().encode(appearance))
        XCTAssertEqual(restored.immersiveRequestedRefinement, .subtle)
        XCTAssertEqual(restored.style, .ornate)
        XCTAssertEqual(restored.key, panelKey)
        XCTAssertNotEqual(restored.immersiveKey, immersiveKey)
        appearance.sceneRefinement = false
        XCTAssertEqual(appearance.immersiveRequestedRefinement, .subtle)
    }

    func testImmersiveStyleKeysSeparateSavedChoicesAndInvalidateArtworkAndLayout() throws {
        var album = record()
        let layout = try XCTUnwrap(ImmersiveSceneLayout.make(viewport: CGSize(width: 256, height: 144),
                                     cover: CGRect(x: 80, y: 24, width: 96, height: 96)))
        let base = AlbumSceneStore.immersiveKey(for: album, layout: layout)
        var keys: Set<String> = []
        for style in SceneRefinementStyle.allCases {
            album.appearance = AlbumAppearance(immersiveRefinementStyle: style)
            let key = AlbumSceneStore.immersiveKey(for: album, layout: layout)
            XCTAssertNotEqual(key, base)
            keys.insert(key)
        }
        XCTAssertEqual(keys.count, 3)
        let previous = AlbumSceneStore.immersiveKey(for: album, layout: layout)
        album.artworkVersion += 1
        XCTAssertNotEqual(AlbumSceneStore.immersiveKey(for: album, layout: layout), previous)
        let resized = try XCTUnwrap(ImmersiveSceneLayout.make(viewport: CGSize(width: 512, height: 288),
                                      cover: CGRect(x: 160, y: 48, width: 192, height: 192)))
        XCTAssertNotEqual(AlbumSceneStore.immersiveKey(for: album, layout: resized),
                          AlbumSceneStore.immersiveKey(for: album, layout: layout))
    }

    func testDiskCacheKeepsOtherStylesAndBoundsEachStyleToOneLayout() async throws {
        guard !AlbumSceneRefiner.isAvailable else { throw XCTSkip("Exercises the lightweight fallback without model inference") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var pixels = ScenePixels(width: 48, height: 48)
        for i in stride(from: 0, to: pixels.bytes.count, by: 4) {
            pixels.bytes[i] = 80; pixels.bytes[i + 1] = 140; pixels.bytes[i + 2] = 200
        }
        let image = try XCTUnwrap(pixels.image)
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: directory.appendingPathComponent("cover.png"))
        var album = record(); album.artworkFile = "cover.png"
        let store = AlbumSceneStore(artworkDirectory: directory)
        let layout = ImmersiveSceneLayout(size: CGSize(width: 256, height: 144), cover: CGRect(x: 80, y: 24, width: 96, height: 96))
        let sceneDirectory = directory.appendingPathComponent("Scenes")
        for style in SceneRefinementStyle.allCases {
            album.appearance = AlbumAppearance(immersiveRefinementStyle: style)
            let scene = await store.immersiveScene(for: album, layout: layout)
            XCTAssertNotNil(scene)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: sceneDirectory.path).count, 3)
        let resized = ImmersiveSceneLayout(size: CGSize(width: 300, height: 160), cover: CGRect(x: 100, y: 24, width: 96, height: 96))
        let scene = await store.immersiveScene(for: album, layout: resized)
        XCTAssertNotNil(scene)
        let files = try FileManager.default.contentsOfDirectory(atPath: sceneDirectory.path)
        XCTAssertEqual(files.count, 3)
        XCTAssertTrue(files.contains(AlbumSceneStore.immersiveKey(for: album, layout: resized) + ".png"))
        album.artworkVersion += 1
        let replacement = await store.immersiveScene(for: album, layout: layout)
        XCTAssertNotNil(replacement)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: sceneDirectory.path).count, 1)
    }

    private func record() -> Album {
        Album(id: UUID(), groupKey: "record", title: "Record", artist: "Artist", year: nil, genre: nil,
              trackIDs: [], artworkFile: nil, artworkPixelWidth: nil, artworkPixelHeight: nil, artworkVersion: 0,
              tintHex: nil, dateAdded: Date(), lastPlayed: nil, isDemo: false, missingMetadata: false, userEdited: false)
    }

    func testSceneAlignsCoverAndBoundsItsResolutionForWideAndPortraitViews() throws {
        for viewport in [CGSize(width: 3840,height:2160),CGSize(width:900,height:1400),CGSize(width:1200,height:800)] {
            let cover = CGRect(x: viewport.width * 0.25, y: viewport.height * 0.1,
                               width: viewport.width * 0.5, height: viewport.height * 0.75)
            let layout = try XCTUnwrap(ImmersiveSceneLayout.make(viewport: viewport, cover: cover))
            XCTAssertLessThanOrEqual(layout.size.width,2160)
            XCTAssertLessThanOrEqual(layout.size.height,1320)
            XCTAssertEqual(layout.cover.midX / layout.size.width, cover.midX / viewport.width, accuracy:0.002)
            XCTAssertEqual(layout.cover.midY / layout.size.height, cover.midY / viewport.height, accuracy:0.002)
            XCTAssertTrue(CGRect(origin:.zero,size:layout.size).contains(layout.cover))
        }
        XCTAssertNil(ImmersiveSceneLayout.make(viewport: CGSize(width:CGFloat.infinity,height:400),cover:.zero))
    }
    func testCenteredExtensionFillsCanvasWithoutMovingPreservedCover() throws {
        // An explicit sRGB fixture avoids NSImage's display-dependent drawing
        // profile and checks two distinct areas of the preserved artwork.
        var bytes = [UInt8](repeating: 255, count: 64 * 64 * 4)
        for y in 0..<64 { for x in 0..<64 {
            let i = (y * 64 + x) * 4
            bytes[i] = x < 32 ? 26 : 204
            bytes[i + 1] = 128
            bytes[i + 2] = x < 32 ? 204 : 26
        } }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        let image = try XCTUnwrap(CGImage(width: 64, height: 64, bitsPerComponent: 8,
            bitsPerPixel: 32, bytesPerRow: 256, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let frame = CGRect(x:80,y:24,width:96,height:96)
        let scene = try XCTUnwrap(AlbumSceneGenerator.generate(from:image,seed:42,analyzeText:false,
                                                              size:CGSize(width:256,height:144),coverFrame:frame))
        XCTAssertEqual(scene.width,256); XCTAssertEqual(scene.height,144)
        XCTAssertEqual(scene.colorSpace?.name, CGColorSpace.sRGB)
        let data = try XCTUnwrap(scene.dataProvider?.data)
        let pixels = try XCTUnwrap(CFDataGetBytePtr(data))
        for (x, red, blue) in [(104, 26.0, 204.0), (152, 204.0, 26.0)] {
            let offset = 72 * scene.bytesPerRow + x * 4
            XCTAssertEqual(Double(pixels[offset]), red, accuracy: 1)
            XCTAssertEqual(Double(pixels[offset + 1]), 128, accuracy: 1)
            XCTAssertEqual(Double(pixels[offset + 2]), blue, accuracy: 1)
            XCTAssertEqual(pixels[offset + 3], 255)
        }
        XCTAssertEqual(pixels[3], 255)
        XCTAssertNil(AlbumSceneGenerator.generate(from:image,seed:42,analyzeText:false,
                       size:CGSize(width:256,height:144),coverFrame:CGRect(x:-10,y:0,width:96,height:96)))
    }

    func testStreamedExtensionKeepsTheCoverAndContinuesItsEdgesWithoutASeam() throws {
        // Left half blue-ish, right half orange-ish, with a sharp feature on the left edge.
        var cover = ScenePixels(width: 64, height: 64)
        for y in 0..<64 { for x in 0..<64 {
            let i = (y * 64 + x) * 4
            cover.bytes[i] = x < 32 ? 40 : 210
            cover.bytes[i + 1] = 110
            cover.bytes[i + 2] = x < 32 ? 200 : 50
        } }
        let image = try XCTUnwrap(cover.image)
        let frame = CGRect(x: 80, y: 24, width: 96, height: 96)
        let size = CGSize(width: 256, height: 144)
        let scene = try XCTUnwrap(ImmersiveSceneGenerator.generate(from: image, size: size, coverFrame: frame, seed: 7))
        XCTAssertEqual(scene.width, 256); XCTAssertEqual(scene.height, 144)
        let pixels = try XCTUnwrap(ScenePixels(image: scene, width: 256, height: 144))
        func color(_ x: Int, _ y: Int) -> [Double] {
            let i = (y * 256 + x) * 4
            return (0..<3).map { Double(pixels.bytes[i + $0]) }
        }
        // The cover itself is unchanged.
        for (x, expected) in [(100, [40.0, 110, 200]), (160, [210.0, 110, 50])] {
            for (value, target) in zip(color(x, 72), expected) { XCTAssertEqual(value, target, accuracy: 1) }
        }
        // Just outside each side continues that side's color: no seam at the edge.
        for (x, expected) in [(79, [40.0, 110, 200]), (176, [210.0, 110, 50])] {
            for (value, target) in zip(color(x, 72), expected) { XCTAssertEqual(value, target, accuracy: 24) }
        }
        // Far away the halves have blended rather than repeating the cover's hard split.
        let far = color(4, 4), farRight = color(251, 139)
        XCTAssertLessThan(abs(far[0] - farRight[0]), 170)
        XCTAssertTrue((0..<(256 * 144)).allSatisfy { pixels.bytes[$0 * 4 + 3] == 255 })
        // Same inputs, same scene (it's cached on disk by key).
        let again = try XCTUnwrap(ImmersiveSceneGenerator.generate(from: image, size: size, coverFrame: frame, seed: 7))
        XCTAssertEqual(ScenePixels(image: again, width: 256, height: 144)?.bytes, pixels.bytes)
        XCTAssertNil(ImmersiveSceneGenerator.generate(from: image, size: size,
                                                      coverFrame: CGRect(x: -10, y: 0, width: 96, height: 96), seed: 7))
        XCTAssertNil(ImmersiveSceneGenerator.generate(from: image, size: CGSize(width: CGFloat.nan, height: 100),
                                                      coverFrame: frame, seed: 7))
    }

    func testStreamedExtensionNeverCopiesCoverDetailFarFromTheCover() throws {
        // A fine checkerboard: patch-based extension would paste it around the cover.
        var cover = ScenePixels(width: 96, height: 96)
        for y in 0..<96 { for x in 0..<96 {
            let on = (x / 4 + y / 4) % 2 == 0
            let i = (y * 96 + x) * 4
            for c in 0..<3 { cover.bytes[i + c] = on ? 230 : 20 }
        } }
        let image = try XCTUnwrap(cover.image)
        let scene = try XCTUnwrap(ImmersiveSceneGenerator.generate(from: image, size: CGSize(width: 400, height: 240),
            coverFrame: CGRect(x: 152, y: 72, width: 96, height: 96), seed: 1))
        let pixels = try XCTUnwrap(ScenePixels(image: scene, width: 400, height: 240))
        // Neighboring pixels far to the left differ only by grain, not by checker contrast.
        var largest = 0
        for x in 10..<60 {
            let a = Int(pixels.bytes[(120 * 400 + x) * 4]), b = Int(pixels.bytes[(120 * 400 + x + 4) * 4])
            largest = max(largest, abs(a - b))
        }
        XCTAssertLessThan(largest, 30)
    }

    func testFluxPlanUsesMultiplesOf32AndMapsBackOntoTheLayout() throws {
        for layout in [ImmersiveSceneLayout(size: CGSize(width: 2160, height: 1268), cover: CGRect(x: 545, y: 25, width: 1070, height: 1070)),
                       ImmersiveSceneLayout(size: CGSize(width: 1280, height: 1320), cover: CGRect(x: 100, y: 300, width: 1080, height: 720)),
                       ImmersiveSceneLayout(size: CGSize(width: 800, height: 500), cover: CGRect(x: 0, y: 0, width: 500, height: 500))] {
            let plan = try XCTUnwrap(FluxOutpaintPlan.make(layout: layout))
            for value in [plan.coverWidth, plan.coverHeight, plan.left, plan.right, plan.top, plan.bottom] {
                XCTAssertEqual(value % 32, 0)
                XCTAssertGreaterThanOrEqual(value, 0)
            }
            XCTAssertLessThan(Double(plan.canvasWidth * plan.canvasHeight), FluxOutpaintPlan.targetPixels * 1.35)
            let crop = plan.crop(for: layout)
            // The whole layout lies inside the painted canvas…
            XCTAssertGreaterThanOrEqual(crop.minX, -0.01); XCTAssertGreaterThanOrEqual(crop.minY, -0.01)
            XCTAssertLessThanOrEqual(crop.maxX, Double(plan.canvasWidth) + 0.01)
            XCTAssertLessThanOrEqual(crop.maxY, Double(plan.canvasHeight) + 0.01)
            // …and the cover lands where FLUX kept it.
            let sx = Double(plan.coverWidth) / layout.cover.width
            XCTAssertEqual(crop.minX + layout.cover.minX * sx, Double(plan.left), accuracy: 0.01)
        }
        XCTAssertNil(FluxOutpaintPlan.make(layout: ImmersiveSceneLayout(size: CGSize(width: 400, height: 300),
                                                                       cover: CGRect(x: 380, y: 0, width: 100, height: 100))))
    }

    func testFluxComposeRestoresTheCoverAndFillsTheLayout() throws {
        let layout = ImmersiveSceneLayout(size: CGSize(width: 320, height: 180), cover: CGRect(x: 110, y: 20, width: 100, height: 100))
        let plan = try XCTUnwrap(FluxOutpaintPlan.make(layout: layout))
        var painted = ScenePixels(width: plan.canvasWidth, height: plan.canvasHeight)
        for i in 0..<(painted.width * painted.height) {
            painted.bytes[i * 4] = 30; painted.bytes[i * 4 + 1] = 160; painted.bytes[i * 4 + 2] = 90
        }
        var cover = ScenePixels(width: 100, height: 100)
        for i in 0..<(100 * 100) { cover.bytes[i * 4] = 220; cover.bytes[i * 4 + 1] = 40; cover.bytes[i * 4 + 2] = 70 }
        let scene = try XCTUnwrap(plan.compose(painted: try XCTUnwrap(painted.image), cover: try XCTUnwrap(cover.image), layout: layout))
        XCTAssertEqual(scene.width, 320); XCTAssertEqual(scene.height, 180)
        let pixels = try XCTUnwrap(ScenePixels(image: scene, width: 320, height: 180))
        let inside = (70 * 320 + 160) * 4, far = (170 * 320 + 5) * 4
        XCTAssertEqual(Array(pixels.bytes[inside..<inside + 3]), [220, 40, 70])
        XCTAssertEqual(Double(pixels.bytes[far + 1]), 160, accuracy: 2)
    }

    func testSeamMatchingBlendsPaintedEdgesTowardTheCoverAndLeavesDistantPixels() throws {
        var scene = ScenePixels(width: 400, height: 200)
        let cover = CGRect(x: 150, y: 50, width: 100, height: 100)
        for y in 0..<200 { for x in 0..<400 {
            let value: UInt8 = cover.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) ? 200 : 100
            for c in 0..<3 { scene.bytes[(y * 400 + x) * 4 + c] = value }
        } }
        SceneSeams.match(&scene, cover: cover)
        func value(_ x: Int, _ y: Int) -> Int { Int(scene.bytes[(y * 400 + x) * 4]) }
        XCTAssertGreaterThan(value(149, 100), 190)   // just left of the cover
        XCTAssertGreaterThan(value(250, 100), 190)   // just right
        XCTAssertGreaterThan(value(200, 49), 190)    // just above
        XCTAssertEqual(value(10, 100), 100)          // beyond the fade
        XCTAssertEqual(value(200, 100), 200)         // the cover itself
    }

    func testCoverBlendMatchNeverBrightensAndMatchesDarkerSurroundings() throws {
        let cover = CGRect(x: 160, y: 60, width: 160, height: 160)
        func scene(cover coverColor: [UInt8], around: [UInt8]) throws -> CGImage {
            var pixels = ScenePixels(width: 480, height: 280)
            for y in 0..<280 { for x in 0..<480 {
                let color = cover.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) ? coverColor : around
                for c in 0..<3 { pixels.bytes[(y * 480 + x) * 4 + c] = color[c] }
            } }
            return try XCTUnwrap(pixels.image)
        }
        let darker = CoverBlendMatch.measure(scene: try scene(cover: [200, 200, 200], around: [100, 100, 100]), cover: cover)
        XCTAssertEqual(darker.brightness, 0.5, accuracy: 0.03)
        let brighter = CoverBlendMatch.measure(scene: try scene(cover: [60, 60, 60], around: [220, 220, 220]), cover: cover)
        XCTAssertEqual(brighter.brightness, 1)
        let duller = CoverBlendMatch.measure(scene: try scene(cover: [230, 40, 40], around: [120, 120, 120]), cover: cover)
        XCTAssertEqual(duller.saturation, 0.55, accuracy: 0.01)
    }

    func testRetryAndSceneDescriptionGiveFreshPaintedScenes() throws {
        var album = record()
        let layout = ImmersiveSceneLayout(size: CGSize(width: 256, height: 144), cover: CGRect(x: 80, y: 24, width: 96, height: 96))
        let first = AlbumSceneStore.paintedKey(for: album, layout: layout)
        let firstStreamed = AlbumSceneStore.immersiveKey(for: album, layout: layout)
        album.appearance = AlbumAppearance(immersiveVariation: 1)
        XCTAssertNotEqual(AlbumSceneStore.paintedKey(for: album, layout: layout), first)
        XCTAssertNotEqual(AlbumSceneStore.immersiveKey(for: album, layout: layout), firstStreamed)
        let retried = AlbumSceneStore.paintedKey(for: album, layout: layout)
        album.appearance?.scenePrompt = "  a foggy pine forest at dawn  "
        XCTAssertEqual(album.panelAppearance.customScenePrompt, "a foggy pine forest at dawn")
        XCTAssertNotEqual(AlbumSceneStore.paintedKey(for: album, layout: layout), retried)
        album.appearance?.scenePrompt = "   "
        XCTAssertNil(album.panelAppearance.customScenePrompt)
        XCTAssertEqual(AlbumSceneStore.paintedKey(for: album, layout: layout), retried)
        // Panel paintings depend on the variation and description too.
        XCTAssertNotEqual(AlbumSceneStore.paintedPanelKey(for: album, variation: 0, prompt: nil),
                          AlbumSceneStore.paintedPanelKey(for: album, variation: 1, prompt: nil))
        XCTAssertNotEqual(AlbumSceneStore.paintedPanelKey(for: album, variation: 0, prompt: nil),
                          AlbumSceneStore.paintedPanelKey(for: album, variation: 0, prompt: "dunes"))
        // The description leads the FLUX prompt; the automatic prompt keeps people out.
        XCTAssertTrue(FluxSceneOutpainter.prompt(for: album, colors: ["blue"], custom: "dunes").hasPrefix("dunes"))
        XCTAssertTrue(FluxSceneOutpainter.prompt(for: album, colors: []).contains("no new people"))
        // Settings saved before these fields existed still decode.
        let old = try JSONDecoder().decode(AlbumAppearance.self, from: Data(#"{"sceneEnabled":true,"sceneStrength":0.5,"sceneVariation":2}"#.utf8))
        XCTAssertFalse(old.paintsWithFlux); XCTAssertNil(old.immersiveVariation); XCTAssertNil(old.customScenePrompt)
        var painting = old; painting.paintsScene = true
        XCTAssertNotEqual(painting.key, old.key)
    }
}
