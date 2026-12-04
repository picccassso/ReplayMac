# Changelog

## 2.5.0

Thanks to @Gomeo, @Amr-Samy and @Rskie for the feature requests and feedback that helped shape this release.

### Screenshots

- **Current-screen screenshot capture:** take a screenshot of the active display from Home, the menu bar, a global hotkey (set in Settings → Hotkeys), or the Companion app (1.3.0 or later). Screenshots save to a dedicated Screenshots folder configured during onboarding, on first use, or in Settings → General, and appear in notifications and the floating saved card

### Capture

- **Hide Overlays and app-focused capture modes (#21):** hide overlapping windows or record only the active or selected application so overlays and background windows stay out of your clips
- **Static display watchdog fix:** prevent the capture watchdog from restarting healthy ScreenCaptureKit streams when a display is static and not emitting new screen frames, while still catching genuine startup stalls

### Clip Library & Trim & Export

- **Clip Library View Options:** group, filter, and sort your clip library and customise what metadata appears in grid and list views
- **Finder "Open With" and File → Open Video:** open external MP4, MOV, or M4V files directly in Trim & Export from Finder or the File menu
- **Faster export compaction with progress:** clip export compaction runs faster and reports live transcode progress
- **Export toast, Copy button & clip thumbnail (#22):** export status now appears as an auto-dismissing top-right toast with a Copy button (also added to the Trim & Export result banner) with temporary "Copied" feedback, and MP4/GIF exports now show the floating clip thumbnail card when "Show clip thumbnail after saving" is enabled
- **Clearer bitrate settings:** trimmed the bitrate settings and explainer sheet copy for readability

### Companion Server

- **QR code pairing & HTTP clip media server:** pair phones by scanning a QR code in Settings, and stream or download clips directly from the Mac over a local HTTP Range media server
- **Automatic 1080p SDR H.264 streaming proxies:** clips exceeding mobile or tablet hardware decoder limits (such as 1440p/4K, HEVC, HDR, or full-range video) are automatically transcoded into cached 1080p SDR H.264 (`BT.709`) proxies for smooth playback on phones
- **Companion protocol v2 & battery savings:** added live audio level streaming (VU meters), action feedback, clip metadata and rename commands (favourites, tags, notes), Push-to-Mute, screenshot capture and viewing, and steady-state telemetry throttling to save battery on connected phones

## 2.4.0

### Capture and Audio

- **Hide mouse cursor in recordings (#17):** add a "Show cursor in recordings" toggle in Settings → Video. Turn it off to exclude the mouse cursor from single and dual-display recordings while keeping it visible on your screen. Changes apply live while recording
- **Boost microphone past 100% (#19):** the microphone level slider in Settings → Audio now goes up to 400% (+12 dB) so a quiet built-in or headset mic can balance against game audio without turning system audio down. A peak limiter holds back loud moments so boosted voices don't crackle on laughs or consonants, while audio under full scale stays unchanged. Companion protocol snapshots share the extended gain while staying compatible with older phones, and percentage labels now round cleanly instead of truncating (for example, 115% instead of 114%)

### Menu Bar

- **Static menu bar icon (#20):** add a "Static menu bar icon" toggle in Settings → General → Menu Bar. When enabled, the idle menu bar item displays a plain static icon instead of the red recording dot and counting timer, updating immediately when toggled while keeping transient save feedback (Saving…, Saved, Failed)

### Memory and Background Work

- **Halved audio buffer memory:** captured audio is now stored in the ring buffer as 16-bit PCM and handed back as float PCM on save, cutting audio buffer memory in half (a 5-minute buffer with both sources drops from about 233 MB to 117 MB). Settings memory estimates follow the new footprint
- **Lighter compositing:** camera overlay and side-by-side dual-display compositing now render directly to 8-bit 4:2:0 (`BT.709`) instead of 32BGRA (about 62% smaller) in a single pass, release canvas pools and Core Image caches when capture stops, and correctly position frames when only the second display delivers in dual mode
- **macOS memory pressure handling:** the low-memory guard now responds to real macOS memory pressure events—halving the replay window (never below 10 s) under critical pressure and restoring it once pressure eases
- **Smarter buffer caps and defaults:** dual-display video caps now split across the buffers actually in use (including side-by-side and single-display fallback). New installs default their memory cap to roughly a tenth of the Mac's RAM (768 MB on 8 GB Macs, 1536 MB on 16 GB+) and start at the Quality preset's recommended bitrate for their display, while existing installs keep their saved settings. The cap warning no longer offers to raise the memory cap when Advanced settings are hidden
- **Lower idle CPU and RAM:** Clip Library thumbnails are released 30 seconds after the main window hides and regenerated when shown, the extended-replay pump no longer queues encoded samples when extended replay and session recording are both off, and the menu bar menu only rebuilds while open rather than every second

## 2.3.0

### Customise Features

- Choose how much of ReplayMac you see: Simple, Balanced or Full, or switch individual features on and off under Custom. Features are grouped into five categories (Interface & Themes, Video & Recording, Audio & Mixing, Shortcuts & Automations, Advanced & Ecosystem) in a sidebar, each with a short description. Open it from Settings → General or the sidebar footer
- Turning a feature off hides its controls and pauses anything it runs in the background, but keeps its settings, so turning it back on picks up where you left off. Switching features on or off no longer restarts the replay buffer
- Upgrading keeps every feature you were already using, and new installs start in Simple

### Camera overlay

- Add an optional webcam overlay to recordings: enable "Add camera to recordings" in Settings → Video or from the menu bar, then choose the camera, corner position, size, resolution (720p30 or 1080p30) and border & rounded corners. The camera image is composited into single-display and side-by-side dual-display recordings
- The Default camera is the built-in one. On a Mac mini, Mac Studio or Mac Pro, or a MacBook with its lid closed, it uses your USB webcam or Continuity Camera instead
- While the camera overlay is on, recordings are captured in SDR only; the HDR option is disabled and Settings explains why
- The first time you enable the overlay, macOS asks for Camera permission with a purpose string explaining that your camera is recorded as an overlay in your screen recordings; if you decline, recording continues without the overlay
- Fix the camera overlay stuttering or freezing while the screen is still. Recordings only got a new frame when something on screen changed, so the camera only moved when the screen did. The camera now keeps the overlay at a steady 30 fps on a still screen too
- Keep the camera at 30 fps in dim rooms instead of letting macOS drop it to 15 fps or lower to brighten the image
- Turn the camera overlay on or off from the Home page, with a global hotkey (set it in Settings → Hotkeys), or from the Companion app (1.2.0 or later). The phone only shows its camera button while Camera Overlay is switched on in Customise Features
- Camera Overlay is a feature in Customise Features → Video & Recording. It's on in Full mode; in Simple and Balanced you can switch it on there. Turning it off hides every camera control and stops the overlay

### Replay audio

- Fix clips that started with 10 to 20 seconds of silence before the sound came in. While the screen was still (a paused game, a menu, a game on another display), recordings got no new frames, so a replay reached back to before the audio buffer started and ended when the screen stopped changing instead of when you saved. ReplayMac now keeps recording the still screen, so a replay covers exactly the last N seconds with sound all the way through
- Fix long replay buffers losing the start of their audio. Audio is held in memory uncompressed, about 3 Mbps per source, but only got 15% of the memory cap, so with a long buffer or a lowered cap the sound ran out before the video did. The memory cap is now shared out by how much each track actually needs
- Saved replays are now exactly the length you set. A clip has to start on a keyframe, which could be up to 2 seconds before the window, so a 30 second replay played as 31 or 32 seconds. That lead-in is still in the file so the first frame decodes, but playback now starts right at the window
- Fix audio drifting behind the video over a long session, by up to 20 seconds (#16). When the Mac was too busy to encode every frame, each dropped frame pushed the rest of the video one frame earlier, so a clip opened on silence and its sound then played late by the same amount. Frames now keep the time they were captured
- Fix clips saved with separate audio tracks, and extended replays, going out of sync after an audio dropout. A gap of more than 5 seconds in system audio closed up in the file, so everything after it played early. Every track is now filled with silence across gaps, merged or not, in replays and extended replays
- Fix saving a clip crashing ReplayMac when the microphone is an audio interface with more than two inputs. Wider inputs are now mixed down to stereo at full level, so a single mic on a multi-input interface is not turned down
- Fix system audio sounding choppy or cutting out on some setups (#15). A system audio buffer that started a few microseconds early was thrown away and replaced with 20 ms of silence, several times a second. Only audio that is genuinely repeated is dropped now
- Fix faint clicks a few times a second in clip audio, where the slightly uneven timestamps on system audio left one-sample overlaps and holes between buffers
- Dual-display replays saved as separate files now cover exactly the same moments on both displays
- A replay now ends at the moment you save, and every track is cut to that same span. Audio keeps as much history as the video it is saved with, so the start of a clip is never missing its sound
- Each save now logs how well its audio and video line up, so a sync problem can be diagnosed from the logs alone
- Settings now shows the real memory a replay buffer needs, audio included. The old figure assumed audio took a fifteenth of what it does, so it could say a buffer fit when it didn't

### Settings and interface

- The Bitrate slider in Settings → Video now shades a sweet spot for your size, frame rate and codec, says whether you're below, in or above it, and explains what bitrate does: what too little looks like, and when going higher is worth it. In Custom, "Recommended" no longer just repeats whatever you picked
- Remove the grey band behind the clip bar and other floating bottom bars on macOS 26, which looked like a grey strip over the clip grid

## 2.2.1

- Fix a crash about two minutes after starting the replay buffer. Every audio buffer made the next one slightly more expensive to hand off, until the audio thread ran out of stack space and ReplayMac quit

## 2.2.0

### Appearance

- Add Settings > Appearance for theming ReplayMac. Choose an atmosphere that sets the window canvas and card colours: Native, Pitch Black, Carbon Studio, Deep Ocean, Arena Boost, Nordic Frost, or Catppuccin Mocha, Macchiato and Frappé. Pitch Black and Carbon Studio are made for dark-room gaming on a second display
- Pick Light, Dark or System mode, and a surface style: Liquid Glass, Tinted Glass (translucent panels tinted by your atmosphere and accent) or Solid Matte (opaque, with no wallpaper showing through). A live preview shows the result as you change settings
- Choose the accent colour from the atmosphere, from macOS, or set your own from studio presets or a colour picker, with an optional two-colour gradient
- Capture profiles can save the current appearance theme, so switching profile switches the look too
- The Companion app on iPhone and Android now matches the Mac's theme and follows changes live. Older phones keep their default look

### Clip Library

- Add a grid view next to the list, switched from the toolbar. Hover over a clip to skim through it, and scrolling stays smooth with large libraries
- Simplify the bottom bar. Clip details now open in an expandable drawer

### Clip card

- Add an optional floating clip card that appears in the bottom-left corner after saving a replay, with the clip's thumbnail and Trim, Copy and Show in Finder buttons. Drag the card into other apps to share the clip. It never takes focus, so a full-screen game keeps the keyboard and mouse
- Turn it on with "Show clip thumbnail after saving" in Settings > Advanced, or press the new Edit last clip hotkey to show it for the most recent clip. A slider sets how long it stays, from 1 to 10 seconds or until dismissed, and hovering pauses the timer

### Reliability and privacy

- Store Companion pairing keys in the macOS Keychain instead of the app's preferences. Phones that are already paired keep working; their keys move over automatically on launch
- Fix a hang that could happen when the replay buffer reached its time or memory limit with very few keyframes buffered
- Delete the half-written file when saving a clip fails or is cancelled, instead of leaving a broken .mp4 in the clips folder
- Keep a backup of the clip library's metadata if it can't be read, instead of replacing every favourite, tag and note with nothing
- Show an error in Settings > Profiles when saved capture profiles can't be read, instead of showing an empty list that the next save would overwrite
- Keep a clip's tags and notes when storage cleanup can't move it to the Trash, and keep a clip listed on the phone when deleting it from the Companion app fails
- Fix several data races in capture, frame compositing and the replay buffer, and log errors that were previously ignored

## 2.1.0

### Companion app

- Add an audio mixer to the Companion server: phones can set the microphone and system audio volume, mute or unmute individual apps, and unmute them all at once
- Let phones switch the captured display and apply a capture profile from Settings > Profiles
- Add Trim and Copy to the phone's clip actions. Trim opens the clip in Trim & Export on the Mac, and Copy puts the clip on the Mac's clipboard

### Audio

- Mute specific apps in recordings. Settings > Audio has a new Mute Application Audio section listing running apps; muted apps stay out of the replay buffer and session recordings, and apps that aren't running stay listed so you can unmute them. Changes apply while recording, without restarting the buffer
- Show the system audio mode on Home (system audio off, selected app only, or all apps audible), with the muted apps listed in its tooltip and a click through to Audio Settings
- If muting apps can't be set up, a notification now explains that system audio won't be recorded for that session, instead of it going missing without warning

### Launch and menu bar

- Split startup into two settings in Settings > General: On launch (open the main window, or stay hidden in the menu bar) and Open window to (Home, Clip Library, Settings or the last page you viewed)
- Add an Open ReplayMac item to the menu bar that opens the main window on your chosen page
- Show "Buffer Not Running" in the menu bar when you try to save a replay while the replay buffer is off

### Fixes

- Fix saving a clip with both microphone and system audio failing when one of them was silent. If the tracks still can't be mixed, the clip now saves with separate audio tracks instead of failing
- Fix ReplayMac sometimes opening its main window when it launches at login. It now always starts quietly in the menu bar
- Close a clip's Quick Preview when you click outside it

## 2.0.1

### Fixes

- Fix ReplayMac crashing immediately on launch on macOS 15 Sequoia with a "cannot be opened because of a problem" prompt. Standalone release builds now bundle the required Swift runtime compatibility library (`libswiftCompatibilitySpan.dylib`) into `Contents/Frameworks` and verify that all dynamic library paths resolve correctly.

## 2.0.0

### Companion app

- Add a Companion server so the ReplayCap Companion app on iPhone and Android can control ReplayMac over your local network. From your phone you can save a replay or an extended replay, start and stop the replay buffer or a session recording, mute the microphone or system audio, and see live buffer status, timers, memory use, the recorded display and the clips saved this session with thumbnails. Clips can be shown in Finder or moved to the Trash from the phone
- Add a Companion page to the main window's sidebar to turn the server on, rename this Mac as phones see it, change the port, see this Mac's local IP addresses (with a button to hide them while streaming), copy the `adb reverse` command for Android over USB, and manage paired devices: rename them, see which are connected, and revoke one or all. Home shows a pill while a phone is connected that opens these settings
- New phones must be approved on the Mac. The Allow prompt shows a 4-digit code that also appears on the phone, so you can tell your phone's request apart from anyone else's. Allow has to be clicked (pressing Return does nothing, so a stray key press mid-game can't approve a device), only one prompt shows at a time, and it closes by itself after a minute or when the phone gives up. A phone that was denied has to wait 30 seconds before asking again
- Approved phones receive a pairing key and prove they hold it every time they reconnect, so knowing a phone's ID isn't enough to control your Mac. Revoking a phone deletes its key straight away
- The Companion server is off until you turn it on, so nothing listens on your network and macOS doesn't ask for Local Network access unless you use it. It never connects to the internet; traffic only goes between your Mac and your own phones. If the server can't start, for example because another app already uses the port, the Companion page says why
- The Mac App Store version gains the network server permission for this feature, and still makes no outgoing connections. The privacy policy has been updated to describe what the Companion server shares with your phone

### Main window, Trim & Export and Home

- Bring library, settings and editing together in one window with a sidebar, using native window chrome and Liquid Glass surfaces. Library search, sort, favourites, Clean Up and Refresh (Command-R) live in the toolbar, selection details float over the clip list on a glass panel, and the toolbar keeps a steady single-line height when you switch pages. Glass follows your Liquid Glass setting, Reduce Transparency and Increase Contrast, and macOS 15 uses standard materials
- Redesign Trim & Export as an editor with a settings sidebar, editable start and end times, an adaptive crop preview, accessible help and independent GIF controls. GIF size estimates update as you change settings, and a hang when cancelling an HEVC export is fixed
- Bring back the Clip Library item in the menu bar. It was renamed to "Open ReplayMac" when the library and settings moved into one window, which made the library hard to find. It now always opens straight to your clips, has its own icon, and sits in its own section with the last clip actions
- Open Trim & Export in its own window instead of the library sidebar. Each clip gets its own editor window, so you can work on several clips at once without the "Replace Current Edit?" prompt. Closing an editor window ends that edit; an export already running keeps going and shows its progress in the library
- Fix the Trim & Export settings panel spilling past the window edge and cutting off its help buttons, most visibly after expanding or collapsing Export a GIF. The Quality picker was wider than the panel; the panel is now wide enough for it and falls back to a pop-up menu if it still doesn't fit. The GIF icon now uses the accent colour while the section is expanded and is greyed out when collapsed
- Add a Home page to the main window: the menu bar's actions as large buttons (save a replay, start or stop the replay buffer or a session recording, mute the microphone or system audio), live status with replay buffer fill, extended replay, session time and the recorded display, and each action's hotkey with a shortcut to set one. Home is the first page for new installs and opens when you click ReplayMac in the Dock
- Add a This Session list to Home: every clip saved since ReplayMac opened, newest first, with a thumbnail, its type (replay, extended replay or session), length, size and save time, plus Trim and Show in Finder buttons. The list starts empty on each launch, and clips that are renamed or deleted drop out
- Show the app icon in the main window's sidebar header, stretch Home to fill the window at any size, and keep the sidebar at a fixed width so it can no longer be dragged wider, narrower or collapsed
- Move Trim & Export's overall help button into the title bar beside the window title, and fix the editor's help pop-ups: they now size to their full text instead of cutting it off, open towards the middle of the window from the settings panel, and use a solid background so the controls underneath no longer show through
- Add an "Open window to" setting in Settings > General > Startup: choose whether the main window opens on Home (the default), Clip Library or the last page you viewed when you launch ReplayMac or reopen it after closing the window. Minimising keeps your page, and the menu bar's Clip Library and Settings items still go straight to their pages
- Move the sidebar's ReplayMac header up in full screen, where the traffic lights it made room for are hidden
- Give the Trim & Export window the same translucent, desktop-tinted background as the main window's sidebar, staying translucent while another app is in front, and put the trim range controls on a Liquid Glass panel that follows your glass appearance setting. Both become opaque with Reduce Transparency. The selected duration is now shown in the primary text colour so it stays readable on the glass, and the window title names the clip being edited
- Add a start/stop button to Home's status card. It turns into a "Stop Buffer" pill while the buffer runs, and starting or stopping animates smoothly (a short fade with Reduce Motion)
- Fix the main window sometimes ignoring the page chosen in "Open window to" when reopened after closing, and keep ReplayMac quiet in the menu bar when it launches at login

### Replay buffer and hotkeys

- Show how much memory the replay buffer uses. Settings > General and the setup assistant now show an estimate under the buffer length that updates as you change it, and long buffers point you to extended replay, which keeps footage on disk instead of in RAM
- Suggest extended replay when the replay buffer reaches 5 minutes. The pop-up can turn extended replay on and set the replay buffer back to 60 seconds in one click, and has a "Don't show this again" option
- Warn when the memory cap is too small for the replay buffer. At high bitrates, or when recording two displays, the cap could quietly cut a 5 minute buffer down to around 3 and a half minutes. Settings > General and Settings > Advanced now say how much the cap actually holds and offer to raise it to the size that fits
- Add hotkeys to mute or unmute the microphone, push-to-mute the microphone while held, mute or unmute system audio, and copy the last saved clip to the clipboard
- Rename "Start/stop recording" to "Start/stop replay buffer" in the hotkeys, onboarding and menu bar. It turns the instant-replay buffer on or off and never writes a file, so the old name led people to stop the buffer when they meant to start recording. The settings now explain that stopping discards unsaved footage and point to session recording for start-to-stop capture
- Explain extended replay under its hotkey and in Settings > Video: it saves a separate 5, 10 or 30 minute buffer kept on disk, and does nothing until that buffer is turned on
- Add short notes in Settings > Video when 120 fps, a resolution above 4K or dual-display capture is selected, since these add GPU and encoder load

### Fixes

- Fix ReplayMac quitting unexpectedly when audio devices change while the microphone is recording, for example when headphones or a USB headset connect, a call starts, or a virtual audio device appears. macOS can refuse the microphone tap at that moment, and that refusal used to crash the app instead of being retried. ReplayMac now treats it like any other failed restart and tries again once the device settles. The live level meters get the same protection


## 1.7.3

- Fix the hotkey recorder in Settings > Hotkeys never capturing a shortcut on recent macOS 26 and 27 builds: the field switched to "Press Shortcut" but ignored every key press. The KeyboardShortcuts library held its key monitor weakly, and newer macOS releases free that monitor as soon as recording starts. Updated KeyboardShortcuts to 3.1.0, which keeps the monitor alive, stops a recording from ending itself when the field already holds a shortcut, and makes the recorder's clear button work again ([#14](https://github.com/picccassso/ReplayMac/issues/14))
- Fix saving clips to external drives: macOS reports 0 bytes available for important usage on every non-boot APFS volume, so the disk space check treated external drives as full and blocked every save. It now falls back to the standard volume capacity, and probes the nearest existing folder on the target drive when the output folder has not been created yet ([#13](https://github.com/picccassso/ReplayMac/issues/13))
- Keep an external output folder when its drive is not connected at launch, restoring access once the drive is plugged in instead of resetting the folder and reopening onboarding. Saving while the drive is disconnected now shows a notification naming the drive, and changing the output folder while recording moves the extended replay buffer to the new location

## 1.7.2

- Redesign Trim & Export around a single dual-handle range selector with a cyan selected-range bar, adaptive high-contrast handles, and clearer Start, Selected, and End timing labels
- Preview only the selected trim range after either handle moves: playback now starts at the chosen beginning, the native player timeline shows the selected duration, and the preview loops within that range
- Add configurable MP4 export resolution and quality: keep the original resolution or scale to 1080p/720p, choose Source, Compact, Balanced, or High quality, and see a live estimated file size with a Discord 100 MB indicator
- Preserve fast passthrough for unchanged exports while using hardware-accelerated HEVC for controlled exports, retaining crop geometry, orientation, separate audio tracks, BT.709 colour metadata, and 10-bit HLG HDR where present

## 1.7.1

- Add optional HDR recording on Apple silicon: enable Record in HDR in Settings > Video to capture 10-bit HEVC with Rec.2020 HLG colour. HDR works with a single display or dual displays saved as separate files, stays off by default, persists in capture profiles, and is preserved through saved clips and cropped video exports; combined side-by-side recordings remain SDR
- Add application exclusions for automatic game recording, so launchers and tools can stay open without starting or extending a recording session. Choose a running app or an app bundle from disk, or use built-in presets for Steam, Epic Games Launcher, Battle.net, Heroic, GOG Galaxy, EA App, Unreal Editor, Unity Editor, and Roblox Player; changing exclusions takes effect while ReplayMac is running
- Fix clips beginning with one or two seconds of silence after video saving moved the start back to the preceding keyframe. Audio extraction now uses the same keyframe-aligned start as video, and genuine microphone or system-audio startup gaps are padded with silence so tracks begin at zero and remain synchronized

## 1.7.0

- Add capture display priorities for single-display recording: order your preferred screens in Settings > Video and ReplayMac records the highest-priority one that is currently connected. If an external monitor is unavailable, manual, session, and automatic game recording fall back to the next screen without losing the preference; offline displays remain in the list, capture profiles preserve the order, and the menu bar identifies the active display and when a fallback is in use
- Restore capture to the preferred display automatically after wake, reconnect, dock/KVM changes, and clamshell transitions. ReplayMac now observes live display reconfiguration, waits for slower external monitors to finish waking, and re-targets the capture pipeline when the preferred screen returns instead of remaining on the built-in fallback
- Make saved display choices more resilient across reboots and hardware changes by matching persistent display identities with EDID, physical-size, built-in-screen, and role-aware fallbacks. Dual-display recovery no longer overwrites the saved capture mode when only one screen is temporarily available, and identical external displays are disambiguated where macOS exposes enough information

## 1.6.9

- Keep recording the microphone when a call reconfigures the audio devices: joining a Discord or Zoom call changes the default input, the sample rate, or flips Bluetooth headphones into HFP mode, which stops `AVAudioEngine` and invalidates its taps — the mic went silent for the rest of the session while the app still reported it as recording. The engine is now rebuilt on configuration changes with bounded retries, plus a watchdog for an engine that dies without posting one (capped at three consecutive rebuilds with no sample in between, so a device that is genuinely gone is left alone, while real audio arriving clears the budget)
- Stop the microphone drifting out of saved clips: mic timestamps were anchored once and advanced purely by frame count, so every dropout shifted the remaining timeline earlier by the length of the gap — drift far enough and the mic no longer overlapped the video window and vanished from the clip entirely. Each buffer's host time is now checked against where frame counting says it should land, and a discontinuity past 100ms re-anchors, turning a dropout back into a real gap
- Fix two silent-failure paths around microphone and system audio: starting the mic on a device caught mid-transition (zero sample rate) produced a nil converter and an engine that ran and delivered nothing while reporting success, and a gap in system audio was filled with one silence buffer spanning the whole gap — a 20s stall allocated ~7.7 MB in a single piece, exceeded the audio ring buffer's memory cap by itself, and evicted every real sample ahead of it. Silence is now emitted in bounded chunks and long gaps are left as genuine holes, which the save-time mixer already renders as silence. System audio also gets a stall check, which warns only
- Fix desaturated clips by tagging color end to end: nothing in the pipeline stated a color space, so ScreenCaptureKit's untagged YCbCr stream became an MP4 with no color description and players guessed (usually BT.601) and decoded with the wrong matrix. Capture is pinned to sRGB at every `SCStreamConfiguration` site and carries the tag through live fps/bitrate/resolution updates, the encoded stream is tagged BT.709 primaries/transfer/matrix, and dual-display compositing happens in explicit sRGB. Verified with ffprobe: new clips report bt709 where older ones reported unknown
- Show live audio levels while idle: the meters were only fed from the recording path, so they sat flat whenever nothing was recording. Measurement-only taps now run while the meters are on screen and the pipeline is idle — a separate `AVAudioEngine` tap for the microphone so preview never touches the recording engine's timing state, and an audio-only `SCStream` honouring the same all-apps/per-app filter and exclude-own-audio setting. Volume is applied before normalising so the meters read the same as during recording; preview stands down before the pipeline claims the devices, skips the mic unless access is already granted, and shuts itself off after two seconds with no reader
- Build a universal binary so the app runs on Intel Macs: the release build ran plain `swift build`, which targets only the host architecture, so every shipped binary was arm64-only — and Rosetta translates Intel to ARM, not the reverse, so Intel Macs could not run the app at all. Both build passes and `--show-bin-path` now pass `--arch arm64 --arch x86_64`; `lipo` reports both slices and the signature verifies deep and strict. Recording on Intel is untested, as Quick Sync is a different VideoToolbox path from the Apple Silicon media engine
- Let the clip library hotkey close the library: the shortcut only ever opened the window, so a second press re-focused a library that was already in front. It now closes the window when it is frontmost, and still brings it forward when another app has focus

## 1.6.8

- Add session recording: start→stop capture that writes continuously and saves one MP4 (screen + system audio + mic) when stopped — available from the menu bar and a new hotkey, independent of the instant-replay buffer
- Add automatic recording while playing games: an opt-in mode that keeps the app idle until a game launches, records only for the duration of that game, and stops when the last game quits. Games are detected from the app's declared App Store "Games" category, plus a user-managed list of bundle identifiers for titles that don't declare one (many Steam games). It only stops recordings it started, so a manual recording is never interrupted
- Let users pick the clip date and time format: Settings > General adds Date format and Time format pickers (including day-first dotted dates) with live examples, feeding the `{date}` and `{time}` filename tokens. Existing users keep the current formats until they choose otherwise
- Make clip deletion discoverable in the library: right-click any row (or selection) for a context menu with Delete, press the Delete key on the selected clips, use the new Delete button in the single-clip detail bar, and double-click a row to preview; the Actions column is wider so the trash icon isn't clipped, and every action icon now has a tooltip
- Name displays in Settings by their actual model name (or "Built-in Display") rather than by their numeric display ID
- Stop losing the selected capture display: the choice was persisted as the raw `CGDirectDisplayID`, which macOS reassigns across reboots, display reconnects, dock/KVM renegotiation and GPU switches, so opening Settings silently reset the selection to the first display (and recordings fell back to it). Selections are now stored by the display's stable EDID identity and resolved at capture time; existing saved IDs — including those inside capture profiles — are migrated automatically while the display is attached. A selected display that is not connected right now stays selected and is shown as such instead of being overwritten
- Make a wedged trim export recoverable instead of terminal: exports are watched for progress and cancelled after 90 seconds of no movement at all (progress-based, so a slow but advancing export is never killed), and a Cancel Export button appears while one is running. The watchdog runs off the main actor deliberately, so it still fires if the main actor is starved
- Build trim compositions off the main thread: the audio solo composition and the crop video composition were main-actor isolated despite doing synchronous track loading and `insertTimeRange` work that can take real time on a long clip
- Stop the export save panel from freezing the app: `NSSavePanel.runModal()` spun a nested modal run loop that does not service Swift concurrency's main-actor jobs, so while the panel was open every other main-actor continuation in the app — including the export that was about to run — was suspended; export destinations are now chosen with the non-blocking `begin(completionHandler:)`. This is the most likely cause of trim/crop exports hanging on a spinner and of the app then refusing to quit
- Pause the trim preview player before exporting, so the export is not decoding the same file as the still-playing preview
- Never strand the GIF export on a missing frame callback: deduplicate sample times that round onto the same tick (the generator coalesces identical requested times into one callback) and make the frame collector resume exactly once even if callback counts do not match
- Save session recordings without re-encoding the video: merging the system-audio and mic tracks forced a full transcode through `AVAssetExportSession`, decoding and re-encoding every frame just to combine two audio streams — and flattening the output to H.264 at roughly 12x the source bitrate regardless of the configured codec. An `AVAssetReader`/`AVAssetWriter` pair now passes video through in its stored format and confines encoding to audio. On a 5m39s 3024x1964 HEVC capture: 130.3s → 0.89s, 213 MB → 72 MB, codec preserved. Capture ingest also stops before the export so live capture no longer contends with it for the video encoder
- Stop session recording from also starting buffer recording: a session had no capture pipeline of its own, so starting one from idle also filled the quick-replay ring buffers and — with extended replay enabled — wrote a second copy of the same video to disk. The ring buffers are now gated during a session-only capture, the menu bar reports the session alone, and capture started by a session stops with it. A quick replay save during such a capture reports a distinct "replay buffer unavailable" failure instead of promising a buffer that will never fill
- Stop saved recordings from opening on a second or two of black: disk segments were opened on whatever frame arrived first, and a P-frame start left the player decoding frames whose keyframe was in no file. Segments now open only on a sync sample, and the encoder is asked for a keyframe when session recording or the extended buffer is enabled so the wait costs a single frame
- Fix the replay buffer coming up short of the configured window: the time cap was set to exactly the replay window, but eviction drops a whole keyframe group (~2s) at a time, so "Save Last 30 Seconds" handed back about 29s. The buffer now retains the window plus one keyframe interval of headroom while saves still request exactly the configured duration
- Defer auto-start capture past the launch window: starting the capture pipeline during the app's first layout pass was observed on macOS 26.5 corrupting the process's main dispatch queue, crashing every later main-actor isolation check. Auto-start now waits 2s for launch to settle; manual start, wake-resume, and game auto-record are unaffected
- Publish the Mac App Store edition as ReplayCap after App Review rejected "Mac" in the app name (Guideline 5.2.5); the direct/GitHub build keeps the ReplayMac name via a launch-time branding constant shared across both builds
- Share on-disk metadata and long-buffer names between both editions (`.ReplayCapClipLibrary.json`, `.ReplayCapLongBuffer`), migrating existing `.ReplayMac…` files automatically
- Require an explicit output-directory choice in the App Store build: the sandboxed edition has no access to any folder until the user picks one and grants a security-scoped bookmark, so it now starts with no output directory and prompts for one during onboarding, while direct builds keep defaulting to `~/Movies/ReplayMac`
- Notarize the direct-download build: release DMGs are signed with a Developer ID certificate, hardened runtime, and a stapled notarization ticket, so the app opens without Gatekeeper workarounds

## 1.6.7

- Add crop support to clip trim and GIF export: a crop toggle in the trim sheet with a draggable selection overlay (resize handles, centre move control, and free/16:9/1:1/4:3/9:16 aspect presets); MP4 exports apply the crop through a video composition with output dimensions snapped to even values for the encoder, and GIF exports crop and rescale each frame with oversampling so narrow crops stay sharp
- Add a first-run welcome flow that guides new users through output-folder selection, capture preferences, hotkeys, and startup options, persisting access to user-selected folders and using standard save dialogs for exports
- First Mac App Store release: sandboxed build with security-scoped bookmarks for custom output folders; the App Store variant relies on the App Store for updates and makes no network connections
- Add audio track selection to clip preview and trim export: when audio tracks are kept separate, Quick Preview and Trim offer an All Tracks / System Audio / Microphone picker, and Trim & Export drops unselected tracks from the output (passthrough, no re-encode) with the track name in the filename
- Add a manual hotkey setup guide (docs/manual-hotkey-setup.md) for macOS versions where a system bug breaks the Settings shortcut recorder, with `defaults write` instructions for all six actions
- Replace the pulsing menu-bar recording dot with a static one, eliminating a continuously repeating animation that redrew the status item while recording
- Cap the displayed recording time at the configured replay window (quick replay, or extended replay when enabled) instead of counting the full session

## 1.6.6

- Recover long-buffer recording after writer failures: reset failed or cancelled writers immediately, remove incomplete segment files, and let the next sample start a fresh segment
- Clarify recording and replay buffer status: keep the menu-bar timer advancing for the full session, and show recording time, quick-replay availability, and extended-replay availability as separate states
- Harden long-buffer saves and capture recovery: serialize extended replay exports, pin segments with deferred deletion, export from isolated copies, reset failed writers, and recover recording after screen sleep or session transitions
- Stabilize capture recovery after wake: preserve resume intent across sleep and session transitions, validate recovery via video callbacks rather than stream-start return values, and retry display-unavailable failures with backoff
- Disable replay saves during export: gray out both quick replay and extended replay menu actions whenever any clip is being written or exported

## 1.6.5

- Add Retina capture resolution for HiDPI displays while keeping the macOS UI at its current scaled size
- Clarify logical, Retina, and custom output sizes in video settings, including dual-display output details
- Fix Swift concurrency warnings in GIF export

## 1.6

- Add "Open Last Clip" and "Reveal Last Clip in Finder" menu bar items, shown after the first successful save of the session and hidden if the clip is later moved or deleted
- Add "Open" and "Reveal in Finder" action buttons to the clip-saved notification banner
- Add a configurable hotkey to open the clip library
- Cache and parallelize clip library thumbnail loading to eliminate reload lag in large libraries
- Add multi-select batch actions to the clip library: favorite/unfavorite, share, add tags to all selected clips, and bulk delete with a confirmation that names the count and warns when favorites are included
- Warn before saving when the disk is nearly full, estimating clip size from the configured bitrate and blocking the save when free space falls below the estimate plus a 200 MB margin; fails open if capacity cannot be determined
- Add GIF export from the clip library (whole clip, Medium size by default) and from the trim view (selected range, with Small/Medium/Large size options); exports are written next to the source clip and revealed in Finder
- Add customizable clip file-name templates with {app}, {date}, and {time} tokens, configurable in Settings > General with a live preview, a token legend, and a reset action; the default template preserves the existing naming behavior
- Fix high-pitched system audio in merged clips

## 1.5

- Merge system and microphone audio by default so shared clips keep mic audio on services that ignore secondary audio tracks
- Add a setting to keep system and microphone audio as separate tracks inside the MP4 for editing workflows
- Resume recording after system wake when recording was active before sleep, with a default-on setting to control the behavior
- Clarify the README audio wording: ReplayMac exports MP4 clips and does not create separate `.aac` sidecar files

## 1.4

- Add native macOS share sheet actions to the clip library
- Add copy-file actions to the clip library with short visual confirmation
- Check GitHub Releases for newer versions on app launch
- Show an update link in the menu bar menu when a newer version is available
- Add release tag comparison tests
- Add GitHub Actions CI for Swift builds and tests
- Fix ScreenCaptureKit concurrency import and build on CI
- Roll back partially started dual-display streams when either stream fails to start
- Apply the same dual-display rollback during GPU-pressure stream recreation
- Notify the user and restart capture when live settings reconfiguration fails
- Add a configurable hotkey for saving the extended replay buffer
- Include the extended replay shortcut in configured save hotkey detection
- Add live system audio and microphone level meters to audio settings
- Measure post-volume PCM levels with lightweight RMS sampling and decay
- Reset displayed audio levels when capture or microphone recording stops

## 1.3

- Fix separate dual-display save preflight so saves succeed when both display ring buffers are ready but the primary buffer is empty in separate-file mode
- Add clip organization: favorites, display names, tags, notes, search, and safe file renaming in the clip library
- Add storage visibility and cleanup tools to show total library usage and move non-favorite clips to Trash by age or in bulk
- Add capture profiles in Settings to save, apply, update, and delete named video/audio/buffer configurations
- Add renaming for capture profiles
- Fix a capture-handler MainActor crash during pipeline updates
- Improve capture pipeline backpressure and dual-display concurrency: dedicated secondary-display queue, compositing outside the compositor lock, microphone conversion off the realtime tap path, and a bounded long-buffer append pump with drop tracking in monitoring output
- Update README feature notes and refresh app screenshots

## 1.2

- Add selected-app system audio capture with a clearer System audio mode picker: Off, All apps, or Selected app only
- Refresh the selected-app audio picker while Settings is open when apps launch or quit
- Avoid surprising audio fallback: selected-app mode captures no system audio for the session if the selected app is unavailable
- Add quick trim/export controls to the clip library, using passthrough MP4 export when available
- Add an opt-in extended replay buffer with 5, 10, and 30 minute durations
- Show explicit disk usage and SSD write warnings before enabling the extended replay buffer
- Add a menu action for saving the extended replay window
- Open Settings on the General tab by default whenever the settings window is opened
- Update README feature notes for per-app audio, quick trim, and extended replay
- Add an explanatory note for SCK queue depth in Advanced settings

## 1.1

- Fix buffer duration not being applied to ring buffers
- Update README
- Update AI attribution doc
- Apply capture, encoding, and audio settings while recording without restarting
- Skip unused dual-display pipelines and reduce high-resolution capture overhead
- Improve bitrate slider commit behavior and preset recommendations
- Show honest save status on the menu bar badge and notify on capture/save failures
- Wire mic device selection and memory cap into the live pipeline
- Remove non-functional watermark toggle from settings
- Update README
- Remove Sparkle auto-update integration
- Remove unused watermark code
- Refresh README and screenshots
