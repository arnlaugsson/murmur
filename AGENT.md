# AGENT.md — murmur working conventions

macOS menu bar ambience app (AppKit `NSStatusItem` + `NSMenu` for the dropdown,
SwiftUI inside a hand-built `NSWindow` for Settings, LSUIElement, Swift 5
language mode, macOS 14+). No SwiftUI `App` or scenes at all. One pre-mixed recording per scene, looped from
disk, with the *room* applied in real time. Three cafes ship; each can be heard
from three seats.

Owner's hard rule, inherited from RÚV Noise: **never cut a release without runtime
verification.** A clean build proves nothing about audio.

## Architecture

```
Scene      ─► SceneStore (actor)  cached? ─no─► download ─► sha256 ─► atomic install
                     │
                     ▼  file:// in the sandbox container
        ScenePlayer (@MainActor @Observable)
                     │
   AVAudioPlayerNode ─► AVAudioUnitEQ ─► AVAudioUnitReverb ─┐
   AVAudioSourceNode ─► bleedMixer ─────────────────────────┴─► mainMixerNode ─► 🔊
   (pink noise, window seat only)                               (volume)
```

- `murmur/Scene.swift` — which cafes exist. The rawValue is the display name;
  `asset` is the download URL + digest, or `nil` while a scene is hand-placed.
- `murmur/SceneStore.swift` — the on-disk cache: locate, verify, fetch, install.
- `murmur/ScenePlayer.swift` — `PlaybackState`, engine lifecycle, gapless loop.
- `murmur/RoomDSP.swift` — `Seat`, its parameters, the node graph, pink noise.
- `murmur/OutputRoute.swift` — watches the default output device, and the rule
  for when a change to it should stop playback.
- `murmur/MenuBarController.swift` — the status item and the whole dropdown.
- `murmur/MurmurApp.swift` — `@main` and the `AppDelegate`. Plain `NSApplication`.
- `murmur/SettingsWindow.swift` — owns the Settings `NSWindow`.
- `murmur/SettingsView.swift` — its SwiftUI contents, and launch-at-login.
- `tools/screen-candidate.sh` — is this recording usable, and which stretch?
- `tools/prep-scene.sh` — raw recording → shippable loop.
- `tools/install-scenes.sh` — put prepped loops in the cache (dev, pre-hosting).
- `tools/render-seats.swift` — offline render of the room graph, for measuring.

`Scene` and `Seat` are the same shape of choice — a name plus a line about what
you'd hear — so the panel renders both through one `Describable` list. Keep that
if you add a third kind of choice.

**The DSP lives in the node graph, not in a per-buffer callback.** That is the
central design decision and the reason murmur has no ring buffer, no reflush path
and no mute-on-switch timer: changing seats is a parameter write, so it takes
effect immediately and silently. Don't move DSP into a buffer tap without
understanding that you'd be signing up for all three.

## Adding a scene

1. Screen the source: `tools/screen-candidate.sh raw.flac --window 300`. It
   prints band balance, steadiness, and the calmest stretch it found — plus the
   exact `prep-scene.sh` line for that stretch. Aim for chatter within a few dB
   of the full signal, brightness better than about −25 dB, and under 1 event a
   minute; a bright recording with 50 events a minute is insects, not a cafe.
2. Add a case to `Scene` with its `detail`, `filename`, and `asset`.
3. Prep it with the line the screener printed.
4. Paste the printed `sha256` into `Scene.digest` and into `CREDITS.md`.
5. Add its source and licence to `CREDITS.md`. Nothing ships without that row.
6. Upload the loop to the `scenes-v1` release (see below).

**The digest is the contract.** `SceneStore` hashes the cached file on *every*
play, not just after downloading, so a truncated or half-written file heals
itself on the next launch. The flip side: re-prepping a scene changes its digest,
so a hand-placed file whose digest you haven't updated will be deleted and
re-downloaded. That's correct, and it will look like the app ignoring your new
file if you forget.

## Publishing the scene assets

Loops live as assets on a single release, so the app download stays small and a
scene can be replaced without shipping a build. `Scene.assetBase` points at
`releases/download/scenes-v1/`, and the filename comes from `Scene.filename`.

```
gh release create scenes-v1 tools/scratch/*.m4a \
  --title "Scene recordings v1" \
  --notes "Loop-prepared cafe recordings. Public domain; see CREDITS.md."
```

That release is also the only durable home for the prepped loops — `tools/scratch`
is gitignored, and re-prepping produces a different digest, so don't rely on
being able to reproduce a byte-identical file later.

## Why the loop is gapless

`AVAudioPlayerNode.scheduleFile` is called twice up front, and each
`.dataConsumed` callback schedules one more, so a full pass is always in reserve.
`.dataConsumed` fires when the player finishes *reading* a pass — well before it
finishes playing it — which is why it's the right callback and `.dataPlayedBack`
is not.

Two things this deliberately avoids:

- `scheduleBuffer(options: .loops)` would be one line, but a 4-minute stereo loop
  is ~85 MB of resident float32 PCM. For an app that runs all day, no.
- A runtime crossfade at the wrap. Not needed: `prep-scene.sh` lays the
  recording's head over its own tail, so frame 0 already follows the last frame
  smoothly. **The seam is an asset-prep concern, not a playback concern.**

Verify with the seam check in "Verification" below — a click here is a
`prep-scene.sh` bug, not a `ScenePlayer` bug.

## Gotchas (learned the hard way, in this order)

- **A `didSet` observer makes an assignment a *mutation*.** `seat`, `volume` and
  `resumeOnLaunch` must be initialised in their property initialisers, not
  assigned in `init()` — a `nonisolated init()` on a `@MainActor` type is not
  allowed to mutate main-actor state, and assigning to a property with an
  observer counts. (Inline initialisers don't fire `didSet`, which is what we
  want anyway.) This costs three build errors if you forget.
- **Don't put the dropdown back on `MenuBarExtra`.** Both of its styles fail
  here, and the project went through both before landing on AppKit:
  - `.menuBarExtraStyle(.window)` is a floating `NSPanel`. A panel does not hold
    the menu bar open, so inside another app's fullscreen the bar retracts the
    moment the pointer moves and leaves the dropdown stranded in mid-air. This
    is the bug that motivated the rewrite, and it is invisible unless you test
    in fullscreen.
  - The default `.menu` style *is* a real menu and fixes that, but it renders
    through SwiftUI's menu bridge, which only accepts menu-shaped views — so the
    volume `Slider` silently doesn't work.

  AppKit has neither problem: `NSMenu` tracks (holding the bar open) **and**
  `NSMenuItem.view` accepts any view, which is where the volume `NSSlider`
  lives. Note the earlier assumption that "a menu can't hold a slider" was only
  true of *SwiftUI's* menu, never of `NSMenu`.
- **Don't move Settings to SwiftUI's `Settings` scene.** It was there once and
  it silently did nothing: reaching that scene from an app with no menu bar
  menus means sending `showSettingsWindow:` and hoping, and in an LSUIElement
  app it can simply fail with no error and no window. A hand-built `NSWindow`
  hosting an `NSHostingView` always opens. `NSApp.activate()` before
  `makeKeyAndOrderFront` is required — an accessory app isn't frontmost, so the
  window can't take focus otherwise. Centre the window once at creation, never
  on each `show()`, or it jumps back from wherever the user put it.
- **With no `WindowGroup`, startup work goes in `AppDelegate`.** There's no view
  whose `.onAppear`/`.task` fires at launch — the menu is only built when it's
  opened, and the Settings scene only when it's shown. Resume-on-launch lives in
  `applicationDidFinishLaunching`. Getting this wrong fails silently: the
  feature simply never triggers.
- **The menu is rebuilt wholesale in `menuNeedsUpdate(_:)`.** It's only on screen
  while tracking and selecting an item dismisses it, so there is nothing to keep
  in sync live. The one exception is the volume slider, whose custom view keeps
  the menu open while you drag it — which is the whole reason it can be a slider
  and not five preset steps.
- **A `where` clause in a multi-pattern `case` binds only to the last
  pattern.** `case .preparing(let s), .downloading(let s) where s == scene`
  compiles, warns quietly, and matches `.preparing` for *every* scene — which
  put the loading spinner on the wrong row. One case per state, each testing
  explicitly. Compiler warnings caught this; don't ship past them.
- **Launch-at-login registers the running bundle's path.** `SMAppService.mainApp`
  will happily register murmur from `build/`, which then breaks the moment that
  path changes. Test it from `/Applications`. `SettingsView` surfaces the
  registration error rather than letting the toggle spring back silently.
- **`Scene` shadows SwiftUI's `Scene` protocol.** Deliberate — "scene" is the
  domain word — but it means `MurmurApp` must spell its body type
  `some SwiftUI.Scene`.
- **The street bleed level is calibrated, not guessed.** It was first set by eye
  at `0.16` and measured *louder than the cafe it sits behind*. It is now `0.03`,
  about 14 dB under the recording. That calibration only holds because
  `prep-scene.sh` normalises every scene to −23 LUFS — change the loudness target
  and you must re-measure the bleed.
- **`AVAudioEngine` silently follows the default output device, so headphones
  coming off moves the cafe to the laptop speakers.** The engine renders through
  an AUHAL default-output unit which re-targets itself when the system default
  changes — the log line is `AUHAL SelectDevice: removing N device listeners from
  device <id>` — and nothing in the engine's API reports it. macOS has no
  `AVAudioSession` and so no route-change notification; the signal is the
  CoreAudio property `kAudioHardwarePropertyDefaultOutputDevice`, which is what
  `OutputRouteWatcher` listens to. Reading and listening both work under the app
  sandbox with no extra entitlement.
- **"Headphones went away" is two different events.** Unplugging or pocketing
  them removes the device from `kAudioHardwarePropertyDevices`; taking AirPods
  off your head leaves the device connected and merely switches the default to
  the built-in speakers. `OutputRoute.change` tests for both, which is why it
  needs `previousStillConnected` and not just the new device. Testing only for
  disappearance passes every wired test and still fails on AirPods.
- **The headphone jack and the built-in speakers are the same device.** Same
  `kAudioDeviceTransportTypeBuiltIn`; they differ only in
  `kAudioDevicePropertyDataSource` on the output scope — `'ispk'` for speakers,
  `'hdpn'` for the jack, neither of which CoreAudio exposes as a constant. So
  transport type alone can't answer "did we fall back to the speakers", and a
  Mac that reports no data source at all must read as speakers, not as a jack.
- **One reverb preset for every seat**, varying only `wetDryMix`. Swapping
  factory presets on a running `AVAudioUnitReverb` risks an audible
  discontinuity, and the low-pass carries most of the sense of distance anyway.
- Sandboxed, so the scene cache is
  `~/Library/Containers/io.github.arnlaugsson.murmur/Data/Library/Application Support/Scenes/`.
  Entitlements are app-sandbox + network-client only; writing there needs nothing
  more.
- `project.pbxproj` is hand-edited with stable custom IDs (`A10001…`). Run
  `plutil -lint` after any edit; CI does too.
- Do not commit build products (`build/`) or scratch audio (`tools/scratch/`).

## Versioning

`MARKETING_VERSION` in `murmur.xcodeproj/project.pbxproj` — **both Debug and
Release** — is the single source of truth; `Info.plist` derives both
`CFBundleShortVersionString` and `CFBundleVersion` from it. CI fails the build if
the two configs disagree. There is no separate build number, and there should
never be one: RÚV Noise shipped that bug once and it silently broke auto-update.

## Verification

`./run.sh` builds Release ad-hoc-signed into `build/` and launches it.

Things a compiler cannot tell you, and how to check them anyway:

**Is audio actually reaching the device?**
```
pmset -g assertions | grep -A2 BuiltInSpeakerDevice   # "Created for PID:" is murmur's
```
The assertion appears when playback starts and disappears when it stops.

**Does playback follow the headphones?** Start a scene on headphones, then
option-click the volume icon in the menu bar and pick the built-in speakers.
murmur must stop, and the `pmset` assertion above must disappear with it:

```
🎧 murmur: stopping — output fell back from <device> to MacBook Air Speakers
```

Pick an external output that isn't the speakers — a monitor, or headphones while
on speakers — and it must keep playing and log nothing; the assertion stays.
Switching the default output by hand this way exercises the same listener as
pulling the plug, so the only part that still needs real hands is a genuine
disconnect: unplug the headphones, or put the AirPods in their case, and expect
`stopping — <device> disconnected`.

**Do the seats actually differ?**
```
swiftc -O murmur/RoomDSP.swift tools/render-seats.swift -o /tmp/render-seats
/tmp/render-seats <scene.m4a> /tmp/out            # the recording, per seat
/tmp/render-seats <scene.m4a> /tmp/out --bleed    # street bleed alone
ffmpeg -i /tmp/out/seat-counter.wav -af "highpass=f=5000,volumedetect" -f null - 2>&1 | grep mean_volume
```
Expected shape, measured on a −23 LUFS scene: energy above 5 kHz falls roughly
−37 → −44 → −59 dB from counter to window, overall level falls about 6 dB across
the same span, and the bleed render is digital silence (−91 dB) at every seat but
the window.

**Does the file loop cleanly?** Decode it, then compare the wrap against ordinary
signal motion — the jump from the last sample to the first should be no larger
than a typical mid-file sample-to-sample delta, and the RMS of the first and last
second should match within ~30%.

**Memory.** After ten minutes of playback, resident size should sit in the tens of
MB. Hundreds means something loaded a whole recording into PCM.

**Invariants are checked, not assumed.** `tools/check-invariants.swift` asserts
the things a compiler can't: scene filenames are unique, digests are 64 lowercase
hex, seats really are ordered near-to-far (low-pass falling, reverb rising, level
not rising, bleed only at the last seat), that `PlaybackState` answers the
questions the UI asks — including that a *failed* scene is not "engaged", or
clicking it would stop rather than retry — and that `OutputRoute.change` stops on
both flavours of "headphones went away" without stopping on a deliberate switch.
It needs no audio device, window server or network, so CI runs it on every push.
That's the reason the route *rule* is a pure function with the CoreAudio reads
kept out of it; keep it that way.

```
swiftc -O murmur/Scene.swift murmur/RoomDSP.swift murmur/SceneStore.swift \
       murmur/OutputRoute.swift murmur/ScenePlayer.swift \
       tools/check-invariants.swift -o /tmp/check && /tmp/check
```

**The scene recordings are checked weekly.** They live on a release, outside the
repo, so a deleted asset or a scene re-prepped without updating its digest would
be invisible until someone installed the app. The `assets` CI job fetches what
the app would fetch and compares against `Scene.asset.sha256` — using
`check-invariants --assets` so the digests are never duplicated into YAML.

**The dropdown needs a human.** Nothing above exercises the menu: checkmarks,
the slider, and the launch-at-login toggle all need a click. Menu state comes
straight off `PlaybackState`, so the logs tell you what it *should* be showing.

**The Settings window can be checked without one**, because it's a plain
`NSWindow`. Compile every source except `MurmurApp.swift` together with a small
`@main` that sets `.accessory` activation policy, calls
`SettingsWindowController.show()`, and inspects `NSApp.windows` — it should
report one visible window at 480 points wide. That harness caught nothing on the
way in, but it's the only scripted proof the window opens at all, which is
precisely what the SwiftUI version failed to do.

**Test the dropdown in fullscreen.** Open the menu from inside another app's
fullscreen window and move the pointer. The menu bar must stay revealed for as
long as the menu is open. If it retracts, something has turned the menu back
into a panel.

`osascript` can't enumerate the status item without assistive access, so there's
no scripted check for any of this.

**The download path can be exercised before the release exists.** Point one
scene's `asset` at any real HTTPS file with its true digest, delete that scene
from the cache, and launch:

```
🔊 murmur: downloading Isle of Wight from https://…
🎧 murmur: playing Isle of Wight — Counter
```

Then append a byte to the cached file and relaunch; it must log
`failed its checksum, refetching` and repair itself. Both were verified this way
against an archive.org file before the release existed. `tools/install-scenes.sh`
puts prepped loops straight into the cache to skip downloading entirely.

**Then listen.** Nothing above tells you whether it sounds like a cafe.
