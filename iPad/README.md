# Cover Flow for iPhone and iPad

Native iOS/iPadOS 17+ versions of Cover Flow, with separate iPhone and iPad Xcode projects.
The desktop app remains in the same repository; shared playback, metadata, lyrics,
queue ordering and Last.fm code stay shared.

## Install with your developer account

1. Open `CoverFlow-iPad.xcodeproj` for iPad, or `../iPhone/CoverFlow-iPhone.xcodeproj` for iPhone.
2. Select **CoverFlowiPad** or **CoverFlowiPhone → Signing & Capabilities**, enable automatic signing,
   and choose your Apple Developer team. Change the bundle identifier if your
   account needs a different identifier.
3. Connect your iPad or iPhone, select it as the run destination, and press **Run**.

The prepared project download includes both Xcode projects and Microsoft's native runtime. Keep the unzipped folder together; the projects share sources and resources. No dependency download is needed before opening the prepared projects. From a fresh
Git checkout, run `../build-ipad.command --project` first to fetch the verified
runtime and open the project. No Python runtime or user separation weights are
included in the iPad app. The project generator preserves a selected team and
bundle identifier independently for each project when regenerated.

The supplied device build is unsigned; it cannot be installed by opening a ZIP on
an iPad. Signing and installing through Xcode uses your own developer account.

## Phone navigation

On iPhone, Collection, Up Next, Lyrics and Karaoke use bottom tabs. More opens
Visualizer and Settings. The mini-player remains above the tabs; tap it for full
Now Playing. Small screens and landscape use scrolling artwork/captions, wrapping
controls and a scrollable karaoke page. Wide iPads retain sidebar navigation;
narrow iPad windows use the compact interface.

## Features

| Feature | iPad version |
| --- | --- |
| Cover Flow | Touch carousel, 3D covers and reflections, reduced-motion support; the Mac's themes (Standard, Responsive, six colour themes, and the Sleek, Minimal and Realistic shelves) under ⋯ › Cover Flow Theme or Settings |
| Collection | Cover Flow, Grid and Spines (⌘6: every album a spine on a shelf, pinch or slider to resize, scanned spines from Find Artwork Online); search across albums/artists/tracks, sorting, multi-album selection |
| Vinyl, cassette and 8-track | ⋯ › Media shows every album as CD, vinyl, cassette, 8-track or Auto (from its genre tag or decade); touch and hold an album to choose its own. Record jackets, cassettes and cartridges come out while their album plays; in Album View drag the record to scratch it or the tape to scrub it. The Mac's analog sound effects with every adjustment (Settings › Analog Emulation), and a quick-controls button beside the volume |
| Cover Lettering and logos | Titles and artists in the font matched to each cover's lettering (Settings); artist and album logos from Find Artwork Automatically, shown in place of the names |
| Music import | Files, iCloud Drive and attached drives; recursive folder import, duplicate detection, format/error reporting |
| Local library | Owned audio copies, original filenames and matching LRC sidecars; persistent library and playback queue; individual-track removal from the touch-and-hold menu |
| Playback | Shared gapless engine, queue ordering, shuffle, repeat, seek, volume, mute and upcoming-track editing |
| System audio | Background audio capability, lock-screen/Control Center commands, AirPlay routing and interruption/headphone handling |
| Album View | Compact player bar, Large sheet and full-screen Immersive with generated artwork scenes; artwork focus; long titles wrap or scroll in the compact bar |
| Artwork | Embedded/folder covers, photo-picker replacement, Find Artwork Online with front, back, spine, disc and booklet tabs and vinyl, cassette and 8-track editions (Cover Art Archive, TheAudioDB, fanart.tv, Discogs with a token), Find Artwork Automatically for one album or a selection, removal and bounded thumbnail cache; with the iOS TagLib build, replaced covers are embedded in the imported audio files |
| Album customization | Title/artist/year/genre and track edits in the library, and with the iOS TagLib build also in the imported copies' tags (Settings › Editing); calm artwork scenes, background color, strength and variations; Immersive uses the Mac's seamless Extend scenes, with Retry Scene |
| Lyrics | UTF-8/UTF-16 LRC and plain text imports; LRCLIB search, preview and download; offsets, translations, line seeking, follow and reload |
| Karaoke | Native MDX ONNX processing, including Inst_HQ_5; Core ML GPU preference and CPU fallback; saved model selector |
| Karaoke controls | Original/Karaoke/Vocals Only, automatic preparation, progress, cancellation, per-model saved stems, instrumental/vocal export |
| Becruily and Demucs audio | Import the Mac app's prepared stereo 44.1 kHz `vocals.wav` and `instrumental.wav`, or a whole Demucs set, for a matching track; instrument isolation and Stem Mix |
| Converted models | Native Core ML waveform-model support with the contract below |
| Visualizer | Four native Metal styles, Auto, full screen, ← → styles, stereo spectral analysis, response control, 60/30 fps settings and reduced-motion handling |
| Formats | MP3, AAC, ALAC, FLAC, WAV, AIFF, Opus; with the iOS FFmpeg build also Vorbis, Speex, Monkey's Audio, WavPack, WMA, DSD, Musepack, TTA, TAK, Shorten, DTS, Wave64 and Matroska/WebM audio |
| Keyboard | The Mac's shortcuts; see the [iPhone guide](../iPhone/README.md#keyboard) |
| iPhone Duo | Size-class layouts for the outer and inner displays, fold-aware book and tabletop postures; see the [iPhone guide](../iPhone/README.md#iphone-duo) |
| Last.fm | Setup, browser authorization, Keychain credentials, Now Playing, listening-based scrobbles and pending retries; off until connected |
| Demos | Three original generated demo albums with artwork and timed lyrics |

The visualizer uses native drawing in place of desktop OpenGL/projectM, and does
not import `.milk` presets. Stable Diffusion scene refinement is not included;
immersive scenes use the Mac's generator without refinement. Text edits affect the
collection only; replaced covers are embedded in imported copies when TagLib is
built (`../scripts/build-ios-native.sh`). Protected Apple Music streaming and DRM
files are not imported as playable audio.

## Music and lyrics

Use **Import Music → Audio files** or **A folder**. Files must be readable/downloaded
through their provider; failures appear in the import report. Imported copies
remain playable if you later remove the source or disconnect its drive. Removing
an album deletes its iPad-owned music, imported lyrics, covers and prepared audio.
Source files outside the app remain owned by their original provider.

Import a folder to include matching `Song.lrc`/`Song.LRC` sidecars automatically.
For an individual track, open Lyrics and choose **Import LRC…**. Lyrics are supplied
by the user; separation does not generate lyric text.

## Native karaoke

In **Karaoke → Add → Add Model…**, import `UVR-MDX-NET-Inst_HQ_5.onnx` or another
compatible vocal/instrumental MDX ONNX model. Known weights are identified by their
UVR tail fingerprint using the same parameter catalog as the Mac app. An unknown
model prompts for its matching UVR JSON settings. Drum/bass, VR, Demucs and MDX23C
architectures are not accepted as two-stem MDX models.

Tap Karaoke or Vocals Only to prepare automatically and switch when ready. Model
conversion happens locally on first use, with Core ML configured for CPU/GPU.
Converted models are reused across tracks and keyed by model contents, settings
and runtime version. Core ML schedules the actual compute devices; transforms and
file handling run on CPU. If model conversion or prediction fails, MDX retries on
CPU. Keep Cover Flow open during preparation. Cancellation interrupts ONNX runs;
Core ML compilation may finish its current system call before stopping.

Models and Imported Stems have separate entries in the selector. Switching returns
to Original and loads the selected model's saved audio. Removing a model also
removes its owned weights and prepared audio when no other entry uses those weights.
Audio caches are separate from disposable conversion caches and temporary jobs.

Raw PyTorch `.ckpt` files, including Becruily Deux, cannot run in this iPad app.
Prepare on the Mac and transfer both resulting WAV files, then choose **Import
Prepared Stems…** on iPad. Select files named `vocals.wav` and `instrumental.wav`.
They must both be stereo 44.1 kHz and match the current track's full duration.

### Converted Core ML waveform contract

A separately converted `.mlmodel`, `.mlpackage` or device-compatible `.mlmodelc`
can be imported if it has:

- One float32 stereo waveform input shaped `[1, 2, N]`, with static
  `8192 <= N <= 1048576`.
- One floating-point output shaped `[1, 2, 2, N]` in Vocals/Instrumental order.
- Creator-defined metadata `coverflow.stem_order = Vocals,Instrumental` and
  `coverflow.sample_rate = 44100`.

Preparation applies padded overlapping windows, normalizes the overlap weights,
retains exact frame counts and uses shared gain if needed to avoid clipping.
This is an import contract, not a general PyTorch-to-Core-ML converter or a claim
that arbitrary checkpoint architectures can be converted unchanged.

## Build and verify

```
../build-ipad.command --device
../build-ipad.command --simulator
swift test --disable-sandbox
```

Both build commands produce unsigned development artifacts. For a normal signed
build, use the Xcode project's Signing & Capabilities and Run/Archive actions.
`COVERFLOW_COMPILER_SANDBOX_WORKAROUND=1` adds Swift's compiler-plugin sandbox
workaround only when nested CI/agent sandboxes otherwise block macro expansion.

The core test package runs on macOS and exercises the same Swift/Objective-C++
processing implementation compiled into the iPad app. Set `IPAD_TEST_MDX_MODEL` to
a local Inst_HQ_5 ONNX file to enable actual inference. The spectrum fixture was
generated with the Mac processor's PyTorch STFT. `SplitFixture.mlmodel` is a tiny
30/70 gain-split test model with no trained weights; it is not included in the app.
See [verification notes](../docs/ipados-verification.md) for test evidence and
remaining physical-device checks.

Microsoft ONNX Runtime 1.24.2 and its notices are included under its MIT license.
The app's privacy manifest declares its local preferences, file metadata, disk-space
checks and elapsed-time measurements. Last.fm is optional and sends listening
metadata only after the user configures and connects it. Audio/model files stay local.
