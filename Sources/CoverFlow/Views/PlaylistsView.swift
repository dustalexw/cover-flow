import SwiftUI

/// The Playlists window: pick a playlist on the left, then play, reorder or trim its tracks.
struct PlaylistsView: View {
    @ObservedObject var store: PlaylistStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var state: AppState
    @Environment(\.colorScheme) private var scheme
    @State private var selection: UUID?

    private var selected: Playlist? {
        store.playlists.first { $0.id == selection } ?? store.playlists.first
    }

    var body: some View {
        HStack(spacing: 0) {
            List(store.playlists, selection: $selection) { playlist in
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name).font(.scaled(size: 13, weight: .medium)).lineLimit(1)
                    Text(playlist.trackIDs.count == 1 ? "1 track" : "\(playlist.trackIDs.count) tracks")
                        .font(.scaled(size: 11)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .contextMenu {
                    Button("Rename…") {
                        if let name = PlaylistStore.promptForName(suggested: playlist.name, title: "Rename Playlist") {
                            store.rename(playlist.id, to: name)
                        }
                    }
                    Button("Delete Playlist", role: .destructive) { store.delete(playlist.id) }
                }
            }
            .frame(width: 230)
            Divider()
            if let playlist = selected {
                detail(playlist)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "music.note.list").font(.scaled(size: 30, weight: .light)).foregroundStyle(.secondary)
                    Text("No playlists yet").font(Typography.albumTitle(18))
                    Text("Use Add to Playlist on any album or track, or Playlists › New Playlist from Queue.")
                        .font(.scaled(size: 12)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: 320)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 640, minHeight: 420)
        .background(Palette.base(scheme))
        .tint(Palette.accent(scheme))
        .preferredColorScheme(state.colorScheme)
    }

    private func detail(_ playlist: Playlist) -> some View {
        let available = playlist.trackIDs.filter { library.track($0) != nil }
        let length = available.reduce(0.0) { $0 + (library.track($1)?.duration ?? 0) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name).font(Typography.albumTitle(20)).lineLimit(1)
                    Text("\(available.count == 1 ? "1 track" : "\(available.count) tracks") · \(formatLongDuration(length))")
                        .font(.scaled(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { player.setQueue(available, startIndex: 0, autoplay: true) } label: {
                    Label("Play", systemImage: "play.fill")
                }
                .buttonStyle(PillButtonStyle(prominent: true)).disabled(available.isEmpty)
                Button { player.setQueue(available, startIndex: 0, autoplay: true, shuffled: true) } label: {
                    Label("Shuffle", systemImage: "shuffle")
                }
                .buttonStyle(PillButtonStyle()).disabled(available.isEmpty)
            }
            .padding(16)
            Divider()
            List {
                ForEach(Array(playlist.trackIDs.enumerated()), id: \.offset) { index, id in
                    row(index: index, id: id, playlist: playlist, available: available)
                }
                .onMove { store.moveTracks(in: playlist.id, from: $0, to: $1) }
            }
            .scrollContentBackground(.hidden)
            Text("Drag to reorder. Right-click a track to play from it or remove it from the playlist.")
                .font(.scaled(size: 11)).foregroundStyle(.secondary).padding(12)
        }
    }

    private func row(index: Int, id: UUID, playlist: Playlist, available: [UUID]) -> some View {
        let track = library.track(id)
        return HStack(spacing: 10) {
            Text("\(index + 1)").font(.scaled(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 28, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(track?.title ?? "Track no longer in your collection")
                    .font(.scaled(size: 13, weight: player.currentTrackID == id ? .semibold : .regular))
                    .foregroundStyle(track == nil ? Color.secondary : (player.currentTrackID == id ? Palette.accent(scheme) : Color.primary))
                    .lineLimit(1)
                if let track {
                    Text("\(track.artist) — \(track.albumTitle)").font(.scaled(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let track {
                Text(formatTime(track.duration)).font(.scaled(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .contextMenu {
            Button("Play from Here") {
                player.setQueue(available, startIndex: available.firstIndex(of: id) ?? 0, autoplay: true)
            }
            .disabled(track == nil)
            Button("Remove from Playlist") { store.removeTracks(in: playlist.id, at: IndexSet(integer: index)) }
        }
        .accessibilityElement(children: .combine)
    }
}
