import SwiftUI
import UIKit

// Small stand-ins for the AppKit pieces that the Mac's shared SwiftUI views use
// (vinyl, cassette and 8-track, Cover Flow themes, spines, Cover Lettering), so the
// iPhone and iPad projects compile the same files instead of keeping copies.

/// UIKit's colour under the Mac's name, for shared drawing code.
typealias NSColor = UIColor

extension UIColor {
  /// `#RRGGBB`, as the Mac's `NSColor(hex:)`.
  convenience init?(hex: String) {
    var s = hex.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("#") { s.removeFirst() }
    guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
    self.init(
      red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
      blue: CGFloat(v & 0xFF) / 255, alpha: 1)
  }

  var hexString: String {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    getRed(&r, green: &g, blue: &b, alpha: &a)
    func byte(_ v: CGFloat) -> Int { Int((v * 255).rounded()).clamped(0, 255) }
    return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
  }

  /// AppKit's `blended(withFraction:of:)`: a straight mix in RGB.
  func blended(withFraction fraction: CGFloat, of other: UIColor) -> UIColor? {
    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
    guard getRed(&r1, green: &g1, blue: &b1, alpha: &a1), other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
    else { return nil }
    let t = max(0, min(1, fraction))
    return UIColor(
      red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t,
      alpha: a1 + (a2 - a1) * t)
  }
}

extension Color {
  init(nsColor: UIColor) { self.init(uiColor: nsColor) }
}

/// AppKit colour spaces; UIKit colours are already extended sRGB.
struct NSColorSpace {
  static let sRGB = NSColorSpace()
  static let deviceRGB = NSColorSpace()
}

extension UIColor {
  convenience init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
    self.init(red: red, green: green, blue: blue, alpha: alpha)
  }
  func usingColorSpace(_ space: NSColorSpace) -> UIColor? { self }
  private var rgba: (CGFloat, CGFloat, CGFloat, CGFloat) {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    getRed(&r, green: &g, blue: &b, alpha: &a)
    return (r, g, b, a)
  }
  var redComponent: CGFloat { rgba.0 }
  var greenComponent: CGFloat { rgba.1 }
  var blueComponent: CGFloat { rgba.2 }
  var alphaComponent: CGFloat { rgba.3 }
}

/// The Mac's grab cursors. Touch has no pointer to change, so these do nothing; with
/// a trackpad iPadOS shows its own pointer.
struct NSCursor {
  static let openHand = NSCursor()
  static let closedHand = NSCursor()
  static let pointingHand = NSCursor()
  static let arrow = NSCursor()
  func set() {}
  func push() {}
  static func pop() {}
}

/// The front cover at a size, as the Mac's ArtworkView (used by the shared vinyl,
/// cassette, 8-track and spine views).
struct ArtworkView: View {
  let album: Album?
  var pointSize: CGFloat
  var cornerRadius: CGFloat = 4
  @EnvironmentObject private var library: LibraryStore
  @Environment(\.displayScale) private var displayScale
  @State private var loaded: (key: String, image: UIImage)?

  private var pixels: Int { ArtworkStore.bucket(pointSize * displayScale) }
  private var key: String { album.map { "\($0.artworkKey)@\(pixels)" } ?? "none" }

  var body: some View {
    let cached = album.flatMap { library.artwork.cache.object(forKey: "\($0.artworkKey)-\(pixels)" as NSString) }
    let image = (loaded?.key == key ? loaded?.image : nil) ?? cached
    ZStack {
      if let image {
        Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
          .transition(.opacity)
      } else if let album, album.hasArtwork {
        RoundedRectangle(cornerRadius: cornerRadius).fill(Color.primary.opacity(0.06))
      } else {
        ZStack {
          LinearGradient(
            colors: [Color(hex: album?.tintHex, fallback: MobilePalette.navy), MobilePalette.navy],
            startPoint: .topLeading, endPoint: .bottomTrailing)
          VStack(spacing: pointSize * 0.04) {
            Image(systemName: "music.note").font(.system(size: max(10, pointSize * 0.3), weight: .light))
            if let album, pointSize > 80 {
              Text(album.title).font(.system(size: max(8, pointSize * 0.07), design: .serif))
                .multilineTextAlignment(.center).lineLimit(3).padding(.horizontal, pointSize * 0.08)
            }
          }.foregroundStyle(MobilePalette.cream)
        }
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    .task(id: key) {
      guard let album, album.hasArtwork, cached == nil else { return }
      if let img = await library.artwork.thumbnail(album, pixels: pixels) {
        withAnimation(.easeOut(duration: 0.2)) { loaded = (key, img) }
      }
    }
  }
}

/// The Mac's capsule buttons (tape transport, 8-track Program).
struct PillButtonStyle: ButtonStyle {
  var prominent = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 15, weight: .semibold))
      .padding(.horizontal, 16).padding(.vertical, 9)
      .foregroundStyle(prominent ? Color.black : Color.primary)
      .background(
        Capsule().fill(
          prominent ? AnyShapeStyle(MobilePalette.brass) : AnyShapeStyle(.thinMaterial)))
      .opacity(configuration.isPressed ? 0.7 : 1)
      .contentShape(Capsule())
  }
}

/// The Mac's title type.
enum Typography {
  static func albumTitle(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .serif) }
}
