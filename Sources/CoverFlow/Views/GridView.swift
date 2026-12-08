import SwiftUI
import AppKit

struct GridView: View {
    let albums: [Album]
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var state: AppState

    @State private var frames: [UUID: CGRect] = [:]
    @State private var marqueeStart: CGPoint?
    @State private var marqueeEnd: CGPoint?
    @State private var dragBase = Set<UUID>()
    @State private var suppressClick = false
    /// The album the keyboard last moved to; scrolled into view.
    @State private var keyboardTarget: UUID?
    @State private var columnCount = 1
    @FocusState private var focused: Bool
    /// Cover size in the grid; View › Larger / Smaller Grid Covers.
    @AppStorage("gridCoverSize") private var coverSize = 240.0
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: CGFloat(coverSize), maximum: CGFloat(coverSize) * 1.5), spacing: 20, alignment: .top)]
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                        ForEach(albums) { album in
                            GridCell(album: album, isPlayingAlbum: album.id == player.currentAlbumID,
                                     isSelected: state.selection.ids.contains(album.id),
                                     pointSize: CGFloat(coverSize) * 1.5) {
                                guard !suppressClick else { return }
                                focused = true
                                let flags = NSApp.currentEvent?.modifierFlags ?? []
                                state.selection.select(album.id, ordered: albums.map(\.id),
                                                       extend: flags.contains(.shift), toggle: flags.contains(.command))
                                state.browsedAlbumID = album.id
                                if !flags.contains(.shift) && !flags.contains(.command) {
                                    state.detailAlbum = IDRef(id: album.id)
                                }
                            }
                            .id(album.id)
                            .background(GeometryReader { cell in
                                Color.clear.preference(key: AlbumFramesKey.self,
                                                       value: [album.id: cell.frame(in: .named("albumGrid"))])
                            })
                        }
                    }
                    .padding(20)
                    .frame(minHeight: geometry.size.height, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .coordinateSpace(name: "albumGrid")
                    .onPreferenceChange(AlbumFramesKey.self) { frames = $0 }
                    .overlay(alignment: .topLeading) {
                        if let start = marqueeStart, let end = marqueeEnd {
                            let rect = selectionRect(start, end)
                            Rectangle().fill(Color.accentColor.opacity(0.12))
                                .overlay(Rectangle().stroke(Color.accentColor.opacity(0.8), lineWidth: 1))
                                .frame(width: rect.width, height: rect.height)
                                .offset(x: rect.minX, y: rect.minY)
                                .allowsHitTesting(false)
                        }
                    }
                    .simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("albumGrid"))
                        .onChanged { value in
                            if marqueeStart == nil {
                                focused = true
                                marqueeStart = value.startLocation
                                let flags = NSApp.currentEvent?.modifierFlags ?? []
                                dragBase = flags.contains(.shift) || flags.contains(.command) ? state.selection.ids : []
                            }
                            suppressClick = true
                            marqueeEnd = value.location
                            let rect = selectionRect(value.startLocation, value.location)
                            let hits = Set(frames.filter { rect.intersects($0.value) }.map(\.key))
                            state.selection.marquee(intersecting: hits, addingTo: dragBase)
                        }
                        .onEnded { _ in
                            if let first = albums.first(where: { state.selection.ids.contains($0.id) }) {
                                state.browsedAlbumID = first.id
                                state.selection.finishMarquee(ordered: albums.map(\.id))
                            }
                            marqueeStart = nil; marqueeEnd = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { suppressClick = false }
                        })
                }
                .onAppear {
                    if let id = state.browsedAlbumID { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: keyboardTarget) {
                    if let id = keyboardTarget { proxy.scrollTo(id) }
                }
                // Columns are at least one cover wide with 20 points between them and 20 of padding.
                .onChange(of: max(1, Int((geometry.size.width - 20) / (CGFloat(coverSize) + 20))), initial: true) { _, count in
                    columnCount = count
                }
                .onChange(of: state.revealRequest) {
                    guard let req = state.revealRequest else { return }
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(req.id, anchor: .center) }
                }
            }
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(.space) { player.togglePlayPause(); return .handled }
        .onKeyPress(.escape) { state.selection.clear(); return .handled }
        .onKeyPress(.return) {
            if let id = state.browsedAlbumID { state.detailAlbum = IDRef(id: id) }
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end], phases: [.down, .repeat]) { press in
            move(press.key, extend: press.modifiers.contains(.shift))
            return .handled
        }
        .onKeyPress(phases: .down) { event in
            guard event.modifiers.contains(.command), event.characters.lowercased() == "a" else { return .ignored }
            state.selection.selectAll(albums.map(\.id))
            return .handled
        }
    }

    /// Arrow keys, Home and End move the selection through the grid; Shift extends it.
    private func move(_ key: KeyEquivalent, extend: Bool) {
        guard !albums.isEmpty else { return }
        let ids = albums.map(\.id)
        let current = state.browsedAlbumID.flatMap { ids.firstIndex(of: $0) }
        let last = ids.count - 1
        let target: Int
        switch key {
        case .leftArrow: target = current.map { $0 - 1 } ?? 0
        case .rightArrow: target = current.map { $0 + 1 } ?? 0
        case .upArrow: target = current.map { $0 >= columnCount ? $0 - columnCount : $0 } ?? 0
        case .downArrow: target = current.map { $0 + columnCount <= last ? $0 + columnCount : last } ?? 0
        case .home: target = 0
        default: target = last
        }
        let id = ids[target.clamped(0, last)]
        if extend, state.selection.anchor == nil, let current { state.selection.select(ids[current], ordered: ids) }
        state.selection.select(id, ordered: ids, extend: extend)
        state.browsedAlbumID = id
        keyboardTarget = id
    }

    private func selectionRect(_ start: CGPoint, _ end: CGPoint) -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }
}

private struct AlbumFramesKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct GridCell: View {
    let album: Album
    let isPlayingAlbum: Bool
    let isSelected: Bool
    var pointSize: CGFloat = 360
    let onSelect: () -> Void
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var state: AppState
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onSelect) {
                ArtworkView(album: album, pointSize: pointSize, cornerRadius: 4)
                    .aspectRatio(1, contentMode: .fit)
                    .shadow(color: .black.opacity(scheme == .dark ? (hover ? 0.6 : 0.4) : 0.18), radius: hover ? 16 : 8, y: hover ? 9 : 5)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("\(album.title) by \(album.artist)\(isPlayingAlbum ? ", now playing" : "")")
            .accessibilityHint("Click shows tracks. Shift-click selects a range. Arrow keys move between albums.")
            .accessibilityAction(named: "Play") {
                if isPlayingAlbum { player.togglePlayPause() } else { player.play(albumID: album.id) }
            }
            .accessibilityValue(isSelected ? "Selected" : "Not selected")
            .accessibilityAction(named: "Show Tracks") { state.detailAlbum = IDRef(id: album.id) }
            .overlay(alignment: .bottomTrailing) {
                if hover || isPlayingAlbum {
                    Button {
                        if isPlayingAlbum { player.togglePlayPause() } else { player.play(albumID: album.id) }
                    } label: {
                        Image(systemName: isPlayingAlbum && player.isPlaying ? "pause.fill" : "play.fill")
                    }
                    .buttonStyle(IconButtonStyle(size: 34, prominent: true))
                    .shadow(radius: 6)
                    .padding(10)
                    .accessibilityLabel(isPlayingAlbum && player.isPlaying ? "Pause \(album.title)" : "Play \(album.title)")
                    .transition(.opacity)
                }
            }
            .scaleEffect(hover ? 1.02 : 1)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(album.title)
                        .font(.scaled(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if album.isDemo { DemoChip() }
                    if album.favorite == true {
                        Image(systemName: "heart.fill").font(.scaled(size: 11))
                            .foregroundStyle(Palette.accent(scheme)).accessibilityLabel("Favorite")
                    }
                }
                Text(album.artist)
                    .font(.scaled(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(7)
        .background(isSelected ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        // An outline as well as a tint, so the selection and keyboard position don't rely on colour alone.
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(isSelected ? 0.9 : 0), lineWidth: 2))
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .contextMenu { AlbumContextMenu(album: album) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(album.title) by \(album.artist)\(isPlayingAlbum ? ", now playing" : "")")
    }
}

/// Volume ▸ for one or more albums: mp3gain and aacgain measure the files and rewrite
/// the volume stored in them. Every command that changes a file asks first.
struct VolumeLevelingMenu: View {
    let albumIDs: [UUID]
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var state: AppState

    var body: some View {
        Menu("Volume") {
            if albumIDs.count == 1 {
                Button("Analyze & Adjust…") {
                    state.volumeFocus = nil
                    state.volumeAlbum = IDRef(id: albumIDs[0])
                }
            } else {
                Button("Analyze \(albumIDs.count) Albums") { library.levelVolume(albumIDs, .analyze) }
            }
            Divider()
            Button("Level Each Song (Track Gain)…") { library.levelVolume(albumIDs, .track) }
            Button(albumIDs.count > 1 ? "Level Album by Album (Album Gain)…" : "Level the Album as a Whole (Album Gain)…") {
                library.levelVolume(albumIDs, .album)
            }
            Divider()
            Button("Undo Volume Changes…") { library.levelVolume(albumIDs, .undo) }
        }
        .disabled(library.importProgress != nil)
    }
}

struct AlbumContextMenu: View {
    let album: Album
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var library: LibraryStore

    private var selectionAlbums: [Album] {
        guard state.selection.ids.contains(album.id), state.selection.ids.count > 1 else { return [album] }
        return library.visibleAlbums(sort: state.sortOrder, search: state.searchText).filter { state.selection.ids.contains($0.id) }
    }
    private var selectionTracks: [UUID] { selectionAlbums.flatMap(\.trackIDs) }

    var body: some View {
        Button(selectionAlbums.count > 1 ? "Play \(selectionAlbums.count) Albums" : "Play") {
            player.setQueue(selectionTracks, startIndex: 0, autoplay: true)
        }
        Button("Shuffle") {
            player.setQueue(selectionTracks, startIndex: 0, autoplay: true, shuffled: true)
        }
        Button("Play Next") { player.playNext(selectionTracks) }
        Button("Add to Queue") { player.addToQueue(selectionTracks) }
        AddToPlaylistMenu(trackIDs: selectionTracks)
        let allFavorite = selectionAlbums.allSatisfy { $0.favorite == true }
        Button(allFavorite ? "Remove from Favorites" : "Add to Favorites") {
            library.setFavorite(selectionAlbums.map(\.id), !allFavorite)
        }
        Divider()
        Button("Show Tracks") { state.detailAlbum = IDRef(id: album.id) }
        Button("Edit Album Info…") { state.editAlbum = IDRef(id: album.id) }
        Button("Colors & Scene…") { state.appearanceAlbum = IDRef(id: album.id) }
        if selectionAlbums.count <= 1 {
            CustomArtworkMenu(album: album)
        }
        if selectionAlbums.contains(where: { !$0.isDemo }) {
            Button("Fill In Missing Back & Disc Art Automatically") {
                library.findExtraArt(selectionAlbums.map(\.id))
            }
            .disabled(library.importProgress != nil)
            VolumeLevelingMenu(albumIDs: selectionAlbums.map(\.id))
        }
        Divider()
        Button(selectionAlbums.count > 1 ? "Remove \(selectionAlbums.count) Albums…" : "Remove from Collection…", role: .destructive) {
            if selectionAlbums.count > 1 { state.selectedAlbumRemoval = selectionAlbums.map(\.id) }
            else { state.confirmRemoval = IDRef(id: album.id) }
        }
    }
}
