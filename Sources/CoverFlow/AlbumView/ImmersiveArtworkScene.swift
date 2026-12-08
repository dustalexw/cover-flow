import AppKit
import SwiftUI

struct ImmersiveSceneLayout: Equatable {
    let size: CGSize
    let cover: CGRect
    var key: String { [size.width, size.height, cover.minX, cover.minY, cover.width, cover.height].map { String(Int($0)) }.joined(separator: "-") }
    static func make(viewport: CGSize, cover: CGRect) -> Self? {
        guard viewport.width.isFinite, viewport.height.isFinite, viewport.width >= 128, viewport.height >= 128,
              cover.minX.isFinite, cover.minY.isFinite, cover.width.isFinite, cover.height.isFinite,
              cover.width > 0, cover.height > 0 else { return nil }
        let scale = min(2, 2160 / viewport.width, 1320 / viewport.height)
        let size = CGSize(width: floor(viewport.width * scale), height: floor(viewport.height * scale))
        let bounds = CGRect(origin: .zero, size: size)
        let area = CGRect(x: floor(cover.minX * scale), y: floor(cover.minY * scale),
                          width: floor(cover.width * scale), height: floor(cover.height * scale)).intersection(bounds)
        guard area.width >= 32, area.height >= 32 else { return nil }
        return Self(size: size, cover: area)
    }
}

/// The scene uses the exact foreground cover rectangle, rather than cropping the
/// album-panel scene (whose preserved cover is intentionally off to one side).
struct ImmersiveArtworkScene: View {
    let album: Album
    let viewport: CGSize
    let cover: CGRect
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: CGImage?
    /// A tiny copy of the scene that drifts slowly over it, so the surroundings feel alive.
    @State private var glow: CGImage?
    @State private var shownKey = ""
    @State private var painting = false
    @AppStorage(FluxSceneOutpainter.enabledKey) private var paintWithFlux = false
    private var layout: ImmersiveSceneLayout? { .make(viewport: viewport, cover: cover) }
    /// FLUX paints only the Extend style, which is what it is for.
    private var paints: Bool {
        paintWithFlux && FluxSceneOutpainter.isSupported && album.panelAppearance.immersiveStyle == .extend
    }
    private var key: String {
        album.artworkKey + "|" + album.panelAppearance.immersiveKey + "|" + (layout?.key ?? "none") + (paints ? "|flux" : "")
    }
    var body: some View {
        ZStack {
            Color.black
            // A cover-derived fallback fills the screen while the still scene is prepared.
            ArtworkView(album: album, pointSize: 800, cornerRadius: 0)
                .scaledToFill().frame(width: viewport.width, height: viewport.height)
                .blur(radius: 50).opacity(0.65).clipped()
            if let image, shownKey == key {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
                    .frame(width: viewport.width, height: viewport.height).transition(.opacity)
                if let glow, !reduceMotion {
                    DriftingGlow(image: glow, viewport: viewport, cover: cover).transition(.opacity)
                }
            }
            LinearGradient(colors: [.black.opacity(0.32), .clear, .clear, .black.opacity(0.48)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(width: viewport.width, height: viewport.height).clipped()
        .overlay(alignment: .bottomTrailing) {
            if painting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(FluxSceneOutpainter.modelsDownloaded
                         ? "Painting scene…"
                         : "Painting scene… first time downloads about 5 GB")
                        .font(.system(size: 10, weight: .medium))
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.black.opacity(0.35), in: Capsule())
                .foregroundStyle(.white.opacity(0.8))
                .padding(14)
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: shownKey)
        .task(id: key) {
            painting = false
            guard let layout else { return }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            let scenes = library.artwork.scenes
            if paints, let saved = await scenes.savedPaintedScene(for: album, layout: layout) {
                guard !Task.isCancelled else { return }
                show(saved); return
            }
            let next = await scenes.immersiveScene(for: album, layout: layout)
            guard !Task.isCancelled else { return }
            show(next)
            guard paints else { return }
            // The streamed scene shows at once; the painted one replaces it when ready.
            painting = true
            let painted = await scenes.paintedScene(for: album, layout: layout)
            guard !Task.isCancelled else { return }
            painting = false
            if let painted { show(painted) }
        }
    }

    private func show(_ next: CGImage?) {
        image = next; shownKey = key
        glow = next.flatMap(Self.glowImage)
    }

    /// The scene reduced to a handful of color blobs; upscaled, it is a soft wash of light.
    static func glowImage(_ scene: CGImage) -> CGImage? {
        guard let medium = ScenePixels(image: scene, width: 160, height: 100)?.image else { return nil }
        return ScenePixels(image: medium, width: 20, height: 12)?.image
    }
}

/// Two enlarged, heavily blurred washes of the scene's own colors that drift and turn
/// very slowly over it. They fade out toward the cover so its edges stay seamless,
/// and they are only transforms of a tiny bitmap, so the animation costs almost nothing.
private struct DriftingGlow: View {
    let image: CGImage
    let viewport: CGSize
    let cover: CGRect
    @State private var phase = false
    var body: some View {
        let side = max(viewport.width, viewport.height) * 1.25
        let w = viewport.width, h = viewport.height
        ZStack {
            Image(decorative: image, scale: 1).resizable().interpolation(.high)
                .frame(width: side, height: side * 0.65)
                .rotationEffect(.degrees(phase ? 9 : -7))
                .offset(x: phase ? w * 0.07 : -w * 0.05, y: phase ? -h * 0.05 : h * 0.04)
            Image(decorative: image, scale: 1).resizable().interpolation(.high)
                .frame(width: side * 0.9, height: side * 0.9)
                .scaleEffect(x: -1, y: -1)
                .rotationEffect(.degrees(phase ? -14 : 11))
                .offset(x: phase ? -w * 0.06 : w * 0.05, y: phase ? h * 0.06 : -h * 0.03)
                .opacity(0.7)
        }
        .frame(width: w, height: h)
        .mask(RadialGradient(colors: [.clear, .white],
                             center: UnitPoint(x: cover.midX / max(1, w), y: cover.midY / max(1, h)),
                             startRadius: min(cover.width, cover.height) * 0.5,
                             endRadius: max(w, h) * 0.7))
        .opacity(0.28)
        .blendMode(.screen)
        .onAppear {
            withAnimation(.easeInOut(duration: 28).repeatForever(autoreverses: true)) { phase = true }
        }
    }
}
