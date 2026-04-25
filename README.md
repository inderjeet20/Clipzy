# Clipzy

Clipzy is a Flutter app that turns long videos into short, highlight-based reels.

## Product Goal

- Input: one long video.
- Output: one short reel built from the strongest moments.
- Duration rule: target length is `min(videoLength/3, 90 seconds)`.
- Priority: fast, reliable, on-device processing.

## Current Implementation Status

This repository now includes the first production baseline:

- Core duration rule (`lib/core/duration_rule.dart`).
- Adaptive signal weight model (`lib/core/score_weights.dart`).
- Processing state contract (`lib/models/processing_state.dart`).
- Video metadata model (`lib/models/video_info.dart`).
- App controller scaffold with video picker and staged pipeline simulation (`lib/state/clipzy_controller.dart`).
- iOS-inspired glass UI shell with gradient background and frosted cards (`lib/ui/home/home_screen.dart`).
- Theme/token system for consistent design (`lib/theme/`).

## Architecture (In Progress)

1. Video input and metadata probing.
2. Analysis stage (scene, audio, motion, optional subject).
3. Segment selection with non-overlap and min-gap constraints.
4. Two-pass render:
	- Pass A: quick preview.
	- Pass B: final transition-aware export.

## Tech Stack

- Flutter
- `ffmpeg_kit_flutter` (video processing)
- `file_picker` (video import)
- `video_player` (metadata and preview)
- `google_mlkit_face_detection` (optional subject signal)
- `share_plus` + `gal` (export)

## Run

```bash
flutter pub get
flutter run
```

## Quality Checks

```bash
flutter analyze
flutter test
```

## Next Steps

- Implement real frame/audio scoring in an isolate.
- Implement deterministic segment selector.
- Replace simulated pipeline with FFmpeg cut/join pipeline.
- Add transition strategy by device tier.
