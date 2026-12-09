import SwiftUI

struct AlbumSelectionBar: View {
    let albums: [Album]
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var player: PlayerEngine

    private var selected: [Album] { albums.filter { state.selection.ids.contains($0.id) } }
    private var tracks: [UUID] { selected.flatMap(\.trackIDs) }

    var body: some View {
        HStack(spacing: 14) {
            Text("\(selected.count) selected").font(.system(size: 12, weight: .semibold))
            Button("Play") { player.setQueue(tracks, startIndex: 0, autoplay: true) }
            Button("Play Next") { player.playNext(tracks) }
            Button("Add to Queue") { player.addToQueue(tracks) }
            Spacer()
            Button("Find Artwork…") { state.autoArtwork = AutoArtworkRequest(albumIDs: selected.filter { !$0.isDemo }.map(\.id)) }
                .disabled(!selected.contains { !$0.isDemo })
                .help("Find Artwork Automatically for the selected albums")
            Button("Merge…") { state.mergeAlbums = MergeAlbumsRequest(albumIDs: selected.map(\.id)) }
                .disabled(selected.count < 2)
                .help("Merge the selected albums into one album")
            Button("Fix Artists…") { state.albumArtistFix = AlbumArtistFixRequest(albumIDs: Set(selected.map(\.id))) }
                .disabled(!selected.contains { !$0.isDemo })
                .help("Fix Album Artists for the selected albums")
            Button("Remove…", role: .destructive) { state.selectedAlbumRemoval = selected.map(\.id) }
            Button("Clear Selection") { state.selection.clear() }
        }
        .controlSize(.small)
        .padding(.horizontal, 20).padding(.vertical, 9)
        .background(.thinMaterial)
    }
}
