import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/device_tier.dart';
import '../models/caption_preset.dart';
import '../models/frame_score.dart';
import '../models/generation_mode.dart';
import '../models/processing_state.dart';
import '../models/render_mode.dart';
import '../models/segment.dart';
import '../models/style_mode.dart';
import '../models/video_info.dart';
import '../ffmpeg/ffmpeg_service.dart';
import 'analyzer_isolate.dart';
import 'segment_selector.dart';

class PipelineUpdate {
  const PipelineUpdate({
    required this.stage,
    required this.progress,
    required this.message,
    this.frameScores,
    this.selectedSegments,
    this.outputVideoPath,
    this.outputVideoPaths,
    this.deviceTier,
  });

  final ProcessingStage stage;
  final double progress;
  final String message;
  final List<FrameScore>? frameScores;
  final List<Segment>? selectedSegments;
  final String? outputVideoPath;
  final List<String>? outputVideoPaths;
  final DeviceTier? deviceTier;
}

class ProcessingPipeline {
  ProcessingPipeline({
    required FfmpegService ffmpegService,
    required AnalyzerEngine analyzer,
    SegmentSelector segmentSelector = const SegmentSelector(),
  }) : _ffmpegService = ffmpegService,
       _analyzer = analyzer,
       _segmentSelector = segmentSelector;

  final FfmpegService _ffmpegService;
  final AnalyzerEngine _analyzer;
  final SegmentSelector _segmentSelector;

  Stream<PipelineUpdate> run({
    required VideoInfo video,
    required Duration targetDuration,
    GenerationMode generationMode = GenerationMode.reel,
    StyleMode styleMode = StyleMode.fast,
    RenderMode renderMode = RenderMode.fast,
    bool captionsEnabled = false,
    String captionText = '',
    int captionColorValue = 0xFFFFFFFF,
    CaptionFontPreset captionFontPreset = CaptionFontPreset.cleanMinimal,
    double fps = 2.0,
    bool selectionOnly = false,
    List<Segment>? manualSegments,
    double exportSpeed = 1.0,
  }) async* {
    debugPrint(
      '[ClipzyPipeline] Starting run generationMode=${generationMode.name} renderMode=${renderMode.name} '
      'styleMode=${styleMode.name} target=${targetDuration.inMilliseconds}ms',
    );

    final stopwatch = Stopwatch()..start();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final workRoot = await Directory.systemTemp.createTemp('clipzy_$timestamp');
    final framesDir = Directory(p.join(workRoot.path, 'frames'));
    final audioDir = Directory(p.join(workRoot.path, 'audio'));
    final clipsDir = Directory(p.join(workRoot.path, 'clips'));
    final outputDir = Directory(p.join(workRoot.path, 'output'));

    await framesDir.create(recursive: true);
    await audioDir.create(recursive: true);
    await clipsDir.create(recursive: true);
    await outputDir.create(recursive: true);

    try {
      yield const PipelineUpdate(
        stage: ProcessingStage.probing,
        progress: 0.03,
        message: 'Benchmarking device tier',
      );

      final tier = await _ffmpegService.benchmarkDeviceTier(
        workingDirectory: workRoot,
      );

      yield PipelineUpdate(
        stage: ProcessingStage.probing,
        progress: 0.09,
        message: 'Probing media metadata',
        deviceTier: tier,
      );

      var normalizedDuration = video.duration;
      if (normalizedDuration <= Duration.zero) {
        normalizedDuration = await _ffmpegService.probeDuration(video.path);
      }

      final analysisFps = _analysisFpsFor(
        sourceDuration: normalizedDuration,
        deviceTier: tier,
        generationMode: generationMode,
        renderMode: renderMode,
        requestedFps: fps,
      );

      final effectiveStyleMode = generationMode == GenerationMode.viralClips
          ? StyleMode.viral
          : styleMode;
      final viralClipDuration = generationMode == GenerationMode.viralClips
          ? _viralClipDuration(normalizedDuration)
          : Duration.zero;

      List<FrameScore>? frameScores;
      late final List<Segment> selectedSegments;

      final hasManualSegments =
          manualSegments != null && manualSegments.isNotEmpty;

      if (hasManualSegments) {
        selectedSegments = _sanitizeManualSegments(
          segments: manualSegments,
          sourceDuration: normalizedDuration,
        );

        yield PipelineUpdate(
          stage: ProcessingStage.selecting,
          progress: 0.72,
          message: 'Using ${selectedSegments.length} edited segments',
          selectedSegments: selectedSegments,
          deviceTier: tier,
        );
      } else {
        yield PipelineUpdate(
          stage: ProcessingStage.analyzing,
          progress: 0.15,
          message: 'Extracting frames (${analysisFps.toStringAsFixed(1)} fps)',
        );
        final framePaths = await _ffmpegService.extractFrames(
          videoPath: video.path,
          outputDir: framesDir,
          fps: analysisFps,
        );

        yield const PipelineUpdate(
          stage: ProcessingStage.analyzing,
          progress: 0.24,
          message: 'Extracting audio timeline',
        );
        final audioPcmPath = await _ffmpegService.extractAudioPcm(
          videoPath: video.path,
          outputDir: audioDir,
          sampleRate: 8000,
        );

        AnalyzerResult? analyzerResult;
        await for (final update in _analyzer.analyze(
          AnalyzerRequest(
            framePaths: framePaths,
            audioPcmPath: audioPcmPath,
            sourceDuration: normalizedDuration,
            fps: analysisFps,
            styleMode: effectiveStyleMode,
          ),
        )) {
          if (update.hasError) {
            throw StateError(update.error.toString());
          }

          if (update.result != null) {
            analyzerResult = update.result;
            break;
          }

          final mappedProgress = 0.25 + update.progress * 0.38;
          yield PipelineUpdate(
            stage: ProcessingStage.analyzing,
            progress: mappedProgress,
            message: update.message,
          );
        }

        final analysis = analyzerResult;
        if (analysis == null) {
          throw StateError('Analyzer did not return any result.');
        }

        frameScores = analysis.frameScores;

        yield PipelineUpdate(
          stage: ProcessingStage.selecting,
          progress: 0.66,
          message: generationMode == GenerationMode.viralClips
              ? 'Selecting top 3 viral segments'
              : 'Selecting best moments (${effectiveStyleMode.label})',
          frameScores: analysis.frameScores,
        );

        final styleCandidates = analysis.segments
            .where(
              (segment) => segment.score >= effectiveStyleMode.scoreThreshold,
            )
            .toList(growable: false);
        final rankedCandidates = styleCandidates.isEmpty
            ? analysis.segments
            : styleCandidates;

        selectedSegments = generationMode == GenerationMode.viralClips
            ? _selectTopViralSegments(
                candidates: analysis.segments,
                sourceDuration: normalizedDuration,
                clipDuration: viralClipDuration,
                minGap: const Duration(seconds: 2),
              )
            : _segmentSelector.selectTopMoments(
                candidates: rankedCandidates,
                targetDuration: targetDuration,
                minDuration: effectiveStyleMode.minClipLength,
                maxDuration: effectiveStyleMode.maxClipLength,
                minGap: effectiveStyleMode.minGap,
                longPeakThreshold: effectiveStyleMode.longPeakThreshold,
                maxSegments: effectiveStyleMode.maxSegments,
              );

        yield PipelineUpdate(
          stage: ProcessingStage.selecting,
          progress: 0.72,
          message: 'Selected ${selectedSegments.length} segments',
          frameScores: analysis.frameScores,
          selectedSegments: selectedSegments,
          deviceTier: tier,
        );
      }

      if (selectedSegments.isEmpty) {
        throw StateError('No valid highlight segments were selected.');
      }

      if (selectionOnly) {
        await _cleanupWorkingDirs(
          framesDir: framesDir,
          audioDir: audioDir,
          clipsDir: clipsDir,
        );

        yield PipelineUpdate(
          stage: ProcessingStage.done,
          progress: 1.0,
          message: 'Selection ready',
          frameScores: frameScores,
          selectedSegments: selectedSegments,
          deviceTier: tier,
        );
        return;
      }

      final selectedDurations = selectedSegments
          .map((segment) => segment.duration.inMilliseconds)
          .join(', ');
      debugPrint(
        '[ClipzyPipeline] Selected clip durations (ms): $selectedDurations',
      );

      final clipPaths = await _cutSegments(
        inputPath: video.path,
        segments: selectedSegments,
        clipsDir: clipsDir,
        deviceTier: tier,
        renderMode: generationMode == GenerationMode.viralClips
            ? RenderMode.fast
            : renderMode,
        onProgress: (done, total) {},
      );

      if (clipPaths.isEmpty) {
        throw StateError('No clips were generated for joining.');
      }

      final outputPath = p.join(outputDir.path, 'clipzy_preview.mp4');
      yield PipelineUpdate(
        stage: ProcessingStage.processing,
        progress: 0.90,
        message: generationMode == GenerationMode.viralClips
            ? 'Building 3 viral clips (${viralClipDuration.inSeconds}s each)'
            : renderMode == RenderMode.fast
            ? 'Joining with hard cuts and normalizing playback'
            : 'Applying smooth fade transitions',
        selectedSegments: selectedSegments,
        deviceTier: tier,
      );

      if (generationMode == GenerationMode.viralClips) {
        final viralOutputPaths = await _buildViralClipOutputs(
          clipPaths: clipPaths,
          outputDir: outputDir,
          exportSpeed: exportSpeed,
        );

        await _cleanupWorkingDirs(
          framesDir: framesDir,
          audioDir: audioDir,
          clipsDir: clipsDir,
        );

        yield PipelineUpdate(
          stage: ProcessingStage.done,
          progress: 1.0,
          message: '3 viral clips ready',
          frameScores: frameScores,
          selectedSegments: selectedSegments,
          outputVideoPath: viralOutputPaths.isEmpty
              ? null
              : viralOutputPaths.first,
          outputVideoPaths: viralOutputPaths,
          deviceTier: tier,
        );
        return;
      }

      final finalVideoPath = await _renderByMode(
        clipPaths: clipPaths,
        outputPath: outputPath,
        deviceTier: tier,
        renderMode: renderMode,
      );

      debugPrint('[ClipzyPipeline] Output path: $finalVideoPath');

      var deliveredVideoPath = finalVideoPath;
      if (captionsEnabled && captionText.trim().isNotEmpty) {
        yield PipelineUpdate(
          stage: ProcessingStage.processing,
          progress: 0.96,
          message: 'Applying caption style',
          selectedSegments: selectedSegments,
          deviceTier: tier,
        );

        final captionOutputPath = p.join(
          outputDir.path,
          'clipzy_captioned.mp4',
        );
        try {
          deliveredVideoPath = await _ffmpegService.overlayCaption(
            inputPath: finalVideoPath,
            outputPath: captionOutputPath,
            text: captionText,
            fontColorHex: _ffmpegHexColor(captionColorValue),
            fontFamily: _fontFamilyForPreset(captionFontPreset),
            fontSize: _fontSizeForPreset(captionFontPreset),
          );
        } catch (_) {
          deliveredVideoPath = finalVideoPath;
        }
      }

      deliveredVideoPath = await _applySpeedIfNeeded(
        inputPath: deliveredVideoPath,
        outputDir: outputDir,
        exportSpeed: exportSpeed,
      );

      stopwatch.stop();
      debugPrint(
        'Processing time: ${(stopwatch.elapsedMilliseconds / 1000).toStringAsFixed(2)}s',
      );

      if (kDebugMode) {
        final outputDuration = await _ffmpegService.probeDuration(
          deliveredVideoPath,
        );
        debugPrint(
          'Input: ${normalizedDuration.inSeconds}s -> Output: ${outputDuration.inSeconds}s',
        );
      }

      await _cleanupWorkingDirs(
        framesDir: framesDir,
        audioDir: audioDir,
        clipsDir: clipsDir,
      );

      yield PipelineUpdate(
        stage: ProcessingStage.done,
        progress: 1.0,
        message: 'Preview ready',
        frameScores: frameScores,
        selectedSegments: selectedSegments,
        outputVideoPath: deliveredVideoPath,
        deviceTier: tier,
      );
    } catch (_) {
      rethrow;
    }
  }

  List<Segment> _selectTopViralSegments({
    required List<Segment> candidates,
    required Duration sourceDuration,
    required Duration clipDuration,
    required Duration minGap,
  }) {
    final sorted = [...candidates]..sort((a, b) => b.score.compareTo(a.score));
    final selected = <Segment>[];

    for (final segment in sorted) {
      final fixed = _fixedWindowFromSegment(
        segment: segment,
        clipDuration: clipDuration,
        sourceDuration: sourceDuration,
      );
      final hasConflict = selected.any(
        (existing) => _segmentsConflict(existing, fixed, minGap),
      );
      if (hasConflict) {
        continue;
      }
      selected.add(fixed);
      if (selected.length == 3) {
        return selected..sort((a, b) => a.start.compareTo(b.start));
      }
    }

    for (final segment in sorted) {
      final fixed = _fixedWindowFromSegment(
        segment: segment,
        clipDuration: clipDuration,
        sourceDuration: sourceDuration,
      );
      final alreadyIncluded = selected.any(
        (existing) =>
            (existing.start - fixed.start).inMilliseconds.abs() < 500 &&
            (existing.end - fixed.end).inMilliseconds.abs() < 500,
      );
      if (alreadyIncluded) {
        continue;
      }
      selected.add(fixed);
      if (selected.length == 3) {
        break;
      }
    }

    if (selected.length < 3) {
      for (var i = 0; i < 3; i++) {
        final centerMs = (sourceDuration.inMilliseconds * ((i + 0.5) / 3.0))
            .round();
        final seed = Segment(
          start: Duration(milliseconds: centerMs),
          end: Duration(milliseconds: centerMs + 1),
          score: 0,
        );
        final fixed = _fixedWindowFromSegment(
          segment: seed,
          clipDuration: clipDuration,
          sourceDuration: sourceDuration,
        );

        final alreadyIncluded = selected.any(
          (existing) =>
              (existing.start - fixed.start).inMilliseconds.abs() < 500,
        );

        if (!alreadyIncluded) {
          selected.add(fixed);
        }

        if (selected.length == 3) {
          break;
        }
      }
    }

    selected.sort((a, b) => a.start.compareTo(b.start));
    return selected;
  }

  Segment _fixedWindowFromSegment({
    required Segment segment,
    required Duration clipDuration,
    required Duration sourceDuration,
  }) {
    if (sourceDuration <= Duration.zero) {
      return segment;
    }

    final safeClipDuration = clipDuration > sourceDuration
        ? sourceDuration
        : clipDuration;
    final half = Duration(milliseconds: safeClipDuration.inMilliseconds ~/ 2);
    final center =
        segment.start +
        Duration(milliseconds: segment.duration.inMilliseconds ~/ 2);

    var start = center - half;
    if (start < Duration.zero) {
      start = Duration.zero;
    }

    var end = start + safeClipDuration;
    if (end > sourceDuration) {
      end = sourceDuration;
      start = end - safeClipDuration;
      if (start < Duration.zero) {
        start = Duration.zero;
      }
    }

    return Segment(start: start, end: end, score: segment.score);
  }

  Duration _viralClipDuration(Duration sourceDuration) {
    if (sourceDuration <= Duration.zero) {
      return const Duration(seconds: 1);
    }

    final oneThirdMs = sourceDuration.inMilliseconds ~/ 3;
    final cappedMs = oneThirdMs > 90000 ? 90000 : oneThirdMs;
    final safeMs = cappedMs < 1000 ? 1000 : cappedMs;
    return Duration(milliseconds: safeMs);
  }

  bool _segmentsConflict(Segment a, Segment b, Duration minGap) {
    final overlap = a.start < b.end && b.start < a.end;
    if (overlap) {
      return true;
    }

    if (a.end <= b.start) {
      return b.start - a.end < minGap;
    }
    return a.start - b.end < minGap;
  }

  Future<List<String>> _buildViralClipOutputs({
    required List<String> clipPaths,
    required Directory outputDir,
    required double exportSpeed,
  }) async {
    final outputs = <String>[];

    for (var i = 0; i < clipPaths.length && i < 3; i++) {
      final outputPath = p.join(outputDir.path, 'viral_clip_${i + 1}.mp4');
      final normalized = await _ffmpegService.normalizeForPlayback(
        inputPath: clipPaths[i],
        outputPath: outputPath,
        fps: 30,
      );

      final speedAdjusted = await _applySpeedIfNeeded(
        inputPath: normalized,
        outputDir: outputDir,
        exportSpeed: exportSpeed,
      );

      outputs.add(speedAdjusted);
    }

    return outputs;
  }

  Future<String> _applySpeedIfNeeded({
    required String inputPath,
    required Directory outputDir,
    required double exportSpeed,
  }) async {
    if ((exportSpeed - 1.0).abs() < 0.001) {
      return inputPath;
    }

    final outputPath = p.join(
      outputDir.path,
      'speed_${exportSpeed.toStringAsFixed(2).replaceAll('.', '_')}_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );

    return _ffmpegService.applyPlaybackSpeed(
      inputPath: inputPath,
      outputPath: outputPath,
      speed: exportSpeed,
    );
  }

  List<Segment> _sanitizeManualSegments({
    required List<Segment> segments,
    required Duration sourceDuration,
  }) {
    if (segments.isEmpty) {
      return const [];
    }

    final sorted = [...segments]..sort((a, b) => a.start.compareTo(b.start));
    final sanitized = <Segment>[];

    for (final segment in sorted) {
      var start = segment.start;
      var end = segment.end;

      if (start < Duration.zero) {
        start = Duration.zero;
      }
      if (end > sourceDuration) {
        end = sourceDuration;
      }
      if (end <= start) {
        continue;
      }

      if (sanitized.isNotEmpty) {
        final previous = sanitized.last;
        if (start < previous.end) {
          start = previous.end;
        }
        if (end <= start) {
          continue;
        }
      }

      if (end - start < const Duration(milliseconds: 500)) {
        continue;
      }

      sanitized.add(Segment(start: start, end: end, score: segment.score));
    }

    return sanitized;
  }

  Future<void> _cleanupWorkingDirs({
    required Directory framesDir,
    required Directory audioDir,
    required Directory clipsDir,
  }) async {
    if (framesDir.existsSync()) {
      await framesDir.delete(recursive: true);
    }
    if (audioDir.existsSync()) {
      await audioDir.delete(recursive: true);
    }
    if (clipsDir.existsSync()) {
      await clipsDir.delete(recursive: true);
    }
  }

  Future<List<String>> _cutSegments({
    required String inputPath,
    required List<Segment> segments,
    required Directory clipsDir,
    required DeviceTier deviceTier,
    required RenderMode renderMode,
    required void Function(int done, int total) onProgress,
  }) async {
    final outputs = List<String>.filled(segments.length, '');
    final total = segments.length;

    final concurrency = switch (deviceTier) {
      DeviceTier.slow => 1,
      DeviceTier.mid => 2,
      DeviceTier.fast => 4,
    };

    var cursor = 0;
    var done = 0;

    Future<void> worker() async {
      while (true) {
        final index = cursor;
        if (index >= segments.length) {
          return;
        }
        cursor++;

        final outputPath = p.join(
          clipsDir.path,
          'clip_${index.toString().padLeft(3, '0')}.mp4',
        );
        outputs[index] = await _ffmpegService.cutClip(
          inputPath: inputPath,
          segment: segments[index],
          outputPath: outputPath,
          renderMode: renderMode,
        );

        final outputFile = File(outputs[index]);
        if (!await outputFile.exists()) {
          throw StateError(
            'Cut clip was not created (index=$index): ${outputs[index]}',
          );
        }
        if (await outputFile.length() <= 0) {
          throw StateError(
            'Cut clip is empty (index=$index): ${outputs[index]}',
          );
        }

        done++;
        onProgress(done, total);
      }
    }

    await Future.wait(List.generate(concurrency, (_) => worker()));

    return outputs;
  }

  Future<String> _renderByMode({
    required List<String> clipPaths,
    required String outputPath,
    required DeviceTier deviceTier,
    required RenderMode renderMode,
  }) async {
    if (renderMode == RenderMode.fast) {
      return _renderFast(clipPaths: clipPaths, outputPath: outputPath);
    }

    try {
      return await _ffmpegService.joinClipsWithTransition(
        clipPaths: clipPaths,
        outputPath: outputPath,
        deviceTier: deviceTier,
        transition: const Duration(milliseconds: 200),
      );
    } catch (error) {
      debugPrint(
        '[ClipzyPipeline] Quality transition failed; falling back to fast mode. Error: $error',
      );
      return _renderFast(clipPaths: clipPaths, outputPath: outputPath);
    }
  }

  Future<String> _renderFast({
    required List<String> clipPaths,
    required String outputPath,
  }) async {
    final tempPath = p.join(
      p.dirname(outputPath),
      'clipzy_fast_concat_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );
    final concatPath = await _ffmpegService.concatClips(
      clipPaths: clipPaths,
      outputPath: tempPath,
    );

    try {
      return await _ffmpegService.normalizeForPlayback(
        inputPath: concatPath,
        outputPath: outputPath,
        fps: 30,
      );
    } finally {
      final tempFile = File(tempPath);
      if (tempFile.existsSync()) {
        await tempFile.delete();
      }
    }
  }

  Future<void> dispose() async {
    await _analyzer.dispose();
  }

  double _analysisFpsFor({
    required Duration sourceDuration,
    required DeviceTier deviceTier,
    required GenerationMode generationMode,
    required RenderMode renderMode,
    required double requestedFps,
  }) {
    var candidate = requestedFps;

    if (sourceDuration.inSeconds >= 300) {
      candidate = 0.8;
    } else if (sourceDuration.inSeconds >= 180) {
      candidate = 1.0;
    } else if (sourceDuration.inSeconds >= 120) {
      candidate = 1.25;
    } else if (sourceDuration.inSeconds >= 90) {
      candidate = 1.5;
    }

    if (generationMode == GenerationMode.viralClips) {
      candidate = candidate > 1.25 ? 1.25 : candidate;
    }

    if (renderMode == RenderMode.fast) {
      candidate -= 0.2;
    }

    if (deviceTier == DeviceTier.slow) {
      candidate -= 0.2;
    }

    if (candidate < 0.7) {
      return 0.7;
    }

    if (candidate > 2.0) {
      return 2.0;
    }

    return candidate;
  }

  String _ffmpegHexColor(int colorValue) {
    final rgb = colorValue & 0x00FFFFFF;
    final hex = rgb.toRadixString(16).padLeft(6, '0');
    return '#$hex';
  }

  String _fontFamilyForPreset(CaptionFontPreset preset) {
    switch (preset) {
      case CaptionFontPreset.fancyBold:
        return 'Bebas Neue';
      case CaptionFontPreset.cleanMinimal:
        return 'Plus Jakarta Sans';
      case CaptionFontPreset.professional:
        return 'Roboto Slab';
      case CaptionFontPreset.handwritten:
        return 'Pacifico';
    }
  }

  int _fontSizeForPreset(CaptionFontPreset preset) {
    switch (preset) {
      case CaptionFontPreset.fancyBold:
        return 56;
      case CaptionFontPreset.cleanMinimal:
        return 44;
      case CaptionFontPreset.professional:
        return 46;
      case CaptionFontPreset.handwritten:
        return 50;
    }
  }
}
