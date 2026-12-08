import AVFoundation

struct AudioSource: Equatable, Sendable {
    var index: Int
    let trackID: UUID
    let url: URL
    var stemFiles: [AudioStem: URL]? = nil
}

/// One continuous PCM stream, with eight seconds of bounded lookahead. Completion
/// callbacks update the UI; they never initiate the next track's audio.
///
/// AutoMix joins are rendered into the same stream: the end of the outgoing track is
/// withheld, blended with the start of the incoming one, and scheduled as ordinary
/// buffers, so pausing, seeking and the clock work exactly as they do for gapless joins.
@MainActor
final class GaplessAudioPlayer {
    let visualizerAudio = VisualizerAudioBuffer()
    /// Feeds the visualizer every output cycle (~10 ms) instead of the mixer tap's
    /// 100 ms batches; the tap stays installed as the fallback.
    private lazy var outputTap = OutputRenderTap(audio: visualizerAudio)
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let outputMixer = AVAudioMixerNode()
    private var stemNodes: [AudioStem: AVAudioPlayerNode] = [:]
    private var pump: Task<Void, Never>?
    private var decodingCancellation: PlaybackCancellation?
    private var generation = UUID()
    private var segments: [Segment] = []
    private var scheduledFrames: AVAudioFramePosition = 0
    private var pausedFrames: AVAudioFramePosition = 0
    private var finishedScheduling = false
    private var pendingFailure: (AudioSource, Error)?
    private var wantsPlayback = false
    private var reportedSegment: UUID?
    private var lastReportedTime: Double?
    private var ended = false
    private var decodingSource: AudioSource?
    private var configurationObserver: NSObjectProtocol?

    private struct Segment {
        let id = UUID()
        var source: AudioSource
        let startFrame: AVAudioFramePosition
        var endFrame: AVAudioFramePosition
        let offset: Double
        let duration: Double
        /// Track position at stream frames, for a track that AutoMix brought in at a
        /// matched tempo. Past the last anchor the track plays at its own speed.
        var anchors: [(frame: AVAudioFramePosition, time: Double)] = []

        func time(at frame: AVAudioFramePosition) -> Double {
            let frame = min(frame, endFrame)
            guard let last = anchors.last else {
                return offset + Double(frame - startFrame) / PCMDecoder.sampleRate
            }
            guard frame < last.frame else { return last.time + Double(frame - last.frame) / PCMDecoder.sampleRate }
            guard let upper = anchors.firstIndex(where: { $0.frame > frame }), upper > 0 else { return offset }
            let from = anchors[upper - 1], to = anchors[upper]
            return from.time + (to.time - from.time) * Double(frame - from.frame) / Double(to.frame - from.frame)
        }
    }

    var nextSource: ((AudioSource) -> AudioSource?)?
    /// Whether the join between two queued tracks is blended by AutoMix. While unset,
    /// every join is gapless.
    var shouldAutoMix: ((AudioSource, AudioSource) -> Bool)?
    var onTrackChanged: ((AudioSource, Double, Bool) -> Void)?
    var onStateChanged: (() -> Void)?
    var onTimeChanged: ((Double) -> Void)?
    var onEnd: (() -> Void)?
    var onFailure: ((AudioSource, Error) -> Void)?
    private(set) var source: AudioSource?
    private(set) var currentTime: Double = 0
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    /// True while an AutoMix blend is sounding: both songs are audible.
    private(set) var isMixing = false
    private var blends: [Range<AVAudioFramePosition>] = []
    var volume: Float = 0.8 { didSet { updateVolume() } }
    var isMuted = false { didSet { updateVolume() } }

    init() {
        engine.attach(node)
        engine.attach(outputMixer)
        engine.connect(node, to: outputMixer, format: PCMDecoder.outputFormat)
        for stem in AudioStem.allCases {
            let stemNode = AVAudioPlayerNode()
            stemNodes[stem] = stemNode; engine.attach(stemNode)
            engine.connect(stemNode, to: outputMixer, format: PCMDecoder.outputFormat)
        }
        engine.connect(outputMixer, to: engine.mainMixerNode, format: PCMDecoder.outputFormat)
        let audio = visualizerAudio
        outputMixer.installTap(onBus: 0, bufferSize: 512, format: PCMDecoder.outputFormat) { buffer, _ in
            guard let channels = buffer.floatChannelData, buffer.format.channelCount >= 2 else { return }
            audio.append(left: channels[0], right: channels[1], frames: Int(buffer.frameLength))
        }
        updateVolume()
        configurationObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // A new output device may render in a different format; reattach.
                self?.outputTap.uninstall()
                guard let self, let source = self.source else { return }
                self.load(source, autoplay: self.wantsPlayback, at: self.currentTime)
            }
        }
    }

    deinit {
        decodingCancellation?.cancel()
        pump?.cancel()
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
    }

    private func updateVolume() { outputMixer.outputVolume = isMuted ? 0 : volume }

    func setStemMix(_ settings: StemMixSettings) {
        for (stem, node) in stemNodes { node.volume = settings.gain(stem) }
    }

    func load(_ source: AudioSource, autoplay: Bool, at start: Double = 0) {
        reset()
        self.source = source
        currentTime = start
        wantsPlayback = autoplay
        isPlaying = autoplay
        isBuffering = autoplay
        onStateChanged?()
        let token = generation
        let cancellation = PlaybackCancellation()
        decodingCancellation = cancellation
        pump = Task { [weak self] in
            var tail = source
            var offset = start
            var decoder: PCMDecoder?
            var stemDecoders: [AudioStem: PCMDecoder] = [:]
            // AutoMix: frames read from this decoder, the count after which its audio
            // is withheld for blending, and the audio withheld so far.
            var decodedFrames: AVAudioFramePosition = 0
            var withholdAfter: AVAudioFramePosition?
            var withheld: [AVAudioPCMBuffer] = []
            while !Task.isCancelled {
                // Keep the player alive for one operation, not for the lifetime
                // of this task (which the player itself owns).
                guard let self, self.generation == token else { return }
                self.poll()
                guard self.generation == token else { return }
                let rendered = self.renderedFrames
                if !self.finishedScheduling && self.scheduledFrames - rendered < 8 * AVAudioFramePosition(PCMDecoder.sampleRate) {
                    do {
                        if decoder == nil {
                            self.decodingSource = tail
                            let opened = try await Task.detached { [url = tail.url, offset] in try PCMDecoder(url: url, start: offset, gain: PlaybackGain.factor(for: url), cancellation: cancellation) }.value
                            guard self.generation == token else { return }
                            decoder = opened
                            stemDecoders = [:]
                            for (stem, url) in tail.stemFiles ?? [:] {
                                // A stem plays at its song's gain: the stem files carry no tags of their own.
                                let stemDecoder = try await Task.detached { [offset, song = tail.url] in try PCMDecoder(url: url, start: offset, gain: PlaybackGain.factor(for: song), cancellation: cancellation) }.value
                                guard self.generation == token else { return }
                                guard abs(stemDecoder.duration - opened.duration) < 1 / PCMDecoder.sampleRate else {
                                    throw NSError(domain: "StemMix", code: 1, userInfo: [NSLocalizedDescriptionKey: "The stems have different lengths. Prepare the track again."])
                                }
                                stemDecoders[stem] = stemDecoder
                            }
                            self.segments.append(Segment(source: tail, startFrame: self.scheduledFrames,
                                                         endFrame: self.scheduledFrames, offset: offset, duration: opened.duration))
                            decodedFrames = 0
                            withheld = []
                            withholdAfter = stemDecoders.isEmpty ? Self.withholdingPoint(duration: opened.duration, start: offset) : nil
                        }
                        let chunk = try await decoder!.read()
                        guard self.generation == token else { return }
                        if let chunk, withheld.isEmpty, let point = withholdAfter,
                           decodedFrames + AVAudioFramePosition(chunk.buffer.frameLength) > point {
                            // Decide once, as the ending comes into reach.
                            if self.autoMixes(from: tail, to: self.nextSource?(tail)) { withheld.append(chunk.buffer) }
                            else { withholdAfter = nil }
                        } else if let chunk, !withheld.isEmpty {
                            withheld.append(chunk.buffer)
                        }
                        if let chunk { decodedFrames += AVAudioFramePosition(chunk.buffer.frameLength) }
                        if let chunk, withheld.isEmpty {
                            var stemChunks: [(AudioStem, AVAudioPCMBuffer)] = []
                            for (stem, decoder) in stemDecoders {
                                guard let separated = try await decoder.read(), separated.buffer.frameLength == chunk.buffer.frameLength else {
                                    throw NSError(domain: "StemMix", code: 2, userInfo: [NSLocalizedDescriptionKey: "A stem ended early. Prepare the track again."])
                                }
                                stemChunks.append((stem, separated.buffer))
                            }
                            guard self.generation == token else { return }
                            if !stemChunks.isEmpty {
                                // The primary stream remains the silent clock. Separated nodes
                                // share its sample timeline and respond to gain changes immediately.
                                if let channels = chunk.buffer.floatChannelData {
                                    for channel in 0..<Int(chunk.buffer.format.channelCount) {
                                        channels[channel].initialize(repeating: 0, count: Int(chunk.buffer.frameLength))
                                    }
                                }
                                let time = AVAudioTime(sampleTime: self.scheduledFrames, atRate: PCMDecoder.sampleRate)
                                for (stem, buffer) in stemChunks { self.stemNodes[stem]?.scheduleBuffer(buffer, at: time, options: [], completionHandler: nil) }
                            }
                            self.schedule([chunk.buffer], token: token)
                            self.segments[self.segments.count - 1].endFrame = self.scheduledFrames
                        }
                        var trackEnded = chunk == nil || chunk!.isLast
                        if trackEnded, !withheld.isEmpty {
                            let ending = withheld
                            withheld = []
                            if let next = self.nextSource?(tail), self.autoMixes(from: tail, to: next) {
                                // From here on a failure belongs to the incoming track.
                                tail = next
                                self.decodingSource = next
                                let incoming: PCMDecoder
                                var head: [AVAudioPCMBuffer] = []
                                var headFrames: AVAudioFramePosition = 0
                                var headEnded = false
                                do {
                                    incoming = try await Task.detached { [url = next.url] in try PCMDecoder(url: url, gain: PlaybackGain.factor(for: url), cancellation: cancellation) }.value
                                    guard self.generation == token else { return }
                                    while headFrames < AVAudioFramePosition(AutoMix.headSeconds * PCMDecoder.sampleRate) {
                                        let opening = try await incoming.read()
                                        guard self.generation == token else { return }
                                        guard let opening else { headEnded = true; break }
                                        head.append(opening.buffer)
                                        headFrames += AVAudioFramePosition(opening.buffer.frameLength)
                                        if opening.isLast { headEnded = true; break }
                                    }
                                } catch {
                                    guard self.generation == token else { return }
                                    // The outgoing track still plays to its end.
                                    self.schedule(ending, token: token)
                                    self.segments[self.segments.count - 1].endFrame = self.scheduledFrames
                                    throw error
                                }
                                let opening = StereoClip(head)
                                var transition: AutoMix.Transition?
                                if !headEnded && incoming.duration >= AutoMix.minimumTrackSeconds {
                                    let closing = StereoClip(ending)
                                    transition = await Task.detached(priority: .userInitiated) {
                                        AutoMix.transition(tail: closing, head: opening, sampleRate: PCMDecoder.sampleRate)
                                    }.value
                                    guard self.generation == token else { return }
                                }
                                let base = self.scheduledFrames
                                if let transition, let first = transition.anchors.first {
                                    self.schedule(Self.buffers(transition.audio), token: token)
                                    let switchFrame = base + AVAudioFramePosition(transition.switchFrame)
                                    self.blends.append((base + AVAudioFramePosition(transition.overlap.lowerBound))..<(base + AVAudioFramePosition(transition.overlap.upperBound)))
                                    self.segments[self.segments.count - 1].endFrame = switchFrame
                                    self.segments.append(Segment(source: next, startFrame: switchFrame, endFrame: self.scheduledFrames,
                                                                 offset: first.time, duration: incoming.duration,
                                                                 anchors: transition.anchors.map { (frame: base + AVAudioFramePosition($0.frame), time: $0.time) }))
                                    self.schedule(Self.buffers(opening.slice(transition.headResume..<opening.count)), token: token)
                                } else {
                                    self.schedule(ending, token: token)
                                    self.segments[self.segments.count - 1].endFrame = self.scheduledFrames
                                    self.segments.append(Segment(source: next, startFrame: self.scheduledFrames,
                                                                 endFrame: self.scheduledFrames, offset: 0, duration: incoming.duration))
                                    self.schedule(head, token: token)
                                }
                                self.segments[self.segments.count - 1].endFrame = self.scheduledFrames
                                decoder = incoming
                                stemDecoders = [:]
                                offset = 0
                                decodedFrames = headFrames
                                withholdAfter = Self.withholdingPoint(duration: incoming.duration, start: 0)
                                trackEnded = headEnded
                            } else {
                                // The queue changed while the ending was withheld.
                                self.schedule(ending, token: token)
                                self.segments[self.segments.count - 1].endFrame = self.scheduledFrames
                            }
                        }
                        if trackEnded {
                            if let next = self.nextSource?(tail) {
                                tail = next
                                offset = 0
                                decoder = nil
                            } else {
                                self.finishedScheduling = true
                            }
                        }
                        if self.wantsPlayback && !self.node.isPlaying && self.readyToStart {
                            try self.startNode()
                            self.isBuffering = false
                            self.onStateChanged?()
                        }
                        continue
                    } catch {
                        guard self.generation == token else { return }
                        self.pendingFailure = (tail, error)
                        self.finishedScheduling = true
                        // Empty failed segments must not mask the preceding track.
                        self.segments.removeAll { $0.startFrame == $0.endFrame }
                        if self.wantsPlayback && self.scheduledFrames > 0 && !self.node.isPlaying {
                            do { try self.startNode(); self.isBuffering = false; self.onStateChanged?() }
                            catch { self.pendingFailure = (tail, error); self.scheduledFrames = self.renderedFrames }
                        }
                        self.poll()
                    }
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    /// Frames into a decode that began at `start` after which the ending is withheld
    /// for AutoMix. A track that is short, or was started inside its own ending,
    /// keeps the gapless join so that playback never waits on the analysis.
    private static func withholdingPoint(duration: Double, start: Double) -> AVAudioFramePosition? {
        guard duration >= AutoMix.minimumTrackSeconds, start < duration - AutoMix.tailSeconds - 1 else { return nil }
        return AVAudioFramePosition((duration - AutoMix.tailSeconds - start) * PCMDecoder.sampleRate)
    }

    private func autoMixes(from: AudioSource, to: AudioSource?) -> Bool {
        guard let to, let shouldAutoMix, to.trackID != from.trackID,
              from.stemFiles?.isEmpty != false, to.stemFiles?.isEmpty != false else { return false }
        return shouldAutoMix(from, to)
    }

    private func schedule(_ buffers: [AVAudioPCMBuffer], token: UUID) {
        for buffer in buffers where buffer.frameLength > 0 {
            scheduledFrames += AVAudioFramePosition(buffer.frameLength)
            let endFrame = scheduledFrames
            node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    self.poll(completedThrough: endFrame)
                }
            }
        }
    }

    private static func buffers(_ clip: StereoClip) -> [AVAudioPCMBuffer] {
        var result: [AVAudioPCMBuffer] = []
        var start = 0
        while start < clip.count {
            let count = min(Int(PCMDecoder.chunkFrames), clip.count - start)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: PCMDecoder.outputFormat, frameCapacity: AVAudioFrameCount(count)),
                  let channels = buffer.floatChannelData else { break }
            buffer.frameLength = AVAudioFrameCount(count)
            clip.left.withUnsafeBufferPointer { channels[0].update(from: $0.baseAddress! + start, count: count) }
            clip.right.withUnsafeBufferPointer { channels[1].update(from: $0.baseAddress! + start, count: count) }
            result.append(buffer)
            start += count
        }
        return result
    }

    private var renderedFrames: AVAudioFramePosition {
        guard node.isPlaying else { return pausedFrames }
        guard let time = node.lastRenderTime, let position = node.playerTime(forNodeTime: time) else { return 0 }
        return max(0, position.sampleTime)
    }

    private func poll(completedThrough: AVAudioFramePosition = 0, forceTime: Bool = false) {
        let token = generation
        let frame = max(renderedFrames, wantsPlayback ? completedThrough : 0)
        let mixing = blends.contains { $0.contains(frame) }
        if mixing != isMixing {
            isMixing = mixing
            onStateChanged?()
            guard generation == token else { return }
        }
        if let segment = segments.last(where: { $0.startFrame <= frame && $0.endFrame > $0.startFrame }) {
            source = segment.source
            currentTime = min(segment.duration, segment.time(at: frame))
            if reportedSegment != segment.id {
                let transitioned = reportedSegment != nil
                reportedSegment = segment.id
                onTrackChanged?(segment.source, segment.duration, transitioned)
                guard generation == token else { return }
            }
            if forceTime || lastReportedTime == nil || abs(currentTime - lastReportedTime!) >= 0.25 {
                lastReportedTime = currentTime
                onTimeChanged?(currentTime)
                guard generation == token else { return }
            }
            // Retain only the active track and future tracks, even on Repeat One.
            segments.removeAll { $0.endFrame <= segment.startFrame && $0.id != segment.id }
        }
        if finishedScheduling && frame >= scheduledFrames && !ended {
            ended = true
            let failure = pendingFailure
            pause()
            if let failure { onFailure?(failure.0, failure.1) } else { onEnd?() }
        }
    }

    private var readyToStart: Bool {
        scheduledFrames >= 2 * AVAudioFramePosition(PCMDecoder.sampleRate) || (finishedScheduling && scheduledFrames > 0)
    }

    private func startNode() throws {
        #if os(iOS)
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
        if !engine.isRunning {
            try engine.start()
            outputTap.install(on: engine)
        }
        // Every stem must be armed before the shared start time reaches the
        // render thread. Cold multi-node starts need more headroom on slower Macs.
        let lead = source?.stemFiles?.isEmpty == false ? 0.15 : 0.03
        let time = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: lead))
        node.play(at: time)
        for node in stemNodes.values { node.play(at: time) }
    }

    func play() {
        wantsPlayback = true
        isPlaying = true
        do {
            if readyToStart { try startNode(); isBuffering = false }
            else { isBuffering = true }
        } catch {
            pause()
            if let source { onFailure?(source, error) }
        }
        onStateChanged?()
    }

    func pause() {
        let token = generation
        pausedFrames = renderedFrames
        node.pause()
        for node in stemNodes.values { node.pause() }
        visualizerAudio.clear()
        wantsPlayback = false
        isPlaying = false
        isBuffering = false
        // Commit the frozen render position before returning. The UI/pump may
        // have been delayed while the audio thread continued playing.
        poll(forceTime: true)
        guard generation == token else { return }
        onStateChanged?()
    }

    func seek(to seconds: Double) {
        guard let source else { return }
        load(source, autoplay: wantsPlayback, at: seconds)
    }

    func synchronize() { poll(forceTime: true) }

    /// Queue edits must invalidate every prepared successor, including a decode
    /// currently in flight. An unchanged prepared sequence keeps playing.
    func refreshUpcoming(current: AudioSource) {
        guard source?.trackID == current.trackID else { return }
        if source == current, let active = segments.firstIndex(where: { $0.id == reportedSegment }) {
            var previous = current
            var matches = true
            for segment in segments.dropFirst(active + 1) {
                if segment.source != nextSource?(previous) { matches = false; break }
                previous = segment.source
            }
            if let decodingSource, decodingSource != previous && decodingSource != nextSource?(previous) { matches = false }
            if finishedScheduling && nextSource?(previous) != nil { matches = false }
            if matches { return }
        }
        load(current, autoplay: wantsPlayback, at: currentTime)
    }

    func stop() {
        reset()
        source = nil
        currentTime = 0
        wantsPlayback = false
        isPlaying = false
        isBuffering = false
        onStateChanged?()
    }

    private func reset() {
        visualizerAudio.clear()
        generation = UUID()
        decodingCancellation?.cancel()
        pump?.cancel()
        pump = nil
        node.stop()
        for node in stemNodes.values { node.stop() }
        segments.removeAll()
        scheduledFrames = 0
        pausedFrames = 0
        finishedScheduling = false
        pendingFailure = nil
        reportedSegment = nil
        lastReportedTime = nil
        decodingSource = nil
        ended = false
        blends = []
        isMixing = false
    }
}

extension StereoClip {
    /// Copies decoded stereo buffers into one clip.
    init(_ buffers: [AVAudioPCMBuffer]) {
        var left: [Float] = [], right: [Float] = []
        let total = buffers.reduce(0) { $0 + Int($1.frameLength) }
        left.reserveCapacity(total); right.reserveCapacity(total)
        for buffer in buffers {
            guard let channels = buffer.floatChannelData else { continue }
            let count = Int(buffer.frameLength)
            left.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: count))
            right.append(contentsOf: UnsafeBufferPointer(start: channels[buffer.format.channelCount > 1 ? 1 : 0], count: count))
        }
        self.init(left: left, right: right)
    }
}
