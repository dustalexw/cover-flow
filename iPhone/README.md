# Cover Flow for iPhone and iPhone Duo

Open **CoverFlow-iPhone.xcodeproj**, select **CoverFlowiPhone**, choose your iPhone
or an iPhone simulator, and Run. For a physical phone, select your Apple Developer
team under **Signing & Capabilities** first. Requires iOS 17 or later.

From a fresh Git checkout, run `../build-ios.command --project`. It fetches the ONNX
Runtime, builds FFmpeg and TagLib for iOS (`../scripts/build-ios-native.sh`, a few
minutes the first time, then cached), generates the project and opens it. Keep the
unzipped or checked-out folder together: this project shares sources and resources
with `../iPad` and `../Sources`.

Build with **Xcode 27.1 or later** to include iPhone Duo's fold-aware layouts. Older
Xcode versions build the same app without the fold APIs; on iPhone Duo it then
behaves as if the inner display were always flat.

## iPhone Duo

Cover Flow lays out by size class, never by device type or orientation, so each
display gets the layout that fits it:

| Display and pose | Size classes | Cover Flow |
| --- | --- | --- |
| Outer display, closed | Compact width | Phone layout: Collection, Up Next, Lyrics and Karaoke tabs with Visualizer and Settings under More, and the mini-player above the tabs |
| Inner display, open flat | Regular × regular | Cover Flow or Grid fills the display, with a full-width player bar; albums open over it. The sidebar button shows Up Next, Lyrics, Karaoke, Visualizer and Settings |
| Inner display, book (fold vertical) | Regular × regular | Cover Flow still fills the display. The player bar keeps track info on the left page and every control on the right page; Album View, Karaoke and Immersive put content on one page and controls on the other |
| Inner display, tabletop (fold horizontal) | Regular × regular | **Album View stands up**: artwork, titles and the current lyric lines above the fold; transport, volume, karaoke and stems below it. **Browse** returns to the collection until you change pose |

Details:

- **Nothing straddles the fold.** Pane boundaries, the player bar, Album View, the
  Karaoke page (controls on one page, lyrics on the other) and Immersive Album View
  (cover on one page or above the fold) read the fold from SwiftUI's reserved
  regions. Grids in book posture use an even number of columns.
- **Background playback.** Music keeps playing when you leave the app, lock the
  phone or fold it, with lock-screen and Control Center controls.
- **Folding and unfolding keeps your place.** The selected tab, focused cover,
  playback, an open album and Album View carry over.
- **Hinge effect.** Partly folded like a laptop, the covers lean back slightly with
  the hinge angle, like records on a shelf. It is only an effect: layout never
  depends on the angle, and Reduce Motion turns it off.
- **Keyboard.** With a hardware keyboard, the Mac's shortcuts work (see below).

Large iPhones in landscape report regular width but compact height and keep the
phone layout. iPad uses the same expanded layout as the inner display.

## Parity with the Mac app

| Mac feature | iPhone / iPhone Duo |
| --- | --- |
| Cover Flow, Grid, search, sort, multi-album selection | ✓ Touch, plus ← → Home End Page Up/Down and Return with a keyboard |
| Spines view | ✓ ⌘6 or the browse picker; pinch or the slider to resize |
| Cover Flow themes | ✓ All twelve, including Responsive and the shelf themes (⋯ › Cover Flow Theme, or Settings) |
| Vinyl, cassette and 8-track: covers, sound effects, turntable speed and pitch, scratching, tape scrubbing and winding, 8-track programs | ✓ ⋯ › Media, or per album from its menu. Scratching and scrubbing in Album View, where a drag doesn't scroll Cover Flow. Every effect in Settings › Analog Emulation |
| Cover Lettering, artist and album logos | ✓ Settings › Cover Lettering; logos from Find Artwork Automatically, and Show Artist Name / Show Album Title in the album menu. Fonts are the ones installed on the phone, so matches can differ from the Mac's. No logo picker yet |
| Find Artwork Automatically | ✓ Album menu, or Find Artwork… for a selection |
| Save edits to the audio files | ✓ Settings › Editing, with the iOS TagLib build; only the app's imported copies |
| Album track panel | ✓ Opens over Cover Flow |
| Album View: Compact, Large, Immersive | ✓ Player bar, Album View sheet, and full-screen Immersive with auto-hiding controls, F for artwork focus and Escape to close |
| Immersive artwork scenes | ✓ The Mac's seamless Extend scene, around the cover's actual position; regenerated per layout and pose, Retry Scene for a fresh one |
| Gapless playback, queue, shuffle, repeat | ✓ |
| Formats: Opus, Vorbis, Speex, Monkey's Audio, WavPack, WMA, DSD, Musepack, TTA, TAK, Shorten, DTS, Wave64, Matroska/WebM | ✓ With the iOS FFmpeg build (`build-ios-native.sh`); Opus and the system formats otherwise |
| Replace Artwork embeds the cover in audio files | ✓ With the iOS TagLib build, in the app's imported copies only (never in Files/iCloud originals) |
| Find Lyrics / Artwork Online | ✓ Find Artwork Online has Front, Back, Disc and Booklet tabs and the same sources (Cover Art Archive editions, TheAudioDB, fanart.tv) |
| Turning covers over: back covers, disc art, booklets | ✓ Flip button under the centred cover, tap the cover in an album, or F. All four styles: flip with discs sliding out, flip with a spinning disc, back only, and open like a jewel case with the booklet in the lid. Art is found beside imported music, in tags (with TagLib), online, or chosen from Files |
| Synced lyrics, offsets, line seeking | ✓ With word-by-word highlighting for enhanced LRC |
| Lyripass: library lyrics status, Get Lyrics for many tracks, editor, export | ✓ **Lyrics → ⋯ → Lyrics Library**: synced/plain/missing for every track, Get Lyrics from LRCLIB for missing, unsynced or all tracks, and export .lrc or .txt to Files. **Edit & Sync Lyrics**: plain editing, tap-along line sync, ±0.1 s nudges, word timings, slow-down to 50%, checks, LRC import and paste |
| Karaoke: MDX ONNX incl. Inst_HQ_5, Core ML | ✓ Native, Core ML GPU with CPU fallback |
| Demucs instruments and Stem Mix | ✓ On-device HTDemucs (4 stems, or 6 with guitar and piano): **Karaoke → Add → Download Demucs**, then tap an instrument icon. Also imports Demucs sets prepared on the Mac. Isolation buttons, Stem Mix (levels, mute, multi-solo, reset) and stem export |
| Visualizer: four Metal styles, Auto, full screen, ← → | ✓ |
| Last.fm | ✓ |
| Keyboard shortcuts | ✓ ⌘P, ⌘← ⌘→, ⌥⌘← ⌥⌘→, ⌘↑ ⌘↓, ⌥⌘↓, ⌃⌘S, ⌃⌘R, ⌘1–⌘5, ⌘U, ⌘L, ⌘F, ⇧⌘A, ⌥⌘1/2/3, ⌘, |
| About Cover Flow | ✓ Settings → About Cover Flow |

Not available on iPhone, and why:

- **Becruily (PyTorch) separation on the phone.** It needs the Mac's Python/PyTorch
  runtime; prepare on the Mac and import the stems. Demucs, MDX ONNX and converted
  Core ML models run on the phone. Demucs runs on the CPU (about a 7.8-second
  chunk at a time), so a song takes a few minutes; keep the app open meanwhile.
- **MilkDrop / projectM presets.** projectM targets desktop OpenGL; the four native
  Metal styles are available instead.
- **Stable Diffusion refinement and FLUX.2 painting of scenes** (Extend/Subtle/Ornate).
  The Mac's 1.6 GB and 4.5 GB models aren't suited to a phone; immersive scenes use
  the same non-AI generator the Mac uses before refinement.
- **Crop Spine and the logo pickers.** Spines and logos come from Find Artwork Online
  and Find Artwork Automatically; cropping a spine scan or choosing among logos by
  hand is Mac-only for now.
- **CD player effects** (#39) aren't in the Mac app yet either.
- **Keep media organized.** Not needed: the app always keeps its own copies.

## Keyboard

| Keys | Action |
| --- | --- |
| ← → / Home / End / Page Up/Down, Return | Browse Cover Flow, open the album |
| ⌘P | Play/Pause |
| ⌘→ / ⌘← | Next / previous track |
| ⌥⌘→ / ⌥⌘← | Skip ±10 s |
| ⌘↑ / ⌘↓ / ⌥⌘↓ | Volume up / down / mute |
| ⌃⌘S / ⌃⌘R | Shuffle / repeat |
| ⌘1 / ⌘2 / ⌘6 | Cover Flow / Grid / Spines |
| ⌘3 / ⌘4 / ⌘5 | Visualizer / Lyrics / Karaoke |
| ⌘U / ⌘L / ⌘F / ⌘, | Up Next / show playing album / search / Settings |
| ⇧⌘A; ⌥⌘1/2/3 | Album View; Compact / Large / Immersive |
| In Immersive Album View | Space, ← →, F artwork focus, Escape close |
| In Karaoke | 1/2/3 Original/Karaoke/Vocals, P prepare |
| In Cover Flow | F turns the centred cover over |
| In the lyrics editor | ⌘Return syncs the selected line; Space times the next word in Word Timings |

Features and native model requirements are documented in [the mobile guide](../iPad/README.md).
