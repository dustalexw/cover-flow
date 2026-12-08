import Foundation
#if canImport(CArtworkTags)
import CArtworkTags
#endif

/// ReplayGain during playback: the gain and peak a file's tags carry, turned into the
/// factor its samples are multiplied by.
///
/// The tags say how far a song (or its album) is from the standard loudness, the same
/// 89 dB that mp3gain and aacgain aim for. Nothing in the file's audio changes; this
/// is what makes FLAC and other formats those tools can't rewrite play at an even
/// volume. rsgain writes the tags (see `VolumeGain`), and so do many other programs.
enum ReplayGain {
    enum Mode: String, CaseIterable, Identifiable, Sendable {
        /// Play every file exactly as it is.
        case off
        /// Every song at the same loudness.
        case track
        /// Every album at the same loudness, its songs keeping their relation to each other.
        case album

        var id: String { rawValue }
        var label: String {
            switch self {
            case .off: return "Off"
            case .track: return "Each Song"
            case .album: return "Each Album"
            }
        }
    }

    static let modeDefaultsKey = "replayGain.mode"
    static var mode: Mode {
        Mode(rawValue: UserDefaults.standard.string(forKey: modeDefaultsKey) ?? "") ?? .track
    }

    struct Tags: Equatable, Sendable {
        /// dB to add to reach the standard loudness.
        var trackGain: Double?
        /// The loudest sample, where 1 is full scale.
        var trackPeak: Double?
        var albumGain: Double?
        var albumPeak: Double?

        var isEmpty: Bool { trackGain == nil && albumGain == nil }
    }

    /// The tag names read, as TagLib spells them for every format.
    static let keys = ["REPLAYGAIN_TRACK_GAIN", "REPLAYGAIN_TRACK_PEAK", "REPLAYGAIN_ALBUM_GAIN",
                       "REPLAYGAIN_ALBUM_PEAK", "R128_TRACK_GAIN", "R128_ALBUM_GAIN"]

    /// "-6.54 dB", "+1.20", "-6,5 dB": the number at the front.
    static func number(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        var digits = ""
        for character in trimmed {
            if character.isNumber || character == "." || ((character == "-" || character == "+") && digits.isEmpty) {
                digits.append(character)
            } else { break }
        }
        guard let value = Double(digits), value.isFinite else { return nil }
        return value
    }

    /// Opus files may carry R128 gains instead: 1/256 dB steps against -23 LUFS, which
    /// is 5 dB below ReplayGain's reference.
    static func tags(from values: [String: String]) -> Tags {
        func gain(_ key: String, r128: String) -> Double? {
            if let value = values[key].flatMap(number), abs(value) <= 60 { return value }
            if let value = values[r128].flatMap(number), abs(value) <= 60 * 256 { return value / 256 + 5 }
            return nil
        }
        func peak(_ key: String) -> Double? {
            guard let value = values[key].flatMap(number), value > 0, value < 100 else { return nil }
            return value
        }
        return Tags(trackGain: gain("REPLAYGAIN_TRACK_GAIN", r128: "R128_TRACK_GAIN"), trackPeak: peak("REPLAYGAIN_TRACK_PEAK"),
                    albumGain: gain("REPLAYGAIN_ALBUM_GAIN", r128: "R128_ALBUM_GAIN"), albumPeak: peak("REPLAYGAIN_ALBUM_PEAK"))
    }

    /// The dB the mode asks for, before the limit that keeps the song from clipping.
    static func gain(_ tags: Tags, mode: Mode) -> (decibels: Double, peak: Double?)? {
        switch mode {
        case .off: return nil
        case .track:
            if let gain = tags.trackGain { return (gain, tags.trackPeak) }
            return tags.albumGain.map { ($0, tags.albumPeak) }
        case .album:
            if let gain = tags.albumGain { return (gain, tags.albumPeak) }
            return tags.trackGain.map { ($0, tags.trackPeak) }
        }
    }

    /// What to multiply the samples by. `preamp` moves the loudness aimed for away from
    /// the standard. A song is never turned up past the point where its peak would
    /// clip, and without a peak to go by it is never turned up at all.
    static func factor(_ tags: Tags, mode: Mode, preamp: Double) -> Float {
        guard let wanted = gain(tags, mode: mode) else { return 1 }
        var factor = pow(10, (wanted.decibels + preamp) / 20)
        if let peak = wanted.peak { factor = min(factor, max(1, 1 / peak)) } else { factor = min(factor, 1) }
        return Float(min(8, max(0.01, factor)))
    }

    #if canImport(CArtworkTags)
    private static let lock = NSLock()
    private static var cache: [String: (modified: Date?, size: Int, tags: Tags?)] = [:]

    /// The ReplayGain tags in a file, or nil when it has none or can't be read. Kept
    /// until the file changes, since a song is read again every time it plays.
    static func read(_ url: URL) -> Tags? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modified = attributes?[.modificationDate] as? Date
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? -1
        lock.lock()
        if let cached = cache[url.path], cached.modified == modified, cached.size == size {
            lock.unlock()
            return cached.tags
        }
        lock.unlock()
        let tags = readTags(url)
        lock.lock()
        if cache.count > 4_000 { cache.removeAll() }
        cache[url.path] = (modified, size, tags)
        lock.unlock()
        return tags
    }

    private static func readTags(_ url: URL) -> Tags? {
        let width = 64
        var buffer = [CChar](repeating: 0, count: keys.count * width)
        var pointers = keys.map { strdup($0) }
        defer { pointers.forEach { free($0) } }
        let found = pointers.withUnsafeMutableBufferPointer { names -> Bool in
            names.withMemoryRebound(to: UnsafePointer<CChar>?.self) { cf_tags_read(url.path, $0.baseAddress, keys.count, &buffer, width) }
        }
        guard found else { return nil }
        var values: [String: String] = [:]
        for (index, key) in keys.enumerated() {
            let value = buffer[(index * width)..<((index + 1) * width)].withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            if !value.isEmpty { values[key] = value }
        }
        let tags = tags(from: values)
        return tags.isEmpty ? nil : tags
    }

    /// The factor for a file about to play, by the current settings.
    static func playbackFactor(for url: URL) -> Float {
        let mode = mode
        guard mode != .off, let tags = read(url) else { return 1 }
        return factor(tags, mode: mode, preamp: VolumeGain.offset(for: VolumeGain.target) ?? 0)
    }

    /// Makes the player apply ReplayGain to every file it opens.
    static func install() {
        PlaybackGain.provider = { playbackFactor(for: $0) }
    }
    #endif
}
