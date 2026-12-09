import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ImageIO

/// The album's title and artist under the Cover Flow carousel. With Cover Lettering on,
/// they're set in the fonts that match the cover's own lettering; an artist logo, when
/// the album has one, stands in for the artist's name.
struct AlbumCaptionTitles: View {
    let album: Album
    var titleSize: CGFloat = 26
    var alignment: HorizontalAlignment = .center
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var state: AppState
    @AppStorage(CoverLetteringMatcher.defaultsKey) private var coverLettering = false

    /// The matched fonts, once they're for the current cover.
    private var lettering: CoverLettering? {
        guard coverLettering, let lettering = album.lettering, lettering.artworkVersion == album.artworkVersion else { return nil }
        return lettering
    }

    var body: some View {
        VStack(alignment: alignment, spacing: 4) {
            if let logo = album.shownAlbumLogo {
                ArtistLogoView(logo: logo, height: titleSize * 1.6, alignment: alignment)
                    .accessibilityLabel(album.title)
                    .help("\(album.title) logo. Right-click to show the title instead.")
            } else if let font = lettering?.title {
                Text(font.text(album.title))
                    .font(font.font(size: titleSize))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help("Cover Lettering: \(font.displayName), matched to “\(font.coverText)” on the cover")
            } else {
                Text(album.title)
                    .font(Typography.albumTitle(titleSize))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if let logo = album.shownArtistLogo {
                ArtistLogoView(logo: logo, height: titleSize * 1.15, alignment: alignment)
                    .accessibilityLabel(album.artist)
                    .help("\(album.artist) logo. Right-click to show the name instead.")
            } else if let font = lettering?.artist {
                Text(font.text(album.artist))
                    .font(font.font(size: 15))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help("Cover Lettering: \(font.displayName)")
            } else {
                Text(album.artist)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contextMenu { ArtistLogoMenuItems(album: album) }
        .task(id: coverLettering ? album.artworkKey : "") {
            if coverLettering { library.requestLettering(album.id) }
        }
    }
}

/// An artist or album logo (usually a transparent PNG), at a set height and never wider
/// than a caption. Empty transparent margins are trimmed first, since many logos sit
/// off-centre on a wide canvas, so the logo lines up with the title. A soft shadow keeps
/// white logos readable on light backgrounds.
struct ArtistLogoView: View {
    let logo: AlbumImage
    var height: CGFloat = 30
    var alignment: HorizontalAlignment = .center
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.colorScheme) private var scheme
    @State private var image: (file: String, image: NSImage)?

    var body: some View {
        let shown = image?.file == logo.file ? image?.image : TrimmedLogoCache.shared.cached(logo.file)
        Group {
            if let shown, shown.size.height > 0 {
                let aspect = shown.size.width / shown.size.height
                let width = min(320, height * aspect)
                Image(nsImage: shown)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: width, height: min(height, width / max(aspect, 0.1)))
                    .shadow(color: .black.opacity(scheme == .light ? 0.55 : 0.25), radius: 1.5, y: 0.5)
            } else {
                Color.clear.frame(width: 1)
            }
        }
        .frame(height: height, alignment: Alignment(horizontal: alignment, vertical: .center))
        .task(id: logo.file) {
            guard TrimmedLogoCache.shared.cached(logo.file) == nil else { return }
            let url = library.artwork.fileURL(logo.file), file = logo.file
            if let trimmed = await Task.detached(priority: .userInitiated, operation: { TrimmedLogoCache.trimmed(url) }).value {
                TrimmedLogoCache.shared.store(trimmed, for: file)
                image = (file, trimmed)
            }
        }
    }
}

/// A spine scan with its margins trimmed, and the colour along its edges (to fill the
/// rest of a spine slot it doesn't stretch all the way into).
final class TrimmedScan: @unchecked Sendable {
    let image: NSImage
    let edge: NSColor
    init(image: NSImage, edge: NSColor) { self.image = image; self.edge = edge }
}

/// Logos with their empty transparent margins cut off, and spine scans with their plain
/// margins cut off, kept in memory by file name.
final class TrimmedLogoCache: @unchecked Sendable {
    static let shared = TrimmedLogoCache()
    private let cache = NSCache<NSString, NSImage>()
    private let scans = NSCache<NSString, TrimmedScan>()

    func cached(_ file: String) -> NSImage? { cache.object(forKey: file as NSString) }
    func store(_ image: NSImage, for file: String) { cache.setObject(image, forKey: file as NSString) }
    func cachedScan(_ file: String) -> TrimmedScan? { scans.object(forKey: file as NSString) }
    func store(_ scan: TrimmedScan, for file: String) { scans.setObject(scan, forKey: file as NSString) }

    /// The image cropped to its visible pixels (alpha above about 3%), at most 1200
    /// pixels on its longer side.
    static func trimmed(_ url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let full = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1200,
              ] as CFDictionary) else { return nil }
        let width = full.width, height = full.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = rgba.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(full, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        var crop = CGRect(x: 0, y: 0, width: width, height: height)
        if drawn {
            var minX = width, maxX = -1, minY = height, maxY = -1
            for y in 0..<height {
                for x in 0..<width where rgba[(y * width + x) * 4 + 3] > 8 {
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            // Rows are stored top first, matching cropping(to:).
            if maxX >= minX, maxY >= minY {
                crop = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
            }
        }
        let image = full.cropping(to: crop) ?? full
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// A scan with the plain margins around it cut off: rows and columns along each edge
    /// that are nearly all the scanner's background colour (taken from the corners). A
    /// spine scanned on a wide white bed would otherwise be squeezed into a sliver.
    static func trimmedScan(_ url: URL) -> TrimmedScan? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let full = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
              ] as CFDictionary) else { return nil }
        let width = full.width, height = full.height
        guard width >= 4, height >= 4 else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = rgba.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(full, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        let whole = NSImage(cgImage: full, size: NSSize(width: width, height: height))
        guard drawn else { return TrimmedScan(image: whole, edge: .black) }
        // The background: the most common of the four corner colours.
        func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let i = (y * width + x) * 4
            return (Int(rgba[i]), Int(rgba[i + 1]), Int(rgba[i + 2]))
        }
        /// The average colour along the edges of the box from (x0, y0) to (x1, y1).
        func edgeColour(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> NSColor {
            var r = 0, g = 0, b = 0, n = 0
            func add(_ x: Int, _ y: Int) { let p = pixel(x, y); r += p.0; g += p.1; b += p.2; n += 1 }
            for x in x0...x1 { add(x, y0); add(x, y1) }
            for y in y0...y1 { add(x0, y); add(x1, y) }
            let d = CGFloat(max(1, n)) * 255
            return NSColor(srgbRed: CGFloat(r) / d, green: CGFloat(g) / d, blue: CGFloat(b) / d, alpha: 1)
        }
        let corners = [pixel(0, 0), pixel(width - 1, 0), pixel(0, height - 1), pixel(width - 1, height - 1)]
        func close(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Bool {
            abs(a.0 - b.0) <= 38 && abs(a.1 - b.1) <= 38 && abs(a.2 - b.2) <= 38
        }
        guard let paper = corners.max(by: { a, b in corners.filter { close($0, a) }.count < corners.filter { close($0, b) }.count }),
              corners.filter({ close($0, paper) }).count >= 2 else { return TrimmedScan(image: whole, edge: edgeColour(0, 0, width - 1, height - 1)) }
        // A line is margin while fewer than 3% of its pixels differ from the background.
        func columnIsMargin(_ x: Int, _ y0: Int, _ y1: Int) -> Bool {
            var differ = 0
            for y in y0..<y1 where !close(pixel(x, y), paper) { differ += 1 }
            return differ * 33 < (y1 - y0)
        }
        func rowIsMargin(_ y: Int, _ x0: Int, _ x1: Int) -> Bool {
            var differ = 0
            for x in x0..<x1 where !close(pixel(x, y), paper) { differ += 1 }
            return differ * 33 < (x1 - x0)
        }
        var left = 0, right = width - 1, top = 0, bottom = height - 1
        while left < right && columnIsMargin(left, 0, height) { left += 1 }
        while right > left && columnIsMargin(right, 0, height) { right -= 1 }
        while top < bottom && rowIsMargin(top, left, right + 1) { top += 1 }
        while bottom > top && rowIsMargin(bottom, left, right + 1) { bottom -= 1 }
        let crop = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        // Keep the scan as it is if trimming would leave almost nothing (a blank image).
        guard crop.width >= 4, crop.height >= 4, crop.width * crop.height >= CGFloat(width * height) * 0.02,
              let image = full.cropping(to: crop) else { return TrimmedScan(image: whole, edge: edgeColour(0, 0, width - 1, height - 1)) }
        return TrimmedScan(image: NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)),
                           edge: edgeColour(left, top, right, bottom))
    }
}

/// Album and artist logo items for an album's menus.
struct ArtistLogoMenuItems: View {
    let album: Album
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var state: AppState

    var body: some View {
        if album.albumLogo != nil {
            if album.hidesAlbumLogo == true {
                Button("Show Album Logo") { library.setAlbumLogoHidden(album.id, false) }
            } else {
                Button("Show Album Title") { library.setAlbumLogoHidden(album.id, true) }
            }
        }
        Button(album.albumLogo == nil ? "Use Album Logo…" : "Change Album Logo…") { state.albumLogoAlbum = IDRef(id: album.id) }
        if album.artistLogo != nil {
            if album.hidesArtistLogo == true {
                Button("Show Artist Logo") { library.setArtistLogoHidden(forArtistOf: album.id, false) }
            } else {
                Button("Show Artist Name") { library.setArtistLogoHidden(forArtistOf: album.id, true) }
            }
        }
        Button(album.artistLogo == nil ? "Use Artist Logo…" : "Change Artist Logo…") { state.artistLogoAlbum = IDRef(id: album.id) }
    }
}

/// Picks a logo for an album's artist from TheAudioDB and fanart.tv (with a key), or a
/// file. It replaces the artist's name on every album by that artist.
struct ArtistLogoPicker: View {
    let albumID: UUID
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ExtraArtSettings.fanartKeyDefaultsKey) private var fanartKey = ""
    @State private var artist = ""
    @State private var candidates: [ArtistLogoCandidate] = []
    @State private var previews: [URL: NSImage] = [:]
    @State private var chosen: ArtistLogoCandidate?
    @State private var file: (name: String, data: Data)?
    @State private var searching = false
    @State private var saving = false
    @State private var importing = false
    @State private var message: String?

    private var album: Album? { library.album(albumID) }
    private var albumCount: Int { library.albumIDs(byArtistOf: albumID).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Artist Logo").font(Typography.albumTitle(22))
                Spacer()
                Button("Close") { dismiss() }
            }
            Text("A logo shown in place of the artist’s name under the covers\(albumCount > 1 ? ", on all \(albumCount) albums by this artist" : ""). Right-click the name or logo to switch between them.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Artist", text: $artist).textFieldStyle(.roundedBorder).onSubmit { search() }
                Button("Search") { search() }.disabled(searching || artist.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.75))
                RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.9)).frame(maxWidth: .infinity).padding(.leading, 300)
                if let image = shownImage {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                        .padding(18)
                } else if let current = album?.artistLogo, file == nil, chosen == nil {
                    ArtistLogoView(logo: current, height: 90)
                } else {
                    Text(searching ? "Looking for logos…" : "No logo chosen").foregroundStyle(.secondary)
                }
            }
            .frame(height: 140)
            .accessibilityHidden(true)
            if candidates.isEmpty && !searching {
                Text(fanartKey.trimmingCharacters(in: .whitespaces).isEmpty
                     ? "TheAudioDB has no logo for “\(artist)”. A free fanart.tv key (Settings › Back Covers & Disc Art) adds many more. You can also choose a file."
                     : "No logo found for “\(artist)”. Check the spelling, or choose a file.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(candidates) { candidate in
                        Button { chosen = candidate; file = nil } label: {
                            VStack(spacing: 3) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.35))
                                    if let image = previews[candidate.url] {
                                        Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(6)
                                    } else { ProgressView().controlSize(.small) }
                                }
                                .frame(width: 150, height: 60)
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(chosen == candidate ? Color.accentColor : .clear, lineWidth: 3))
                                Text(candidate.source.rawValue).font(.caption2.weight(chosen == candidate ? .semibold : .regular))
                                Text(candidate.note).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: 156)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(candidate.note) from \(candidate.source.rawValue)")
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(height: candidates.isEmpty ? 0 : 104)
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            HStack {
                Button("Choose File…") { importing = true }
                if album?.artistLogo != nil {
                    Button("Remove Logo") { save(nil) }
                }
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }
                Button("Use Logo") { use() }
                    .buttonStyle(.borderedProminent)
                    .disabled(saving || (chosen == nil && file == nil))
            }
            .disabled(saving)
        }
        .padding(24)
        .frame(width: 620)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), data.count <= 20 * 1024 * 1024, NSImage(data: data) != nil else {
                message = "That file isn’t an image Cover Flow can use."
                return
            }
            file = (url.lastPathComponent, data); chosen = nil; message = nil
        }
        .task {
            artist = album?.artist ?? ""
            search()
        }
    }

    private var shownImage: NSImage? {
        if let file { return NSImage(data: file.data) }
        if let chosen { return previews[chosen.url] }
        return nil
    }

    private func search() {
        let name = artist, key = fanartKey
        searching = true; message = nil; candidates = []; chosen = nil
        Task {
            let found = await MusicLookupClient.shared.artistLogos(artist: name, fanartKey: key)
            guard name == artist else { return }
            searching = false
            candidates = found
            if album?.artistLogo == nil { chosen = found.first }
            for candidate in found {
                for url in [candidate.previewURL, candidate.url].compactMap({ $0 }) {
                    if let data = try? await MusicLookupClient.shared.image(url), let image = NSImage(data: data) {
                        previews[candidate.url] = image
                        break
                    }
                }
            }
        }
    }

    private func use() {
        if let file { save(file.data); return }
        guard let chosen else { return }
        saving = true; message = nil
        Task {
            do { save(try await MusicLookupClient.shared.image(chosen.url)) }
            catch { saving = false; message = "Couldn’t download that logo: \(error.localizedDescription)" }
        }
    }

    private func save(_ data: Data?) {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await library.replaceArtistLogo(forArtistOf: albumID, with: data)
                dismiss()
            } catch { message = error.localizedDescription }
        }
    }
}

/// Picks a logo for the album's title: its lettering cut out of the front cover, or a
/// file. It's shown in place of the title under the covers.
struct AlbumLogoPicker: View {
    let albumID: UUID
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var cutOut: Data?
    @State private var file: (name: String, data: Data)?
    @State private var useCutOut = true
    @State private var reading = true
    @State private var saving = false
    @State private var importing = false
    @State private var message: String?

    private var album: Album? { library.album(albumID) }
    private var chosen: Data? { file?.data ?? (useCutOut ? cutOut : nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Album Logo").font(Typography.albumTitle(22))
                Spacer()
                Button("Close") { dismiss() }
            }
            Text("The title’s own lettering, cut out of the front cover, or an image of your choice, shown in place of the album title under the covers. Right-click the title or logo to switch between them.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.75))
                RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.9)).padding(.leading, 300)
                if let data = chosen, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(18)
                } else if let current = album?.albumLogo, file == nil {
                    ArtistLogoView(logo: current, height: 90)
                } else {
                    Text(reading ? "Reading the cover…" : "No logo chosen").foregroundStyle(.secondary)
                }
            }
            .frame(height: 150)
            .accessibilityHidden(true)
            if !reading && cutOut == nil && file == nil {
                Text(album?.hasArtwork == true
                     ? "Cover Flow couldn’t find “\(album?.title ?? "")” written on the front cover. Choose an image file instead."
                     : "This album has no front cover to take the title from. Choose an image file instead.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            HStack {
                if cutOut != nil, file != nil || !useCutOut {
                    Button("Use Cut-Out from Cover") { file = nil; useCutOut = true }
                }
                Button("Choose File…") { importing = true }
                if album?.albumLogo != nil {
                    Button("Remove Logo") { save(nil) }
                }
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }
                Button("Use Logo") { if let chosen { save(chosen) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(saving || chosen == nil)
            }
            .disabled(saving)
        }
        .padding(24)
        .frame(width: 620)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), data.count <= 20 * 1024 * 1024, NSImage(data: data) != nil else {
                message = "That file isn’t an image Cover Flow can use."
                return
            }
            file = (url.lastPathComponent, data); message = nil
        }
        .task {
            guard let album, let artworkFile = album.artworkFile else { reading = false; return }
            let url = library.artwork.fileURL(artworkFile), title = album.title
            cutOut = await Task.detached(priority: .userInitiated) {
                CoverLetteringMatcher.titleLogo(imageURL: url, title: title)
            }.value
            // An album that has a logo already keeps showing it until you pick the cut-out.
            useCutOut = album.albumLogo == nil
            reading = false
        }
    }

    private func save(_ data: Data?) {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await library.replaceAlbumLogo(albumID, with: data)
                dismiss()
            } catch { message = error.localizedDescription }
        }
    }
}

/// The artist and album logo pickers, presented from the main window (kept out of
/// RootView's body so it stays quick to type-check). Inactive while the album panel,
/// which presents its own, is open.
struct LogoPickerSheets: ViewModifier {
    let active: Bool
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var state: AppState

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { active ? state.artistLogoAlbum : nil },
                                 set: { state.artistLogoAlbum = $0 })) { ref in
                ArtistLogoPicker(albumID: ref.id).environmentObject(library)
            }
            .sheet(item: Binding(get: { active ? state.albumLogoAlbum : nil },
                                 set: { state.albumLogoAlbum = $0 })) { ref in
                AlbumLogoPicker(albumID: ref.id).environmentObject(library)
            }
            .sheet(item: Binding(get: { active ? state.spineCrop : nil },
                                 set: { state.spineCrop = $0 })) { request in
                SpineCropSheet(request: request).environmentObject(library)
            }
            .sheet(item: Binding(get: { active ? state.autoArtwork : nil },
                                 set: { state.autoArtwork = $0 })) { request in
                AutoArtworkView(request: request).environmentObject(library)
            }
            .sheet(item: Binding(get: { active ? state.albumArtistFix : nil },
                                 set: { state.albumArtistFix = $0 })) { request in
                AlbumArtistFixView(request: request).environmentObject(library).environmentObject(state)
            }
            .sheet(item: Binding(get: { active ? state.mergeAlbums : nil },
                                 set: { state.mergeAlbums = $0 })) { request in
                MergeAlbumsView(request: request).environmentObject(library).environmentObject(state)
            }
    }
}
