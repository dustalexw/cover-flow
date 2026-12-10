import SwiftUI

// Spines and Cover Lettering on iPhone and iPad, as on the Mac: the collection as a
// rack of spines on shelves, and album titles set in the cover's own type.

/// The title and artist under a cover. With Cover Lettering on they're set in the
/// fonts matched to the cover's lettering.
struct MobileCoverCaption: View {
  let album: Album
  @EnvironmentObject private var library: LibraryStore
  @AppStorage(CoverLetteringMatcher.defaultsKey) private var coverLettering = false

  private var lettering: CoverLettering? {
    guard coverLettering, let lettering = album.lettering, lettering.artworkVersion == album.artworkVersion
    else { return nil }
    return lettering
  }

  var body: some View {
    Group {
      if let logo = album.shownAlbumLogo {
        MobileLogoView(logo: logo, height: 34).accessibilityLabel(album.title)
      } else if let font = lettering?.title {
        Text(font.text(album.title)).font(font.font(size: 21))
      } else {
        Text(album.title).font(.system(.title3, design: .serif).weight(.semibold))
      }
    }
    .lineLimit(2)
    .task(id: coverLettering ? album.artworkKey : "") {
      if coverLettering { library.requestLettering(album.id) }
    }
  }

}

/// The artist line: the artist's logo when the album has one, otherwise the name, in
/// the matched artist font when Cover Lettering found one.
struct MobileArtistCaption: View {
  let album: Album
  let lettering: Bool

  var body: some View {
    if let logo = album.shownArtistLogo {
      MobileLogoView(logo: logo, height: 22).accessibilityLabel(album.artist)
    } else if lettering, let matched = album.lettering, matched.artworkVersion == album.artworkVersion,
      let font = matched.artist
    {
      Text(font.text(album.artist)).font(font.font(size: 15)).foregroundStyle(.secondary).lineLimit(1)
    } else {
      Text(album.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
    }
  }
}

/// Spines: every album a spine standing on a shelf, in the collection's order. CDs by
/// default; albums shown as vinyl or cassettes get record or tape-case spines. Tap a
/// spine to open the album; pinch to resize.
struct MobileSpineShelf<MenuContent: View>: View {
  let albums: [Album]
  var selected: UUID? = nil
  var themeColors: CoverFlowThemeColors? = nil
  let onOpen: (Album) -> Void
  @ViewBuilder var menuContent: (Album) -> MenuContent
  @EnvironmentObject private var player: PlayerEngine
  @AppStorage(CoverFlowTheme.defaultsKey) private var theme: CoverFlowTheme = .standard
  @AppStorage(SpineMetrics.scaleKey) private var scale: Double = 1.4
  @AppStorage("mobile.focusedAlbum") private var focusedAlbum = ""
  @State private var pinchBase: Double?
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    GeometryReader { geometry in
      AnalogLookReader { look in
        let medias = albums.map { look.media(for: $0) }
        let margin: CGFloat = 16
        let available = max(120, geometry.size.width - margin * 2)
        let sizes = medias.map { SpineMetrics.size(for: $0, scale: scale) }
        let rows = SpineMetrics.rows(widths: sizes.map(\.width), available: available)
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(rows, id: \.lowerBound) { row in
                let height = row.map { sizes[$0].height }.max() ?? 0
                HStack(alignment: .bottom, spacing: SpineMetrics.spacing) {
                  ForEach(row, id: \.self) { i in
                    MobileSpineView(
                      album: albums[i], media: medias[i], theme: theme, scale: scale,
                      isPlayingAlbum: albums[i].id == player.currentAlbumID,
                      isSelected: albums[i].id == selected,
                      accent: themeColors?.accent.color ?? MobilePalette.brass
                    ) { onOpen(albums[i]) }
                    .contextMenu { menuContent(albums[i]) }
                    .id(albums[i].id)
                  }
                }
                .frame(height: height + SpineMetrics.pullOut, alignment: .bottom)
                .padding(.horizontal, margin)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .bottom) { shelf.frame(height: 0, alignment: .top) }
                .padding(.bottom, SpineMetrics.shelfClearance)
              }
            }
            .padding(.vertical, 18)
          }
          .onAppear {
            if let id = UUID(uuidString: focusedAlbum) { proxy.scrollTo(id, anchor: .center) }
          }
          .onChange(of: focusedAlbum) { _, value in
            if let id = UUID(uuidString: value) {
              withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(id, anchor: .center) }
            }
          }
        }
      }
    }
    .overlay(alignment: .bottomTrailing) {
      HStack(spacing: 10) {
        Button {
          scale = SpineMetrics.clampScale(scale - SpineMetrics.scaleStep)
        } label: {
          Image(systemName: "textformat.size.smaller")
        }.accessibilityLabel("Smaller spines")
        Slider(value: $scale, in: SpineMetrics.scaleRange).frame(width: 110)
          .accessibilityLabel("Spine size")
        Button {
          scale = SpineMetrics.clampScale(scale + SpineMetrics.scaleStep)
        } label: {
          Image(systemName: "textformat.size.larger")
        }.accessibilityLabel("Larger spines")
      }
      .padding(.horizontal, 12).padding(.vertical, 6)
      .background(.regularMaterial, in: Capsule())
      .padding(12)
    }
    .simultaneousGesture(
      MagnifyGesture()
        .onChanged { value in
          let base = pinchBase ?? scale
          if pinchBase == nil { pinchBase = base }
          scale = SpineMetrics.clampScale(base * value.magnification)
        }
        .onEnded { _ in pinchBase = nil }
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Spines")
  }

  @ViewBuilder private var shelf: some View {
    if let themeColors, theme.hasShelf {
      CoverFlowThemeShelf(theme: theme, colors: themeColors, coverSize: 140)
        .frame(height: SpineMetrics.shelfClearance + 40, alignment: .top)
    } else {
      VStack(spacing: 0) {
        Rectangle().fill(Color.primary.opacity(scheme == .dark ? 0.22 : 0.18)).frame(height: 5)
        LinearGradient(
          colors: [Color.black.opacity(scheme == .dark ? 0.45 : 0.14), .clear], startPoint: .top,
          endPoint: .bottom
        ).frame(height: 14)
      }
      .frame(height: SpineMetrics.shelfClearance + 40, alignment: .top)
      .allowsHitTesting(false)
    }
  }
}

/// One album's spine: its colour from the cover, a sliver of the cover at the top, and
/// artist and title running down it; or its scanned spine from Find Artwork Online.
struct MobileSpineView: View {
  let album: Album
  let media: PhysicalMedia
  let theme: CoverFlowTheme
  var scale: Double = 1
  let isPlayingAlbum: Bool
  let isSelected: Bool
  let accent: Color
  let onSelect: () -> Void
  @EnvironmentObject private var player: PlayerEngine
  @AppStorage(CoverLetteringMatcher.defaultsKey) private var coverLettering = false

  private var size: CGSize { SpineMetrics.size(for: media, scale: scale) }
  private var scan: AlbumImage? { album.spineImage(for: media) }
  private var letteringFont: Font? {
    guard coverLettering, let lettering = album.lettering, lettering.artworkVersion == album.artworkVersion,
      let font = lettering.title
    else { return nil }
    return font.font(size: min(size.width * 0.52, 10.5 * max(1, scale)))
  }

  var body: some View {
    let base = ThemeRGB(hex: album.tintHex) ?? AlbumDetailPalette.fallback(album).background
    let color = theme == .minimal ? base.mixed(with: .white, amount: 0.6) : base
    let ink: ThemeRGB = ThemeRGB.white.contrast(with: color) > ThemeRGB.black.contrast(with: color) ? .white : .black
    Button(action: onSelect) {
      ZStack(alignment: .top) {
        Rectangle().fill(color.color)
        if let scan {
          MobileSpineScan(image: scan, size: size)
        }
        finish
        if scan == nil {
          VStack(spacing: 4) {
            if album.hasArtwork && media != .vinyl && size.width >= 10 {
              ArtworkView(album: album, pointSize: size.width, cornerRadius: 0)
                .frame(width: size.width - 4, height: size.width - 4)
                .padding(.top, 2)
            }
            Text(spineText)
              .font(
                letteringFont
                  ?? .system(
                    size: min(size.width * 0.52, 10.5 * max(1, scale)), weight: .semibold,
                    design: theme == .realistic ? .serif : .default)
              )
              .foregroundStyle(ink.color.opacity(0.9))
              .lineLimit(1).minimumScaleFactor(0.55).truncationMode(.tail)
              .frame(width: textLength, height: size.width)
              .rotationEffect(.degrees(90))
              .frame(width: size.width, height: textLength)
          }
        }
        if isPlayingAlbum {
          Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
            .font(.system(size: max(7, size.width * 0.45)))
            .foregroundStyle(accent)
            .padding(2)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 2))
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 4)
        }
      }
      .frame(width: size.width, height: size.height)
      .clipShape(RoundedRectangle(cornerRadius: media == .vinyl ? 0.5 : 1.5))
      .overlay(
        RoundedRectangle(cornerRadius: media == .vinyl ? 0.5 : 1.5)
          .strokeBorder(isSelected ? accent : Color.black.opacity(0.35), lineWidth: isSelected ? 2 : 0.5)
      )
      .offset(y: isSelected ? -SpineMetrics.pullOut : 0)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(album.title) by \(album.artist)\(isPlayingAlbum ? ", now playing" : "")")
    .accessibilityHint("Opens the album")
  }

  private var spineText: String {
    let text = "\(album.artist)  \u{2014}  \(album.title)"
    guard coverLettering, album.lettering?.artworkVersion == album.artworkVersion,
      album.lettering?.title?.uppercase == true
    else { return text }
    return text.uppercased()
  }

  private var textLength: CGFloat {
    max(10, size.height - (album.hasArtwork && media != .vinyl && size.width >= 10 ? size.width + 6 : 0) - 12)
  }

  @ViewBuilder private var finish: some View {
    switch media {
    case .vinyl:
      LinearGradient(
        colors: [Color.black.opacity(0.3), Color.white.opacity(0.06), Color.black.opacity(0.3)],
        startPoint: .leading, endPoint: .trailing)
    case .cassette:
      LinearGradient(
        colors: [Color.white.opacity(0.22), Color.white.opacity(0.04), Color.black.opacity(0.25)],
        startPoint: .leading, endPoint: .trailing)
    default:
      LinearGradient(
        colors: [Color.white.opacity(0.32), Color.white.opacity(0.05), .clear, Color.black.opacity(0.22)],
        startPoint: .leading, endPoint: .trailing)
    }
  }
}

/// A scanned spine in its slot: read upright, stretched at most a little out of
/// proportion (SpineMetrics.fit), the rest of the slot left in the spine's colour.
struct MobileSpineScan: View {
  let image: AlbumImage
  let size: CGSize
  @EnvironmentObject private var library: LibraryStore
  @Environment(\.displayScale) private var displayScale
  @State private var loaded: (file: String, image: UIImage)?

  var body: some View {
    let pixels = ArtworkStore.bucket(max(size.width, size.height) * displayScale)
    let shown = loaded?.file == image.file ? loaded?.image : library.artwork.cachedExtra(image, pixels: pixels)
    ZStack {
      if let shown, shown.size.width > 0, shown.size.height > 0 {
        let lying = shown.size.width > shown.size.height
        let fit = SpineMetrics.fit(
          upright: lying ? CGSize(width: shown.size.height, height: shown.size.width) : shown.size, in: size)
        Image(uiImage: shown).resizable().interpolation(.high)
          .frame(width: lying ? fit.height : fit.width, height: lying ? fit.width : fit.height)
          .rotationEffect(.degrees(lying ? 90 : 0))
          .frame(width: fit.width, height: fit.height)
      }
    }
    .frame(width: size.width, height: size.height)
    .clipped()
    .accessibilityHidden(true)
    .task(id: "\(image.file)@\(pixels)") {
      if let decoded = await library.artwork.extra(image, pixels: pixels) { loaded = (image.file, decoded) }
    }
  }
}
