# Barbeat: how it works

The technical side of [Barbeat](README.md): how each feature works, the settings it saves, the developer options
for testing, how to build and ship it, and a map of the code. For using Barbeat, see the
[guide](https://ichiroa.github.io/Barbeat/).

## Contents

- [What it needs](#what-it-needs)
- [What it does](#what-it-does)
- [Build and run](#build-and-run)
- [Sharing it](#sharing-it)
- [Developer options](#developer-options)
- [Code map](#code-map)

## What it needs

| | Minimum |
| --- | --- |
| Mac | Any Mac with Apple Silicon: M1 or newer. Developed and tested on an M2 Max; nothing in Barbeat needs more than an M1 (the heaviest work, boiling a frame down to colors, takes under half a millisecond). Intel Macs aren't supported: the download is Apple Silicon only. |
| macOS | 14.2 Sonoma or later. Barbeat listens through Core Audio process taps, which arrived in 14.2. |
| Permissions | Asked one at a time, when first used: system audio recording to listen; Screen Recording for Screen colors and the kaleidoscope on the screen; Microphone for an audio input; Camera for a camera or capture device; Local Network for lights. Identify Song needs an internet connection and no permission. |
| Camera or capture device (optional) | Anything macOS shows as a camera without a driver (UVC): webcams, HDMI capture devices such as an Elgato Cam Link or the common USB capture sticks, virtual cameras, or an iPhone XR or later with iOS 16 as a Continuity Camera. |
| Lights (optional) | A Philips Hue Bridge (the square v2 model) with an Entertainment area made in the Hue app, and/or WLED or other Art-Net devices on the same network. |

## What it does

- Listens to system audio with Core Audio process taps (macOS 14.2+). No extra audio driver is needed, and sound plays normally.
- **Listen to**: everything the Mac plays, **one app** only (e.g. Spotify, so calls and alerts don't move the bars;
  helper processes such as Chrome's and Safari's WebKit audio process count as the app), or any **input device**
  (built-in mic, audio interface, loopback devices like BlackHole). An unplugged input falls back to system audio
  until it's back. Bluetooth mics get a warning: using one puts the headset in low-quality call mode.
- Draws in a click-through window one level below the menu bar, so menus and icons stay on top. Runs at 60 fps,
  or 30 fps on battery to save power; after two quiet seconds the loop drops to 15 a second (the first sound brings
  it straight back), and it stops redrawing while nothing moves.
- Styles: **LED**, **Bars**, **Center**, **Glow** (soft color wash per frequency), **Pulse** (the whole menu bar
  color pulses with the beat), **VU** (a stereo meter that shoots out of the notch), **Aura** (light hugging the
  notch that flares with the bass), **Waterfall** (the music's recent history flowing outward), **Scope** (a live
  waveform) and **Sparks** (particles bursting out of the notch on every beat).
- **Screen edge glow**: an optional ambient glow along the edges of the screen, combinable with any style. **Sides**
  picks which edges glow (left, top, right, bottom; all on by default; the top one sits just below the menu bar). **Depth** sets how far it reaches into the screen (16–480 pt, at most a third of the screen). **Wallpaper** colors pick a palette from your desktop picture.
  **Look** (v2.3, `EdgeGlow.swift`, `frameAt` in Shaders.swift): **Soft** (the original haze), **Neon frame** (a
  rounded-rectangle tube of light 6 pt inside the edges, brighter and thicker where its bands are loud) or **Comets**
  (two a side, rising from the bottom middle over the top corners; on the beat clock each beat moves them an eighth
  of a lap). Neon and Comets are drawn in screen space: every edge window gets its screen's glow area
  (`edgeFrame`) and draws its part, each half of the line is five pieces (bottom, corner, side, corner, top)
  combined with a power-4 sum so they meet without seams, and light-beam spill is worked out for every edge at each
  pixel. **Softness** (0–1; 0.5 is the original falloff) goes from a crisp edge to a mist. **Edge glow colors**:
  the bars' colors, a palette of its own (Screen colors stay with the bars) or one color, colored by place along the
  edge or by loudness. All of it is saved in Scenes under Brightness and glow.
- **Custom** colors: four color blocks with an in-panel picker (hue / saturation / brightness, quick picks, hex),
  colored by frequency or by bar height, Shuffle, From Wallpaper, and four preset slots. **Customize** copies any
  built-in palette into Custom. **Color drift** slowly turns any palette around the color wheel.
- **Screen** colors follow what's on screen, via ScreenCaptureKit (needs Screen Recording permission; macOS shows
  its recording indicator meanwhile). **Main colors** turns the strongest colors on screen into the palette;
  **Ambient light** colors each part of the strip and edge glow like the screen next to it, like TV backlighting.
  It reads at most 6 tiny frames (192 px wide) a second, about 0.25 ms of work each, with Barbeat's own windows
  left out. Listening to one app watches that app's biggest window instead of the whole screen. Copy-protected
  video shows up black, so the last colors stay.
  **Follow light beams** (on by default, with a Strength slider) picks out light that stands well above the
  picture's own level and has just appeared or moved, like stage beams sweeping across a concert or a strobe. In
  Ambient light the beam's own color takes over the strip and edge glow next to it and lights them up even when the
  music is quiet, fading over half a second so sweeps leave a trail; in Main colors it tints the brightest colors.
  Each part of the screen gets used to steady bright things (a white window, title text) within a few seconds, so
  only changes count. Frames go up to 15 a second (10 on battery) while it's on, about 0.3 ms of work each.
- **What it watches** (v2.2, Settings › Screen colors): Screen colors and the kaleidoscope take their picture from
  **your screen** or from a **camera or capture device**: an HDMI capture device (a game console, Apple TV or Blu-ray
  player plugged into the Mac), a webcam, a virtual camera, or an iPhone as a Continuity Camera. `PictureSource.swift`:
  `CameraList` (AVFoundation's cameras, kept up to date as they come and go), `CameraCapture` (one shared
  `AVCaptureSession`, BGRA frames, the device's own format and frame rate left alone so other apps can share it; only
  every n-th pixel is read, so a 4K feed costs the same as a 192-pixel screen frame; the kaleidoscope gets the full
  frames) and `CameraAccess` (explains, then lets macOS ask for camera access; scenes and links never put up the
  prompt). The same analysis makes the colors, so Ambient light, Main colors, light beams and the lights all work.
  An unplugged device falls back to the screen until it's back; a device that sends nothing is restarted now and then
  and reported as "Waiting for a picture". A capture device's audio input is one click away ("Listen to Its Sound
  Too", matched by name). Needs the camera entitlement and `NSCameraUsageDescription`; scenes save it in their Screen
  colors part; `barbeat://watch/camera|screen` switches it.
- **Panel and Settings window** (v1.11): the menu bar panel holds quick controls only (on/off, Screen colors card
  with the live colors it sees, style, palette when Screen colors is off, brightness, Lights and Voice rows).
  **Settings…** (⌘, while the panel is open) opens a window with a sidebar: Screen colors (first, with the stage
  picture and before/after beam pictures from `Resources/Images`, copied into the app by `build.sh`), Look, Sound,
  Glow and screens, Lights, Voice and General. The old Lights and Voice windows are pages there now.
- **Screen colors is its own switch** (`screenColors`), no longer a palette: off goes back to `palette`. Upgrading
  keeps it on for anyone who had the Screen palette (or never changed the old default); their Custom colors (or Neon)
  become the palette for when it's off. New users start with it off: a **welcome window** (once, `welcome.shown`;
  General › Show the Welcome Window) offers it, and turning it on the first time explains what Barbeat reads before
  macOS asks for Screen Recording.
- **Scenes** (`Scenes.swift`, page and files in `ScenesUI.swift`): a scene is a `SceneLook` with almost every
  setting, in eight parts (`ScenePart`): Style, Colors, Screen colors, Brightness and glow, Listen to, Sensitivity,
  Lights (including each device's switch and effects, by output ID) and Voice. Nil fields are left alone, and a
  scene's `skipped` parts aren't applied (their values are kept for ticking them again). Values are clamped to the
  settings' ranges (`cleaned()`) on import and when applied; light devices that aren't set up here are ignored.
  Triggers: while one of these apps plays (Core Audio process output, helpers counted as their app) or while you're
  on a call (any real input device running somewhere, from `kAudioDevicePropertyDeviceIsRunningSomewhere`; Barbeat's
  own tap, aggregate and virtual devices don't count). Checked every 2 s; switches after 3 s, goes back 8 s after the
  trigger ends, restoring a snapshot of the look from before (saved as `scenes.restore`, so a quit mid-call is put
  back at the next launch). Picking a scene by hand wins until the trigger ends. Starters: Chameleon (added once to
  existing scene lists, `scenes.chameleonAdded`), On a call, Concert, Chill, Focus. Saved as `scenes` (JSON); the
  scene in use as `scenes.active`. The panel's Scenes button opens Settings › Scenes and says why it switched or
  that you've changed things since. Export/Import (and dropping files on the page) read and write
  `{"barbeat": "scenes", "version": 1, "scenes": [...]}`, a bare list, or a single scene; a scene that's already here
  (same ID) is replaced or kept next to it.
- **Light beams to the lights**: with Screen colors and Follow light beams on, `screenBeamsToLights` (default on)
  lets beam strength along the top and bottom edges light the Hue/Art-Net light at the same left-right spot, in the
  beam's color, before the 3-flashes-a-second cap.
- **Sleep timer** (Lights page, or the moon in the panel's Lights row): 15–90 min; the lights fade out over the last
  minute and the give-back ends with them off (Hue: the saved state with every light off and no scene recall; WLED:
  black plus its JSON API `on: false`). With a timer running, music stopping is bedtime too.
- **Menu bar icon** (`MenuBarIcon.swift`): four template-image bars following bass to treble while music plays (a
  2x bitmap, redrawn at most 6 times a second and only when a bar moves 1.5 pt: every change makes macOS re-render
  the menu bar item, which costs about as much as the window server's whole frame); still with Reduce motion or when
  switched off under General. It reads the mid spectrum, so it only moves when something computes that (Full width
  layout, Lights, Beat pulse or the Kaleidoscope).
- **`barbeat://` links** (`LinkCommands.swift`, `CFBundleURLTypes` in Info.plist): `on`, `off`, `toggle`,
  `scene/<name>`, `style/<name>`, `screen-colors|lights|voice/on|off|toggle`, `sleep/<minutes>|off`,
  `settings/<page>`.
- **Voice** (switch and Options… in the panel): reacts to singing, speech or both. Apple's sound recognizer
  (SoundAnalysis, 1 s windows four times a second) says whether a voice is there; a small fitted gate weighs its
  answers over the last two seconds with the loudness of the centered voice range, so one doubtful answer mid-line
  doesn't switch the effect off and instrumentals stay quiet (speech never counts toward singing, so audiobooks stay
  dark). Per frame the level is the loudness of the sound panned to the middle in the voice range (auto-levelled),
  words are jumps in it, and the pitch comes from harmonic salience on a flattened spectrum (110 Hz to 1 kHz, so the
  bass can't win). Tuned against Demucs vocal stems (`scripts/tune-voice`). About 0.17 ms per frame including the
  recognizer (~1% of a core, measured offline). Effects: **Voice
  color** or **Pitch color** (low notes blue → high notes orange) spreads out from the middle of the screen, further
  with louder singing (Strength sets how far); **Voice glow** swells out of the notch with each word; **Show on**
  menu bar / edge glow / lights. Each light device also has Voice: **Follow the singer** or **Sparkles on words**.
  Settings live in `voice.*`.
- **Beat pulse** (`BeatPulse.swift`, engine in `BeatPulseEngine.swift`; switch and Options… in the panel, its own
  Settings page): the whole screen pulses with the beat, without changing anything else. Looks: **Glow from the
  edges** (a glow coming in from the chosen edges, all four by default, middle clear), **Whole screen** (a see-through wash, at most 35%) in
  Barbeat's colors or white, or **Brightness** (the display dims between beats, up to 40%, by scaling its own
  transfer table, thinned to 256 steps and sent at most 30 times a second except on a beat; given back when the music stops, the pulse is switched off or Barbeat quits, and macOS restores it
  on any exit). The glow looks are click-through windows over each screen (level Dock + 1, under the menu bar) whose
  layer opacity follows the beat; the shape is a small mask made once. Beats come from the beat clock (below) once
  it's sure of the tempo, with the kick right after each beat setting its height; before that, from bass hits judged
  against the song's own recent kicks; never more than 3 big rises a second, and softer, slower beats with Reduce motion. Covers the same
  screens as the menu bar visuals. Settings live in `pulse.*` (not part of scenes yet).
- **Beat clock** (`BeatTracker.swift`): the tempo and a beat clock locked to it, like a DJ app's beat grid, for the
  beat pulse and the kaleidoscope. Onsets (how sharply the bars rise, bass counting double) at 60 a second;
  autocorrelation of the last 8 s between 60 and 200 BPM with a preference around 120 (so 174 drum & bass reads 87);
  a clock that onsets near a beat nudge into line (off-beat bass doesn't), re-aligned to the best-fitting grid when new
  or drifting, firing 25 ms early to make up for the bars' rise. ~0.003 ms per frame. `scripts/tune-beats` scores it on
  files (with true beat times for synthetic tracks): 97–100% of beats within 60 ms on house, hip-hop, swing and 3/4
  tracks, against 0–33% for kick detection; known song tempos within 1–2 BPM. The Beat pulse and Kaleidoscope
  pages show the tempo it hears.
- **Kaleidoscope** (`Kaleidoscope.swift`; Start and Options… in the panel, its own Settings page): a show mode. It
  captures the screen the pointer is on with ScreenCaptureKit (half the screen's pixels, 60 frames a second, 30 on
  battery; below the menu bar, and everything but its own window, so Barbeat's edge glow spins along), mirrors it
  into 4–16 wedges in a Metal shader and draws that in a window over the whole screen, menu bar included (status bar
  level + 1). Pointing at the top of the screen drops it under the menu bar until the pointer leaves the bar and no
  menu is open, as in a full-screen app. The window is on the desktop it was started on (`.managed`, not on all
  spaces); while another desktop shows it rests (capture stopped, nothing drawn) and picks up when it's back. It is
  not opaque to macOS (an opaque window covering an app makes macOS tell the app it's hidden, and browsers then stop
  drawing video, freezing the picture and Screen colors); it fades in and out over the screen. It draws on its own queue (a frame is skipped while the last one is still
  waiting for the screen), so a stalled window can't hold up the app, and a capture that stops is restarted (up to 3
  times in 10 s). The menu bar and edge glow windows get their next drawable ahead of time on a background queue
  (`DrawableSource` in EQView.swift) for the same reason: macOS holds drawables for up to a second while it switches
  desktops. Its events go to the system log
  (subsystem `com.ia.MenuBarEQ`, category `kaleidoscope`). Patterns: Mirror,
  Crystal (the wedge folded four more times) and Tunnel (log-polar, flowing on the beat). Colors: Natural, Vivid or
  tinted with Barbeat's palette; a music flower (32 spectrum bands as petals in Barbeat's colors) and a glow (a
  mipmapped copy of the frame) that swells on the beat. With a steady tempo it turns one wedge per bar at the middle
  setting and zooms on every beat; its middle can wander across the screen. Click
  anywhere (without dragging) or press Esc to stop (or Stop in the panel). Needs Screen Recording; frames go straight to the GPU.
  Options live in `kaleidoscope.*`; whether it's running is never saved. About 5% of a core more while it runs.
  **3D tube** (v2.3): `tubeAt` ray-traces an open cylinder (radius 1, length 7) whose walls, inside and out, are the
  kaleidoscope rolled up (around it the wedges, along it the distance from the middle); looking straight in, it
  matches the tunnel. Dragging more than 4 pt turns it (a flat one becomes the tube, eased over a quarter second);
  let go and it keeps the drag's speed, slowing to a drift tied to Turning. The camera sits at the tube's open end
  while it faces you and pulls back as it turns side-on (`tubeDistance`). Scroll or pinch: nearer or farther (tube)
  or **Zoom out** (flat, 0.5–4×, `kaleidoscope.zoom`). **Twist** (`kaleidoscope.twist`) spirals the wedges. R turns
  the tube back to face you, F switches flat and tube. Mirrors: 4, 6, 8, 10, 12 or 16.
  **Picture stamp** (v2.5, `KaleidoscopeControls.swift`): a picture of your own (Choose Picture… in Settings ›
  Kaleidoscope, or dropped on the show; copied to Application Support as `Kaleidoscope image.png`) drawn once per
  wedge by `stampOver`, flat and on the tube, mirrored like the rest (every other copy flipped, top pointing out);
  Size, Distance, Spin, Pulse, Opacity and Tint (`kaleidoscope.stamp*`). The Tunnel pattern carries it in rings that
  flow with the travel. **? panel** (v2.5): ? or / opens a HUD panel of the sliders over the show (Esc or ? closes
  it before Esc stops the show); Reset Sliders restores them, including the Glow, Flower, Wander and Vivid strengths.
- **Identify Song** (v2.3, `SongIdentifier.swift`, page in `SongPage.swift`; the panel's Identify Song row): feeds
  what the tap already hears (from the ring buffer, nothing new is captured) to ShazamKit for up to 20 s and stops at
  the first match; only the signature goes to Apple. The app ID needs the ShazamKit App Service (enabled for
  `com.ia.MenuBarEQ`; Developer ID signing works without a provisioning profile). A match fills a full-screen page
  (an `NSPanel` at status bar level + 1, drawn for 1440 × 900 and scaled to the screen with every size multiplied,
  so text stays sharp): the cover (downloaded from Apple, with up to five vivid colors picked from it), title,
  artist, album and year, release date, length, composer and ISRC from MusicKit, Apple Music / video / Shazam
  links, **Use in Barbeat** (the cover's colors as the Custom palette), live tiles (beat clock tempo, spectrum,
  voice, loudness, filled by the render loop through `SongPageLive`) and the songs found this session (in memory
  only). Along the bottom runs an `EQView` like the menu bar's (v2.4, `SongPageStrip`, drawn by the render loop):
  the user's style, layout and bands in the cover's colors. Behind everything the cover, shrunk to 128 px and
  blurred, drifts and brightens on the beat. **Screen saver** (v2.4): after 30 s with no mouse or keyboard
  (`CGEventSource` idle time), the page swaps to a larger cover and title with a clock and a taller strip, drifting
  a few points over the minutes; mouse and key monitors wake it, and a click while it's quiet only wakes it.
  Esc or a click outside the buttons closes it; it fades out when the song ends. **Now Playing** (the pin,
  or Stay up on the page) keeps it up and checks again when the song ends, every 45 s, 20 s after a miss and when
  sound returns after 3 s of quiet, showing the last song meanwhile. **Lyrics** (`Lyrics.swift`, GitHub build
  only): LRCLIB's `/api/get`, then `/api/search` preferring synced lyrics of the song's length, only when Lyrics is
  pressed; synced lyrics scroll with the song's position (the match offset plus the time since).
- **Updates**: about once a day (and from "Check for Updates…" in the panel footer) Barbeat reads
  `api.github.com/repos/IchiroA/Barbeat/releases/latest`, compares the tag (`v1.11` → 1.11) with its own version,
  and offers it. Update downloads the release's `Barbeat*.zip`, unzips it next to the app, and installs it only if it
  is signed by the same Developer ID team as the running copy (read from its own signature), has the bundle ID
  `com.ia.MenuBarEQ` and is notarized and has the offered version; then it quits (handing the lights back) and reopens. So a release must
  be tagged `vX.Y` with the notarized zip attached. The Mac App Store build leaves it out (see below).
- **Ultrawide screens**: the analyzer has at most 128 bands, so on a screen wider than 16:9 (a 32:9 Samsung G9, say)
  the Bars, Center and LED styles keep the bar width they'd have on a 16:9 screen of the same height and draw extra
  bars in between, following a smooth curve through the neighbouring bands (never above or below them). It's done
  per pixel on the GPU, so it costs no memory and next to no time.
- **Show over full-screen apps** keeps the edge glow on in full screen, on all four sides (the top glow starts right
  at the top of the picture, below the black band around the notch on notched Macs). **Menu bar visuals too** (off
  by default) also draws the strip where the hidden menu bar would be. Over a full-screen app the hidden menu bar is
  still there (black beside the notch) and would cover the strip, so the strip sits just above it, and drops back
  below it while the pointer is at the top or a menu is open, so menus stay usable.
- **Keep menu bar text readable** (on by default) tones down strip colors bright enough to wash out the menu bar's
  own text and icons: under white menu bar text, white, yellow and cyan are eased down while reds, blues and purples
  stay as they are (under dark text, the darkest colors are lifted instead). The edge glow keeps its full colors.
  macOS draws the menu bar itself, so apps can't outline its text; this is the next best thing.
- First launch (v1.10): 128 stereo Center bars in Screen › Ambient light colors with Follow light beams, 74% opacity,
  sensitivity −5 dB, 136% brightness, Low −4 / Mid −2 / High 0 dB, no peak caps, screen edge glow 241 pt deep on all
  sides, shown over full-screen apps (glow only), menu bar text kept readable.
- **Lights** (v1.7): Philips Hue and Art-Net (WLED strips, DMX fixtures) lights move with the music in the same
  colors as the menu bar. They have their own switch, so Barbeat also works as a lights-only controller. Set up under
  **Lights › Set Up…** in the panel (the Lights window has a live preview that works without hardware).
  - Modes: **Auto** (default) picks per device: **Pulse** for 1 light (the Pulse style as a bulb), **Stereo** for 2,
    **Bands** for 3–9 (a room-sized EQ, bass left → treble right, with a room-wide punch on kicks), **Mirror** for
    strips and Gradient segments (each light copies the menu bar at its spot). Colors follow the palette's rule:
    by frequency (Neon, Spectrum…) or by loudness (Classic, Fire…); Screen › Ambient light colors each light like
    the screen next to it.
  - Each device (Hue Bridge or Art-Net device) has its own on/off switch in the Lights window: off hands its lights back
    (Hue restored) and leaves them alone while the others keep playing; it stays set up. Saved as `lights.switchedOff`
    (output IDs), apart from the device lists, so older saved devices still load.
  - Each device also has **Mirror** (the two halves match: Bands and Mirror fold around the middle, with bass in the
    middle or at both ends, and sparkles come in pairs) and **White sparkles on the beat** (each beat flashes a few
    random lights white, more on harder beats, up to **Max sparkles** at once, fading over **Fade**, 0.1–2 s). Sparkles
    count toward the 3-flashes-a-second limit: a light that's had its 3 is skipped. Saved per output ID as
    `lights.effects`.
  - Base glow, Beat flash, Brightness, Delay (0–2000 ms, for AirPlay/Bluetooth speakers) and "Give back after"
    silence (10 s / 30 s / 2 min / Never). Never more than 3 big flashes a second per light; Reduce motion halves flashes.
  - **Moments** (off by default): once in a while a pattern takes over the lights for a few seconds, then hands back
    to the music: Chase, Bounce, Ripple, Alternate, Wave and Rainbow (each can be switched off, and tried with its ▶
    button). **When**: Timed or Automatic. **Every** is a two-knob range on a log scale (10 s–5 min, keys
    `lights.momentEveryMin`/`Max`; the old single `lights.momentEvery` migrates to ×0.6…×1.4, its old spread): Timed
    picks each gap at random inside it. **Automatic** (`lights.momentTiming` = automatic) plays one when
    `MusicChangeDetector` (Lights/MusicChanges.swift) hears a build-up (Chase/Wave, speeding up), a drop (Ripple/Rainbow,
    on the beat), a breakdown (Wave/Alternate) or a tempo shift (Bounce; heard first by BeatTracker.quickBPM, an autocorrelation of only the last 8 beats,
    standing for 4 beats of the old tempo with quickSure >= 0.6, so about 3.7 s from 140 BPM to 6.3 s from 80 BPM;
    the clock's own settled tempo + 4 s is the ~10 s fallback); the range's low end is the shortest gap, the
    high end the longest wait before one plays anyway, and a drop right after a build-up's or breakdown's Moment takes
    over at once. It needs the beat clock, so OverlayController runs it while Automatic is on. Tune with
    `scripts/tune-moments` (prints every change heard and the Moments started; build line in its header). **Length** 1–15 s, **Speed** 0.25–3×, **Strength**
    (how much it covers the music), **Color** (Palette / White / Warm white) and **Start on a beat**. One scheduler
    times them for all devices, so they play together; a device with too few lights for the pattern plays Alternate
    (2 lights) or Rainbow (1). Still capped at 3 big flashes a second. Saved as `lights.moment*`.
  - **Quiet glow** (off by default): when the music stays under **Below** (−70 to −10 dB, with a live meter) for
    **Hold** (0–10 s), the lights settle over **Fade** into a steady **Glow** (1–30%) in a slowly changing palette
    color, White or Warm white, with no beats, sparkles or Moments. Louder music brings the show back at once.
    Saved as `lights.quiet*`.
  - **Light Pad** (the pads button on the menu bar panel's Lights row, or Open Light Pad in the Lights window): a
    floating board of 10 pads, each with a little animation of what it does (same math as the lights). 1–6 the
    Moments (a tap plays one for **Tap length**, holding keeps it going until you let go), 7 **Flash** (one white
    hit), 8 **Blackout** and 9 **Glow** (while held), 0 **Stop**. The number keys work while the pad is the front
    window; Speed, Strength, Tap length and Auto Moments are on the pad too. Pads light up while their Moment runs,
    automatic ones included. Still capped at 3 big flashes a second. Test flags: `--lightpad-snapshot out.png`,
    `--lightpad-demo` (scripted presses, with `--lights-log`).
  - **Hue**: Bonjour discovery (or Philips' discovery service, or an IP), pairing by the bridge button, keys in the
    Keychain, certificate pinned on first use. Streams to a Hue **Entertainment area** (made in the Hue app) over
    DTLS 1.2 PSK (UDP 2100, HueStream v2, XY + brightness), using the area's light positions for left/right.
  - **Giving the lights back** (silence, Lights off, quit, sleep, removing a device): Hue lights are saved first
    (on/off, brightness, color or color temperature, gradient, active scenes) and restored after the bridge's own
    post-stream update, then checked and re-applied. The snapshot is kept on disk until restored, so after a crash
    the next launch puts the lights back. Art-Net devices hand back (WLED returns to its own effect), fade out or hold.
  - **Art-Net**: ArtDmx unicast from an ephemeral port, RGB/GRB/RGBW/Dimmer profiles, strips continue onto the next
    universe (170 RGB pixels each), gamma correction, ArtPoll "Find Nodes" and "Detect WLED".
  - macOS asks for **Local Network** permission the first time.
- **Stereo L | R** layout: left channel to the left of the notch, right channel to the right, bass hugging the
  notch. Uses the real notch position on notched Macs and splits at the center elsewhere.
- Settings live under the bar-chart icon in the menu bar: style, layout, colors, band count, opacity,
  sensitivity, auto level, peak hold, readable menu bar text, all displays, full screen, launch at login.

## Build and run

```bash
./scripts/build.sh
open "build/Barbeat.app"
```

The first time it runs, macOS asks for permission to record system audio. Click Allow. If the bars stay
still afterwards, open the menu bar panel and click **Try Again**. You can change the permission later in
System Settings › Privacy & Security › Screen & System Audio Recording.

Each rebuild is signed ad-hoc, so macOS may ask for the permission again after a rebuild.

## Sharing it

```bash
./scripts/release.sh
```

This makes `build/Barbeat-<version>.zip` containing the app and a "How to install" note. With a
Developer ID Application certificate and saved notarization credentials (one-time setup, described at the top
of `scripts/release.sh`), the app is signed, notarized by Apple and opens on any Apple Silicon Mac without
warnings. Without them, the zip is ad-hoc signed and friends approve it once under
System Settings › Privacy & Security › Open Anyway.

### Mac App Store build

The Swift flag `APP_STORE` makes the Mac App Store version from the same source: the GitHub updater is compiled
out, the "♥ Support" link becomes "♥ Tip Jar" (a small StoreKit 2 tip jar of three consumable in-app purchases,
whose product IDs are in `Sources/MenuBarEQ/TipJar.swift`), the song page's lyrics (LRCLIB) are compiled out, and
the app runs in the App Sandbox with `Resources/Sandbox.entitlements`. Builds without the flag (`scripts/build.sh`, `scripts/release.sh`) don't change.

- `./scripts/appstore-build.sh` archives it with Xcode (`scripts/appstore/Barbeat.xcodeproj`, which compiles
  `Sources/MenuBarEQ` as it is) and exports a `.pkg` signed for App Store Connect. Its header lists the one-time
  certificate, App ID and provisioning profile setup, and how to upload. `--unsigned` only checks that it builds.
- `./scripts/appstore-build.sh --test-tips` runs the tip jar against StoreKit's local testing
  (`scripts/appstore/Barbeat.storekit`): no App Store account needed. Opening the Xcode project and running it
  does the same by hand. The Debug build uses its own bundle ID, `com.ia.MenuBarEQ.appstoredebug`.
- `./scripts/sandbox-test.sh` builds "Barbeat Sandbox Test.app": the App Store build, sandboxed, under its own bundle
  ID. Tested 2026-11-22: system audio capture, Screen colors (screen and camera), the kaleidoscope, Art-Net output
  and search, scene export and import, and reading system desktop pictures all work sandboxed. A desktop picture
  outside the system folders (your own photo) can't be read in the sandbox, so the Wallpaper colors fall back to the
  accent color there.

The icon is drawn by `scripts/make-icon.swift` (`swift scripts/make-icon.swift` regenerates `Resources/AppIcon.icns`).

## Developer options

| Flag | What it does |
| --- | --- |
| `--demo` | Animates a built-in test signal instead of system audio |
| `--verbose` | Prints audio status every 1.5 s |
| `--snapshot out.png` | Saves what the overlay is drawing after ~3 s, then quits |
| `--snapshot-clear` | With `--snapshot`, leaves the background transparent |
| `--snapshot-scale 2` | Draws at that pixel density whatever the screen's (sharp snapshots from a 1× screen) |
| `--panel-snapshot out.png` | Renders the settings panel offscreen and saves it (add `--dark` for dark mode), then quits |
| `--source system\|app:<bundle id>\|device:<uid>` | Listens to that instead of the saved choice; `--verbose` lists input UIDs and what's playing |
| `--lights-log` | Prints each device's light colors 4×/s, plus take-over / give-back steps |
| `--lights-virtual N` | N virtual lights (no network), on for this run, e.g. with `--demo` |
| `--lights-snapshot out.png` | Renders the Lights window offscreen and saves it, then quits |
| `--hue-pair <address>` | Pairs with a Hue Bridge at launch (press its button), printing progress |
| `--hue-keys-file keys.json` | Keeps Hue keys in that file instead of the Keychain (testing) |
| `--demo-seconds N` | The demo music stops after N seconds (to test silence and give-back) |
| `--quit-after N` | Quits normally after N seconds (to test putting the lights back on quit) |
| `--screen-image picture.png` | Screen colors read that picture instead of the screen (no permission needed); `--verbose` prints the colors and the time per frame |
| `--pretend-full-screen <gap>` | Lays out the windows as if an app were in full screen, with a band of `gap` points above it (49 on a notched screen, 0 without); `--verbose` prints each screen's layout |
| `--voice-demo` | A made-up singer (phrases, words, a wandering melody) drives the Voice effects, without music |
| `--voice-snapshot out.png` | Renders the Voice window offscreen and saves it, then quits |
| `--pulse-snapshot out.png` | Draws the beat pulse's edge glow (on the saved sides) and whole-screen wash over a grey screen, then quits |
| `--kaleidoscope-image picture.png out.png [mirrors] [mirror\|crystal\|tunnel]` | Draws the kaleidoscope of a picture offscreen (no screen capture) at 1280×800 (times `--snapshot-scale`), then quits; `--k-tube --k-yaw A --k-pitch B --k-near N` draws the 3D tube, `--k-zoom Z` and `--k-twist T` the zoom and twist, `--k-size WxH` another screen shape (1280x360 for 32:9) |
| `--k-stamp picture.png` | With `--kaleidoscope-image`: stamps that picture (`--k-stamp-size`, `--k-stamp-distance`, `--k-stamp-turn`, `--k-stamp-tint`) |
| `--kaleidoscope-controls-snapshot out.png [picture]` | Renders the kaleidoscope's ? panel offscreen, then quits |
| `--lightpad-snapshot out.png` | Renders the Light Pad offscreen, then quits |
| `--lightpad-demo` | Presses the Light Pad's pads on a fixed script (tap, hold, Flash, Blackout, Glow, Stop); use with `--lights-log` |
| `--kaleidoscope-start` | Starts the kaleidoscope a second after launch, only if Screen Recording is already allowed |
| `--snapshot-delay N` | With `--settings-snapshot` or `--song-snapshot`: waits N seconds instead of 2.5 or 3 (say, for the beat clock to lock on in demo mode) |
| `--identify [N]` | Asks Shazam what's playing N seconds after launch (3 by default) and prints what came back; `--identify-catalog file.shazamcatalog` matches against a local catalog instead |
| `--demo-file song.mp3 [start]` | With `--demo`, plays a minute of that file (from `start` seconds, looping) into Barbeat instead of the made-up music, without listening to the Mac |
| `--demo-mislabel N` | With `--demo`, the sound really runs at 44,100 Hz but is called 48,000 for the first N seconds, the way macOS can mislabel a tap (tests that Identify Song starts over at the right rate) |
| `--song-snapshot out.png [found\|listening\|notfound\|failed\|waiting]` | Draws the song page offscreen (1440×900, or `--song-size WxH`) with a made-up song (`--song-art picture` for its cover), then quits; with `--identify` it draws what the real lookup found; `--song-lyrics` opens it on the lyrics, `--song-stay-up` as Now Playing, `--song-ambient` as the screen saver |
| `--song-page` | With `--identify`, opens the song page the way the panel's Identify button does (`--song-stay-up` for Now Playing; `--song-recheck N` checks every N seconds instead of 45; `--song-ambient-after N` goes quiet after N idle seconds instead of 30) |
| `--update-test` | Checks for an update now, downloads and verifies it, prints what happened and quits (never installs or shows a dialog) |
| `--update-feed URL` | Reads that JSON instead of GitHub's latest release (to test the updater) |
| `--settings-snapshot out.png [page]` | Renders the Settings window offscreen at that page (screen, scenes, look, sound, glow, lights, voice, general), then quits; `--scenes-expand` opens the first scene's details |
| `--welcome-snapshot out.png` | Renders the welcome window offscreen, then quits |
| `--open-url barbeat://…` | Runs a `barbeat://` link at launch, as if it were opened |
| `--pretend-trigger call:3:12` | Acts as if a call (or `<bundle id>` playing) ran from 3 s to 12 s after launch, to test scene switching |
| `--scenes-import file.json` | Adds a scene file's scenes at launch (keeps both on duplicates, no dialogs) |
| `--scenes-export file.json` | Saves all scenes to a scene file at launch |
| `--sleep-in N` | Starts the lights' sleep timer for N seconds |
| `--icon-snapshot out.png` | Renders three menu bar icon samples, then quits |
| `--bar-columns N` | Draws N bar columns per band, as on a screen N times wider than 16:9 (to test in-between bars on any screen) |
| `--screen-video clip.mp4` | Screen colors play that video's frames instead of the screen, looping, 15 a second (no permission needed); `--verbose` prints each frame's light beams |
| `--artnet-search` | Looks for Art-Net devices on the network at launch and prints what answered |
| `--tipjar-snapshot out.png` | App Store build only: renders the tip jar offscreen, then quits; `--tipjar-preview` fills in made-up prices |
| `--picture screen\|camera:<unique id>` | Watches that instead of the saved choice (`--verbose` lists the cameras and their IDs, and prints frames per 5 s while one is read); asks for camera access itself |

Example: `"build/Barbeat.app/Contents/MacOS/Barbeat" --demo --snapshot /tmp/eq.png`

`scripts/tune-voice/main.swift` plays a song through the voice detector and prints a timeline (sound-only signal, the recognizer's singing/speech confidence, the gated level, words, pitch) and the time per frame. `--dump frames.csv` writes every frame instead, and `V_<name>=value` environment variables change `VoiceDetector.Tuning`.

To measure the voice detector against real vocals:

1. `scripts/tune-voice/make_refs.py songs.txt refs` separates each song with Demucs (htdemucs, in its own venv; about 90 s per 4-minute song on the CPU) and saves the isolated vocal's loudness and pitch at 60 frames a second. `songs.txt` has one song per line, `tune|id|seconds|path` or `test|…` (keep it outside the repo; it holds library paths). Use a mix of genres plus instrumentals.
2. `scripts/tune-voice/score.py songs.txt refs .build/tune-voice [tune|test]` runs the detector on every song and prints, per song and on average: how much of the singing the gate and the effect cover, false triggers per minute with no voice, how late they switch on, dropouts per minute mid-phrase, how well the level follows the vocal's loudness, word F1 against syllable starts, and pitch accuracy. Tune on the `tune` songs and check on the `test` ones.
3. `scripts/tune-voice/fit_gate.py songs.txt talk.txt refs .build/tune-voice` refits `VoiceDetector.Gate` (talk.txt: audiobooks, podcasts, talk radio, stand-up, all counted as "no singing") and prints its Swift.

Measured in November 2026 on 21 songs by 21 artists (13 tuning, 8 held out, three of them instrumentals) and 9 talk clips, the held-out songs went from 56% of singing covered, 4.3 dropouts a minute and 1.1 s to switch on (the 1.12 detector) to 63%, 2.2 and 0.9 s, with fewer false triggers; the level's correlation with the vocal went from 0.11 to 0.32, word F1 from 0.33 to 0.47, and the pitch within a semitone from 25% to 56%.

`scripts/tune-analyzer/main.swift` plays a song file through the analyzer offline (no sound) and prints
bar, VU meter and pulse statistics (`.build/tune song.mp3 64 stereo 0`), plus the light show's brightness and flash
rate for 1 light (Pulse), 3 lights (Bands) and 9 lights with sparkles at their busiest, and the beat pulse's
(beats a minute, flashes a second, normal and with Reduce motion); every light and the pulse must stay at
or under 3 flashes a second. The tuning constants are at the top of `Sources/MenuBarEQ/SpectrumAnalyzer.swift`.

## Code map

| File | Role |
| --- | --- |
| `AudioCapture.swift` | Capture from system audio / one app (process tap + private aggregate device) or an input device; the source lists for the panel |
| `RateMeter.swift` | Measures how many samples a second really arrive, since the rate Core Audio puts on a tap can be wrong |
| `PictureSource.swift` | A camera or capture device as the picture for Screen colors and the kaleidoscope: the camera list, the shared capture, the permission explainer |
| `SampleRingBuffer.swift` | Thread-safe stereo buffer between the audio thread and the render loop |
| `SpectrumAnalyzer.swift` | FFT, log-spaced bands, auto level, smoothing, peak caps, VU meter, pulse |
| `OverlayController.swift` | Overlay windows per display, 60 fps render loop, idle when silent |
| `EQView.swift` | Metal view: per-frame parameters, notch-aware layout, and the overlay window |
| `Shaders.swift` | The Metal shader that draws every style on the GPU (compiled at launch) |
| `Effects.swift` | Spark particles and the waterfall's history texture |
| `Palette.swift`, `Settings.swift`, `SettingsView.swift` | Colors (incl. custom gradient and drift), saved preferences, menu bar panel |
| `GradientEditor.swift` | The Custom colors editor and its color picker |
| `Lights/MusicChanges.swift` | Automatic Moments: hears build-ups, drops, breakdowns and tempo shifts (Foundation only) |
| `Lights/LightShow.swift` | The light show: modes, colors from the palette, envelopes, Moments, Quiet glow, safety cap (Foundation only) |
| `Lights/LightHub.swift` | Runs the show for every device, delay, take-over / give-back, sleep, preview |
| `Lights/Hue.swift`, `Lights/HueOutput.swift` | Hue client, discovery, pairing, DTLS stream, snapshot and restore |
| `Lights/ArtNet.swift` | Art-Net packets, DMX layout, node search, WLED detection, output |
| `Lights/LightSettings.swift`, `Lights/LightsView.swift` | Light settings and Keychain, the Lights window and panel row |
| `Lights/LightPad.swift` | The Light Pad: its floating window, number keys and animated pads |
| `ScreenColors.swift` | Screen colors: ScreenCaptureKit streams per display (or one app's window), frame analysis, smoothing |
| `EdgeGlow.swift` | The edge glow's looks, colors and the comets' beat-locked motion |
| `Kaleidoscope.swift`, `KaleidoscopeRenderer.swift` | The kaleidoscope show: its window, flat and 3D tube, drag and keys; and its Metal shader |
| `KaleidoscopeControls.swift` | The kaleidoscope's picture stamp (load, store, texture) and its ? panel of sliders |
| `Effects/` | The Effects Pad and its full-screen effects, Liquid and the Club (see [Effects Pad](#effects-pad)) |
| `SongIdentifier.swift` | Identify Song: ShazamKit lookups from the tap's samples, the song's details, the panel row |
| `SongPage.swift` | The full-screen song page and Now Playing: window, cover and its colors, live tiles, history, snapshots |
| `Lyrics.swift` | Lyrics from LRCLIB for the song page (GitHub build only) |

## Effects Pad

Full-screen effects live in `Sources/MenuBarEQ/Effects/`. The menu bar panel's Effects Pad row opens the pad.

- `EffectMusic.swift`: `MusicDirector` turns the analyzer, the beat clock and the music changes into one `MusicFrame` per frame (beat, bass/mids/highs, energy, build-up tension, section, and a flash limited to three a second). Effects only see that.
- `EffectStage.swift`: `StageEffect` is what an effect implements. The stage draws up to two (for crossfades), adds the glow and fades. `EffectKind.swift` lists the effects with their sliders; to add one, write a `StageEffect` and give it a case there.
- `EffectsController.swift`: the window, screen capture (shared code with the kaleidoscope), crossfades, Remix's changes and keys. `EffectsPad.swift`: the pad and the panel row. The kaleidoscope still runs by itself; the two fade into each other.
- `Liquid.swift`: bends the screen's picture. Needs Screen Recording.
- `Looks.swift`: Mosaic, Neon lines, Comic dots, Broken glass and Echo (`ScreenLook`), one class and one shader file. Each needs Screen Recording. To add one: a case in `ScreenLook`, one in `EffectKind` and one in `look_fragment`.
- `Remix.swift`: which effects are in (`RemixPlan`, `RemixSlot`) and when to change (`RemixMixer`). Each effect has a trigger (bass, mids, highs, build-up, drop, breakdown), a sensitivity and a shortest stay. Hits are judged against the biggest jumps of the last while, so sensitivity means the same in quiet and loud songs. When several are called at once the longest unseen wins; a real drop doesn't wait for the stay to end. Timed changes also give the longest unseen effect a turn every few bars. Changes are at least 0.36 s apart. The controller keeps the ticked effects ready and `current` is the one showing; `pad` is the one that's lit.
- `KaleidoscopeLook.swift`: the kaleidoscope as a stage effect, for Remix only. It shares `KaleidoscopeRenderer` and the options with the full show, but can't be turned by hand.
- `DisplayOutput.swift`: the display effects and the kaleidoscope play on. Saved by the display's UUID (and name, for AirPlay displays that come back with a new one). If it isn't connected at the start, the show opens where the pointer is; if it goes away during a show, the show hides and waits for it.
- `Club.swift` (drawing), `ClubCrowd.swift` (who the dancers are and what they decide), `ClubTricks.swift` (backflip, Elaine, possessed), `ClubMoves.swift` (moves, `DanceClip` for recorded ones, and the skeleton), `ClubLights.swift`, `ClubCameras.swift`, `ClubShaders.swift`. Needs no permission.

The club's rig (`ClubLights`): 12 heads on the trusses and 12 on the columns, which take turns leading and only run together in build-ups and drops, plus 10 on the stage floor for drops and build-ups (`FloorLook`) and one white backlight on the DJ for breakdowns. The LED wall switches between the spectrum and moving shapes (`WallLook`). Each four-bar phrase picks its looks, its colors (often one color for the whole room, or one plus white columns) and whether lasers are on. The `lasers` slider is the share of the time they're on. What they draw follows the sound (`LaserLook`): bass, highs, lead, voice or breakdown, build-up, a fast full beat. The lead, voice and sweep looks are solid sheets (`ClubSheetPoint`), the others are beams. Strobes only run in the first four bars of a drop and at the top of a build-up, off `MusicFrame.flash`, so never more than three times a second, and not at all with Reduce Motion. CO2 waits for a drop that follows a build-up or breakdown, then rests; the `co2` slider sets how long. The pad's CO2, Lasers, Haze and Hands up buttons (`ClubHold`) fire them by hand while pressed.

Two side lasers on the balcony rails fire at each other (`crossfire`, `CrossfireLook`; the `sideLasers` slider is their share of the time, decided apart from the main lasers). `bounce` sends beams from whichever lasers are on along a chain of round mirrors (`mirrorSpots`; the `mirrors` slider is how many hang), on a new path every two bars, each mirror tilted halfway between its two beams. `beatZoom` narrows the camera's view on each beat (`ClubDirector`).

The Backflip, Elaine and Possessed buttons are `ClubHold`s too. A tap on the dances lasts two bars; a backflip is always finished and runs through the room as a wave (`Skeleton`'s `flip`). Possessed also turns every head to the camera (`ClubCrowd.stare`), and `ClubLights.dread` takes the lights to red and the LED wall to an eye. With Reduce Motion the backflip is a hop and Beat Zoom is off.

Settings: `effects.picked`, `effects.<effect>.<slider>` (0 to 1), `effects.club.camera`, `effects.club.stage`, `effects.remix.<effect>.on/trigger/sense/stay`, `effects.remix.timed`, `effects.display` (and `effects.displayName`). Links: `barbeat://effect/<effect>` (`club`, `neon`, `remix`...), `barbeat://effect/off`.

Tests: `scripts/render-effects/run.sh club song.mp3 60 20 out.mp4` renders an effect to a song offscreen and prints frame times, the sections heard and the most flashes in any second. For Remix, `--mix neon:highs:0.5:0.4,glass:bass` picks the effects and it prints every change. `--effectspad-snapshot out.png [effect]` draws the pad; `--effect-start club` starts an effect at launch.

### The Club's recorded dances

The dancers play motion capture (`DanceClip`) by the beat, each at their own place in it, some mirrored. The recordings are
MoCap Online's "Dance Party" pack, bought on Fab under the Fab Standard License: they may ship inside the app, but not as files
of their own, so `Licensed/` stays out of the public code. `Resources/Licenses.txt` says so inside the app. Without `Licensed/Dances.bin` everything
builds and runs, and people dance the written moves in `DanceMove`.

To make `Dances.bin` from your own copy of the pack (FBX, 120 BPM):

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -P scripts/dances/read_fbx.py -- joints *.fbx
    python3 scripts/dances/pack.py joints Licensed/Dances.bin

`scripts/build.sh` puts it in the app. The App Store project doesn't yet. To look at one dancer: `scripts/render-effects/run.sh
club song start seconds out.mp4 --solo 10` (`--solo -1`: the written moves; `--no-dances`: everyone does those).

### The Club's extras

`ClubCast.swift` holds everyone who isn't in the crowd (`ClubRole`): four podium dancers, four couples, two bartenders, five bar guests and up to six people sitting by the wall. They come after the 480 in `ClubCrowd.people`; `present` lists who is here this frame.

- **Podiums** rise through the stage. `StageDancers` is off, big moments (build-up, drop and 25 s after) or all night. The inner two dance as a mirrored pair, and so do the outer two. Each has a follow spot.
- **By the wall:** who sits there only changes on a camera cut, and gets likelier over the first half hour.
- **Bar and wall cameras** are on Auto too, at most once every 50 s and never in a build-up or drop.
- **Hands up** (`ClubHold.hands`) raises everyone's arms except the DJ, bartenders, bar guests in the middle of something and couples who are kissing.

In `render-effects`: `--stage off|big|always`, `--late` (everyone by the wall), `--seed N` and `--look x,y,z,x,y,z` (camera, then target).

### The Club's people

`Resources/Bodies.bin` (2.6 MB) holds 12 dressed bodies and 10 hairstyles at three levels of detail. They're made from MakeHuman's
CC0 assets (base mesh, targets, `makehuman_system_assets_cc0.zip`), so unlike the dances they may be published. To rebuild:

    python3 scripts/bodies/dress.py base_folder assets_folder parts_folder
    Blender -b --factory-startup -P scripts/bodies/reduce.py -- parts_folder Resources/Bodies.bin preview.png

- `base_folder`: `base.obj`, `rig.game_engine.json`, `weights.game_engine.json` and the young-adult macro targets, flat, from MPFB's data.
  Only its CC0 data is used, none of its GPL code. `assets_folder`: the unpacked asset zip.
- `ClubBodies` loads the file and bends each body with 21 bones from the dancer's `Skeleton`. `Club.fillPeople` picks the level of detail
  by distance and draws everyone with the same clothes at once. Without the file, the Club doesn't start.
- To look at one person: `./scripts/render-effects/run.sh club song 163 9 out.mp4 --size 720x900 --person 4 --solo 5`.
