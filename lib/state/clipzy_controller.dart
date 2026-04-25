import 'dart:async';
import 'dart:math' as math;
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/device_tier.dart';
import '../core/duration_rule.dart';
import '../core/score_weights.dart';
import '../engine/analyzer_isolate.dart';
import '../engine/processing_pipeline.dart';
import '../ffmpeg/ffmpeg_service.dart';
import '../models/caption_preset.dart';
import '../models/frame_score.dart';
import '../models/generation_mode.dart';
import '../models/processing_state.dart';
import '../models/render_mode.dart';
import '../models/segment.dart';
import '../models/style_mode.dart';
import '../models/timeline_state.dart';
import '../models/video_info.dart';

class ClipzyController extends ChangeNotifier {
  ClipzyController({
    FfmpegService? ffmpegService,
    AnalyzerEngine? analyzerEngine,
    ProcessingPipeline? pipeline,
  }) : _ffmpegService = ffmpegService ?? FfmpegKitService() {
    _pipeline =
        pipeline ??
        ProcessingPipeline(
          ffmpegService: _ffmpegService,
          analyzer: analyzerEngine ?? AnalyzerIsolateEngine(),
        );
  }

  final FfmpegService _ffmpegService;
  late final ProcessingPipeline _pipeline;

  VideoInfo? selectedVideo;
  ProcessingStatus status = ProcessingStatus.idle();
  GenerationMode generationMode = GenerationMode.reel;
  double clipRatio = DurationRule.defaultRatio;
  StyleMode styleMode = StyleMode.fast;
  RenderMode renderMode = RenderMode.fast;
  double exportSpeed = 1.0;
  bool captionsEnabled = false;
  CaptionFontPreset captionFontPreset = CaptionFontPreset.cleanMinimal;
  int captionColorValue = 0xFFFFFFFF;
  String captionText = 'Clipzy highlights';
  List<double> previewScores = const [];
  List<Segment> selectedSegments = const [];
  TimelineState? timelineState;
  List<String> timelineThumbnails = const [];
  bool isPreparingEditor = false;
  String? previewVideoPath;
  List<String> previewVideoPaths = const [];
  DeviceTier? deviceTier;
  String? _timelineSourcePath;
  bool _hasUserTimelineEdits = false;
  final Map<String, String> _previewThumbnailCache = {};
  double timelineThumbnailStepSeconds = 1.0;
  Future<void>? _timelinePrepareFuture;

  List<String> get generatedOutputPaths {
    if (previewVideoPaths.isNotEmpty) {
      return previewVideoPaths;
    }
    if (previewVideoPath != null) {
      return [previewVideoPath!];
    }
    return const [];
  }

  Duration get targetDuration {
    final video = selectedVideo;
    if (video == null) {
      return Duration.zero;
    }
    return DurationRule.targetDuration(video.duration, ratio: clipRatio);
  }

  Future<void> pickVideo() async {
    try {
      status = const ProcessingStatus(
        stage: ProcessingStage.probing,
        progress: 0.05,
        message: 'Selecting video',
      );
      notifyListeners();

      final result = await FilePicker.platform.pickFiles(type: FileType.video);
      final selectedPath = result?.files.single.path;

      if (selectedPath == null) {
        status = ProcessingStatus.idle();
        notifyListeners();
        return;
      }

      selectedVideo = await _ffmpegService.probeVideo(selectedPath);
      selectedSegments = const [];
      previewScores = const [];
      previewVideoPath = null;
      previewVideoPaths = const [];
      timelineState = null;
      timelineThumbnails = const [];
      timelineThumbnailStepSeconds = 1.0;
      isPreparingEditor = false;
      exportSpeed = 1.0;
      _timelineSourcePath = selectedPath;
      _hasUserTimelineEdits = false;

      status = const ProcessingStatus(
        stage: ProcessingStage.idle,
        progress: 0.0,
        message: 'Video loaded. Ready to analyze.',
      );
      notifyListeners();
    } catch (error, stackTrace) {
      _logFailure('pickVideo', error, stackTrace);
      status = ProcessingStatus.error(_friendlyErrorMessage(error));
      notifyListeners();
    }
  }

  Future<void> loadVideoFromPath(
    String videoPath, {
    GenerationMode mode = GenerationMode.reel,
  }) async {
    try {
      status = const ProcessingStatus(
        stage: ProcessingStage.probing,
        progress: 0.05,
        message: 'Loading selected clip',
      );
      notifyListeners();

      selectedVideo = await _ffmpegService.probeVideo(videoPath);
      generationMode = mode;
      final fullRangeSegment = Segment(
        start: Duration.zero,
        end: selectedVideo!.duration,
        score: 0.5,
      );
      selectedSegments = [fullRangeSegment];
      previewScores = const [];
      previewVideoPath = null;
      previewVideoPaths = const [];
      timelineState = _timelineStateFromSegments(
        duration: selectedVideo!.duration,
        segments: selectedSegments,
      );
      timelineThumbnails = const [];
      timelineThumbnailStepSeconds = 1.0;
      isPreparingEditor = false;
      exportSpeed = 1.0;
      _timelineSourcePath = videoPath;
      _hasUserTimelineEdits = false;

      status = const ProcessingStatus(
        stage: ProcessingStage.idle,
        progress: 0.0,
        message: 'Clip loaded. Ready to edit.',
      );
      notifyListeners();
    } catch (error, stackTrace) {
      _logFailure('loadVideoFromPath', error, stackTrace);
      status = ProcessingStatus.error(_friendlyErrorMessage(error));
      notifyListeners();
    }
  }

  void updateRatio(double value) {
    clipRatio = value;
    notifyListeners();
  }

  Future<void> startSmartReel({bool preferSmoothTransitions = false}) async {
    if (selectedVideo == null || status.isBusy) {
      return;
    }

    final shouldUseManualSegments =
        _hasUserTimelineEdits &&
        timelineState != null &&
        timelineState!.segments.isNotEmpty;

    final manualSegments = shouldUseManualSegments
        ? timelineState!.segments
              .map((segment) => segment.toSegment())
              .toList(growable: false)
        : null;

    final effectiveRenderMode =
        preferSmoothTransitions &&
            shouldUseManualSegments &&
            generationMode == GenerationMode.reel
        ? RenderMode.quality
        : renderMode;

    if (manualSegments != null) {
      selectedSegments = manualSegments;
    } else {
      selectedSegments = const [];
    }
    notifyListeners();

    try {
      await for (final update in _pipeline.run(
        video: selectedVideo!,
        targetDuration: targetDuration,
        generationMode: generationMode,
        styleMode: styleMode,
        renderMode: effectiveRenderMode,
        captionsEnabled: captionsEnabled,
        captionText: captionText,
        captionColorValue: captionColorValue,
        captionFontPreset: captionFontPreset,
        manualSegments: manualSegments,
        exportSpeed: exportSpeed,
      )) {
        status = ProcessingStatus(
          stage: update.stage,
          progress: update.progress,
          message: update.message,
        );

        if (update.deviceTier != null) {
          deviceTier = update.deviceTier;
        }
        if (update.selectedSegments != null) {
          selectedSegments = update.selectedSegments!;
          timelineState = _timelineStateFromSegments(
            duration: selectedVideo?.duration,
            segments: selectedSegments,
          );
        }
        if (update.frameScores != null) {
          previewScores = _timelineToBars(update.frameScores!);
        }
        if (update.outputVideoPath != null) {
          previewVideoPath = update.outputVideoPath;
        }
        if (update.outputVideoPaths != null) {
          previewVideoPaths = update.outputVideoPaths!;
        }
        notifyListeners();
      }
    } catch (error, stackTrace) {
      _logFailure('startSmartReel', error, stackTrace);
      status = ProcessingStatus.error(_friendlyErrorMessage(error));
      notifyListeners();
    }
  }

  void updateStyleMode(StyleMode mode) {
    styleMode = mode;
    _hasUserTimelineEdits = false;
    notifyListeners();
  }

  void updateGenerationMode(GenerationMode mode) {
    generationMode = mode;
    _hasUserTimelineEdits = false;
    notifyListeners();
  }

  void updateRenderMode(RenderMode mode) {
    renderMode = mode;
    notifyListeners();
  }

  void updateExportSpeed(double speed) {
    final clamped = speed.clamp(1.0, 1.5);
    exportSpeed = clamped.toDouble();
    notifyListeners();
  }

  void useFullVideoSelectionForTimeline() {
    final video = selectedVideo;
    if (video == null) {
      return;
    }

    selectedSegments = [
      Segment(start: Duration.zero, end: video.duration, score: 0.5),
    ];
    timelineState = _timelineStateFromSegments(
      duration: video.duration,
      segments: selectedSegments,
    );
    _hasUserTimelineEdits = true;
    notifyListeners();
  }

  Future<bool> exportSelectedVideoToAspect({
    required int targetWidth,
    required int targetHeight,
  }) async {
    final video = selectedVideo;
    if (video == null || status.isBusy) {
      return false;
    }

    try {
      status = const ProcessingStatus(
        stage: ProcessingStage.finalRender,
        progress: 0.22,
        message: 'Resizing video for selected platform',
      );
      notifyListeners();

      final base = await getTemporaryDirectory();
      final outputDir = Directory(p.join(base.path, 'clipzy_resize_exports'));
      await outputDir.create(recursive: true);
      final outPath = p.join(
        outputDir.path,
        'resized_${DateTime.now().microsecondsSinceEpoch}_${targetWidth}x$targetHeight.mp4',
      );

      final resizedPath = await _ffmpegService.resizeToAspect(
        inputPath: video.path,
        outputPath: outPath,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );

      previewVideoPath = resizedPath;
      previewVideoPaths = [resizedPath];
      generationMode = GenerationMode.reel;
      selectedSegments = const [];
      timelineState = null;
      timelineThumbnails = const [];
      timelineThumbnailStepSeconds = 1.0;
      _timelineSourcePath = resizedPath;
      _hasUserTimelineEdits = false;

      status = const ProcessingStatus(
        stage: ProcessingStage.done,
        progress: 1.0,
        message: 'Resized video is ready.',
      );
      notifyListeners();
      return true;
    } catch (error, stackTrace) {
      _logFailure('exportSelectedVideoToAspect', error, stackTrace);
      status = ProcessingStatus.error(_friendlyErrorMessage(error));
      notifyListeners();
      return false;
    }
  }

  Future<void> prewarmTimelineEditor() async {
    try {
      await prepareTimelineEditor(silent: true);
    } catch (_) {
      // Best-effort prewarm; editor open flow will handle errors explicitly.
    }
  }

  Future<void> prepareTimelineEditor({bool silent = false}) async {
    final video = selectedVideo;
    if (video == null || status.isBusy) {
      return;
    }

    final inFlight = _timelinePrepareFuture;
    if (inFlight != null) {
      await inFlight;
      return;
    }

    final currentPath = video.path;
    final hasReadyStateForCurrentSource =
        _timelineSourcePath == currentPath &&
        timelineState != null &&
        timelineThumbnails.isNotEmpty;

    if (hasReadyStateForCurrentSource && selectedSegments.isNotEmpty) {
      return;
    }

    final completer = Completer<void>();
    _timelinePrepareFuture = completer.future;

    isPreparingEditor = true;
    notifyListeners();

    try {
      var localSegments = selectedSegments;

      if (localSegments.isEmpty) {
        await for (final update in _pipeline.run(
          video: video,
          targetDuration: targetDuration,
          generationMode: generationMode,
          styleMode: styleMode,
          renderMode: RenderMode.fast,
          selectionOnly: true,
        )) {
          if (!silent) {
            status = ProcessingStatus(
              stage: update.stage,
              progress: update.progress,
              message: update.message,
            );
          }

          if (update.deviceTier != null) {
            deviceTier = update.deviceTier;
          }

          if (update.frameScores != null) {
            previewScores = _timelineToBars(update.frameScores!);
          }

          if (update.selectedSegments != null) {
            localSegments = update.selectedSegments!;
            selectedSegments = localSegments;
          }

          if (!silent) {
            notifyListeners();
          }
        }
      }

      final needsThumbRegen =
          timelineThumbnails.isEmpty || _timelineSourcePath != currentPath;

      if (needsThumbRegen) {
        final thumbsDir = await _timelineThumbnailDirectory();
        if (thumbsDir.existsSync()) {
          await thumbsDir.delete(recursive: true);
        }
        await thumbsDir.create(recursive: true);

        final durationSeconds = video.duration.inMilliseconds / 1000.0;
        final targetCount = _targetTimelineThumbnailCount(durationSeconds);
        final stepSeconds = (durationSeconds / targetCount).clamp(1.0, 8.0);
        final sampledFps = 1.0 / stepSeconds;
        final thumbnailWidth = durationSeconds > 900
            ? 108
            : (durationSeconds > 360 ? 128 : 150);

        timelineThumbnails = await _ffmpegService.generateTimelineThumbnails(
          videoPath: currentPath,
          outputDir: thumbsDir,
          fps: sampledFps,
          width: thumbnailWidth,
        );

        timelineThumbnailStepSeconds = stepSeconds;
        _timelineSourcePath = currentPath;
      } else if (timelineThumbnailStepSeconds <= 0) {
        timelineThumbnailStepSeconds = 1.0;
      }

      timelineState = _timelineStateFromSegments(
        duration: video.duration,
        segments: localSegments,
      );

      if (!silent) {
        status = ProcessingStatus.idle();
      }
    } catch (error, stackTrace) {
      _logFailure('prepareTimelineEditor', error, stackTrace);
      if (!silent) {
        status = ProcessingStatus.error(_friendlyErrorMessage(error));
      }
      rethrow;
    } finally {
      isPreparingEditor = false;
      _timelinePrepareFuture = null;
      completer.complete();
      notifyListeners();
    }
  }

  Future<String?> getPreviewThumbnail(
    String videoPath, {
    int width = 240,
  }) async {
    final file = File(videoPath);
    if (!await file.exists()) {
      return null;
    }

    final cachedPath = _previewThumbnailCache[videoPath];
    if (cachedPath != null && File(cachedPath).existsSync()) {
      return cachedPath;
    }

    try {
      final outputDir = await _previewThumbnailDirectory();
      final thumbnailPath = await _ffmpegService.generatePreviewThumbnail(
        videoPath: videoPath,
        outputDir: outputDir,
        width: width,
      );
      _previewThumbnailCache[videoPath] = thumbnailPath;
      return thumbnailPath;
    } catch (error, stackTrace) {
      _logFailure('getPreviewThumbnail', error, stackTrace);
      return null;
    }
  }

  void applyTimelineEdits({
    required TimelineState state,
    required double speed,
  }) {
    timelineState = state.copy();
    selectedSegments =
        timelineState!.segments
            .map((segment) => segment.toSegment())
            .toList(growable: false)
          ..sort((a, b) => a.start.compareTo(b.start));

    exportSpeed = speed.clamp(1.0, 1.5);
    _hasUserTimelineEdits = true;
    notifyListeners();
  }

  void setCaptionsEnabled(bool value) {
    captionsEnabled = value;
    notifyListeners();
  }

  void updateCaptionFontPreset(CaptionFontPreset preset) {
    captionFontPreset = preset;
    notifyListeners();
  }

  void updateCaptionColor(int colorValue) {
    captionColorValue = colorValue;
    notifyListeners();
  }

  void updateCaptionText(String value) {
    captionText = value.trim().isEmpty ? 'Clipzy highlights' : value.trim();
    notifyListeners();
  }

  ScoreWeights estimateWeights({
    required bool hasFaces,
    required bool hasDialogue,
    required bool highMotion,
  }) {
    return ScoreWeights.adaptive(
      hasFaces: hasFaces,
      hasDialogue: hasDialogue,
      highMotionProfile: highMotion,
    );
  }

  void resetStatus() {
    status = ProcessingStatus.idle();
    previewVideoPath = null;
    previewVideoPaths = const [];
    selectedSegments = const [];
    timelineState = null;
    timelineThumbnails = const [];
    timelineThumbnailStepSeconds = 1.0;
    isPreparingEditor = false;
    exportSpeed = 1.0;
    _timelineSourcePath = null;
    _hasUserTimelineEdits = false;
    _previewThumbnailCache.clear();
    previewScores = const [];
    deviceTier = null;
    notifyListeners();
  }

  void resetToHome() {
    selectedVideo = null;
    status = ProcessingStatus.idle();
    previewVideoPath = null;
    previewVideoPaths = const [];
    selectedSegments = const [];
    timelineState = null;
    timelineThumbnails = const [];
    timelineThumbnailStepSeconds = 1.0;
    isPreparingEditor = false;
    exportSpeed = 1.0;
    _timelineSourcePath = null;
    _hasUserTimelineEdits = false;
    _previewThumbnailCache.clear();
    previewScores = const [];
    deviceTier = null;
    notifyListeners();
  }

  Future<void> sharePreview() async {
    final outputs = generatedOutputPaths;
    if (outputs.isEmpty) {
      return;
    }
    await Share.shareXFiles(
      outputs.map(XFile.new).toList(growable: false),
      text: 'Made with Clipzy',
    );
  }

  Future<void> savePreviewToGallery() async {
    final outputs = generatedOutputPaths;
    if (outputs.isEmpty) {
      return;
    }
    for (final path in outputs) {
      await Gal.putVideo(path);
    }
  }

  List<double> _timelineToBars(List<FrameScore> frameScores, {int bars = 16}) {
    if (frameScores.isEmpty) {
      return const [];
    }

    final bucketCount = math.min(bars, frameScores.length);
    final bucketSize = frameScores.length / bucketCount;
    final values = List<double>.filled(bucketCount, 0.0);

    for (var bucket = 0; bucket < bucketCount; bucket++) {
      final start = (bucket * bucketSize).floor();
      final end = ((bucket + 1) * bucketSize).ceil();

      var total = 0.0;
      var count = 0;
      for (var i = start; i < end && i < frameScores.length; i++) {
        total += frameScores[i].combined;
        count++;
      }
      values[bucket] = count == 0 ? 0 : (total / count).clamp(0.0, 1.0);
    }

    return values;
  }

  TimelineState _timelineStateFromSegments({
    required Duration? duration,
    required List<Segment> segments,
  }) {
    final safeDuration = duration == null || duration <= Duration.zero
        ? const Duration(seconds: 1)
        : duration;

    final timelineSegments =
        segments.map(TimelineSegment.fromSegment).toList(growable: false)
          ..sort((a, b) => a.start.compareTo(b.start));

    return TimelineState(
      duration: safeDuration.inMilliseconds / 1000.0,
      segments: timelineSegments,
    );
  }

  int _targetTimelineThumbnailCount(double durationSeconds) {
    if (durationSeconds <= 45) {
      return 60;
    }
    if (durationSeconds <= 120) {
      return 90;
    }
    if (durationSeconds <= 300) {
      return 110;
    }
    if (durationSeconds <= 900) {
      return 140;
    }
    return 160;
  }

  Future<Directory> _timelineThumbnailDirectory() async {
    final base = await getTemporaryDirectory();
    final sourceKey = (selectedVideo?.path.hashCode ?? 0).toString();
    return Directory(p.join(base.path, 'clipzy_timeline_thumbs_$sourceKey'));
  }

  Future<Directory> _previewThumbnailDirectory() async {
    final base = await getTemporaryDirectory();
    return Directory(p.join(base.path, 'clipzy_preview_thumbs'));
  }

  @override
  void dispose() {
    unawaited(_pipeline.dispose());
    super.dispose();
  }

  String _friendlyErrorMessage(Object error) {
    if (error is FfmpegFailure) {
      final step = _ffmpegStepLabel(error.command);
      final codeSuffix = error.returnCode == null
          ? ''
          : ' (code ${error.returnCode})';
      return 'Video processing failed$codeSuffix during $step. Try Fast (Quick) mode or another video.';
    }

    final text = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) {
      return 'Video processing failed. Please try again.';
    }
    if (text.length <= 180) {
      return text;
    }
    return '${text.substring(0, 177)}...';
  }

  String _ffmpegStepLabel(String command) {
    final lower = command.toLowerCase();
    if (lower.contains('concat')) {
      return 'clip joining';
    }
    if (lower.contains('xfade') || lower.contains('acrossfade')) {
      return 'quality transitions';
    }
    if (lower.contains('drawtext')) {
      return 'caption rendering';
    }
    if (lower.contains('libx264') || lower.contains('normalize')) {
      return 'final encoding';
    }
    if (lower.contains('-ss') || lower.contains('cutclip')) {
      return 'clip cutting';
    }
    return 'video rendering';
  }

  void _logFailure(String stage, Object error, StackTrace stackTrace) {
    debugPrint('[ClipzyController] $stage failed: $error');
    debugPrintStack(
      label: '[ClipzyController] $stage stack',
      stackTrace: stackTrace,
    );
  }
}
