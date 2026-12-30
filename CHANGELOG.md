# Changelog

## Unreleased

### Security

- iOS: the 2 MiB cap on a Lottie JSON applies while it downloads or is read from a `file://` URL.
  Before, the whole response or file was loaded into memory and measured afterwards, so a URL that
  answered with a few GB made the app run out of memory every time it showed the animation. A
  response that announces more than 2 MiB is cancelled before its body.
- iOS and Android: a download ends 30 s after it started. The 15 s timeout only counted silence,
  so a response that sent a byte now and then held one of the two connections to its host (iOS) or
  loader threads (Android) for ever, and the animations queued behind it never loaded.

### Changed

- Native view events are decoded with the public `Pam\Native\UI\ViewEvent`
  API (`CustomView::onViewEvent()`) instead of the core's internal wire
  decoder, so a refactor inside PAM Native no longer breaks the plugin.
  Unchanged for apps: `onLoad()`, `onError()` and `onFinish()` receive the
  same values. Requires PAM Native 1.60.0 or later.

### Documentation

- README: the PAM Native row of the requirements table shows the range of
  `pam-native.plugin.json`. It said 1.0.0 to < 2.0.0, so a project on an older core read that the
  plugin was compatible and Composer and `pam` refused it (push-in/pam-team#147).

## 0.1.1 - 2026-11-17

- Android 7.0/7.1 support: the plugin declares minSdk 24 and every newer Android API it uses has a version check and fallback. Requires PAM Native 1.53.1 or later.

## 0.1.0 - 2026-10-27

- New package: native Lottie animations through the `lottie.view` host view
  (lottie-android 6.6.0, lottie-ios 4.5 via lottie-spm).
- `Lottie::url()` (http, https, file, asset), `Lottie::fromString()` and `Lottie::fromFile()`
  (JSON validated once per path + mtime); `size()`, `loop()`, `playing()`/`autoPlay()`, `speed()`,
  `resizeMode()` (contain, cover, center), `progress()`, `fallback()`, `onLoad()`, `onError()`,
  `onFinish()`; `<Lottie>` template tag.
- Lean by default: frames only while attached, visible and playing (pause keeps the frame, play
  resumes it); reduced motion shows the first frame; composition LRU bounded by count and bytes and
  trimmed on memory pressure; one shared load per URL; parsing on background threads.
- Tests: 9 PHP contracts, 8 JVM unit tests (props, colors, LRU, in-flight joins, playback policy),
  iOS core harness.
- Android lint clean with warnings as errors (`toUri()`, programmatic-only view);
  compiled against the PAM Native host build on Android and for the iOS Simulator
  (lottie-spm resolves `from: 4.5.0`, currently 4.6.1).
