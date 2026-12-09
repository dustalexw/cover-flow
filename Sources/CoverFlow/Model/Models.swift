import Foundation

/// A single audio file in the collection. Importers determine whether the URL
/// references the original source or an owned local copy.
struct Track: Identifiable, Codable, Hashable {
    let id: UUID
    var fileURL: URL
    var title: String
    var artist: String
    var albumTitle: String
    var albumArtist: String?
    var trackNumber: Int?
    var discNumber: Int?
    var duration: Double
    var year: Int?
    var genre: String?
    var dateAdded: Date
    var isDemo: Bool
    var missingMetadata: Bool
    /// Used to detect the same recording imported from two different paths.
    var fingerprint: String

    var sortKey: (Int, Int, String) {
        (discNumber ?? 1, trackNumber ?? Int.max, fileURL.lastPathComponent.lowercased())
    }
}

/// A group of tracks presented as one record.
struct Album: Identifiable, Codable, Hashable {
    let id: UUID
    /// The key tracks are grouped by at import time. Stays stable when the user edits the display fields.
    var groupKey: String
    /// Group keys of albums merged into this one, so tracks imported later that would
    /// have joined them join this album instead. Optional so older libraries decode.
    var mergedGroupKeys: [String]? = nil
    var title: String
    var artist: String
    var year: Int?
    var genre: String?
    var trackIDs: [UUID]
    var artworkFile: String?
    var artworkPixelWidth: Int?
    var artworkPixelHeight: Int?
    var artworkVersion: Int
    var tintHex: String?
    var dateAdded: Date
    var lastPlayed: Date?
    var isDemo: Bool
    var missingMetadata: Bool
    var userEdited: Bool
    /// Optional so libraries saved before album customization still decode unchanged.
    var appearance: AlbumAppearance? = nil
    /// Back cover and disc (CD/vinyl label) art. Optional so older libraries decode unchanged.
    var extraImages: [AlbumImage]? = nil
    /// Artwork of a particular edition (vinyl, cassette or CD): its front, back and the
    /// record label, tape or disc. A separate optional list, so older libraries (and older
    /// versions of the app) read the file unchanged.
    var formatImages: [AlbumImage]? = nil
    /// Spine scans: the album's own (format `.cd`) and its vinyl or cassette editions'.
    /// A list of its own, so older versions of the app read the file unchanged.
    var spineImages: [AlbumImage]? = nil
    /// The typefaces matched to the lettering on the front cover (Cover Lettering).
    var lettering: CoverLettering? = nil
    /// The artist's logo, shown in place of the artist's name unless hidden.
    var artistLogo: AlbumImage? = nil
    /// The logo is kept but the name is shown (Show Artist Name).
    var hidesArtistLogo: Bool? = nil
    /// The logo to show instead of the artist's name, if any.
    var shownArtistLogo: AlbumImage? { hidesArtistLogo == true ? nil : artistLogo }
    /// The album's title as a logo (cut from the cover or a file), shown in place of the
    /// title unless hidden.
    var albumLogo: AlbumImage? = nil
    var hidesAlbumLogo: Bool? = nil
    var shownAlbumLogo: AlbumImage? { hidesAlbumLogo == true ? nil : albumLogo }

    /// An edition's front, back or medium (`.disc`) image.
    func formatImage(_ media: PhysicalMedia, _ kind: AlbumImageKind) -> AlbumImage? {
        formatImages?.first { $0.format == media && $0.kind == kind }
    }

    var backImage: AlbumImage? { extraImages?.first { $0.kind == .back } }
    /// The spine scan for an album shown as `media`: a vinyl or cassette edition's own,
    /// otherwise the album's (CD) spine.
    func spineImage(for media: PhysicalMedia) -> AlbumImage? {
        let format: PhysicalMedia = media == .vinyl || media == .cassette ? media : .cd
        return spineImages?.first { $0.format == format }
    }
    /// Disc art in disc order (disc 1 first).
    var discImages: [AlbumImage] {
        let own = (extraImages ?? []).filter { $0.kind == .disc }
        // Without its own disc art, a CD edition's (Format Artwork) is used.
        let list = own.isEmpty ? (formatImages ?? []).filter { $0.format == .cd && $0.kind == .disc } : own
        return list.sorted { ($0.disc ?? 1) < ($1.disc ?? 1) }
    }
    /// Booklet pages in page order.
    var bookletPages: [AlbumImage] {
        (extraImages ?? []).filter { $0.kind == .booklet }.sorted { ($0.disc ?? 1) < ($1.disc ?? 1) }
    }
    var hasExtraImages: Bool { !(extraImages ?? []).isEmpty }

    var hasArtwork: Bool { artworkFile != nil }
    var artworkAspect: CGFloat {
        guard let w = artworkPixelWidth, let h = artworkPixelHeight, w > 0, h > 0 else { return 1 }
        return CGFloat(w) / CGFloat(h)
    }
    var artworkKey: String { "\(id.uuidString)-\(artworkVersion)" }
    var panelAppearance: AlbumAppearance { appearance ?? AlbumAppearance() }
}

enum AlbumImageKind: String, Codable, Hashable, Sendable {
    /// The back cover, a disc (CD/vinyl label), or a page of the booklet (insert).
    /// `front` is only used for an edition's own front (see Album.formatImages), and
    /// `spine` only in Album.spineImages, and `logo` only in Album.artistLogo and albumLogo.
    case back, disc, booklet, front, spine, logo
}

/// The typefaces that look most like the title and artist lettering on an album's front
/// cover, found by reading the cover's text and comparing it with installed fonts.
struct CoverLettering: Codable, Hashable, Sendable {
    /// The artwork it was matched from; a new cover is matched again.
    var artworkVersion: Int
    /// Nil when the cover has no lettering close enough to a font to use.
    var title: LetteringFont?
    var artist: LetteringFont?
}

struct LetteringFont: Codable, Hashable, Sendable {
    /// PostScript name of the installed font.
    var fontName: String
    /// Name shown to people, like "Futura Condensed ExtraBold".
    var displayName: String
    /// The cover sets it in capitals.
    var uppercase: Bool
    /// How closely the font's shapes match the cover, 0…1.
    var similarity: Double
    /// The text on the cover it was matched from.
    var coverText: String
}

/// An extra picture of the record: its back cover or a disc label. Stored next to the
/// front cover in the Artwork folder.
struct AlbumImage: Codable, Hashable, Sendable {
    var kind: AlbumImageKind
    /// File name inside the Artwork folder.
    var file: String
    /// Disc number for disc art, page number for booklet pages (1 when unknown).
    var disc: Int?
    var pixelWidth: Int
    var pixelHeight: Int
    /// Set for an edition's artwork (Album.formatImages).
    var format: PhysicalMedia? = nil
}

struct AlbumAppearance: Codable, Hashable {
    var backgroundHex: String?
    var textHex: String?
    var accentHex: String?
    var sceneEnabled = true
    var sceneStrength = 0.55
    var sceneVariation = 0
    /// Optional so albums saved before this setting existed still decode. Off by default:
    /// the first refinement of an album takes several seconds of Neural Engine time.
    var sceneRefinement: Bool?
    /// Optional for the same reason; nil means the default, `.extend`.
    var refinementStyle: SceneRefinementStyle?
    /// Immersive choices are independent of the album panel. Nil preserves the
    /// previous lightweight extension unless panel refinement was already enabled.
    var immersiveRefinementStyle: SceneRefinementStyle?
    /// Paint the album panel's scene with FLUX.2 outpainting (when this Mac can).
    var paintsScene: Bool?
    /// Bumped by Retry Scene in the immersive view, for a fresh scene there.
    var immersiveVariation: Int?
    /// The person's own description of the scene, used when FLUX.2 paints it.
    var scenePrompt: String?
    var paintsWithFlux: Bool { paintsScene ?? false }
    /// The custom description, or nil when it is empty.
    var customScenePrompt: String? {
        let trimmed = scenePrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
    var immersiveStyle: SceneRefinementStyle { immersiveRefinementStyle ?? .extend }
    var immersiveRequestedRefinement: SceneRefinementStyle? {
        immersiveRefinementStyle ?? (refinesScene ? .extend : nil)
    }
    var immersiveKey: String {
        key + "|immersive-" + (immersiveRequestedRefinement?.rawValue ?? "none")
            + (immersiveVariation.map { "|retry\($0)" } ?? "")
    }

    var strength: Double { sceneStrength.isFinite ? min(1, max(0, sceneStrength)) : 0.55 }
    var refinesScene: Bool { sceneRefinement ?? false }
    var style: SceneRefinementStyle { refinementStyle ?? .extend }
    /// The refinement to request, or nil for the quilted scene.
    var requestedRefinement: SceneRefinementStyle? { refinesScene ? style : nil }
    var key: String {
        "\(backgroundHex ?? "auto")|\(textHex ?? "auto")|\(accentHex ?? "auto")|\(sceneEnabled)|\(strength)|\(sceneVariation)|\(requestedRefinement?.rawValue ?? "none")"
            + (paintsWithFlux ? "|flux" : "") + (customScenePrompt.map { "|prompt\($0.stableHash)" } ?? "")
    }
}

/// How Stable Diffusion reinterprets a scene.
enum SceneRefinementStyle: String, Codable, CaseIterable, Identifiable {
    /// Continues the cover's own imagery past its edges, in the same style.
    case extend
    /// Keeps the quilted scene's look and mostly smooths it.
    case subtle
    /// Repaints the surroundings as decorative imagery continuing the cover.
    case ornate
    var id: String { rawValue }
    var label: String {
        switch self {
        case .extend: return "Extend"
        case .subtle: return "Subtle"
        case .ornate: return "Ornate"
        }
    }
    var summary: String {
        switch self {
        case .extend: return "Continues the cover past its edges in the same style, as if the artwork were larger."
        case .subtle: return "Keeps the generated scene’s look and smooths it."
        case .ornate: return "Repaints the surroundings as decorative imagery that echoes the cover."
        }
    }
    /// How much more strongly a successful refinement is shown behind the panel,
    /// so its detail reads; text contrast is still protected per pixel.
    var emphasis: Double {
        switch self {
        case .extend: return 1.3
        case .subtle: return 1
        case .ornate: return 1.4
        }
    }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case artist, title, recentlyAdded, recentlyPlayed
    var id: String { rawValue }
    var label: String {
        switch self {
        case .artist: return "Artist"
        case .title: return "Title"
        case .recentlyAdded: return "Recently Added"
        case .recentlyPlayed: return "Recently Played"
        }
    }
}

enum BrowseMode: String, CaseIterable, Identifiable {
    case coverFlow, grid
    /// Albums as spines on shelves, like a CD rack.
    case spines
    var id: String { rawValue }
}

enum RepeatMode: String, Codable {
    case off, all, one
    var next: RepeatMode {
        switch self { case .off: return .all; case .all: return .one; case .one: return .off }
    }
    var label: String {
        switch self { case .off: return "Repeat Off"; case .all: return "Repeat All"; case .one: return "Repeat One" }
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }
    var label: String {
        switch self { case .dark: return "Dark"; case .light: return "Light"; case .system: return "Match System" }
    }
}

struct IDRef: Identifiable, Hashable {
    let id: UUID
}

enum AppPaths {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Test bundles can exercise the real app without changing the user's library.
        let override = Bundle.main.object(forInfoDictionaryKey: "CoverFlowDataDirectory") as? String
        let dir = override.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? base.appendingPathComponent("CoverFlow", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    static var library: URL { root.appendingPathComponent("Library.json") }
    static var playback: URL { root.appendingPathComponent("Playback.json") }
    static var artwork: URL {
        let dir = root.appendingPathComponent("Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    static var demo: URL {
        let dir = root.appendingPathComponent("Demo Collection", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
