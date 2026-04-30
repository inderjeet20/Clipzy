# Clipzy

Clipzy is a Flutter app that turns long videos into short highlight reels and viral clips, entirely on-device. It benchmarks the device, analyzes frames and audio, selects the strongest moments, and renders a share-ready preview with optional captions and timeline edits.

## Product Goal

- **Input**: one long video.
- **Output**: a short reel or three viral clips built from the strongest moments.
- **Duration rule**: target length is `min(video length / 3, 90 seconds)` (with a 1s minimum for very short sources).
- **Priority**: fast, reliable, on-device processing.

## What’s Included Today

- On-device analysis pipeline with FFmpeg-based frame/audio extraction.
- Analyzer isolate that scores scene change, motion, visual saliency, and audio energy.
- Segment selection with min-gap + duration constraints and adaptive style profiles.
- Generation modes for a single reel or top 3 viral clips.
- Render modes for fast hard-cuts or smoother transitions.
- Caption overlay presets and export speed control.
- Timeline editor for manual trimming and segment edits.
- Share and save-to-gallery flow for generated outputs.
- Dark, glass-inspired UI shell and theming system.

## Pipeline Overview

1. **Device benchmark** → classifies device tier (slow/mid/fast).
2. **Probe metadata** → duration, resolution, and file details.
3. **Extract frames + audio** → FFmpeg produces frame JPGs and PCM audio.
4. **Analyze & score** → isolate builds frame scores using scene change, motion, saliency, and audio energy.
5. **Select segments** → style-aware selector picks the best moments with spacing rules.
6. **Render output** → cuts clips and joins them with hard cuts or fades.
7. **Enhance** → optional caption overlay and playback speed adjustments.
8. **Deliver** → preview video(s) ready for sharing or saving.

## Modes & Controls

### Generation modes
- **Reel**: one polished highlight reel targeting the duration rule.
- **Viral clips**: top three moments, each targeting the duration rule.

### Style modes
- **Fast**: quick cuts with more highlights.
- **Cinematic**: longer clips with smoother pacing.
- **Viral**: aggressive, short moments with motion/audio priority.

### Render modes
- **Fast (Quick)**: hard cuts + playback normalization.
- **Quality (Smooth)**: smooth fade transitions between clips.

### Captions
- Optional caption overlay with preset fonts and customizable color.

### Timeline editor
- Manual segment trimming, selection, and export speed control.

## Tech Stack

- Flutter / Dart
- `ffmpeg_kit_flutter_new` for video processing
- `file_picker` for importing videos
- `video_player` for preview playback
- `google_mlkit_face_detection` (optional signal integration)
- `share_plus` + `gal` for sharing and saving exports
- `shared_preferences` for lightweight history storage

## Project Structure

- `lib/app` — app entry point and root widget
- `lib/state` — `ClipzyController` orchestrating the pipeline and UI state
- `lib/engine` — analysis isolate, segment selection, pipeline orchestration
- `lib/ffmpeg` — FFmpeg command generation and service layer
- `lib/models` — data models for scores, segments, modes, and timeline
- `lib/ui` — home screen flow and timeline editor UI
- `lib/theme` — tokens and theme configuration
- Platform folders (`android`, `ios`, `macos`, `windows`, `linux`, `web`)

## Getting Started

### Requirements
- Flutter SDK 3.11+
- Platform toolchains for your target (Android Studio, Xcode, etc.)

### Run the app

```bash
flutter pub get
flutter run
```

### Quality checks

```bash
flutter analyze
flutter test
```

## Roadmap

- Replace the heuristic analyzer with richer ML-based signals.
- Expand transition strategies by device tier.
- Refine segment selection with stronger determinism and pacing rules.
- Upgrade export presets for social platforms (9:16, 1:1, 16:9).
- Replace simulated pipeline parts with fully optimized FFmpeg pipelines.
