import AVFoundation
import XCTest
@testable import CoverFlow

/// A tuning aid rather than a test: analyzes a sample of the real collection and
/// writes what AutoMix measured and decided to `automix-tuning/` in the project
/// folder. Runs only from `automix-tune.command` (AUTOMIX_TUNE=1).
///
/// - `tracks.csv`: tempo and beat confidence at the start, middle and end of each song.
///   A song with a steady pulse reads the same tempo in all three, which is what the
///   confidence threshold has to predict.
/// - `pairs.csv`: the decision for each consecutive pair of the sample.
/// - one WAV per pair, from a few seconds before the blend to a few seconds after.
final class AutoMixTuningTests: XCTestCase {
    private struct Saved: Decodable { var tracks: [Track] }

    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return state
        }
    }

    private let sampleRate = PCMDecoder.sampleRate

    private func window(_ url: URL, start: Double, seconds: Double = 30) async throws -> (clip: StereoClip, duration: Double) {
        let decoder = try PCMDecoder(url: url, start: start)
        var buffers: [AVAudioPCMBuffer] = []
        var frames = 0
        while frames < Int(seconds * sampleRate), let chunk = try await decoder.read() {
            buffers.append(chunk.buffer)
            frames += Int(chunk.buffer.frameLength)
            if chunk.isLast { break }
        }
        return (StereoClip(buffers), await decoder.duration)
    }

    private func field(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\n", with: " ") + "\""
    }

    private func describe(_ grid: AutoMix.BeatGrid?) -> String {
        guard let grid else { return "," }
        return String(format: "%.2f,%.2f", grid.bpm(sampleRate: sampleRate), grid.confidence)
    }

    private func writeWAV(_ clip: StereoClip, to url: URL) throws {
        var data = Data()
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        let bytes = UInt32(clip.count * 4)
        data.append(contentsOf: Array("RIFF".utf8)); append((36 + bytes).littleEndian)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16).littleEndian)
        append(UInt16(1).littleEndian); append(UInt16(2).littleEndian)
        append(UInt32(sampleRate).littleEndian); append(UInt32(sampleRate * 4).littleEndian)
        append(UInt16(4).littleEndian); append(UInt16(16).littleEndian)
        data.append(contentsOf: Array("data".utf8)); append(bytes.littleEndian)
        var samples = [Int16](repeating: 0, count: clip.count * 2)
        for i in 0..<clip.count {
            samples[2 * i] = Int16(max(-1, min(1, clip.left[i])) * 32_767).littleEndian
            samples[2 * i + 1] = Int16(max(-1, min(1, clip.right[i])) * 32_767).littleEndian
        }
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: url)
    }

    func testReportOnTheRealCollection() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["AUTOMIX_TUNE"] == "1" else { throw XCTSkip("Run automix-tune.command to produce the tuning report.") }
        let wanted = Int(environment["AUTOMIX_TUNE_TRACKS"] ?? "") ?? 60
        let pairLimit = Int(environment["AUTOMIX_TUNE_PAIRS"] ?? "") ?? 30
        var generator = Generator(state: UInt64(environment["AUTOMIX_TUNE_SEED"] ?? "") ?? 0x9E37_79B9_7F4A_7C15)

        let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("automix-tuning", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let progress = output.appendingPathComponent("progress.txt")
        func note(_ text: String) { try? (text + "\n").write(to: progress, atomically: true, encoding: .utf8) }

        let saved = try JSONDecoder().decode(Saved.self, from: Data(contentsOf: AppPaths.library))
        let candidates = saved.tracks
            .filter { !$0.isDemo && $0.duration >= AutoMix.minimumTrackSeconds + 30 }
            .sorted { $0.fileURL.path < $1.fileURL.path }
            .shuffled(using: &generator)
        note("collection: \(saved.tracks.count) tracks, \(candidates.count) candidates")

        var trackRows = ["title,artist,seconds,head_bpm,head_conf,middle_bpm,middle_conf,tail_bpm,tail_conf,error"]
        var pairRows = ["pair,from,to,decision,out_bpm,out_conf,in_bpm,in_conf,stretch_percent,overlap_seconds,in_starts_at,wav,error"]
        var previous: (track: Track, tail: StereoClip, grid: AutoMix.BeatGrid?)?
        var analyzed = 0, pairs = 0, unreadable = 0

        for track in candidates where analyzed < wanted {
            let head: StereoClip, tail: StereoClip
            var grids: [AutoMix.BeatGrid?] = []
            do {
                let opening = try await window(track.fileURL, start: 0)
                head = opening.clip
                let duration = opening.duration
                let middle = try await window(track.fileURL, start: max(0, duration / 2 - 15)).clip
                tail = try await window(track.fileURL, start: max(0, duration - AutoMix.tailSeconds)).clip
                for clip in [head, middle, tail] { grids.append(AutoMix.beatGrid(clip.mono(), sampleRate: sampleRate)) }
                trackRows.append([field(track.title), field(track.artist), String(Int(duration)),
                                  describe(grids[0]), describe(grids[1]), describe(grids[2]), ""].joined(separator: ","))
            } catch {
                unreadable += 1
                trackRows.append([field(track.title), field(track.artist), String(Int(track.duration)), ",", ",", ",",
                                  field(error.localizedDescription)].joined(separator: ","))
                // A collection that cannot be read at all would otherwise take forever to say so.
                if unreadable >= 25 && analyzed == 0 { break }
                continue
            }
            analyzed += 1
            note("analyzed \(analyzed) of \(wanted), \(pairs) pairs: \(track.title)")

            if let from = previous, pairs < pairLimit {
                pairs += 1
                let name = "\(from.track.title) → \(track.title)"
                var row = [String(pairs), field("\(from.track.artist) — \(from.track.title)"), field("\(track.artist) — \(track.title)")]
                if let transition = AutoMix.transition(tail: from.tail, head: head, sampleRate: sampleRate) {
                    let file = String(format: "%02d %@ ", pairs, transition.beatMatched ? "matched" : "segue")
                        + name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").prefix(90) + ".wav"
                    var clip = transition.audio.slice(max(0, transition.overlap.lowerBound - Int(8 * sampleRate))..<transition.audio.count)
                    clip.append(head.slice(transition.headResume..<(transition.headResume + Int(5 * sampleRate))))
                    try writeWAV(clip, to: output.appendingPathComponent(file))
                    row += [transition.beatMatched ? "matched" : "segue", describe(from.grid), describe(grids[0]),
                            String(format: "%+.1f", (1 / transition.rate - 1) * 100),
                            String(format: "%.1f", Double(transition.overlap.count) / sampleRate),
                            String(format: "%.1f", (transition.anchors.first?.time ?? 0)
                                   - Double(transition.switchFrame - transition.overlap.lowerBound) / sampleRate * transition.rate),
                            field(file), ""]
                } else {
                    row += ["gapless", describe(from.grid), describe(grids[0]), "", "", "", "", ""]
                }
                pairRows.append(row.joined(separator: ","))
            }
            previous = (track, tail, grids[2])
            try trackRows.joined(separator: "\n").write(to: output.appendingPathComponent("tracks.csv"), atomically: true, encoding: .utf8)
            try pairRows.joined(separator: "\n").write(to: output.appendingPathComponent("pairs.csv"), atomically: true, encoding: .utf8)
        }
        note("finished: \(analyzed) analyzed, \(pairs) pairs, \(unreadable) unreadable")
    }
}
