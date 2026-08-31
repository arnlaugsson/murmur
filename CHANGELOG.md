# Changelog

All notable changes to murmur. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## 1.0.1 — 2026-08-31

### Fixed

- Taking headphones off no longer moves the cafe to the laptop speakers. murmur
  now watches the system's default output device and stops when the device it was
  playing to goes away, or when macOS falls back to the built-in speakers.
  Choosing a different output deliberately — plugging headphones in, picking a
  monitor — still keeps playing and follows you there.

## 1.0.0 — 2026-08-26

First release.

### Added

- Three cafes — Isle of Wight, São Paulo, Indianapolis — as public-domain field
  recordings, fetched on first play and cached under the app's container.
- A **seat** control (counter, corner table, by the window) that places you in
  the room using real-time DSP rather than a second recording. Measured across
  the span: about 18 dB of high-frequency energy and 6 dB of overall level, with
  a generated street-noise bed at the window.
- Gapless looping from disk, with the loop seam crossfaded into the file at prep
  time rather than at runtime.
- Every cached recording verified against its SHA-256 on every play, so a
  truncated or half-written download repairs itself on the next launch.
- Switching cafes keeps the current one playing until the next is on disk.
- Settings window with launch-at-login, auto-play on open, an update check, and
  the audio credits.
- `tools/` — screen a candidate recording for use as a bed, cut it into a
  seamless loop, render the room graph offline to measure the seats, and
  regenerate the app icon.
