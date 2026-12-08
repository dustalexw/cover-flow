import AVFoundation
import XCTest
@testable import CoverFlow

/// AutoMix inside the live player: the blend is scheduled into the gapless stream
/// and the clock hands over to the incoming song partway through it.
final class AutoMixPlaybackTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func requireAudioComponents() throws {
        var description = AudioComponentDescription(componentType: kAudioUnitType_Generator,
            componentSubType: kAudioUnitSubType_ScheduledSoundPlayer, componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        guard AudioComponentFindNext(nil, &description) != nil else {
            throw XCTSkip("The test environment cannot access macOS audio components.")
        }
    }

    /// Just over a minute of kick and bass at `bpm`.
    private func fixture(_ name: String, bpm: Double, seconds: Double = 62) throws -> URL {
        let rate = PCMDecoder.sampleRate
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let count = Int(rate * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        var samples = [Float](repeating: 0, count: count)
        let beat = 60 / bpm * rate
        var index = 0
        while Double(index) * beat < Double(count) {
            let start = Int(Double(index) * beat)
            for i in 0..<Int(0.2 * rate) where start + i < count {
                let t = Double(i) / rate
                samples[start + i] += Float(0.6 * exp(-t * 14) * sin(2 * .pi * (50 + 90 * exp(-t * 30)) * t))
            }
            for i in 0..<Int(beat) where start + i < count {
                let t = Double(i) / rate
                samples[start + i] += Float(0.15 * min(1, t * 200) * min(1, (beat / rate - t) * 200) * sin(2 * .pi * 55 * t))
            }
            index += 1
        }
        for channel in 0..<2 {
            samples.withUnsafeBufferPointer { buffer.floatChannelData![channel].update(from: $0.baseAddress!, count: count) }
        }
        let url = directory.appendingPathComponent(name + ".caf")
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    func testQueuedSongsBlendAndTheClockFollowsTheIncomingSong() throws {
        try requireAudioComponents()
        let completed = expectation(description: "AutoMix transition")
        Task { @MainActor in
            do {
                let first = AudioSource(index: 0, trackID: UUID(), url: try fixture("outgoing", bpm: 120))
                let second = AudioSource(index: 1, trackID: UUID(), url: try fixture("incoming", bpm: 124))
                let player = GaplessAudioPlayer()
                player.volume = 0
                player.nextSource = { $0 == first ? second : nil }
                player.shouldAutoMix = { _, _ in true }
                player.onFailure = { _, error in XCTFail(error.localizedDescription) }
                var changes: [(source: AudioSource, time: Double, previous: Double)] = []
                var lastTime = 0.0
                player.onTimeChanged = { lastTime = $0 }
                var sawMixing = false
                player.onStateChanged = { [unowned player] in if player.isMixing { sawMixing = true } }
                player.onTrackChanged = { [unowned player] source, _, _ in changes.append((source, player.currentTime, lastTime)) }
                // Start before the final half minute, which is where the blend is prepared.
                player.load(first, autoplay: true, at: 26)
                defer { player.stop() }
                let deadline = Date().addingTimeInterval(50)
                while changes.count < 2 && Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
                XCTAssertEqual(changes.map(\.source.trackID), [first.trackID, second.trackID])
                if changes.count == 2 {
                    // The incoming song takes over midway through the blend: before the
                    // outgoing one has ended, and already a few seconds into itself.
                    XCTAssertGreaterThan(changes[1].previous, 45)
                    XCTAssertLessThan(changes[1].previous, 61)
                    XCTAssertGreaterThan(changes[1].time, 1)
                    // The blend was under way, and reported, when the songs changed over.
                    XCTAssertTrue(sawMixing)
                    XCTAssertLessThan(changes[1].time, 14)
                    // From there its clock keeps running at (very nearly) its own speed.
                    player.synchronize()
                    let from = player.currentTime
                    let started = Date()
                    try await Task.sleep(for: .seconds(3))
                    player.synchronize()
                    XCTAssertEqual(player.currentTime - from, Date().timeIntervalSince(started), accuracy: 0.5)
                    XCTAssertTrue(player.isPlaying)
                    XCTAssertEqual(player.source, second)
                }
            } catch { XCTFail(error.localizedDescription) }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 75)
    }

    func testASongStartedInsideItsEndingJoinsGaplessly() throws {
        try requireAudioComponents()
        let completed = expectation(description: "Gapless join kept")
        Task { @MainActor in
            do {
                let first = AudioSource(index: 0, trackID: UUID(), url: try fixture("album1", bpm: 120))
                let second = AudioSource(index: 1, trackID: UUID(), url: try fixture("album2", bpm: 120))
                let player = GaplessAudioPlayer()
                player.volume = 0
                player.nextSource = { $0 == first ? second : nil }
                // Too late to prepare a blend without making playback wait: the next
                // song starts from its beginning, exactly as without AutoMix.
                player.shouldAutoMix = { _, _ in true }
                player.onFailure = { _, error in XCTFail(error.localizedDescription) }
                var changes: [(source: AudioSource, time: Double)] = []
                player.onTrackChanged = { [unowned player] source, _, _ in changes.append((source, player.currentTime)) }
                player.load(first, autoplay: true, at: 59.5)
                defer { player.stop() }
                let deadline = Date().addingTimeInterval(10)
                while changes.count < 2 && Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
                XCTAssertEqual(changes.map(\.source.trackID), [first.trackID, second.trackID])
                if changes.count == 2 { XCTAssertEqual(changes[1].time, 0, accuracy: 0.3) }
            } catch { XCTFail(error.localizedDescription) }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 30)
    }
}
