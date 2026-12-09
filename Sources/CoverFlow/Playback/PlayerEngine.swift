import AVFoundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import MediaPlayer

private struct PlaybackSnapshot: Codable {
    var queue: [UUID]
    var currentIndex: Int?
    var position: Double
    var shuffle: Bool
    var repeatMode: RepeatMode
    var volume: Float
    var muted: Bool
    var unshuffled: [UUID]?
}

/// The single source of truth for playback. Every view observes this, so state stays in sync.
@MainActor
final class PlayerEngine: ObservableObject {
    @Published private(set) var queue: [UUID] = [] { didSet { refreshAnalogFX() } }
    @Published private(set) var currentIndex: Int? { didSet { refreshAnalogFX() } }
    @Published private(set) var isPlaying = false {
        didSet {
            if isPlaying && !oldValue {
                runoutTask?.cancel(); runoutTask = nil
                if runningOut { runningOut = false }
                if currentMedia == .cd {
                    // The disc goes in (a new one) and spins up; a player paused briefly keeps
                    // the disc turning, so only after a while does it spin up again.
                    let newDisc = currentAlbumID != cdLoadedAlbum
                    if newDisc { cdLoadedAlbum = currentAlbumID; cdTrayLoads += 1 }
                    if newDisc || cdPausedAt.map({ Date().timeIntervalSince($0) > 15 }) ?? true { cdSpinUps += 1 }
                }
                if skipSpinUp { skipSpinUp = false } else if !braking { runMotor(starting: true) }
            }
            if !isPlaying && oldValue { cdPausedAt = Date() }
            refreshAnalogFX()
        }
    }
    @Published private(set) var isBuffering = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isMuted = false { didSet { refreshAnalogFX() } }
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published var errorMessage: String?
    @Published private(set) var karaokePlayback: KaraokePlayback = .original
    private var karaokeOverride: (trackID: UUID, url: URL, stems: [AudioStem: URL]?)?
    @Published private(set) var stemMix = StemMixSettings()

    func setStemMix(_ mix: StemMixSettings) {
        stemMix = mix; player.setStemMix(mix)
    }
    @Published var volume: Float = 0.8 {
        didSet { player.volume = volume; refreshAnalogFX(); scheduleSave() }
    }

    private let player = GaplessAudioPlayer()
    var visualizerAudio: VisualizerAudioBuffer { player.visualizerAudio }
    private unowned let library: LibraryStore
    private let scrobbler: LastFmScrobbler
    private var unshuffled: [UUID]?
    private var consecutiveFailures = 0
    private var pendingSave: DispatchWorkItem?
    private var lastPositionSave = Date.distantPast
    private var failureSkip: DispatchWorkItem?
    private var playbackRequested = false
    private var analogSettings = AnalogSettings.load()
    private var appliedAnalogFX: AnalogFXParameters?
    private var analogSettingsObserver: NSObjectProtocol?

    init(library: LibraryStore, scrobbler: LastFmScrobbler) {
        self.library = library
        self.scrobbler = scrobbler
        player.volume = volume
        player.nextSource = { [weak self] source in
            guard let self, let next = PlaybackOrder.successor(after: source.index, count: self.queue.count,
                                                              repeatMode: self.repeatMode) else { return nil }
            return self.audioSource(at: next)
        }
        player.onStateChanged = { [weak self] in
            guard let self else { return }
            self.isPlaying = self.player.isPlaying
            self.isBuffering = self.player.isBuffering
            self.observeScrobbling()
            self.updateNowPlayingInfo()
        }
        player.onTimeChanged = { [weak self] time in self?.tick(time) }
        player.onTrackChanged = { [weak self] source, duration, transitioned in
            guard let self, self.queue[safe: source.index] == source.trackID else { return }
            if transitioned {
                self.scrobbler.observe(position: self.duration, duration: self.duration, playing: false)
                self.scrobbler.newPlayback(track: self.library.track(source.trackID), duration: duration, position: self.player.currentTime)
            }
            self.currentIndex = source.index
            if self.karaokeOverride?.trackID != source.trackID {
                self.karaokeOverride = nil; self.karaokePlayback = .original
            }
            self.duration = duration
            self.currentTime = self.player.currentTime
            self.consecutiveFailures = 0
            self.observeScrobbling()
            if transitioned && self.isPlaying { self.announceCurrentTrack() }
            self.updateNowPlayingInfo()
            self.scheduleSave()
        }
        player.onEnd = { [weak self] in
            guard let self else { return }
            self.runOut()
            self.loadCurrent(autoplay: false)
            Announcer.announce("End of queue")
        }
        player.onFailure = { [weak self] source, error in
            guard let self, let track = self.library.track(source.trackID) else { return }
            self.player.stop()
            self.currentIndex = source.index
            self.currentTime = 0
            self.duration = track.duration
            self.handleFailure(track, reason: error.localizedDescription, wantedToPlay: self.playbackRequested)
        }
        library.onTracksRemoved = { [weak self] ids in
            MainActor.assumeIsolated { self?.purge(ids) }
        }
        configureRemoteCommands()
        analogSettingsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let settings = AnalogSettings.load()
                guard settings != self.analogSettings else { return }
                self.analogSettings = settings
                self.refreshAnalogFX()
            }
        }
        refreshAnalogFX()
    }

    /// The media the playing album is shown as (never `.auto`).
    var currentMedia: PhysicalMedia { analogSettings.media(for: currentAlbum) }

    /// What the vinyl / cassette indicator shows (nil for a CD or when nothing is loaded).
    @Published private(set) var analogFXStatus: AnalogFXStatus?

    /// Points the analog emulation at the playing album's media and play state, and
    /// updates the indicator (which also follows mute and volume).
    func refreshAnalogFX() {
        let media = currentMedia
        let record = VinylSpeed.record(for: currentAlbum)
        followRecordSpeed(media: media, record: record)
        let side = sideInfo()
        // Turning from side A to side B while playing a cassette: auto-reverse.
        if let side, let last = lastSide, side.albumID == last.albumID, side.isB, !last.isB, isPlaying, media == .cassette {
            sideFlips += 1
        }
        lastSide = side.map { (albumID: $0.albumID, isB: $0.isB) }
        // An 8-track reaching the next quarter of the album changes program.
        let program = currentProgram()
        if let program, let last = lastProgram, program.albumID == last.albumID, program.number != last.number,
           isPlaying, media == .eightTrack, Date() > programSeekUntil {
            programChanges += 1
        }
        lastProgram = program
        let parameters = AnalogFXParameters.make(settings: analogSettings, media: media,
                                                 playing: isPlaying,
                                                 windSpeed: tapeWind.map { $0.direction * AnalogFXParameters.windSpeed } ?? 0,
                                                 scratching: isScratching, recordSpeed: record,
                                                 sidePosition: side.map { ($0.position * 20).rounded() / 20 } ?? 0,
                                                 runningOut: runningOut, sideFlips: sideFlips,
                                                 programChanges: programChanges, cdSpinUps: cdSpinUps,
                                                 cdTrayLoads: cdTrayLoads, cdSeeks: cdSeeks)
        let rate = hasTrack ? analogSettings.transportRate(media: media, recordSpeed: record) : 1
        let status = AnalogFXStatus.make(media: media, settings: analogSettings, parameters: parameters,
                                         hasTrack: hasTrack, audible: !isMuted && volume > 0,
                                         recordSpeed: record, rate: rate)
        if status != analogFXStatus { analogFXStatus = status }
        if rate != transportRate {
            transportRate = rate
            if motorRamp == nil { player.setTransport(rate: Float(rate)) }
        }
        guard parameters != appliedAnalogFX else { return }
        appliedAnalogFX = parameters
        player.setAnalogFX(parameters)
    }

    // MARK: Turntable and deck

    /// The playback speed the selector and pitch fader ask for (1 normal).
    private(set) var transportRate = 1.0
    /// A platter spinning up or braking (or a capstan settling), while it runs.
    private var motorRamp: Task<Void, Never>?
    private var braking = false
    private var skipSpinUp = false
    /// The stylus is in the run-out groove after the last track.
    @Published private(set) var runningOut = false { didSet { refreshAnalogFX() } }
    private var runoutTask: Task<Void, Never>?
    private var sideFlips = 0
    private var programChanges = 0
    // A CD player's mechanics: each bump plays the sound once.
    private var cdSpinUps = 0, cdTrayLoads = 0, cdSeeks = 0
    private var cdLoadedAlbum: UUID?
    private var cdPausedAt: Date?
    private var lastProgram: (albumID: UUID, number: Int)?
    /// Program changes aren't detected while the Program button's jump settles.
    private var programSeekUntil = Date.distantPast
    /// The playing 8-track's program, 1…4 (nil for anything else).
    @Published private(set) var eightTrackProgram: Int?
    private var lastSide: (albumID: UUID, isB: Bool)?
    private var speedAlbumID: UUID?

    /// An automatic turntable switches to each new record's speed.
    private func followRecordSpeed(media: PhysicalMedia, record: VinylSpeed) {
        guard let albumID = currentAlbumID, albumID != speedAlbumID else { return }
        speedAlbumID = albumID
        guard media == .vinyl, analogSettings.enabled, analogSettings.autoSpeed, analogSettings.speed != record else { return }
        UserDefaults.standard.set(record.rawValue, forKey: AnalogSettings.Key.speed)
        analogSettings.speed = record
    }

    /// Where playback is on the record side (or tape side): the album's tracks split into
    /// two halves by running time.
    private func sideInfo() -> (albumID: UUID, isB: Bool, position: Double)? {
        guard let album = currentAlbum, let trackID = currentTrackID,
              let index = album.trackIDs.firstIndex(of: trackID) else { return nil }
        let durations = album.trackIDs.map { max(0, library.track($0)?.duration ?? 0) }
        let total = durations.reduce(0, +)
        guard total > 0 else { return nil }
        // Side A: the first tracks up to (and including the one crossing) half the length.
        var sideA = 0, running = 0.0
        while sideA < durations.count && running < total / 2 { running += durations[sideA]; sideA += 1 }
        let isB = index >= sideA && album.trackIDs.count > 1
        let sideStart = isB ? running : 0
        let sideLength = isB ? total - running : running
        let elapsed = durations[..<index].reduce(0, +) + min(currentTime, durations[index]) - sideStart
        return (album.id, isB, sideLength > 0 ? max(0, min(1, elapsed / sideLength)) : 0)
    }

    /// The album's running time and where playback is in it.
    private func albumPosition() -> (album: Album, durations: [Double], elapsed: Double, total: Double)? {
        guard let album = currentAlbum, let trackID = currentTrackID,
              let index = album.trackIDs.firstIndex(of: trackID) else { return nil }
        let durations = album.trackIDs.map { max(0, library.track($0)?.duration ?? 0) }
        let total = durations.reduce(0, +)
        guard total > 0 else { return nil }
        return (album, durations, durations[..<index].reduce(0, +) + min(currentTime, durations[index]), total)
    }

    /// An 8-track holds the album as four programs of equal length: which one is playing.
    private func currentProgram() -> (albumID: UUID, number: Int)? {
        guard let position = albumPosition() else {
            if eightTrackProgram != nil { eightTrackProgram = nil }
            return nil
        }
        let number = min(4, Int(position.elapsed / position.total * 4) + 1)
        let shown: Int? = currentMedia == .eightTrack ? number : nil
        if shown != eightTrackProgram { eightTrackProgram = shown }
        return (position.album.id, number)
    }

    /// The 8-track's Program button: on to the start of the next program (after 4, back to 1),
    /// with the ka-chunk.
    func nextProgram() {
        player.synchronize()
        guard currentMedia == .eightTrack, let position = albumPosition(), let program = currentProgram() else { return }
        let nextNumber = program.number % 4 + 1
        let target = position.total * Double(nextNumber - 1) / 4
        // The track and time at that point of the album.
        var running = 0.0, trackIndex = 0
        while trackIndex < position.durations.count - 1 && running + position.durations[trackIndex] <= target {
            running += position.durations[trackIndex]; trackIndex += 1
        }
        let trackID = position.album.trackIDs[trackIndex]
        let seconds = max(0, target - running)
        programSeekUntil = Date().addingTimeInterval(1.5)
        programChanges += 1
        refreshAnalogFX()
        if trackID == currentTrackID {
            seek(to: seconds)
        } else if let index = queue.firstIndex(of: trackID) {
            let resume = isPlaying
            currentIndex = index
            consecutiveFailures = 0
            skipSpinUp = true
            loadCurrent(autoplay: resume, at: seconds)
        }
    }

    /// Ramps the platter (or capstan) between stopped and full speed. A record takes
    /// the motor time to spin up and brakes to a stop, pitch sliding with it; a tape
    /// settles in a fraction of that.
    private func runMotor(starting: Bool, then: (@MainActor () -> Void)? = nil) {
        motorRamp?.cancel()
        let media = currentMedia
        guard analogSettings.enabled, analogSettings.motor, media == .vinyl || media == .cassette || media == .eightTrack else {
            motorRamp = nil
            player.setTransport(rate: Float(transportRate))
            then?()
            return
        }
        let seconds = media == .vinyl ? max(0.1, min(4, analogSettings.motorSeconds)) : min(0.35, analogSettings.motorSeconds * 0.3)
        let steps = max(4, Int(seconds * 120))
        motorRamp = Task { @MainActor [weak self] in
            for step in 1...steps {
                try? await Task.sleep(nanoseconds: UInt64(seconds / Double(steps) * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                let t = Double(step) / Double(steps)
                let base = self.transportRate
                if starting {
                    // Fast at first, easing into speed.
                    let speed = 0.25 + 0.75 * (1 - (1 - t) * (1 - t))
                    self.player.setTransport(rate: Float(base * speed), level: Float(min(1, 0.25 + 1.5 * t)))
                } else {
                    // Slowing ever more steeply as the brake bites, fading in the last part.
                    let speed = 1 - 0.75 * pow(t, 1.4)
                    self.player.setTransport(rate: Float(base * speed), level: Float(t < 0.6 ? 1 : max(0, 1 - (t - 0.6) / 0.4)))
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.motorRamp = nil
            then?()
            self.player.setTransport(rate: Float(self.transportRate))
        }
        if starting { player.setTransport(rate: Float(transportRate * 0.25), level: 0.25) }
    }

    /// The last track ended: a record carries on into the locked groove for a few turns.
    private func runOut() {
        runoutTask?.cancel()
        guard currentMedia == .vinyl, analogSettings.enabled, analogSettings.runout else { return }
        runningOut = true
        let turns = VinylSpeed.record(for: currentAlbum).rotationSeconds / max(0.25, transportRate) * 5
        runoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(turns * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.runningOut = false
        }
    }

    // MARK: Tape transport

    /// A cassette fast-forwarding (direction +1) or rewinding (−1) through the queue.
    struct TapeWind: Equatable {
        let direction: Double
        let start: Date
        /// Seconds into the whole queue when winding began.
        let startPosition: Double
        /// Play again where the wind stops.
        let resume: Bool
    }

    @Published private(set) var tapeWind: TapeWind? { didSet { refreshAnalogFX() } }
    private var windTimer: Timer?

    /// Start time of each queue entry, and the whole queue's length.
    private func queueTimeline() -> (starts: [Double], total: Double) {
        var starts: [Double] = []
        var total = 0.0
        for id in queue {
            starts.append(total)
            total += max(0, library.track(id)?.duration ?? 0)
        }
        return (starts, total)
    }

    /// Where the tape is (seconds into the queue) while winding: it spins up over a
    /// quarter of a second, then runs at 16× play speed.
    func windQueuePosition(at date: Date = Date()) -> Double? {
        guard let wind = tapeWind else { return nil }
        let t = max(0, date.timeIntervalSince(wind.start))
        let ramp = 0.25
        let travelled = AnalogFXParameters.windSpeed * (t < ramp ? t * t / (2 * ramp) : t - ramp / 2)
        return min(max(0, wind.startPosition + wind.direction * travelled), queueTimeline().total)
    }

    /// The queue entry and time in it for a queue position.
    func queueLocation(_ position: Double) -> (index: Int, seconds: Double)? {
        let timeline = queueTimeline()
        guard !queue.isEmpty else { return nil }
        let clamped = min(max(0, position), timeline.total)
        let index = timeline.starts.lastIndex { $0 <= clamped } ?? 0
        return (index, clamped - timeline.starts[index])
    }

    /// Fast forward (`forward`) or rewind; the same button again stops. Stopping plays on
    /// from the new place if the tape was playing.
    func wind(forward: Bool) {
        let direction: Double = forward ? 1 : -1
        if let wind = tapeWind {
            let position = windQueuePosition() ?? wind.startPosition
            if wind.direction == direction { stopWinding(); return }
            tapeWind = TapeWind(direction: direction, start: Date(), startPosition: position, resume: wind.resume)
            return
        }
        player.synchronize()
        guard let index = currentIndex, queue.indices.contains(index) else { return }
        if isScratching { endScratch() }
        let resume = isPlaying
        if isPlaying { pause(immediately: true) }
        tapeWind = TapeWind(direction: direction, start: Date(), startPosition: queueTimeline().starts[index] + currentTime, resume: resume)
        windTimer?.invalidate()
        windTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // Stop with a clunk at either end of the tape.
                guard let self, let wind = self.tapeWind, let position = self.windQueuePosition() else { return }
                if (wind.direction < 0 && position <= 0) || (wind.direction > 0 && position >= self.queueTimeline().total) {
                    self.stopWinding()
                }
            }
        }
    }

    /// Another action (a seek, a new track) takes over from the transport.
    private func cancelWinding() {
        guard tapeWind != nil else { return }
        windTimer?.invalidate(); windTimer = nil
        tapeWind = nil
    }

    func stopWinding() {
        guard let wind = tapeWind else { return }
        windTimer?.invalidate(); windTimer = nil
        let position = windQueuePosition() ?? wind.startPosition
        let total = queueTimeline().total
        tapeWind = nil
        // At the very end, park at the start of the last track's final second instead of past it.
        guard let location = queueLocation(min(position, max(0, total - 1))) else { return }
        if location.index == currentIndex {
            seek(to: location.seconds)
            if wind.resume { playbackRequested = true; skipSpinUp = true; player.play() }
        } else {
            currentIndex = location.index
            consecutiveFailures = 0
            loadCurrent(autoplay: wind.resume, at: location.seconds)
        }
    }

    // MARK: Turntable

    @Published private(set) var isScratching = false { didSet { refreshAnalogFX() } }
    /// Where in the track the hand has the record (or tape) while scratching.
    @Published private(set) var scratchTime: Double?
    private struct ScratchSession {
        let id = UUID()
        let startTime: Double
        let resume: Bool
        let tape: Bool
        var offset = 0.0
        /// How far ahead of the grab the decoded music reaches (0 until it's ready).
        var aheadSeconds = 0.0
    }
    private var scratchSession: ScratchSession?
    private var scratchDecode: Task<Void, Never>?
    /// How much music past the grab is decoded so the record can be pushed forward.
    static let scratchLookahead = 10.0

    /// The hand lands on the record (or the tape): the music stops following the player
    /// and follows the hand instead (see `scratch(to:)`). `tape` scrubs past a tape head
    /// instead of dragging a stylus through a groove.
    func beginScratch(tape: Bool = false) {
        player.synchronize()
        guard hasTrack, tapeWind == nil, scratchSession == nil else { return }
        let resume = isPlaying
        let session = ScratchSession(startTime: currentTime, resume: resume, tape: tape)
        scratchSession = session
        player.setScratchFuture(nil)
        player.setScratch(ScratchControl(active: true, offsetSeconds: 0, tape: tape, fromSpeed: resume ? 1 : 0))
        scratchTime = session.startTime
        isScratching = true
        if isPlaying { pause(immediately: true) }
        // Decode what comes next, so the record can be pushed forwards as well as back.
        guard let index = currentIndex, let url = audioSource(at: index)?.url else { return }
        let start = session.startTime
        let wanted = Int(Self.scratchLookahead * PCMDecoder.sampleRate)
        scratchDecode?.cancel()
        scratchDecode = Task { [weak self] in
            let future = await Task.detached(priority: .userInitiated) { () -> ScratchFuture? in
                guard let decoder = try? PCMDecoder(url: url, start: start) else { return nil }
                var left: [Float] = [], right: [Float] = []
                left.reserveCapacity(wanted); right.reserveCapacity(wanted)
                while left.count < wanted, !Task.isCancelled, let chunk = try? await decoder.read() {
                    let buffer = chunk.buffer
                    guard let channels = buffer.floatChannelData else { break }
                    let n = Int(buffer.frameLength)
                    left.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: n))
                    right.append(contentsOf: UnsafeBufferPointer(start: channels[buffer.format.channelCount > 1 ? 1 : 0], count: n))
                    if chunk.isLast { break }
                }
                return left.isEmpty ? nil : ScratchFuture(left: left, right: right)
            }.value
            guard let self, !Task.isCancelled, let future, self.scratchSession?.id == session.id else { return }
            self.player.setScratchFuture(future)
            self.scratchSession?.aheadSeconds = Double(max(0, future.count - 3)) / PCMDecoder.sampleRate
        }
    }

    /// Moves the record to `offsetSeconds` from where it was grabbed (negative is back).
    func scratch(to offsetSeconds: Double) {
        guard var session = scratchSession else { return }
        // Not before the start of the track, nor past the music decoded ahead.
        session.offset = min(session.aheadSeconds, max(-session.startTime, offsetSeconds))
        scratchSession = session
        player.setScratch(ScratchControl(active: true, offsetSeconds: session.offset, tape: session.tape))
        scratchTime = session.startTime + session.offset
    }

    /// The hand lets go: playback carries on from where the record was left.
    func endScratch() {
        guard let session = scratchSession else { return }
        scratchSession = nil
        scratchDecode?.cancel(); scratchDecode = nil
        seek(to: session.startTime + session.offset)
        if session.resume { playbackRequested = true; skipSpinUp = true; player.play() }
        player.setScratch(ScratchControl(active: false, offsetSeconds: 0))
        player.setScratchFuture(nil)
        scratchTime = nil
        isScratching = false
    }

    // MARK: Derived state

    var currentTrackID: UUID? {
        guard let i = currentIndex, queue.indices.contains(i) else { return nil }
        return queue[i]
    }
    var currentTrack: Track? { library.track(currentTrackID) }
    var currentAlbumID: UUID? { currentTrackID.flatMap { library.albumID(forTrack: $0) } }
    var currentAlbum: Album? { library.album(currentAlbumID) }
    var hasTrack: Bool { currentTrackID != nil }
    var remaining: Double { max(0, duration - currentTime) }

    struct QueueEntry: Identifiable, Hashable {
        let id: Int        // absolute index in the queue
        let trackID: UUID
    }

    var upNext: [QueueEntry] {
        let start = (currentIndex ?? -1) + 1
        guard start < queue.count else { return [] }
        return (start..<queue.count).map { QueueEntry(id: $0, trackID: queue[$0]) }
    }

    // MARK: Starting playback

    func play(albumID: UUID, startAt trackID: UUID? = nil, shuffled: Bool? = nil) {
        guard let album = library.album(albumID), !album.trackIDs.isEmpty else { return }
        if let shuffled { shuffle = shuffled }
        let start = trackID.flatMap { album.trackIDs.firstIndex(of: $0) } ?? 0
        setQueue(album.trackIDs, startIndex: start, autoplay: true)
    }

    func setQueue(_ ids: [UUID], startIndex: Int, autoplay: Bool, shuffled: Bool? = nil) {
        guard !ids.isEmpty else { return }
        if let shuffled { shuffle = shuffled }
        var q = ids
        var idx = startIndex.clamped(0, ids.count - 1)
        if shuffle {
            unshuffled = q
            let first = q.remove(at: idx)
            q.shuffle()
            q.insert(first, at: 0)
            idx = 0
        } else {
            unshuffled = nil
        }
        queue = q
        currentIndex = idx
        consecutiveFailures = 0
        errorMessage = nil
        loadCurrent(autoplay: autoplay)
    }

    func togglePlayPause() {
        // Play while winding: stop the tape where it is and play from there.
        if let wind = tapeWind {
            tapeWind = TapeWind(direction: wind.direction, start: wind.start, startPosition: wind.startPosition, resume: true)
            stopWinding()
            return
        }
        player.synchronize()
        guard hasTrack else { return }
        if player.source == nil {
            loadCurrent(autoplay: true, at: currentTime)
            return
        }
        if braking {
            // Caught it before it stopped: back up to speed.
            braking = false
            playbackRequested = true
            runMotor(starting: true)
        } else if isPlaying {
            pause()
        } else {
            playbackRequested = true
            if duration > 0 && currentTime >= duration - 0.25 { seek(to: 0) }
            player.play()
        }
        scheduleSave()
    }

    /// `immediately` skips the platter's brake (a hand on the record, a tape winding).
    func pause(immediately: Bool = false) {
        playbackRequested = false
        failureSkip?.cancel()
        if immediately, braking || motorRamp != nil {
            braking = false
            motorRamp?.cancel(); motorRamp = nil
            player.setTransport(rate: Float(transportRate))
        }
        if !immediately, isPlaying, !braking, analogSettings.motor, analogSettings.enabled,
           currentMedia == .vinyl || currentMedia == .cassette || currentMedia == .eightTrack {
            // The platter brakes (the tape winds down) before it stops.
            braking = true
            runMotor(starting: false) { [weak self] in
                guard let self, self.braking else { return }
                self.braking = false
                self.player.pause()
                self.scheduleSave()
            }
            return
        }
        braking = false
        player.pause()
        scheduleSave()
    }

    func next() { advance(automatic: false) }

    func previous() {
        player.synchronize()
        guard let idx = currentIndex else { return }
        if currentTime > 3 {
            seek(to: 0)
        } else if idx > 0 {
            currentIndex = idx - 1
            loadCurrent(autoplay: true)
        } else if repeatMode == .all, !queue.isEmpty {
            currentIndex = queue.count - 1
            loadCurrent(autoplay: true)
        } else {
            seek(to: 0)
        }
    }

    func seek(to seconds: Double) {
        cancelWinding()
        player.synchronize()
        guard hasTrack else { return }
        let target = seconds.clamped(0, max(duration, 0))
        observeScrobbling()
        scrobbler.seek(to: target)
        currentTime = target
        if isPlaying && currentMedia == .cd { cdSeeks += 1; refreshAnalogFX() }
        player.seek(to: target)
        updateNowPlayingInfo()
        scheduleSave()
    }

    func skip(by seconds: Double) { seek(to: currentTime + seconds) }

    func setKaraokePlayback(_ mode: KaraokePlayback, audio: KaraokeAudio? = nil) {
        player.synchronize()
        guard let id = currentTrackID else { return }
        if mode != .original {
            guard let audio, audio.trackID == id else { return }
            do { try audio.validate() } catch { errorMessage = error.localizedDescription; return }
            guard let url = audio.url(for: mode) else {
                errorMessage = "This model does not separate \(mode.title.lowercased()). Choose Demucs 6 stems and prepare again."
                return
            }
            karaokeOverride = (id, url, mode == .mix ? audio.stemFiles : nil)
        } else { karaokeOverride = nil }
        karaokePlayback = mode
        guard let index = currentIndex, let source = audioSource(at: index) else { return }
        let time = currentTime, playing = isPlaying
        player.load(source, autoplay: playing, at: time)
        updateNowPlayingInfo()
        scheduleSave()
    }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
        scheduleSave()
    }

    func nudgeVolume(_ delta: Float) {
        volume = (volume + delta).clamped(0, 1)
        if isMuted && delta > 0 { toggleMute() }
    }

    func toggleShuffle() {
        player.synchronize()
        shuffle.toggle()
        guard let idx = currentIndex, queue.indices.contains(idx) else { return }
        let current = queue[idx]
        if shuffle {
            unshuffled = queue
            var rest = Array(queue[(idx + 1)...])
            rest.shuffle()
            queue = Array(queue[...idx]) + rest
        } else if let original = unshuffled, let newIdx = original.firstIndex(of: current) {
            queue = original
            currentIndex = newIdx
            unshuffled = nil
        } else {
            unshuffled = nil
        }
        Announcer.announce(shuffle ? "Shuffle on" : "Shuffle off")
        refreshUpcoming()
        scheduleSave()
    }

    func cycleRepeat() {
        player.synchronize()
        repeatMode = repeatMode.next
        Announcer.announce(repeatMode.label)
        refreshUpcoming()
        scheduleSave()
    }

    // MARK: Queue editing

    func playNext(_ ids: [UUID]) {
        player.synchronize()
        guard !ids.isEmpty else { return }
        if queue.isEmpty || currentIndex == nil {
            setQueue(ids, startIndex: 0, autoplay: false)
            return
        }
        let at = (currentIndex ?? -1) + 1
        queue.insert(contentsOf: ids, at: at)
        unshuffled = nil
        refreshUpcoming()
        scheduleSave()
    }

    func addToQueue(_ ids: [UUID]) {
        player.synchronize()
        guard !ids.isEmpty else { return }
        if queue.isEmpty || currentIndex == nil {
            setQueue(ids, startIndex: 0, autoplay: false)
            return
        }
        queue.append(contentsOf: ids)
        unshuffled = nil
        refreshUpcoming()
        scheduleSave()
    }

    func moveUpNext(from offsets: IndexSet, to destination: Int) {
        player.synchronize()
        let base = (currentIndex ?? -1) + 1
        var upcoming = Array(queue[base...])
        upcoming.move(fromOffsets: offsets, toOffset: destination)
        queue = Array(queue[..<base]) + upcoming
        unshuffled = nil
        refreshUpcoming()
        scheduleSave()
    }

    enum QueueMove { case top, up, down }

    func move(absoluteIndex i: Int, _ move: QueueMove) {
        player.synchronize()
        let base = (currentIndex ?? -1) + 1
        guard i >= base, queue.indices.contains(i) else { return }
        let target: Int
        switch move {
        case .top: target = base
        case .up: target = max(base, i - 1)
        case .down: target = min(queue.count - 1, i + 1)
        }
        guard target != i else { return }
        let id = queue.remove(at: i)
        queue.insert(id, at: target)
        unshuffled = nil
        refreshUpcoming()
        scheduleSave()
    }

    func removeFromQueue(absoluteIndex i: Int) {
        player.synchronize()
        guard queue.indices.contains(i) else { return }
        if i == currentIndex {
            queue.remove(at: i)
            if queue.isEmpty { stop() } else {
                currentIndex = min(i, queue.count - 1)
                loadCurrent(autoplay: isPlaying)
            }
        } else {
            queue.remove(at: i)
            if let c = currentIndex, i < c { currentIndex = c - 1 }
        }
        unshuffled = nil
        refreshUpcoming()
        scheduleSave()
    }

    func clearUpNext() {
        player.synchronize()
        guard let idx = currentIndex else { queue = []; return }
        queue = Array(queue[...idx])
        unshuffled = nil
        refreshUpcoming()
        scheduleSave()
    }

    func jump(toAbsolute i: Int) {
        guard queue.indices.contains(i) else { return }
        currentIndex = i
        consecutiveFailures = 0
        loadCurrent(autoplay: true)
    }

    func stop() {
        karaokeOverride = nil; karaokePlayback = .original
        player.pause()
        playbackRequested = false
        failureSkip?.cancel()
        player.stop()
        scrobbler.newPlayback(track: nil, duration: 0, position: 0)
        queue = []
        currentIndex = nil
        currentTime = 0
        duration = 0
        updateNowPlayingInfo()
        scheduleSave()
    }

    private func purge(_ ids: Set<UUID>) {
        player.synchronize()
        guard !queue.isEmpty else { return }
        let currentID = currentTrackID
        let currentRemoved = currentID.map { ids.contains($0) } ?? false
        let oldIdx = currentIndex ?? 0
        let removedBefore = queue[..<min(oldIdx, queue.count)].filter { ids.contains($0) }.count
        queue.removeAll { ids.contains($0) }
        unshuffled = unshuffled?.filter { !ids.contains($0) }
        if queue.isEmpty { stop(); return }
        if currentRemoved {
            currentIndex = min(oldIdx - removedBefore, queue.count - 1)
            loadCurrent(autoplay: false)
        } else if let currentID {
            currentIndex = queue.firstIndex(of: currentID)
        }
        refreshUpcoming()
        scheduleSave()
    }

    // MARK: Internals

    private func audioSource(at index: Int) -> AudioSource? {
        guard let id = queue[safe: index], let track = library.track(id) else { return nil }
        let url = karaokeOverride?.trackID == id ? karaokeOverride!.url : track.fileURL
        return AudioSource(index: index, trackID: id, url: url, stemFiles: karaokeOverride?.trackID == id ? karaokeOverride?.stems : nil)
    }

    private func refreshUpcoming() {
        guard let index = currentIndex, let source = audioSource(at: index) else { return }
        player.refreshUpcoming(current: source)
    }

    private func advance(automatic: Bool) {
        player.synchronize()
        guard let idx = currentIndex,
              let next = PlaybackOrder.successor(after: idx, count: queue.count,
                                                  repeatMode: repeatMode, automatic: automatic) else { return }
        currentIndex = next
        loadCurrent(autoplay: true)
    }

    private func announceCurrentTrack() {
        guard let trackID = currentTrackID, let track = currentTrack else { return }
        library.markPlayed(trackID: trackID)
        Announcer.announce("Now playing \(track.title) by \(track.artist)")
    }

    private func loadCurrent(autoplay: Bool, at start: Double = 0) {
        // A CD player seeks to the new track (or loads a new disc).
        if autoplay && isPlaying && currentMedia == .cd {
            if currentAlbumID != cdLoadedAlbum { cdLoadedAlbum = currentAlbumID; cdTrayLoads += 1; cdSpinUps += 1 } else { cdSeeks += 1 }
            refreshAnalogFX()
        }
        cancelWinding()
        if karaokeOverride?.trackID != currentTrackID { karaokeOverride = nil; karaokePlayback = .original }
        failureSkip?.cancel()
        playbackRequested = autoplay
        guard let index = currentIndex, let source = audioSource(at: index), let track = currentTrack else {
            player.stop()
            currentTime = 0
            duration = 0
            updateNowPlayingInfo()
            return
        }
        observeScrobbling()
        scrobbler.newPlayback(track: track, duration: track.duration, position: start)
        duration = track.duration
        currentTime = start
        player.load(source, autoplay: autoplay, at: start)
        if autoplay { announceCurrentTrack() }
        updateNowPlayingInfo()
        scheduleSave()
    }

    private func handleFailure(_ track: Track, reason: String, wantedToPlay: Bool) {
        consecutiveFailures += 1
        errorMessage = "Couldn’t play “\(track.title)”. \(reason)"
        Announcer.announce("Couldn’t play \(track.title)")
        player.pause()
        let canSkip = wantedToPlay && consecutiveFailures < min(queue.count, 6)
            && ((currentIndex ?? 0) + 1 < queue.count || repeatMode == .all)
        if canSkip {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.advance(automatic: false) }
            }
            failureSkip = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
        }
    }

    private func tick(_ time: Double) {
        guard player.source != nil else { return }
        if time.isFinite { currentTime = time }
        observeScrobbling()
        // Inner-groove wear follows the position on the side.
        if currentMedia == .vinyl || currentMedia == .eightTrack { refreshAnalogFX() }
        if isPlaying, Date().timeIntervalSince(lastPositionSave) > 10 {
            lastPositionSave = Date()
            saveNow()
        }
    }

    private func observeScrobbling() {
        scrobbler.observe(position: player.currentTime, duration: duration, playing: player.isPlaying && !player.isBuffering)
    }

    // MARK: Persistence

    func restore() {
        guard let data = try? Data(contentsOf: AppPaths.playback),
              let snap = try? JSONDecoder().decode(PlaybackSnapshot.self, from: data) else { return }
        shuffle = snap.shuffle
        repeatMode = snap.repeatMode
        volume = snap.volume
        isMuted = snap.muted
        player.isMuted = snap.muted
        let valid = snap.queue.filter { library.track($0) != nil }
        guard !valid.isEmpty else { return }
        var idx = snap.currentIndex.flatMap { snap.queue[safe: $0] }.flatMap { valid.firstIndex(of: $0) } ?? 0
        idx = idx.clamped(0, valid.count - 1)
        queue = valid
        unshuffled = snap.unshuffled?.filter { library.track($0) != nil }
        currentIndex = idx
        loadCurrent(autoplay: false, at: snap.position)
    }

    func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.saveNow() } }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func saveNow() {
        pendingSave?.cancel()
        let snap = PlaybackSnapshot(queue: queue, currentIndex: currentIndex, position: currentTime, shuffle: shuffle,
                                    repeatMode: repeatMode, volume: volume, muted: isMuted, unshuffled: unshuffled)
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: AppPaths.playback, options: .atomic)
        }
    }

    #if os(iOS)
    func refreshLibraryMetadata() { updateNowPlayingInfo() }
    #endif

    // MARK: System Now Playing + media keys

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            onMain { if self?.isPlaying == false { self?.togglePlayPause() } }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            onMain { self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            onMain { self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            onMain { self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            onMain { self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            onMain { self?.seek(to: t) }
            return .success
        }
    }

    private var nowPlayingArtworkKey: String?
    private var nowPlayingArtwork: MPMediaItemArtwork?

    private func updateNowPlayingInfo() {
        let info = MPNowPlayingInfoCenter.default()
        guard let track = currentTrack else {
            info.nowPlayingInfo = nil
            #if os(macOS)
            info.playbackState = .stopped
            #endif
            return
        }
        var dict: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: currentAlbum?.title ?? track.albumTitle,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let album = currentAlbum, album.hasArtwork {
            if nowPlayingArtworkKey != album.artworkKey {
                nowPlayingArtworkKey = album.artworkKey
                nowPlayingArtwork = nil
                let store = library.artwork
                Task { [weak self] in
                    guard let image = await store.thumbnail(album, pixels: 600) else { return }
                    await MainActor.run {
                        guard let self, self.nowPlayingArtworkKey == album.artworkKey else { return }
                        self.nowPlayingArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                        self.updateNowPlayingInfo()
                    }
                }
            }
            if let art = nowPlayingArtwork { dict[MPMediaItemPropertyArtwork] = art }
        }
        info.nowPlayingInfo = dict
        #if os(macOS)
        info.playbackState = isPlaying ? .playing : .paused
        #endif
    }
}

/// Runs work on the main actor regardless of which thread a system callback arrives on.
private func onMain(_ work: @escaping @MainActor () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated { work() }
    } else {
        DispatchQueue.main.async { MainActor.assumeIsolated { work() } }
    }
}
