import XCTest
import AVFoundation
@testable import CoverFlow

/// ReplayGain tags read back from real files, and the gain reaching the decoded audio.
final class ReplayGainTests: XCTestCase {
    private func copy(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: Bundle.module.resourceURL!.appendingPathComponent("Fixtures/" + name), to: file)
        return file
    }

    func testReadsTagsFromEveryFormat() throws {
        for name in ["tags.flac", "tags.mp3", "tags-aac.m4a", "tags.ogg", "tags.opus", "tags.wv", "tags.wav", "tags.aiff"] {
            let file = try copy(name)
            // Some fixtures already carry a track gain; start every one from none.
            _ = try ArtworkTagWriter.writeTags(["REPLAYGAIN_TRACK_GAIN": "", "REPLAYGAIN_TRACK_PEAK": "",
                                                "REPLAYGAIN_ALBUM_GAIN": "", "REPLAYGAIN_ALBUM_PEAK": ""], at: file)
            XCTAssertNil(ReplayGain.read(file), "\(name) starts without tags")
            XCTAssertTrue(try ArtworkTagWriter.writeTags(["REPLAYGAIN_TRACK_GAIN": "-6.02 dB", "REPLAYGAIN_TRACK_PEAK": "0.950000",
                                                          "REPLAYGAIN_ALBUM_GAIN": "+2.50 dB", "REPLAYGAIN_ALBUM_PEAK": "0.990000"], at: file), name)
            XCTAssertEqual(ReplayGain.read(file), ReplayGain.Tags(trackGain: -6.02, trackPeak: 0.95, albumGain: 2.5, albumPeak: 0.99), name)
            // Taking the tags away is seen too: the cache follows the file.
            XCTAssertTrue(try ArtworkTagWriter.writeTags(["REPLAYGAIN_TRACK_GAIN": "", "REPLAYGAIN_TRACK_PEAK": "",
                                                          "REPLAYGAIN_ALBUM_GAIN": "", "REPLAYGAIN_ALBUM_PEAK": ""], at: file), name)
            XCTAssertNil(ReplayGain.read(file), "\(name) after removing the tags")
        }
    }

    private func peak(_ url: URL, gain: Float) async throws -> Float {
        let decoder = try PCMDecoder(url: url, gain: gain)
        var peak: Float = 0
        while let chunk = try await decoder.read() {
            guard let channels = chunk.buffer.floatChannelData else { continue }
            for channel in 0..<Int(chunk.buffer.format.channelCount) {
                for index in 0..<Int(chunk.buffer.frameLength) { peak = max(peak, abs(channels[channel][index])) }
            }
        }
        return peak
    }

    func testTheDecoderAppliesGain() async throws {
        let file = try copy("gain-loud.flac")
        let plain = try await peak(file, gain: 1)
        XCTAssertGreaterThan(plain, 0.1)
        let halved = try await peak(file, gain: 0.5)
        XCTAssertEqual(halved, plain / 2, accuracy: plain * 0.001)
    }

    func testPlaybackUsesTheFilesTags() throws {
        let file = try copy("gain-loud.flac")
        let defaults = UserDefaults.standard
        let mode = defaults.object(forKey: ReplayGain.modeDefaultsKey), target = defaults.object(forKey: VolumeGain.targetDefaultsKey)
        defer {
            defaults.set(mode, forKey: ReplayGain.modeDefaultsKey)
            defaults.set(target, forKey: VolumeGain.targetDefaultsKey)
        }
        defaults.set(VolumeGain.standardTarget, forKey: VolumeGain.targetDefaultsKey)
        defaults.set(ReplayGain.Mode.track.rawValue, forKey: ReplayGain.modeDefaultsKey)
        XCTAssertEqual(ReplayGain.playbackFactor(for: file), 1)
        XCTAssertTrue(try ArtworkTagWriter.writeTags(["REPLAYGAIN_TRACK_GAIN": "-6.02 dB", "REPLAYGAIN_TRACK_PEAK": "0.5",
                                                      "REPLAYGAIN_ALBUM_GAIN": "-12.04 dB"], at: file))
        XCTAssertEqual(ReplayGain.playbackFactor(for: file), 0.5, accuracy: 0.001)
        defaults.set(ReplayGain.Mode.album.rawValue, forKey: ReplayGain.modeDefaultsKey)
        XCTAssertEqual(ReplayGain.playbackFactor(for: file), 0.25, accuracy: 0.001)
        defaults.set(ReplayGain.Mode.off.rawValue, forKey: ReplayGain.modeDefaultsKey)
        XCTAssertEqual(ReplayGain.playbackFactor(for: file), 1)
        // A target 3 dB above the standard plays everything 3 dB louder.
        defaults.set(ReplayGain.Mode.track.rawValue, forKey: ReplayGain.modeDefaultsKey)
        defaults.set(92.0, forKey: VolumeGain.targetDefaultsKey)
        XCTAssertEqual(ReplayGain.playbackFactor(for: file), 0.5 * pow(10, 3.0 / 20), accuracy: 0.001)
        // The app's hook is what the player calls.
        ReplayGain.install()
        XCTAssertEqual(PlaybackGain.factor(for: file), ReplayGain.playbackFactor(for: file))
    }
}
