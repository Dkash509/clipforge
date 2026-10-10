# ClipForge

A mobile video editor in the style of CapCut, Alight Motion, Funimate and Blurrr.
One Flutter codebase builds for Android (APK), iOS and Windows.

## Features

| Area | What you can do | Inspired by |
| --- | --- | --- |
| Timeline | Multi-clip timeline with thumbnails, fixed centre playhead, pinch / Ctrl+wheel zoom, split at playhead, trim, duplicate, reorder, delete, undo/redo, autosave | CapCut |
| Speed & audio | 0.25x–4x speed (pitch-preserving audio), clip volume up to 200%, mute | CapCut |
| Canvas | 9:16, 16:9, 1:1, 4:5, 3:4, 4:3 with blurred, black, white or colour backgrounds | CapCut |
| Filters & adjust | 15 colour filters with strength, brightness/contrast/saturation/warmth | all |
| Transitions | 17 transitions (mix, flash, push, wipe, circle, zoom, blur, pixel, clock…) with duration | all |
| Effects | Shake, beat zoom, beat flash, RGB split, glitch, motion blur, vignette, VHS | Blurrr, Funimate |
| Motion | Keyframed zoom / pan / rotate with smooth easing and presets (Ken Burns, punch-in, swing) | Alight Motion |
| Text & stickers | Styles (shadow, outline, box, neon), colours, bold/italic, animations (fade, rise, slide, bounce), drag/pinch/rotate on preview, emoji stickers | CapCut, Funimate |
| Music & beat sync | Add a song, offset, volume, fade out, **auto beat detection**, tap-to-beat, and **auto-cut clips to the beat** (every 1/2/4 beats); beat effects follow the detected beats | Blurrr |
| Export | 480p–2K, 24/30/60 fps, quality presets, progress + cancel, save to gallery, share | all |

The live preview and the exported video share the same maths (colour matrices,
keyframe easing, beat pulses, text layout), so what you see is what you export.

## Project layout

```
lib/
  models/      project data (clips, keyframes, text, music) and the effect/filter/transition catalog
  services/    FFmpeg wrapper, media import + thumbnails, beat detection, export graph builder
  render/      text renderer shared by the preview and the exporter
  editor/      editor screen, playback controller, preview, timeline, tool panels
  screens/     home (projects) and export screens
test/          unit tests (timeline maths, export graph, keyframe/beat expressions, beat detector)
integration_test/  runs real FFmpeg on a device: imports, beat detection, exports with every feature
```

Rendering uses [FFmpegKit](https://pub.dev/packages/ffmpeg_kit_flutter_new_min_gpl) (FFmpeg 8)
on every platform. The export is one FFmpeg filter graph built in
`lib/services/export_graph.dart`.

## Building

Requirements: Flutter 3.35+, JDK 17, Android SDK.

```bash
flutter pub get
flutter build apk --release
```

The APK is written to `build/app/outputs/flutter-apk/app-release.apk`. Copy it to a phone and open it to install (allow "install unknown apps").

**Windows** needs Visual Studio 2022 with the "Desktop development with C++" workload, then:

```bash
flutter build windows --release
```

**iOS** needs a Mac with Xcode (or use the GitHub Actions workflow below):

```bash
flutter build ios --release
```

### Cloud builds (no Mac or Visual Studio needed)

`.github/workflows/build.yml` builds the Android APKs, the Windows app and an unsigned iOS
`.ipa` on GitHub's machines. Push this folder to a GitHub repository and download the builds
from the run's **Artifacts**. The unsigned `.ipa` must be signed (for example with a
sideloading tool and your Apple ID, or through Xcode/TestFlight) before it installs on an iPhone.

## Testing

```bash
flutter test                                   # unit tests
flutter test integration_test -d <device-id>   # real FFmpeg exports on a phone/emulator
```

## Licensing note

The bundled FFmpeg build includes x264, which is GPL. Distributing the app publicly means
releasing it under GPL-3.0, or switching to `ffmpeg_kit_flutter_new_min` (LGPL) and using the
hardware encoders (`h264_mediacodec` / `h264_videotoolbox`), which the exporter already falls back to.

## Release signing (Android)

Release builds are signed with the debug key so they install for testing. Before publishing
to Google Play, create an upload key and configure `signingConfigs` in
`android/app/build.gradle.kts`.
