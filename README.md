<p align="center"><img src="docs/readme-header.png" alt="Cover Flow — Only on macOS; browse your music by its covers" width="100%"></p>

<p align="center">
  <a href="https://github.com/dustalexw/cover-flow/releases/tag/v2.0.0"><img src="docs/badge-release.svg" alt="Release v2.0.0"></a>
  <a href="https://github.com/dustalexw/cover-flow/releases/download/v2.0.0/Cover-Flow-2.0.0-macOS.zip"><img src="docs/badge-download.svg" alt="Download the macOS app"></a>
  <a href="#download-the-macos-app"><img src="docs/badge-platform.svg" alt="Platform: macOS 14 or later, Apple silicon and Intel"></a>
</p>

# Cover Flow

A native macOS audio player built around browsing a record collection: a 3D Cover Flow,
a grid, and **Album View**, a player window that scales from a compact mini-player to an
almost full-screen cover.

An **iPadOS 17+ version** is available as a separate native Xcode target, with touch
Cover Flow, local music import, gapless playback, lyrics, native MDX karaoke,
Last.fm, artwork editing and an audio visualizer. See the [iPad guide](iPad/README.md)
for features, installation with your developer account and platform differences.

Choose **Cover Flow → About Cover Flow…** for the app version, feature overview,
credits, and links to releases, source code, and issue reporting.

Long track titles wrap in album track lists and the queue. Albums with titles too
wide for a two-column list use one wider column. Compact playback, Album View,
Lyrics and karaoke preparation headers scroll overflowing titles, pausing at both
ends; hovering shows the full title immediately. Titles that fit stay still, and
Reduce Motion disables automatic scrolling.

To remove an individual track, open its album, right-click the track and choose
**Remove from Collection…**, then confirm. It is also removed from the playback
queue. Your original audio file stays on disk; removing the last track removes
the empty album. On iPad, touch and hold a track for the same action; only the
app’s imported copy is deleted.

## Save edits to your audio files (macOS)

Turn on **Settings › Editing › Save album and track edits to the audio files** (or the
**Also save changes** checkbox in Edit Album Info / Edit Track Info) and edits are
written into the files' tags too: title, artist, album, album artist, year, genre, and
track and disc numbers, so other apps see them. Album-wide fields are written only when
you change them, so tracks keep their own years and genres otherwise. Values a file
already has are left alone (a `1997-05-21` date stays when the year is 1997, and `3/12`
keeps its `/12`), and untouched files aren't rewritten. Each file is edited as a copy
that replaces it only after the new tags are read back and checked; artwork and other
tags are kept. Off by default; with it off, edits stay in Cover Flow's library.

## Fix album artists and merge albums (macOS)

**File › Fix Album Artists…** (or **Fix Album Artist…** on an album's or a selection's
context menu) checks the album artist of every album, or just the selected ones, and
lists what it would change, each with a tick box and an editable name:

- **Missing tags**: filled in from the tracks. An album whose tracks are all by one
  artist, some with guests ("Drake feat. Rihanna"), gets that artist instead of showing
  as Various Artists; a real compilation gets Various Artists.
- **Tracks that disagree**: the tracks get the album artist most of them already have.
- **Different spellings**: "the beatles" becomes the "The Beatles" the rest of your
  collection uses.
- An album whose artist you typed in Edit Album Info keeps it, and its tags follow it.

It also lists **albums that look like one**: the same title apart from a "Disc 2" style
suffix, by the same artist or in the same folder (for example tracks split off because
only some had an album artist tag). Numbered discs and same-folder splits are ticked;
other same-title matches are offered unticked. **Also write the album artist into the
audio files** (on by default) writes the `ALBUMARTIST` tag, through the same safe copy
as Edit Album Info, so other apps group the albums the same way.

To merge albums yourself, select two or more (⌘-click in Cover Flow or the grid) and
choose **Merge N Albums…** from the context menu, **Merge…** in the selection bar, or
**File › Merge Selected Albums…**. Pick the title, the album artist, whose artwork (and
colours and scene) to keep, and whether each album becomes its own disc, in the order
shown. Back covers, disc art, spines and logos the kept album lacks come along from the
others. Tracks imported later that would have joined a merged-away album join the merged
one.

## Back covers and disc art (macOS)

In Cover Flow, press **F**, Option-click the centred cover, or click **Flip** under it to
turn the record over. The back cover shows, and any CD or vinyl disc art slides out of
the sleeve (up to three discs). Albums without a scanned back get a printed back with
the track list. Browsing to another album turns it back over.

Choose how covers turn over in **View › Turning Covers Over**, **Settings › Back Covers &
Disc Art**, or by right-clicking the **Flip** button:
- **Flip, with Discs Sliding Out** (the default, as above).
- **Flip, with a Spinning Disc**: the same turn; the disc slides out and keeps turning
  (a plain silver disc when there's no disc art). Reduce Motion keeps it still.
- **Flip to the Back Cover Only**: the same turn, with no disc art.
- **Open Like a Jewel Case**: the cover becomes a CD case whose lid swings open on its
  hinge, showing the disc (disc 1's art, or a plain silver disc) in the tray and the
  booklet on the inside of the lid: the album's first booklet page (with the page
  count; a scan of a spread or fold-out is cropped to its left-most page, the one that
  faces the disc in a real case) when it has a booklet, otherwise a plain page with the title. The button reads
  **Open**/**Close**.

Booklets (inserts) come from the same places as back and disc art: images named like
`Booklet 03.jpg`, `Liner Notes 2.png` or `insert.jpg`, every image in a `Booklet` or
`Inserts` folder (in name order), pictures tagged "Leaflet page" in the audio files, the
**Booklet** tab of Find Artwork Online (tick **Booklet** under Look for; the Cover Art
Archive's booklet scans, with **Use All N Pages** to take an edition's whole booklet, or
page by page with **Add Page**), and **Choose Artwork from File › Booklet Pages…**.

Back and disc art come from:
- **Your folders**: images whose name ends in `back`, `back cover`, `inlay`, `rear` or
  `tray`, or in `cd`, `cdart`, `disc`, `disk`, `vinyl`, `media`, `label` or `lp`
  (optionally numbered, such as `Album - CD2.jpg` or `Disc 1 Label.png`). Cover Flow
  looks beside the audio, in `Scans`, `Artwork`, `Covers`, `Art` or `Images` subfolders,
  and in the album folder above a per-disc folder like `CD2`. Unnumbered disc art in a
  disc's folder counts as that disc. Also back cover and media pictures embedded in the
  tags. Albums already in the collection are looked through once, automatically.
- **Online**: the Cover Art Archive (the release MusicBrainz chose for the album, then
  other editions with back or disc scans), TheAudioDB, and fanart.tv's disc art when you
  add a free personal API key in Settings › Back Covers & Disc Art. Cut-out disc art is
  preferred to photos of discs unless the archive has scans of more discs.
- **Find Artwork Online…** (album menu) opens already searching for the album (notes
  like "(Deluxe Edition)" or "(declipped)" are left out of the search) and picks the
  matching result. It has **Front Cover**, **Back Cover** and **Disc Art** tabs, each
  showing the album's **current** image first, then every image found. Choose what to
  **Look for** (front, back, disc) and which **Sources** to ask: the Cover Art Archive
  (each edition with scans, labelled by year and country), TheAudioDB, and fanart.tv.
  Only those are searched; sources are asked in parallel and their images appear as each
  one answers. Click an image to replace the current one, use **Choose File…**, **Keep
  Current**, or **Remove** a back cover or disc. Kinds the album lacks are filled in for
  you (one disc image for a single-disc album, even if a source lists art for several
  discs; **Add Disc** adds more); existing art is only replaced when you pick something. **Save Artwork** saves it
  all at once. **Find Back Cover & Disc Art Online…** opens the window on the back cover
  tab.
- **Fill In Missing Back & Disc Art Automatically** (album menu, grid right-click, or
  **File › Find Missing Back Covers & Disc Art** for the whole collection) does the
  same without asking, only for what an album lacks and only for albums MusicBrainz
  matches by title and artist.
- **Choose Artwork from File** (album menu and grid right-click) sets the front cover,
  back cover, or any disc's art from an image file.

They are kept with the collection's artwork; the audio files aren't changed.
**Remove Back & Disc Art** in the album panel's menu removes them.

## Vinyl and cassette (macOS)

The media selector in the toolbar, beside the visualizer button, shows every album as a
**Compact Disc**, **Vinyl LP** or **Cassette**, or **Auto**. Auto reads a format from the
album's genre tag ("Vinyl", "LP", "Cassette", "Tape", "CD"), otherwise its decade: before
1980 vinyl, the 1980s cassette, later CD. Right-click an album's **Record**/**Cassette**
button (or **Flip** for CDs) and use **Show This Album As** to fix one album's media.

- **Vinyl:** a thin cardboard jacket (matte or gloss, worn edges, spine) with the paper
  inner sleeve and the record peeking out. The record has micro-grooves with quiet bands
  between tracks, a highlight that stays still while it turns, and a label cut from the
  cover with the track list printed round it. While the album plays in the centre (or
  with **F**) it slides out to the right and spins at 33⅓ or 45 RPM, with a slight warp.
- **Cassette:** a clear case with the J-card, or the bare cassette. The shell (smoked,
  white or black) has weld seams, five screws, a paper label and a window. While the
  album plays the cassette slides out and its reels turn: the left pack empties and
  the right one fills through the whole album, each turning at tape speed over its radius.

- **8-Track:** the endless-loop cartridge: a black shell with grip ribs, the album on its
  label above a strip naming the four programs, and the open end with the tape, pressure
  pad and pinch roller. Turned over (F), it shows which songs are on each program. While
  it plays, a row of program lamps lights the one playing, and a **Program** button beside
  Play jumps to the next. Tag an album's genre "8-Track" for Auto to pick it.

**Settings › Analog Emulation** adds the sound, on the playing album only:

| | Default | |
|---|---|---|
| Surface Noise / Rumble | 25 % | 20–40 Hz rumble and surface friction |
| Dust & Scratches | 15 % | clicks and pops (up to 300 a minute) and one scratch ticking every turn |
| Tape Hiss Level | 20 % | Type I (6–12 kHz, brightest), Type II CrO₂ or Type IV Metal |
| Wow & Flutter | 10 % | 0.5–1.5 Hz wow up to 0.15 %, 5–12 Hz flutter up to 0.08 % |

Each has finer controls too, plus one-click condition presets (vinyl: Mint, Good, Well
Played, Thrift Store Find; cassette: Fresh from the Shrink-wrap, Played, Worn Out, Left
on the Dashboard):

| | Default | |
|---|---|---|
| Turntable Rumble | 50 % | rumble relative to the surface noise |
| Crackle | 0 % | a fine, constant fizz under the clicks |
| Warp | 35 % | pitch sway once a turn |
| Groove Wear | 25 % | groove distortion; above 25 % the treble dulls too |
| Stereo Width | 94 % | separation above the mono bass |
| Cartridge | Moving Magnet | Moving Coil (detailed) or Ceramic (portable player) |
| 78 RPM | | plays as shellac: mono, narrow and noisier |
| Noise Reduction | Off | Dolby B (−10 dB hiss) or C (−20 dB), breathing with the music |
| Flutter | 50 % | flutter relative to wow |
| Saturation | 50 % | how hard the tape compresses |
| Dropouts | 10 % | brief dull dips where the oxide is worn |
| Head Azimuth Error | 30 % | the right channel lagging, dulling the treble in mono |
| Tape Age | 0 % | treble lost to an old tape |
| Print-Through Echo | 0 % | a faint echo of what played 1.2 s earlier |
| Mains Hum | 0 % | ground-loop hum at 50 or 60 Hz, for either |

Every sound slider goes to 200 %, and **Effect Intensity** (100 % is calibrated to real
media; the default is 150 %, up to 300 %) scales them all at once.

**The turntable.** The speed selector (33⅓ / 45 / 78) works like a real one: each record
has its own speed (LPs 33⅓, four tracks or fewer 45, a "78" or "Shellac" genre 78), and
playing it at another speed runs it fast and high or slow and low, surface noise and all.
Automatic speed switches to each record's speed, as an automatic turntable does; pick
another to hear the difference. The pitch fader goes ±8 %, ±16 % or ±50 % (cassettes get
it too). Pressing Play spins the platter up and Pause brakes it to a stop, pitch sliding
with it (a tape settles in a fraction of that). Distortion grows over the last part of
each side, the arm lifts with a tick when the record stops, and after the last track the
stylus rides the locked run-out groove for a few turns. A cassette turns over to side B
halfway through the album with an auto-reverse clunk, and its deck's capstan motor and
mechanism can be heard faintly underneath. An 8-track splits the album into four programs of equal
length, so a program change can cut a song in two: the foil splice ticks, the head jumps
with a ka-chunk and the music drops out a moment. It hisses more and sounds duller than
a cassette (3¾ ips on a quarter of the tape's width), the neighbouring program bleeds
through faintly, the head wanders between tracks, and the pinch roller chirps now and
then; each has its own slider. Click the record or cassette button in the
player for the speed selector, pitch, intensity and condition presets.

The noise, clicks, scratching and hiss all follow the volume control, at the same level
against the music whatever the volume. While a record or cassette is playing, a record
or cassette button sits beside the volume control: lit while its sound effects are
playing, faded while paused or muted, struck through when they're off. Click it to turn
them off or on.

**Hands on.** Grab the playing record (it's out of its sleeve while the album plays) and
turn it: the music follows your hand both ways, back through what has played and forward
up to ten seconds past where you grabbed it, and plays on from wherever you let go. It
sounds like a turntable under a DJ's hand: the pickup's output follows the speed, so a slow
drag is quiet and dark, a fast flick is loud, and each change of direction cuts through
silence, with the needle's grit and crackle and a little drive. The playing cassette works
the same way: drag across its window to scrub the tape past the head (muffled when slow,
with hiss), and the reels follow. A playing cassette gets **Rewind** and **Fast Forward**
buttons beside Play: they latch like a deck's (click again, or Play, to stop), wind at 16×
through the whole queue and clunk in and out. The wind is synthesized fresh each time: the
motor hunts, the tape rush wanders in colour and swells with the lopsided reels, the pack
ticks against the shell, and now and then a guide squeals. The reels race. Playback carries on from the new place.

**Flip** (F or Option-click) turns a record sleeve or cassette case over to its back, as a
CD does: the edition's own back from Find Artwork Online when there is one, otherwise the
album's. **Record** and **Cassette** slide the record out of its sleeve or the tape out of
its case, or back in, on their own (a cassette without its case flips to side B instead).

**Find Artwork Online…** (album menu) has CD, Vinyl and Cassette tabs at the top and opens
on the media the album is shown as. Vinyl and cassette work just like CD, with the same
search, previews and picks: choose a sleeve or J-card, a back, and the record label or
tape. Only images of releases actually issued on that media are offered, never the CD's
art: scans from the Cover Art Archive (MusicBrainz lists each release's formats) and, with a
free Discogs personal access token in Settings, photos of releases Discogs catalogues as
vinyl or cassette (Discogs doesn't label its other photos, so each is offered as a back and
as a label or tape for you to pick). TheAudioDB and fanart.tv don't say which release their
art shows, so they're off for editions. This application uses Discogs' API but is not
affiliated with, sponsored or endorsed by Discogs. Edition artwork is kept apart from the album's own and shown when the album is
displayed as that media.

The two sound like themselves, not just CD plus noise. **Vinyl** gets a moving-magnet
cartridge's tone (a little warmth and air, nothing above 18.5 kHz), bass cut to mono below
150 Hz with slight crosstalk as records are, a trace of second-harmonic groove distortion,
and the slow once-a-turn pitch sway of a slightly warped pressing (±0.07 % at 33⅓ or 45).
**Cassettes** get the playback head's bump around 65 Hz, treble that saturates before the
rest (emphasised into the tape and back out, so loud cymbals compress), a roll-off that
depends on the tape (Type I from 11 kHz, Type II 14 kHz, Type IV 16.5 kHz), a head a hair off
azimuth, random wow and flutter, and, on worn tape, brief dropouts where the treble
fades for a moment. Noise follows the
volume, starts with a needle drop on vinyl, and (by default) fades out over 0.5 s when
playback pauses. **Enable Physical Audio FX** turns all of it off. The effects are a
4 ms insert after the player's mixer.

## Keep media organized (macOS)

By default Cover Flow plays your files where they are. To keep your music in one
place instead, open **Cover Flow → Settings… → Media Folder** and turn on
**Keep media organized**:

- **When importing**: **Copy files** (originals stay where they are) or **Move files**
  (originals are moved; anything on a locked or read-only drive is copied instead).
- **Location**: `~/Music/Cover Flow` by default; **Change…** picks another folder,
  including one on an external drive.
- Files are arranged as `Artist/Album/01 Title.ext` (`2-01 Title.ext` on multi-disc
  albums). Folder names use the album artist, so compilations land in
  `Various Artists`. Name clashes get a number (`01 Title 2.flac`), and a `.lrc`
  lyric file beside a track comes along with it.
- **Organize Existing Music…** brings in tracks you imported before turning the option
  on, using the same copy/move choice. Karaoke versions prepared for moved tracks need
  preparing again.

Files already inside the media folder are left where they are, and a file that can’t
be copied or moved keeps playing from its old location; the import report lists it.
Removing a track from the collection never deletes its file. On iPad the app always
keeps its own copies, so this option isn’t needed there.

## Karaoke

Open **View → Karaoke** (⌘5) for lyrics, preparation and export.
The standard playback bar also has a paired **Karaoke** (crossed-out microphone)
and **Vocals Only** (microphone) control beside Lyrics. Click either to prepare
automatically and switch to that source when ready. A progress bar and percentage
appear below the icons; click progress for details and cancellation. Click the
selected icon again for **No Karaoke** (original audio). Changing modes during
preparation uses the latest choice; changing tracks prevents a delayed switch.
Prepared tracks switch immediately using their saved audio. Right-click the icons
to open the full Karaoke window.
Play or select a track, choose a **Model** in the Karaoke window, then click
**Prepare** on the bottom playback row. **Add model…** saves another model in the
selector; your selection is remembered between launches. Compatible files in
`Downloads/Otras` or `Downloads` are also discovered automatically.

The instrument icons below the microphone buttons isolate **drums, bass, guitar,
piano and other instruments**. Click one to select Demucs automatically, prepare
all stems with progress, and switch at the current playback position. Guitar and
piano use the six-stem model. The sliders icon opens **Stem Mix** in Karaoke:
independent levels, mute, multi-solo, reset, and individual/all-stem WAV export.
Moving a slider starts the mix; subsequent adjustments are immediate. Original,
Karaoke and Vocals playback remain available, including Space and 1/2/3/P shortcuts.

Supported model families:

- **Demucs 4.1**: built-in six-stem HTDemucs (vocals, drums, bass, guitar, piano,
  other), four-stem HTDemucs, fine-tuned HTDemucs, Hybrid Demucs and MDX Extra.
  Model weights download on first preparation, are SHA-256 checked, and remain
  cached for offline use. Apple GPU processing falls back to CPU when needed.
  Guitar/piano separation is experimental and can contain bleed, especially piano.
  **Add model…** also accepts unquantized Demucs/HDemucs/HTDemucs `.safetensors`
  files with architecture metadata. Legacy pickle `.th` and quantized checkpoints
  are not imported. Demucs processing and Stem Mix are currently Mac features.

- **Becruily Deux and compatible Mel-Band RoFormer**: a `.ckpt` checkpoint and its
  matching `.yaml`/`.yml` configuration, with two stereo 44.1 kHz outputs in
  Vocals/Instrumental order. Uses Metal when available, with CPU fallback.
- **UVR MDX ONNX**, including **UVR-MDX-NET-Inst_HQ_5**: an `.onnx` file. Known
  models are recognized by their UVR fingerprint using the included parameter
  catalog. For another compatible vocal/instrumental MDX model, supply its matching
  UVR JSON settings when prompted. Processing prefers Core ML with GPU enabled,
  and falls back to CPU if conversion or prediction fails. VR and MDX23C architectures require different processors and are not supported.

An MDX JSON can be a UVR fingerprint catalog or a single parameter object containing
`mdx_dim_f_set`, `mdx_dim_t_set`, `mdx_n_fft_scale_set`, `compensate` and
`primary_stem` (`Vocals` or `Instrumental`). The app validates settings and graph
shape instead of guessing. Imported MDX settings are copied to Application Support;
model weights remain at their selected location. Core ML conversion is automatic
on first preparation and saved in `Karaoke/ModelCache/MDX` for later tracks. The
conversion cache includes the model contents, settings and runtime version, so
replacing weights at the same path cannot reuse an outdated conversion. Audio
transforms and file handling stay on CPU; Core ML schedules supported model
operations across CPU/GPU. Existing prepared stems remain reusable.

Switching models returns playback to Original and uses that model's saved stems,
or enables preparation if the track is not ready yet. Each model has a separate
cache. Finish or cancel an active preparation before changing models. Processing
stays on your Mac, keeps the original audio unchanged, and shows progress while
music continues playing.

Once ready, choose **Karaoke** to hear the instrumental, **Vocals** to practice with
the separated voice, or **Original** to return to the recording. Switching retains
the playback position. The existing LRC lyric view follows the same clock; import
an LRC or place a matching sidecar beside the original track. Source separation
does not generate lyric text. Moving to a different track returns to original audio.

With the Karaoke window active, **Space** pauses or resumes playback, **1** selects
Original, **2** selects Karaoke, **3** selects Vocals, and **P** prepares the current
track. The mode and preparation buttons show their keys on the bottom playback row.
Shortcuts leave text editing and file dialogs alone. Karaoke and Vocals become
available after preparation finishes.

Prepared audio is saved under `~/Library/Application Support/CoverFlow/Karaoke`
and reused when the source and model are unchanged. **Export instrumental…** saves
a WAV copy. This release includes an Apple-silicon processing runtime and uses
CPU when Metal acceleration is unavailable. Model weights remain user-supplied.

## iPhone and iPad projects

Native iOS/iPadOS 17+ apps share the mobile player, lyrics, Files/iCloud import,
AirPlay, background audio, native karaoke and visualizer. Open
[iPhone/CoverFlow-iPhone.xcodeproj](iPhone/CoverFlow-iPhone.xcodeproj) or
[iPad/CoverFlow-iPad.xcodeproj](iPad/CoverFlow-iPad.xcodeproj) and select your signing
team to run on a device. Prepared project ZIPs include their native runtime;
for a fresh checkout, run `./build-ios.command --project` (iPhone) or
`./build-ipad.command --project` (iPad) first. See the [mobile guide](iPad/README.md).

## Download the macOS app

Download **Cover-Flow-2.0.0-macOS.zip** from the
[2.0.0 release](https://github.com/dustalexw/cover-flow/releases/tag/v2.0.0), unzip it, and move
**Cover Flow.app** to Applications. The universal app runs on Apple silicon and Intel Macs
with macOS 14 or later. Karaoke processing requires Apple silicon and your own
supported model files for Becruily/UVR; Demucs models download automatically (see Karaoke above). The app is
ad-hoc signed rather than notarized, so the first time, right-click it and choose **Open**.

## What’s new in 2.0.0

**Analog media, for real.** Vinyl, cassette and now **8-track** play with a much
richer analog sound: record and tape condition presets, rumble, crackle, warp, groove
wear, cartridge choice and 78 RPM shellac for records; Dolby B/C, flutter,
saturation, dropouts, azimuth error, tape age and print-through for tapes; mains hum
for both. Records have their own speed with a pitch fader, spin up on Play and brake
on Pause, run into the locked groove at the end, and cassettes auto-reverse with a
clunk. 8-tracks show the cartridge, its four programs and a Program button. Noise now
follows the volume exactly, and the record or cassette button beside the volume
opens quick controls.

**Cover Flow themes and a Spines view.** Pick a theme from the palette button,
**View › Cover Flow Theme** or **T**: Responsive colours from the centred album,
six colour themes, or collection themes where your records stand on a shelf. The new
**Spines** view (⌘6) shows the collection as album spines on shelves.

**Spines, lettering and logos.** Find Artwork Online finds vinyl, cassette and
8-track edition artwork and spine scans. **Cover Lettering** (⇧⌘K) sets the title
and artist in the font that matches the cover, and you can use artist and album
logos in place of the names.

**Seamless immersive scenes.** Scene: Extend now continues the cover outward without
repeated tiles, with a slow drifting glow, optional FLUX.2 painting on Apple silicon,
Blend Cover into Scene, Retry Scene and Describe Scene….

**Steadier playback.** Cover Flow no longer freezes when a sound output (such as a
monitor waking from sleep) refuses to start; it reports it and moves on.

**Turn covers over.** In Cover Flow, press **F**, Option-click the centred cover, or
click **Flip** to see the back cover and any CD or vinyl disc art, or open it like a
jewel case with the booklet inside the lid. Back covers, disc art and booklets come
from your music folders, embedded pictures, the Cover Art Archive, TheAudioDB and
fanart.tv, and **Find Artwork Online** now has Front, Back, Disc and Booklet tabs.

**Edit Track Info.** Right-click a track in the album panel to edit its title,
artist, track and disc number, year and genre. Optionally, **Settings › Editing**
also saves album and track edits into the audio files’ tags, checked before the
original is replaced. The playing badge on covers is gone; the caption and track
list still show what’s playing.

**A crisper, smoother visualizer.** Audio comes straight from the output, so motion
follows the music without lag. Metal styles run at up to 120 Hz, lines are sharp at
full resolution, dark gradients no longer band, and there are new, more reactive
psychedelic and spacey styles, including a rebuilt Aurora.

**Vinyl and cassette.** Show albums as a vinyl LP, a cassette or a CD from the new
toolbar selector, or let Auto choose from the genre tag or decade. Records slide out
of their jackets and spin while they play, and you can grab one and scratch it;
cassettes turn their reels across the whole album, with Rewind and Fast Forward.
Optional analog sound adds surface noise, clicks and rumble to vinyl, and hiss, wow
and flutter to tape (**Settings › Analog Emulation**).

**Keep media organized.** Optionally copy or move imported music into
`Artist/Album/01 Title` folders under `~/Music/Cover Flow` (or a folder you choose),
and organize music you imported earlier. Find Lyrics also retries LRCLIB’s brief
overloads quietly.

## What’s new in 1.8.2

**Immersive scene choices.** Choose Extend, Subtle or Ornate from the Scene menu
in immersive Album View. The choice is remembered per album independently of the
album-panel style. Refined scenes require Apple silicon and the bundled scene
model; first preparation takes about 10–40 seconds, then the scene is saved.

**Smoother cover browsing.** Trackpad scrolling waits for gesture and momentum
completion before snapping, with gentler edge resistance and smooth transitions
between the front cover and side stack.

**Faster repeat playback.** Reuse verified duration scans for unchanged files such
as Musepack, avoiding a full decode on every subsequent open or seek. Changed
files are scanned again, preserving accurate duration and seeking.

**Lower playback overhead.** Opus skips copying embedded comment/artwork payloads
and reuses audio buffers. FFmpeg playback releases display metadata after opening.
Imports keep their tags and artwork on a separate background worker, with reliable
cancellation. Verified with both Mac architectures, native sanitizer stress and
leak checks.

## What’s new in 1.8.1

**macOS stability.** Pause commits the stopped audio position immediately, discarded
players release their decode tasks, and rapid track changes cancel obsolete native
decoding. FFmpeg reuses conversion storage and handles packet ownership and errors
more carefully. Artwork decoding runs on a dedicated actor with bounded caching.

**Reliable builds.** Fix the visualizer compiler timeout, pin the CI toolchain,
validate both decoder architectures and stage dependency updates before installation.
The Mac and iPad CI checks pass. Local checks cover Apple silicon and Intel/Rosetta,
high-rate surround audio, native sanitizer stress and leak detection.

## What’s new in 1.8.0

**Demucs and Stem Mix.** Separate vocals, drums, bass, guitar, piano and other
instruments with the six-stem model, or choose one of four four-stem models.
Playback-row instrument icons prepare automatically and isolate the selected
stem. Karaoke now includes live levels, mute, multi-solo, reset, and stem export.
Weights download once and are verified and cached. Guitar/piano separation is
experimental. Demucs inference and the new mixer are Mac features.

**Music visuals and downloads.** Four native Metal visualizer styles respond to
the mixed audio, with optional projectM presets. Find and import synced/plain
lyrics and album artwork inside the app, and extend covers across immersive
Album View scenes. The iPad project includes the shared visualizer and lookup
improvements while retaining its native karaoke processing.

## What’s new in 1.7.0

**Many more audio formats.** Cover Flow now imports and plays Opus, Ogg Vorbis,
Speex, Monkey's Audio (APE), WavPack, Windows Media Audio, DSD (DSF/DFF), Musepack,
TTA, TAK, Shorten, DTS, Wave64 and Matroska/WebM audio, gaplessly and with seeking,
alongside the formats macOS already plays. Their tags and embedded cover art are
read, and **Replace Artwork** can embed covers in them. Surround files are downmixed
to stereo. Opus uses macOS's own decoder; the others use a decoder-only FFmpeg build
(LGPL) bundled with the app. The iPad project adds Opus.

## What’s new in 1.6.2

**Individual track removal.** Open an album, right-click a track and choose
**Remove from Collection…**. Removal updates the playback queue and saved library,
and removes an album when its last track is removed. Original audio files stay
on disk; generated demo audio is deleted. The iPad project has the same action
in a track’s touch-and-hold menu, deleting only its imported copy.

**Long track titles.** Track lists and queues wrap long titles, while compact
playback headers scroll overflowing text with support for Reduce Motion.

**Native iPad project.** The source includes an iPadOS 17+ Xcode target with touch
browsing, Files/iCloud import, gapless playback, lyrics, karaoke, AirPlay, Last.fm
and visualizers. Build and sign it with your Apple Developer account; the macOS
download below is a separate desktop app.

**GPU-enabled MDX preparation.** Inst_HQ_5 and compatible MDX models now convert
locally to Core ML with GPU computation enabled. Converted models are saved for
reuse. If conversion or prediction fails, preparation retries on CPU and reports
that in progress. Becruily retains its Metal/CPU path.

**Karaoke model selector.** Save and switch between Becruily Deux, UVR MDX ONNX
models including Inst_HQ_5, and other compatible models. Preparation, progress,
source switching and instrumental export use the selected model. Saved stems are
kept separately for each model.

## What’s new in 1.5.0

**Karaoke and Vocals Only.** New icons beside Lyrics automatically prepare the
current track with your local Becruily Deux model, show progress, and switch when
ready. Click an active icon again to return to original audio. Prepared tracks
are cached, and the full Karaoke window provides synced LRC lyrics, source
switching, cancellation and instrumental export. Space pauses/resumes there;
1/2/3 selects Original/Karaoke/Vocals, and P prepares the track.

## 1.4.1

**Seamless window top.** The album backdrop now flows up behind the title and
toolbar instead of stopping at a grey title strip. In Grid view, albums scroll
cleanly under the toolbar edge.

**Ornate Stable Diffusion scenes.** Colors & Scene has a new **Subtle / Ornate**
style; Ornate (the default) paints decorative scenes from the cover's own colors and
imagery, continuing the cover outward. If refinement can't run, Colors & Scene now
says why instead of quietly falling back.

## 1.4.0

**Smoother album scenes.** Cover colors now spread into soft gradients instead of
long horizontal and vertical streaks, titles are removed more cleanly, mirrored
texture samples reduce visible repeats, and the area behind track names is calmer.
Scenes also generate and recolor faster. Existing scenes refresh automatically.

**Refine with Stable Diffusion** (Apple silicon). Each album’s **Colors & Scene**
editor can repaint its scene with the bundled Stable Diffusion 1.5 model, running
on this Mac’s Neural Engine. The first refinement of an album takes about 10–30
seconds and is then saved. It is off by default. The app download is larger
(about 1.5 GB) because it includes the model.

## Previous update: 1.3.0

**Lyrics** is a resizable window that follows the current track. Open it from the
lyric button in the collection or Album View, or press **⌘4**. Timed LRC lyrics
highlight the current line and scroll with playback; click a line to seek to it.
Turn **Follow playback** off to browse the lyrics freely.

Cover Flow automatically reads a matching sidecar: `Song.flac` uses `Song.lrc`
in the same folder, including uppercase `.LRC` extensions. **Import LRC…** saves
a local copy for the current track; imports remain available after restarting.
**Reload lyrics** reads edits made to the file. UTF-8 and UTF-16 text, repeated
timestamps, translations sharing a timestamp, millisecond timing, blank instrumental
breaks, and `[offset:…]` tags are supported. Positive offsets advance the lyric
highlight; negative offsets delay it. Untimed LRC text is displayed without syncing.
Lyrics stay on this Mac; no online lyric service is used.

The album action menu now draws its three dots above the native menu control so
macOS cannot discard their custom label. The button keeps the same album actions.

## Previous update: 1.2.3

Album scenes now render at **2160 × 1320 pixels** for crisp Retina backgrounds,
using up to 768 pixels of cover detail instead of 192. Broad cover colors extend
smoothly, while fine texture grows outward with minimum-error seams and narrow
feathering. This reduces block-shaped color changes, patch joins, and ghosted edges.
Detected faces, prominent subjects, and lettering are excluded from texture samples;
repeated use of the same patch is discouraged.

Existing scenes refresh automatically the next time an album is opened. Colors,
scene strength, and saved variations are retained. Scenes still generate locally,
stay still, and protect text contrast. The larger scene cache is bounded in memory.

## Previous update: 1.2.2

The album track panel’s menu uses three equally sized dots on one horizontal line.

**Replace Artwork** now embeds the selected cover in every writable MP3, M4A/M4B,
MP4, FLAC, WAV, and AIFF/AIFC file belonging to the album. Existing audio is not
re-encoded. Each file is updated through a verified temporary copy, then replaced
atomically. Other tags and labelled back covers/booklets are preserved.

Cover Flow reports how many files were updated and lists failures, including
locked, missing, damaged, and unsupported files. The library cover still updates
when some files cannot accept embedded artwork. JPEG/PNG covers retain their
original bytes when suitable; other image formats are converted to a compatible
JPEG for embedding. **Remove Artwork** removes the library cover only.


Each album’s track panel has its own **Colors & Scene** editor. Choose background,
text, and accent colors with native color pickers or hex values. A live preview
shows the result before you save; Cancel leaves the album unchanged.

Static, content-aware scenes extend the shapes, textures, and colors of the cover.
They are generated on your Mac, cached as still images, and kept quieter behind
track names. Contrast protection keeps custom text and accents readable. Choose
scene strength, regenerate a variation, turn the scene off, or **Reset to Cover**.
The settings apply only to that album’s track panel. New artwork refreshes its scene.

On Apple silicon, **Refine with Stable Diffusion** repaints an album’s scene with the
bundled Stable Diffusion 1.5 model (Apple’s 6-bit Core ML version, run on the Neural
Engine). Choose a style from the **Stable Diffusion** menu: **Extend** (the default)
continues the cover past its edges in the same style, as if the artwork were larger;
**Subtle** keeps the generated scene’s look and smooths it; **Ornate** repaints the
surroundings as decorative imagery in the cover’s own colors. The first refinement of an album takes about 10–40 seconds and is
then saved; the model unloads after 90 idle seconds. Refinement is off by default and
runs entirely on your Mac. If it can’t run, or the model’s safety checker flags a
result, the editor says why and the regular scene is used instead.

The app and MilkDrop remain universal for Apple silicon and Intel. The Dock icon
restores a closed collection window, including with Album View or MilkDrop open.

## Build & run

Double-click **build.command** in Finder (or run `./build.command` in Terminal). It compiles a
universal release build with the Swift toolchain from Xcode, assembles **Cover Flow.app** next to the
script, signs it for local use and launches it. Requires macOS 14 or later and Xcode (or the
Command Line Tools). You can drag `Cover Flow.app` into /Applications.
The first build downloads verified projectM 4.1.8, TagLib 2.3.2 and FFmpeg 7.1.2 source, the Stable Diffusion
model (about 1.6 GB, checksum-verified) and, if needed, a local CMake tool. Later builds reuse them.
No Homebrew installation is required. Run `COVERFLOW_SKIP_SD=1 ./build.command` to build without
the model; scene refinement is then hidden.
Use `./build.command --no-launch` to assemble the app without launching it.
The app, TagLib, and projectM are built for `arm64` and `x86_64`; the build verifies
that both architectures are present before signing the package.

## Music visualizer

Click the waveform button or press **⌘3**. The default native Metal renderer has
eight styles: **Pulse**, **Aurora** (flowing, colour-shifting curtains of light with
rays and a reflection on still water), **Spectrum** and **Nebula**; the psychedelic
**Kaleidoscope** (a mirrored, morphing fractal mandala with petals from the
spectrum) and **Liquid** (melting, swirling colour with contour lines and bass
ripples); and the spacey **Hyperspace** (stars streaking past, faster as the music
gets louder) and **Galaxy** (a spiral galaxy whose core swells with the bass,
with a ring of the spectrum in orbit). It renders at the window’s backing
resolution, with antialiased lines, layered glow and color mapping that preserves
highlights. The High setting follows the display’s refresh rate (120 Hz on
ProMotion); Balanced uses 30 fps. Actual performance depends on the Mac and window
size.

Every style reacts to beats: kicks are detected from sudden rises in the low end
(an adaptive threshold, so steady bass doesn't keep triggering), and each one
punches the picture (shockwave rings, zooms, flares) and steps the colours. Motion
runs faster in loud, busy passages and slows in quiet ones. Audio comes from each
output cycle, about 10 ms at a time, so the picture moves with what you hear.

Bass, midrange, treble and transients drive separate visual elements. The analyser
combines stereo power after the FFT, keeps quiet recordings visible, and avoids
inserting silent frames between audio callbacks. Use the settings button to
adjust **Response**; it affects the picture, never playback volume. Reduce Motion
limits animation and disables automatic style changes.

Use **← / →** to change styles, **Space** to play/pause and the full-screen button
to fill the display. **Escape** leaves full screen or closes the visualizer.
**Auto** changes styles every 25 seconds while playing.

Choose **MilkDrop** in visualizer settings to use the projectM renderer and your
existing `.milk` presets. Its render target is now 60 fps with a denser warp mesh.
Choose **Add MilkDrop Presets…** from its preset menu to import more presets.
See [third-party notices](Resources/ThirdPartyNotices.md) for the engine license.

## Download lyrics and artwork

In **Lyrics** or **Karaoke**, choose **Add Lyrics → Find Lyrics Online…**. Search
LRCLIB using editable title and artist fields, choose a recording and inspect its
preview, then use its synced LRC or plain lyrics. Matches are ordered by duration
and timing availability. Saved lyrics stay with that track across app restarts.
**Import LRC or Text…** also accepts `.lrc`, `.txt`, `.lyric` and `.lyrics` files.

Open an album and choose **More actions → Find Artwork Online…**. Search by album
and artist, select a MusicBrainz result to preview its Cover Art Archive cover,
then choose **Use Artwork**. The image is saved to the library and embedded in
supported Mac audio files, using the same process as local artwork replacement.
The iPad app saves covers to its collection without rewriting audio tags.

Searches happen when you request them. No API keys are needed. Requests identify
the app, are serialized and spaced, honor Retry-After, and limit download sizes.
Search metadata goes to [LRCLIB](https://lrclib.net/docs) or
[MusicBrainz](https://musicbrainz.org/doc/MusicBrainz_API); images come from the
[Cover Art Archive](https://musicbrainz.org/doc/Cover_Art_Archive/API). Audio files
are not uploaded. Coverage and lyric timing depend on the selected recording.

## Cover Flow themes

Choose a theme for the Cover Flow carousel from the palette button in the toolbar,
**View › Cover Flow Theme**, or Settings, or press **T** in Cover Flow to step through
them (⇧T goes back). Grid view keeps the standard look.

- **Standard** follows the app theme with a quiet tint from the album you're browsing.
- **Responsive** takes its background, text and control colors from the album in the
  centre and changes as you browse.
- **Midnight, Paper, Ember, Ocean, Forest and Rose** are fixed color themes.
- **Sleek, Minimal and Realistic** stand your records, CDs and tapes on a shelf so the
  carousel looks like a physical collection: a glossy black shelf with a deep reflection,
  a plain white shelf with no reflection or texture, or a lamp-lit walnut shelf against a
  plaster wall. Side covers stand on the shelf too.

Text and controls keep readable contrast in every theme, and the window switches to light
or dark to match the theme.

## Spines

**Spines** (the third browse button, or ⌘6) shows the collection as it looks on a rack:
every album is a spine standing on a shelf, in the current sort order. CDs show jewel-case
spines with a sliver of the cover at the top; albums shown as vinyl or cassettes (from the
toolbar's media choice or the album's own) get thin record-jacket or tape-case spines.
Hover pulls a spine forward, click shows its tracks, Shift- and Command-click select, ←/→
move along the shelf, and the playing album is marked. Resize the spines with the slider in the corner, a pinch, or
⌘+ / ⌘− (⌘0 resets); the size is remembered. The Cover Flow theme dresses the
shelves too, so Realistic gives you walnut shelves and Sleek glossy black ones.

### Real spines

**Find Artwork Online** has a **Spine** tab: spine scans from the Cover Art Archive (the
chosen release and other editions) and TheAudioDB. Pick one and the Spines view shows the
real printed spine instead of a drawn one. Vinyl and cassette editions keep spines of their
own (switch the edition at the top of the window), and the album panel's … menu has
**Find Spine Online…** to open straight on that tab.

### Find Artwork Automatically

Select several albums (or none, for the whole collection) and choose **File › Find Artwork
Automatically…**, **Find Artwork…** in the selection bar, or the item in an album's context
menu. Tick the kinds of art to fetch: front and back covers, spines, disc art, vinyl and
cassette edition art, artist logos, and album logos cut from the cover. Cover Flow finds each
album on MusicBrainz and saves its best pick of each kind, the same pick Find Artwork Online
would start with; progress shows in the status banner. Missing art is filled in and what the
albums already have is kept, unless you tick **Replace art the albums already have**. Your
ticks are remembered.

## Cover Lettering

Turn on **View › Cover Lettering** (⇧⌘K, or Settings › Appearance) and the title and artist
under the Cover Flow carousel are set in the type of the album's own cover. Cover Flow reads
the cover's text, finds the title and artist on it, and compares the shape of that lettering
with the same words set in about a hundred fonts that ship with macOS (grotesques,
geometrics, condensed display faces, Didone and slab serifs, typewriters, scripts), keeping
the closest. Capitals on the cover stay capitals. Hover the title to see which font was
matched and from what. Covers without readable lettering keep the usual serif; each cover is
read once, and again only when its artwork changes. Spines use the same font.

### Artist and album logos

Right-click the artist's name under the carousel (or use an album's context or … menu) and
choose **Use Artist Logo…** to swap the name for the artist's logo, from TheAudioDB and, with a
free fanart.tv key, fanart.tv's HD logos, or from a file. The logo is used on every album by
that artist. **Show Artist Name** switches back on demand and **Show Artist Logo** brings it
back; the logo is kept until you remove it.

**Use Album Logo…** does the same for the title: Cover Flow cuts the title's own lettering
out of the front cover (background removed, ink in its own colours) and shows it in place of
the title, or you can choose an image file. **Show Album Title** / **Show Album Logo** switch
between them.

## Immersive artwork scenes

In **Album View → Immersive**, artwork now extends across the viewing area.
The scene generator uses the foreground cover’s actual rectangle and fills its
surroundings with cover-derived colors and texture. The original cover stays
sharp, centered and fully visible. Text and prominent subjects are excluded from
texture sampling. The scene is a still image; playback does not animate it.

The scene button in the immersive toolbar turns the extension on or off. Scenes
are cached separately from album-panel scenes and adapt to wide or portrait
windows. Resizing cancels stale scene work; a blurred cover fills the background
while the new scene is generated. If **Refine with Stable Diffusion** is enabled
for the album and available on this Mac, the immersive scene uses the extension
style and falls back to the generated scene if refinement fails.

## Gapless playback

Cover Flow plays queued tracks as one continuous audio stream, preparing audio ahead
of each transition. Repeat One and Repeat All use the same gapless path. Tracks with different
sample rates or channel counts are converted to a shared output format, and decoding uses a
bounded buffer rather than loading entire songs into memory. Silence already present in a
recording is preserved.

Beyond what macOS plays itself (MP3, AAC/ALAC, FLAC, WAV, AIFF, CAF, AC-3), Cover Flow
imports and plays **Opus**, **Ogg Vorbis**, **Speex**, **Monkey's Audio** (`.ape`),
**WavPack**, **Windows Media Audio**, **DSD** (`.dsf`, `.dff`), **Musepack**, **TTA**,
**TAK**, **Shorten**, **DTS**, Wave64 and Matroska/WebM audio (`.mka`, `.webm`,
`.weba`), all gaplessly. Tags and embedded covers are read, and **Replace Artwork**
can embed covers in the formats that have tags. Opus uses macOS's own decoder; the
others use a decoder-only build of FFmpeg (LGPL) bundled with the app. Surround files
are downmixed to stereo. MIDI and tracker modules are listed as unsupported in the
import report. On iPad, Opus is supported; the other formats here are Mac only.

Run the playback checks with `swift test`.

## Last.fm and album selection

In **Settings → Last.fm → Set Up Last.fm**, enter the API key and shared secret from your
[Last.fm API account](https://www.last.fm/api/account/create). Choose **Connect Last.fm**,
approve access in your browser, then click **Finish Connecting**. Credentials are saved in
macOS Keychain; Cover Flow never asks for your Last.fm password. You can pause scrobbling or
disconnect in Settings.

Tagged tracks send Now Playing and scrobble after half the song or four minutes of actual
listening, whichever comes first. Tracks must be longer than 30 seconds. Pauses and seeks do
not earn listening credit; demo tracks and tracks with incomplete metadata are skipped.
Eligible listens are cached locally during outages and retried for the same account.
Changing app credentials or disconnecting clears pending listens.

Click an album to open its tracks, **Shift-click** to select a range, and **Command-click** to toggle
individual albums. In Grid, drag across cards to select a group; hold Shift or Command while
dragging to add to the selection. In Cover Flow, Shift-drag or Shift-arrow selects a range.
The selection bar plays or queues albums together in their displayed order. **Command-A**
selects all visible albums and **Escape** clears the selection. Return also shows album tracks.

The album track panel takes its cues from early iTunes: Helvetica typography, compact song
columns, small playback buttons and a large cover on the right. Its full background and text
colors come from the artwork, with readable foregrounds for both light and dark covers.
Long albums scroll, multiple discs retain their headings, and albums without artwork use a
palette matching their generated placeholder.
Artwork colors and the cover thumbnail are prepared before the track panel opens and cached
by artwork version, so opening an album does not flash a temporary background color.
Click outside the album track panel or press **Escape** to close it. Outside clicks keep
an active editing or confirmation dialog open. **Space** pauses or resumes the current music
even while the track panel is open.

## Why this stack

SwiftUI + AVFoundation, packaged with Swift Package Manager: native 3D transforms and springs
for Cover Flow, AVFoundation for playback and tag/artwork reading, AppKit where SwiftUI is thin
(the Album View window, scroll-wheel capture, open panels, media keys).

## Layout

| Folder | Responsibility |
| --- | --- |
| `Model` | Track / Album values, sort and repeat modes, storage paths |
| `Library` | Import, metadata (AVFoundation, small FLAC and Ogg Opus readers, FFmpeg for other formats), album grouping, artwork cache, persistence, demo collection |
| `Playback` | `PlayerEngine` — queue, shuffle/repeat, seeking, volume, errors, Now Playing + media keys |
| `Scrobbling` | Last.fm authorization, Keychain credentials, listening progress and durable retry queue |
| `Views` | Cover Flow, grid, album sheet, editor, queue, player bar, settings |
| `AlbumView` | Album View window controller (presets, resize, position memory) and its content |

Playback, metadata, collection state and presentation are separate objects, so each can change
without touching the others. Every view observes the same `PlayerEngine`, which keeps state in sync.

## What's saved

Library and playback data stay on this Mac in `~/Library/Application Support/CoverFlow/`:
`Library.json` (collection, edits, play history), `Playback.json` (queue, position, shuffle,
repeat, volume) and `Artwork/` (original cover images). Audio files are referenced in place.
Replacing album artwork writes the cover into supported audio files; text edits and
removing a library cover affect the library only. Imported lyrics are copied into `Lyrics/` and do not change audio files or their sidecars. Window layout and preferences use standard macOS defaults.
Last.fm is optional: connecting sends track metadata and listening timestamps to Last.fm.
`LastfmPending.json` stores pending listens locally; API credentials and the session key use Keychain.

## Keyboard

| Keys | Action |
| --- | --- |
| ← → / Home / End / Page Up/Down | Browse Cover Flow |
| Return / Space | Show tracks / pause or resume playback |
| ⌘P, ⌘→, ⌘← | Play/Pause, next, previous |
| ⌥⌘→ / ⌥⌘← | Skip ±10 s |
| ⌘↑ / ⌘↓ / ⌥⌘↓ | Volume up / down / mute |
| ⌃⌘S / ⌃⌘R | Shuffle / repeat |
| ⌘1 / ⌘2 / ⌘6 | Cover Flow / Grid / Spines |
| ⌘3 / ⌘4 / ⌘F | Music visualizer / lyrics / search music |
| ⌘U / ⌘L | Queue / show playing album |
| ⇧⌘A | Album View; ⌥⌘1/2/3 Compact / Large / Immersive |
| In Album View | Space, ←/→, 1/2/3 sizes, F artwork focus, Esc exit Immersive / close |
| In Cover Flow | T / ⇧T next / previous theme |

## Brand assets

The app icon, README header and badges are generated by `scripts/make_brand.py`
(`python3 scripts/make_brand.py --version 1.3.0`), following the same layout as the other
dustalexw apps in Cover Flow's navy, ivory and brass.

## Demo collection

Five albums of original music synthesized on first launch, with procedurally drawn covers, all
labelled DEMO. Remove or rebuild them from the File menu or Settings.
