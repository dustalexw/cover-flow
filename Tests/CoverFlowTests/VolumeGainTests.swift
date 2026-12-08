import XCTest
@testable import CoverFlow

final class VolumeGainTests: XCTestCase {
    private func url(_ path: String) -> URL { URL(fileURLWithPath: path) }

    func testFormatsAndToolChoice() {
        XCTAssertEqual(VolumeGain.Format(url("/m/a.MP3")), .mp3)
        XCTAssertEqual(VolumeGain.Format(url("/m/a.m4a")), .aac)
        XCTAssertNil(VolumeGain.Format(url("/m/a.mid")))
        let both: [VolumeGain.Tool: URL] = [.mp3gain: url("/bin/mp3gain"), .aacgain: url("/bin/aacgain")]
        XCTAssertEqual(VolumeGain.tool(for: .mp3, among: both), url("/bin/mp3gain"))
        XCTAssertEqual(VolumeGain.tool(for: .aac, among: both), url("/bin/aacgain"))
        // aacgain alone handles both; mp3gain alone cannot touch AAC.
        XCTAssertEqual(VolumeGain.tool(for: .mp3, among: [.aacgain: url("/bin/aacgain")]), url("/bin/aacgain"))
        XCTAssertNil(VolumeGain.tool(for: .aac, among: [.mp3gain: url("/bin/mp3gain")]))
    }

    func testPlanGroupsAlbumsAndCountsWhatItLeavesAlone() {
        let albums = [(title: "One", files: [url("/m/1.mp3"), url("/m/2.mp3"), url("/m/3.m4a"), url("/m/4.mid"), url("/m/gone.mp3")]),
                      (title: "Two", files: [url("/m/5.mp3")])]
        let tools: [VolumeGain.Tool: URL] = [.mp3gain: url("/bin/mp3gain")]
        let exists: (URL) -> Bool = { $0.lastPathComponent != "gone.mp3" }

        let album = VolumeGain.plan(albums: albums, action: .album, tools: tools, exists: exists)
        XCTAssertEqual(album.jobs.map(\.files), [[url("/m/1.mp3"), url("/m/2.mp3")], [url("/m/5.mp3")]])
        XCTAssertEqual(album.jobs.map(\.name), ["One", "Two"])
        XCTAssertEqual(album.unsupported, 1)
        XCTAssertEqual(album.missing, 1)
        XCTAssertEqual(album.needing, [.aacgain: 1])
        XCTAssertEqual(album.fileCount, 3)

        let track = VolumeGain.plan(albums: albums, action: .track, tools: tools, exists: exists)
        XCTAssertEqual(track.jobs.map(\.files), [[url("/m/1.mp3")], [url("/m/2.mp3")], [url("/m/5.mp3")]])
        XCTAssertEqual(track.jobs.first?.name, "1")
    }

    func testArguments() {
        XCTAssertEqual(VolumeGain.arguments(.track, target: 89, files: [url("/m/a b.mp3")]), ["-s", "r", "-r", "-k", "-c", "-p", "-q", "-o", "/m/a b.mp3"])
        XCTAssertEqual(VolumeGain.arguments(.album, target: 92, files: [url("/m/a.mp3"), url("/m/b.mp3")]),
                       ["-s", "r", "-a", "-k", "-c", "-p", "-q", "-o", "-d", "3.0", "/m/a.mp3", "/m/b.mp3"])
        XCTAssertEqual(VolumeGain.arguments(.undo, target: 92, files: [url("/m/a.mp3")]), ["-u", "-p", "-q", "-o", "/m/a.mp3"])
        // Analysis never writes tags and is always against the standard target.
        XCTAssertEqual(VolumeGain.arguments(.analyze, target: 92, files: [url("/m/a.mp3"), url("/m/b.mp3")]), ["-s", "s", "-q", "-o", "/m/a.mp3", "/m/b.mp3"])
        XCTAssertEqual(VolumeGain.arguments(.change(steps: -2), target: 92, files: [url("/m/a.mp3")]), ["-g", "-2", "-p", "-q", "-o", "/m/a.mp3"])
    }

    func testAnalysisPlansAlbumByAlbum() {
        let albums = [(title: "One", files: [url("/m/1.mp3"), url("/m/2.mp3")]), (title: "Two", files: [url("/m/5.mp3")])]
        let tools: [VolumeGain.Tool: URL] = [.mp3gain: url("/bin/mp3gain")]
        let analysis = VolumeGain.plan(albums: albums, action: .analyze, tools: tools, exists: { _ in true })
        XCTAssertEqual(analysis.jobs.map(\.files), [[url("/m/1.mp3"), url("/m/2.mp3")], [url("/m/5.mp3")]])
        let change = VolumeGain.plan(albums: albums, action: .change(steps: 2), tools: tools, exists: { _ in true })
        XCTAssertEqual(change.jobs.count, 3)
    }

    func testStepsAndHeadroom() {
        XCTAssertEqual(VolumeGain.steps(for: 27.21), 18)
        XCTAssertEqual(VolumeGain.steps(for: 2.12), 1)
        XCTAssertEqual(VolumeGain.steps(for: -2.83), -2)
        XCTAssertEqual(VolumeGain.steps(for: 0.7), 0)
        XCTAssertEqual(VolumeGain.headroom(peak: 16664.097656), 3)
        XCTAssertEqual(VolumeGain.headroom(peak: 40000), -2)
        XCTAssertEqual(VolumeGain.label(steps: 2), "+3 dB")
        XCTAssertEqual(VolumeGain.label(steps: -3), "−4.5 dB")
        XCTAssertEqual(VolumeGain.label(steps: 0), "0 dB")
        XCTAssertNil(VolumeGain.offset(for: 89))
        XCTAssertEqual(VolumeGain.offset(for: 92), 3)
    }

    func testReportsAnalysis() {
        let header = "File\tMP3 gain\tdB gain\tMax Amplitude\tMax global_gain\tMin global_gain\n"
        let output = header + "/m/quiet.mp3\t18\t27.210000\t852.608643\t210\t121\n/m/a\tb.mp3\t1\t2.120000\t16664.097656\t210\t137\n\"Album\"\t-2\t-2.830000\t16664.097656\t210\t90\nCan't open /m/gone.mp3 for reading\n"
        let files = [url("/m/quiet.mp3"), url("/m/a\tb.mp3"), url("/m/gone.mp3")]
        let now = Date(timeIntervalSince1970: 5)
        // A target other than the standard changes nothing: readings are kept against 89 dB.
        let report = VolumeGain.report(.analyze, files: files, target: 95, output: output, status: 1, now: now)
        XCTAssertEqual(report.outcome, VolumeGain.Outcome(changed: 2, failed: 1, message: "Can't open /m/gone.mp3 for reading"))
        XCTAssertEqual(report.measured[files[0]], VolumeReading(gain: 27.21, peak: 852.608643, albumGain: -2.83, albumPeak: 16664.097656, measured: now))
        XCTAssertEqual(report.measured[files[1]]?.gain, 2.12)
        XCTAssertNil(report.measured[files[2]])
        XCTAssertTrue(report.applied.isEmpty)
        XCTAssertEqual(report.reading(for: files[0], old: nil)?.loudness ?? 0, 61.79, accuracy: 0.001)
        // A file the run could not read keeps what was known about it.
        let old = VolumeReading(gain: 1, peak: 2, measured: now)
        XCTAssertEqual(report.reading(for: files[2], old: old), old)

        let reading = report.measured[files[1]]!
        XCTAssertEqual(reading.trackSteps(target: 89), 1)
        XCTAssertEqual(reading.trackSteps(target: 99), 8)
        // Eight steps would clip; the tools stop at three.
        XCTAssertEqual(reading.heldTrackSteps(target: 99), 3)
        XCTAssertEqual(reading.albumSteps(target: 89), -2)
        XCTAssertFalse(reading.clips)
        XCTAssertTrue(reading.shifted(by: 4).clips)
    }

    func testReportsWhatLevelingApplied() {
        let header = "File\tMP3 gain\tdB gain\tMax Amplitude\tMax global_gain\tMin global_gain\n"
        let now = Date(timeIntervalSince1970: 5)
        let loud = url("/m/l2.mp3"), quiet = url("/m/q3.mp3")
        // Track gain at 99 dB, held back from 8 steps to 3.
        let track = header + "/m/l2.mp3\t8\t12.120000\t16664.097656\t210\t137\nApplying auto-clipped mp3 gain change of 3 to /m/l2.mp3\n(Original suggested gain was 8)\nApplying mp3 gain change of 3 to /m/l2.mp3...\n"
        let leveled = VolumeGain.report(.track, files: [loud], target: 99, output: track, status: 0, now: now)
        XCTAssertEqual(leveled.outcome, VolumeGain.Outcome(changed: 1))
        XCTAssertEqual(leveled.applied, [loud: 3])
        let stale = VolumeReading(gain: 50, peak: 1, albumGain: 4, albumPeak: 9, measured: now)
        let after = leveled.reading(for: loud, old: stale)!
        XCTAssertEqual(after.gain, -2.395, accuracy: 0.001)
        XCTAssertEqual(after.peak, 28025.56, accuracy: 0.05)
        XCTAssertTrue(leveled.movedAlone(loud, action: .track))

        let none = header + "/m/l2.mp3\t0\t-0.545001\t3710.1\t219\t123\nNo changes to /m/l2.mp3 are necessary\n"
        let untouched = VolumeGain.report(.track, files: [loud], target: 89, output: none, status: 0, now: now)
        XCTAssertEqual(untouched.applied, [loud: 0])
        XCTAssertFalse(untouched.movedAlone(loud, action: .track))
        // A song that needed no change keeps the figures for its album.
        XCTAssertEqual(untouched.reading(for: loud, old: stale)?.albumGain, 4)

        // Output that doesn't say what was applied leaves the file to be measured again.
        let silent = VolumeGain.report(.track, files: [loud], target: 89, output: header + "/m/l2.mp3\t2\t3.1\t3710.1\t219\t123\n", status: 0, now: now)
        XCTAssertEqual(silent.unclear, [loud])
        XCTAssertNil(silent.reading(for: loud, old: stale))

        let album = header + "/m/l2.mp3\t8\t12.120000\t16664.097656\t210\t137\n/m/q3.mp3\t25\t37.210000\t852.608643\t210\t121\n\"Album\"\t8\t12.200000\t16664.097656\t210\t121\nApplying auto-clipped mp3 gain change of 3 to album\n(Original suggested gain was 8)\nApplying mp3 gain change of 3 to /m/l2.mp3...\nApplying mp3 gain change of 3 to /m/q3.mp3...\n"
        let together = VolumeGain.report(.album, files: [loud, quiet], target: 99, output: album, status: 0, now: now)
        XCTAssertEqual(together.outcome, VolumeGain.Outcome(changed: 2))
        XCTAssertEqual(together.applied, [loud: 3, quiet: 3])
        let quietAfter = together.reading(for: quiet, old: nil)!
        XCTAssertEqual(quietAfter.gain, 27.21 - 3 * VolumeGain.step, accuracy: 0.001)
        XCTAssertEqual(quietAfter.albumGain ?? 0, 2.2 - 3 * VolumeGain.step, accuracy: 0.001)
        XCTAssertFalse(together.movedAlone(quiet, action: .album))
    }

    func testReportsManualChangesAndUndo() {
        let header = "File\tMP3 gain\tdB gain\tMax Amplitude\tMax global_gain\tMin global_gain\n"
        let now = Date(timeIntervalSince1970: 5)
        let file = url("/m/q.mp3")
        let old = VolumeReading(gain: 27.21, peak: 852.608643, albumGain: 3, albumPeak: 900, measured: now)
        let up = VolumeGain.report(.change(steps: 2), files: [file], target: 89, output: header, status: 0, now: now)
        XCTAssertEqual(up.outcome, VolumeGain.Outcome(changed: 1))
        XCTAssertEqual(up.reading(for: file, old: old)?.gain ?? 0, 24.2, accuracy: 0.001)
        XCTAssertEqual(up.reading(for: file, old: old)?.peak ?? 0, 1205.77, accuracy: 0.01)
        // Nothing was measured, so a song never analyzed stays that way.
        XCTAssertNil(up.reading(for: file, old: nil))
        let failed = VolumeGain.report(.change(steps: 2), files: [file], target: 89, output: header + "Can't open /m/q.mp3 for modifying\n", status: 1, now: now)
        XCTAssertEqual(failed.outcome, VolumeGain.Outcome(failed: 1, message: "Can't open /m/q.mp3 for modifying"))
        XCTAssertEqual(failed.reading(for: file, old: old), old)

        let undo = VolumeGain.report(.undo, files: [file], target: 89, output: "File\tleft global_gain change\tright global_gain change\n/m/q.mp3\t-2\t-2\n", status: 0, now: now)
        XCTAssertEqual(undo.applied, [file: -2])
        XCTAssertEqual(undo.reading(for: file, old: old.shifted(by: 2))?.gain ?? 0, 27.21, accuracy: 0.001)
        let lopsided = VolumeGain.report(.undo, files: [file], target: 89, output: "/m/q.mp3\t-2\t0\n", status: 0, now: now)
        XCTAssertNil(lopsided.reading(for: file, old: old))
        // A tool that reports an error for a file run on its own did not change it.
        XCTAssertEqual(VolumeGain.interpret(.undo, fileCount: 1, output: "x.mp3\t-2\t-2\nCan't find any valid MP3 frames in file x.mp3\n", status: 1).failed, 1)
    }

    func testInterpretsTheToolsOutput() {
        let header = "File\tMP3 gain\tdB gain\tMax Amplitude\tMax global_gain\tMin global_gain\n"
        XCTAssertEqual(VolumeGain.interpret(.track, fileCount: 1, output: header + "n.mp3\t9\t12.999999\t779.95\t210\t114\nApplying mp3 gain change of 9 to n.mp3...\n"),
                       VolumeGain.Outcome(changed: 1))
        XCTAssertEqual(VolumeGain.interpret(.track, fileCount: 1, output: header + "n.mp3\t0\t-0.545001\t3710.1\t219\t123\nNo changes to n.mp3 are necessary\n"),
                       VolumeGain.Outcome(unchanged: 1))
        // An album change applies the album's gain to every file, whatever each would need alone.
        let album = header + "x.mp3\t12\t17.68\t779.9\t210\t114\ny.mp3\t0\t0.2\t3503.9\t210\t101\n\"Album\"\t3\t4.65\t3503.9\t210\t101\n"
        XCTAssertEqual(VolumeGain.interpret(.album, fileCount: 2, output: album), VolumeGain.Outcome(changed: 2))
        XCTAssertEqual(VolumeGain.interpret(.album, fileCount: 3, output: album + "Can't open nope.mp3 for reading\n"),
                       VolumeGain.Outcome(changed: 2, failed: 1, message: "Can't open nope.mp3 for reading"))
        let undo = "File\tleft global_gain change\tright global_gain change\n"
        XCTAssertEqual(VolumeGain.interpret(.undo, fileCount: 1, output: undo + "x.mp3\t-3\t-3\n"), VolumeGain.Outcome(changed: 1))
        XCTAssertEqual(VolumeGain.interpret(.undo, fileCount: 1, output: undo + "x.mp3\t0\t0\n"), VolumeGain.Outcome(unchanged: 1))
        XCTAssertEqual(VolumeGain.interpret(.track, fileCount: 1, output: header + "Not enough samples in c.m4a to do analysis\n"),
                       VolumeGain.Outcome(failed: 1, message: "Not enough samples in c.m4a to do analysis"))
    }

    func testSummaries() {
        var plan = VolumeGain.Plan()
        plan.unsupported = 2
        plan.needing = [.aacgain: 3]
        XCTAssertEqual(VolumeGain.summary(.track, plan: plan, outcome: VolumeGain.Outcome(changed: 5, unchanged: 1, failed: 1, message: "bad"), target: 89),
                       "Leveled 5 songs to 89 dB. 1 song was already there. 1 song couldn’t be changed (bad). 3 songs need aacgain, which isn’t installed. In Terminal: brew install rsgain mp3gain (rsgain for FLAC and other tagged formats). For AAC, Homebrew no longer has aacgain: double-click build-aacgain.command in the Cover Flow source folder, or use MacPorts (sudo port install aacgain) 2 songs are in formats these tools can’t handle and were left alone.")
        XCTAssertEqual(VolumeGain.summary(.undo, plan: VolumeGain.Plan(), outcome: VolumeGain.Outcome(unchanged: 4), target: 89), "No volume changes to undo in 4 songs.")
        XCTAssertEqual(VolumeGain.summary(.album, plan: VolumeGain.Plan(), outcome: VolumeGain.Outcome(), target: 89), "There was nothing to change.")
        XCTAssertEqual(VolumeGain.summary(.analyze, plan: plan, outcome: VolumeGain.Outcome(changed: 12, failed: 1), target: 89),
                       "Analyzed 12 songs. 1 song couldn’t be analyzed. 3 songs need aacgain, which isn’t installed. In Terminal: brew install rsgain mp3gain (rsgain for FLAC and other tagged formats). For AAC, Homebrew no longer has aacgain: double-click build-aacgain.command in the Cover Flow source folder, or use MacPorts (sudo port install aacgain) 2 songs are in formats these tools can’t handle and were left alone.")
        XCTAssertEqual(VolumeGain.summary(.change(steps: -3), plan: VolumeGain.Plan(), outcome: VolumeGain.Outcome(changed: 1), target: 89), "Turned 1 song down by 4.5 dB.")
    }

    private func fixture(_ name: String) -> URL {
        Bundle.module.resourceURL!.appendingPathComponent("Fixtures/" + name)
    }

    /// The real tool, when it is installed: level, level again, undo, and a file it rejects.
    func testRoundTripThroughMp3gain() throws {
        guard let tool = VolumeGain.locate(.mp3gain) else { throw XCTSkip("mp3gain is not installed.") }
        let source = ProcessInfo.processInfo.environment["GAIN_TEST_MP3"].map(url) ?? fixture("tone.mp3")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let quiet = folder.appendingPathComponent("it's quiet.mp3"), junk = folder.appendingPathComponent("junk.mp3")
        try FileManager.default.copyItem(at: source, to: quiet)
        try Data(repeating: 7, count: 4_000).write(to: junk)
        let job = VolumeGain.Job(tool: tool, files: [quiet], name: "quiet")
        let first = VolumeGain.run(job, action: .track, target: 89).outcome
        // mp3gain declines clips too short to measure.
        guard first == VolumeGain.Outcome(changed: 1) else {
            throw XCTSkip("The fixture is too short for mp3gain, or already level: \(first)")
        }
        XCTAssertEqual(VolumeGain.run(job, action: .track, target: 89).outcome, VolumeGain.Outcome(unchanged: 1))
        XCTAssertEqual(VolumeGain.run(job, action: .undo, target: 89).outcome, VolumeGain.Outcome(changed: 1))
        XCTAssertEqual(VolumeGain.run(job, action: .undo, target: 89).outcome, VolumeGain.Outcome(unchanged: 1))
        let bad = VolumeGain.run(VolumeGain.Job(tool: tool, files: [junk], name: "junk"), action: .track, target: 89)
        XCTAssertEqual(bad.outcome.failed, 1)
        XCTAssertEqual(VolumeGain.run(VolumeGain.Job(tool: tool, files: [junk], name: "junk"), action: .analyze, target: 89).outcome.failed, 1)
        XCTAssertEqual(VolumeGain.run(VolumeGain.Job(tool: tool, files: [junk], name: "junk"), action: .change(steps: 1), target: 89).outcome.failed, 1)
        XCTAssertEqual(VolumeGain.run(VolumeGain.Job(tool: tool, files: [quiet, junk], name: "album"), action: .album, target: 92).outcome.changed, 1)
    }

    /// Every change the real tool makes is followed by a fresh analysis, which has to agree
    /// with the reading worked out from the change: that is what the Volume panel shows.
    func testReadingsFollowTheRealTool() throws {
        guard let tool = VolumeGain.locate(.mp3gain) else { throw XCTSkip("mp3gain is not installed.") }
        try checkReadingsFollow(tool, type: "mp3")
    }

    /// The same against aacgain, on AAC files and, since it stands in for mp3gain, on MP3s.
    func testReadingsFollowAacgain() throws {
        guard let tool = VolumeGain.locate(.aacgain) else { throw XCTSkip("aacgain is not installed.") }
        try checkReadingsFollow(tool, type: "m4a")
        try checkReadingsFollow(tool, type: "mp3")
    }

    private func checkReadingsFollow(_ tool: URL, type: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let quiet = folder.appendingPathComponent("quiet one." + type), loud = folder.appendingPathComponent("loud." + type)
        try FileManager.default.copyItem(at: fixture("gain-quiet." + type), to: quiet)
        try FileManager.default.copyItem(at: fixture("gain-loud." + type), to: loud)
        func run(_ files: [URL], _ action: VolumeGain.Action, target: Double = 89) -> VolumeGain.Report {
            VolumeGain.run(VolumeGain.Job(tool: tool, files: files, name: "test"), action: action, target: target)
        }
        var known: [URL: VolumeReading] = [:]
        func check(_ label: String, album: Bool = false) throws {
            let fresh = run([quiet, loud], .analyze)
            for file in [quiet, loud] {
                let expected = try XCTUnwrap(known[file], label), measured = try XCTUnwrap(fresh.measured[file], label)
                XCTAssertEqual(expected.gain, measured.gain, accuracy: 0.03, "\(label): \(file.lastPathComponent) gain")
                XCTAssertEqual(expected.peak, measured.peak, accuracy: measured.peak * 0.001, "\(label): \(file.lastPathComponent) peak")
                if album {
                    XCTAssertEqual(try XCTUnwrap(expected.albumGain, label), try XCTUnwrap(measured.albumGain, label), accuracy: 0.03, "\(label): album gain")
                    XCTAssertEqual(try XCTUnwrap(expected.albumPeak, label), try XCTUnwrap(measured.albumPeak, label), accuracy: measured.peak * 0.001, "\(label): album peak")
                }
            }
        }
        func take(_ report: VolumeGain.Report) {
            for file in [quiet, loud] { known[file] = report.reading(for: file, old: known[file]) }
        }

        // Analysis measures both songs and the album, and writes nothing.
        let before = try Data(contentsOf: quiet)
        let analysis = run([quiet, loud], .analyze, target: 95)
        XCTAssertEqual(analysis.outcome, VolumeGain.Outcome(changed: 2))
        XCTAssertEqual(try Data(contentsOf: quiet), before)
        take(analysis)
        XCTAssertNotNil(known[quiet]?.albumGain)
        let quietReading = try XCTUnwrap(known[quiet]), loudReading = try XCTUnwrap(known[loud])
        XCTAssertGreaterThan(quietReading.gain, loudReading.gain)

        // A manual change, up and down.
        take(run([quiet], .change(steps: 3)))
        take(run([loud], .change(steps: -2)))
        try check("manual change")
        take(run([quiet], .undo))
        take(run([loud], .undo))
        XCTAssertEqual(known[quiet]?.gain ?? 0, quietReading.gain, accuracy: 0.001)
        try check("undo")

        // Track gain to a target loud enough that the tool has to hold a change back.
        for target in [89.0, 97.0, 105.0] {
            for file in [quiet, loud] {
                let prediction = try XCTUnwrap(known[file]).heldTrackSteps(target: target)
                let report = run([file], .track, target: target)
                XCTAssertEqual(report.applied[file], prediction, "track gain to \(target): \(file.lastPathComponent)")
                take(report)
            }
            try check("track gain to \(target)")
        }
        take(run([quiet], .undo))
        take(run([loud], .undo))
        try check("undo after track gain")

        // Leveling a song that carries tags from earlier runs still measures it afresh
        // and lands within a step of the target.
        take(run([quiet], .track))
        take(run([quiet], .undo))
        take(run([quiet], .track))
        XCTAssertEqual(known[quiet]?.gain ?? 9, 0, accuracy: VolumeGain.step / 2 + 0.01)
        try check("track gain over old tags")
        take(run([quiet], .undo))
        XCTAssertEqual(known[quiet]?.gain ?? 0, quietReading.gain, accuracy: 0.001)
        try check("undo over old tags")

        // Album gain: one change for both, predicted from the album figures.
        take(run([quiet, loud], .analyze))
        for target in [89.0, 100.0] {
            let prediction = try XCTUnwrap(known[quiet]?.heldAlbumSteps(target: target))
            let report = run([quiet, loud], .album, target: target)
            XCTAssertEqual(report.applied, [quiet: prediction, loud: prediction], "album gain to \(target)")
            take(report)
            try check("album gain to \(target)", album: true)
        }
    }

    // MARK: rsgain and ReplayGain

    func testTaggedFormatsGoToRsgain() {
        XCTAssertEqual(VolumeGain.Format(url("/m/a.FLAC")), .tagged)
        XCTAssertEqual(VolumeGain.Format(url("/m/a.opus")), .tagged)
        let rsgain = url("/bin/rsgain"), mp3gain = url("/bin/mp3gain")
        let tools: [VolumeGain.Tool: URL] = [.mp3gain: mp3gain, .rsgain: rsgain]
        XCTAssertEqual(VolumeGain.tool(for: .tagged, among: tools), rsgain)
        XCTAssertNil(VolumeGain.tool(for: .tagged, among: [.mp3gain: mp3gain]))
        let albums = [(title: "One", files: [url("/m/1.flac"), url("/m/2.flac"), url("/m/3.mp3")])]
        // Tagging sees the album together even for a song-by-song change; the MP3 is still on its own.
        let track = VolumeGain.plan(albums: albums, action: .track, tools: tools, exists: { _ in true })
        XCTAssertEqual(track.jobs.map(\.files), [[url("/m/1.flac"), url("/m/2.flac")], [url("/m/3.mp3")]])
        let undo = VolumeGain.plan(albums: albums, action: .undo, tools: tools, exists: { _ in true })
        XCTAssertEqual(undo.jobs.count, 3)
        // A tagged format can't be turned up or down by a set amount.
        let change = VolumeGain.plan(albums: albums, action: .change(steps: 2), tools: tools, exists: { _ in true })
        XCTAssertEqual(change.jobs.map(\.files), [[url("/m/3.mp3")]])
        XCTAssertEqual(change.unsupported, 2)
        let missing = VolumeGain.plan(albums: albums, action: .analyze, tools: [.mp3gain: mp3gain], exists: { _ in true })
        XCTAssertEqual(missing.needing, [.rsgain: 2])

        XCTAssertEqual(VolumeGain.rsgainArguments(.analyze, files: [url("/m/1.flac")]), ["custom", "-s", "s", "-a", "-q", "-O", "/m/1.flac"])
        XCTAssertEqual(VolumeGain.rsgainArguments(.track, files: [url("/m/1.flac")]), ["custom", "-s", "i", "-q", "-O", "/m/1.flac"])
        XCTAssertEqual(VolumeGain.rsgainArguments(.track, files: [url("/m/1.flac"), url("/m/2.flac")]), ["custom", "-s", "i", "-a", "-q", "-O", "/m/1.flac", "/m/2.flac"])
        XCTAssertEqual(VolumeGain.rsgainArguments(.undo, files: [url("/m/1.flac")]), ["custom", "-s", "d", "-q", "-O", "/m/1.flac"])
        XCTAssertNil(VolumeGain.rsgainArguments(.change(steps: 1), files: [url("/m/1.flac")]))
    }

    func testReportsRsgain() {
        let header = "Filename\tLoudness (LUFS)\tGain (dB)\tPeak\t Peak (dB)\tPeak Type\tClipping Adjustment?\n"
        let rows = "quiet one.flac\t-42.57\t24.57\t0.024475\t-32.23\tSample\tN\nloud.flac\t-6.07\t-11.93\t0.424286\t-7.45\tSample\tN\nAlbum\t-6.07\t-11.90\t0.424286\t-7.45\tSample\tN\n"
        let quiet = url("/m/quiet one.flac"), loud = url("/m/loud.flac")
        let now = Date(timeIntervalSince1970: 5)
        let analysis = VolumeGain.rsgainReport(.analyze, files: [quiet, loud], output: header + rows, status: 0, now: now)
        XCTAssertEqual(analysis.outcome, VolumeGain.Outcome(changed: 2))
        XCTAssertEqual(analysis.measured[quiet]?.gain, 24.57)
        XCTAssertEqual(analysis.measured[quiet]?.albumGain, -11.9)
        XCTAssertEqual(analysis.measured[loud]?.peak ?? 0, 0.424286 * 32768, accuracy: 0.01)
        XCTAssertEqual(analysis.measured[loud]?.loudness ?? 0, 100.93, accuracy: 0.001)
        XCTAssertTrue(analysis.applied.isEmpty)

        // Tagging measures too, and leaves the audio where it was.
        let tagged = VolumeGain.rsgainReport(.album, files: [quiet, loud], output: header + rows, status: 0, now: now)
        XCTAssertEqual(tagged.outcome, VolumeGain.Outcome(tagged: 2))
        XCTAssertEqual(tagged.reading(for: loud, old: nil)?.gain, -11.93)
        XCTAssertFalse(tagged.movedAlone(loud, action: .track))
        let removed = VolumeGain.rsgainReport(.undo, files: [loud], output: header + "loud.flac\t0.00\t0.00\t0.000000\t-6186.61\tSample\tN\n", status: 0, now: now)
        XCTAssertEqual(removed.outcome, VolumeGain.Outcome(untagged: 1))
        let old = VolumeReading(gain: -11.93, peak: 100, measured: now)
        XCTAssertEqual(removed.reading(for: loud, old: old), old)
        // One unreadable file stops rsgain's whole run.
        let failed = VolumeGain.rsgainReport(.analyze, files: [quiet, loud], output: "[\u{1B}[1;31m✘\u{1B}[0m] Could not find audio stream\n", status: 1, now: now)
        XCTAssertEqual(failed.outcome, VolumeGain.Outcome(failed: 2, message: "Could not find audio stream"))

        // Two discs with the same file names: rows go by position.
        let discs = [url("/m/CD1/01.flac"), url("/m/CD2/01.flac")]
        let twice = VolumeGain.rsgainReport(.analyze, files: discs, output: header + "01.flac\t-20.00\t2.00\t0.5\t-6\tSample\tN\n01.flac\t-10.00\t-8.00\t0.9\t-1\tSample\tN\nAlbum\t-12.00\t-6.00\t0.9\t-1\tSample\tN\n", status: 0, now: now)
        XCTAssertEqual(twice.measured[discs[0]]?.gain, 2)
        XCTAssertEqual(twice.measured[discs[1]]?.gain, -8)
        XCTAssertEqual(twice.measured[discs[1]]?.albumGain, -6)

        XCTAssertEqual(VolumeGain.summary(.track, plan: VolumeGain.Plan(), outcome: VolumeGain.Outcome(changed: 1, tagged: 2), target: 89),
                       "Leveled 1 song to 89 dB. Wrote ReplayGain tags to 2 songs; Cover Flow applies them as it plays, and the audio is unchanged.")
        XCTAssertEqual(VolumeGain.summary(.undo, plan: VolumeGain.Plan(), outcome: VolumeGain.Outcome(untagged: 3), target: 89), "Removed ReplayGain tags from 3 songs.")
    }

    func testReplayGainFactors() {
        XCTAssertEqual(ReplayGain.number("-6.54 dB"), -6.54)
        XCTAssertEqual(ReplayGain.number("+1,5 dB"), 1.5)
        XCTAssertEqual(ReplayGain.number(" 0.988553"), 0.988553)
        XCTAssertNil(ReplayGain.number("dB"))
        let tags = ReplayGain.tags(from: ["REPLAYGAIN_TRACK_GAIN": "-6.02 dB", "REPLAYGAIN_TRACK_PEAK": "0.95",
                                          "REPLAYGAIN_ALBUM_GAIN": "+6.02 dB", "REPLAYGAIN_ALBUM_PEAK": "0.25"])
        XCTAssertEqual(tags, ReplayGain.Tags(trackGain: -6.02, trackPeak: 0.95, albumGain: 6.02, albumPeak: 0.25))
        XCTAssertEqual(ReplayGain.factor(tags, mode: .off, preamp: 0), 1)
        XCTAssertEqual(ReplayGain.factor(tags, mode: .track, preamp: 0), 0.5, accuracy: 0.001)
        XCTAssertEqual(ReplayGain.factor(tags, mode: .album, preamp: 0), 2, accuracy: 0.005)
        // A louder target turns everything up by the difference, but never into clipping.
        XCTAssertEqual(ReplayGain.factor(tags, mode: .track, preamp: 6.02), 1, accuracy: 0.001)
        XCTAssertEqual(ReplayGain.factor(tags, mode: .album, preamp: 12), 4, accuracy: 0.001)
        // Without a peak to go by, a song is turned down but never up.
        let bare = ReplayGain.Tags(trackGain: 4)
        XCTAssertEqual(ReplayGain.factor(bare, mode: .track, preamp: 0), 1)
        XCTAssertEqual(ReplayGain.factor(ReplayGain.Tags(trackGain: -12.04), mode: .album, preamp: 0), 0.25, accuracy: 0.001)
        XCTAssertEqual(ReplayGain.factor(ReplayGain.Tags(), mode: .track, preamp: 3), 1)
        // Opus R128 gains are 1/256 dB against a reference 5 dB lower.
        let opus = ReplayGain.tags(from: ["R128_TRACK_GAIN": "-1280"])
        XCTAssertEqual(opus.trackGain, 0)
        XCTAssertTrue(ReplayGain.tags(from: ["REPLAYGAIN_TRACK_GAIN": "loud"]).isEmpty)
    }

    /// The real rsgain: measure, tag, and remove the tags again, on copies.
    func testRoundTripThroughRsgain() throws {
        guard let tool = VolumeGain.locate(.rsgain) else { throw XCTSkip("rsgain is not installed.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let quiet = folder.appendingPathComponent("quiet one.flac"), loud = folder.appendingPathComponent("loud.flac")
        try FileManager.default.copyItem(at: fixture("gain-quiet.flac"), to: quiet)
        try FileManager.default.copyItem(at: fixture("gain-loud.flac"), to: loud)
        let job = VolumeGain.Job(tool: tool, files: [quiet, loud], name: "album")
        let before = try Data(contentsOf: quiet)
        let analysis = VolumeGain.run(job, action: .analyze, target: 92)
        XCTAssertEqual(analysis.outcome, VolumeGain.Outcome(changed: 2))
        XCTAssertEqual(try Data(contentsOf: quiet), before)
        let quietGain = try XCTUnwrap(analysis.measured[quiet]?.gain), loudGain = try XCTUnwrap(analysis.measured[loud]?.gain)
        XCTAssertGreaterThan(quietGain, loudGain + 10)
        XCTAssertNotNil(analysis.measured[quiet]?.albumGain)
        let tagged = VolumeGain.run(job, action: .album, target: 92)
        XCTAssertEqual(tagged.outcome, VolumeGain.Outcome(tagged: 2))
        XCTAssertEqual(tagged.reading(for: quiet, old: nil)?.gain ?? 0, quietGain, accuracy: 0.001)
        XCTAssertNotEqual(try Data(contentsOf: quiet), before)
        #if canImport(CArtworkTags)
        let tags = try XCTUnwrap(ReplayGain.read(quiet))
        XCTAssertEqual(tags.trackGain ?? 0, quietGain, accuracy: 0.011)
        XCTAssertNotNil(tags.albumGain)
        XCTAssertNotNil(tags.trackPeak)
        #endif
        let removed = VolumeGain.run(VolumeGain.Job(tool: tool, files: [quiet], name: "quiet"), action: .undo, target: 92)
        XCTAssertEqual(removed.outcome, VolumeGain.Outcome(untagged: 1))
        #if canImport(CArtworkTags)
        XCTAssertNil(ReplayGain.read(quiet))
        #endif
        let junk = folder.appendingPathComponent("junk.flac")
        try Data(repeating: 7, count: 4_000).write(to: junk)
        XCTAssertEqual(VolumeGain.run(VolumeGain.Job(tool: tool, files: [junk], name: "junk"), action: .analyze, target: 89).outcome.failed, 1)
    }
}
