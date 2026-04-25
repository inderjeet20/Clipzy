import 'dart:io';
import 'dart:math' as math;

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/media_information.dart';
import 'package:ffmpeg_kit_flutter_new/media_information_session.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/device_tier.dart';
import '../models/render_mode.dart';
import '../models/segment.dart';
import '../models/video_info.dart';
import 'ffmpeg_commands.dart';

class FfmpegFailure implements Exception {
  const FfmpegFailure({
    required this.command,
    required this.returnCode,
    required this.output,
  });

  final String command;
  final int? returnCode;
  final String output;

  @override
  String toString() {
    return 'FFmpeg command failed (code=$returnCode): $command\n$output';
  }
}

abstract class FfmpegService {
  Future<VideoInfo> probeVideo(String videoPath);
  Future<Duration> probeDuration(String videoPath);
  Future<String> generatePreviewThumbnail({
    required String videoPath,
    required Directory outputDir,
    int width,
    Duration at,
  });
  Future<List<String>> extractFrames({
    required String videoPath,
    required Directory outputDir,
    double fps,
  });
  Future<List<String>> generateTimelineThumbnails({
    required String videoPath,
    required Directory outputDir,
    double fps,
    int width,
  });
  Future<String> extractAudioPcm({
    required String videoPath,
    required Directory outputDir,
    int sampleRate,
  });
  Future<String> cutClip({
    required String inputPath,
    required Segment segment,
    required String outputPath,
    RenderMode renderMode = RenderMode.fast,
  });
  Future<String> concatClips({
    required List<String> clipPaths,
    required String outputPath,
  });
  Future<String> normalizeForPlayback({
    required String inputPath,
    required String outputPath,
    int fps,
  });
  Future<String> applyPlaybackSpeed({
    required String inputPath,
    required String outputPath,
    required double speed,
  });
  Future<String> resizeToAspect({
    required String inputPath,
    required String outputPath,
    required int targetWidth,
    required int targetHeight,
  });
  Future<String> joinClipsWithTransition({
    required List<String> clipPaths,
    required String outputPath,
    required DeviceTier deviceTier,
    Duration transition,
  });
  Future<String> overlayCaption({
    required String inputPath,
    required String outputPath,
    required String text,
    required String fontColorHex,
    required String fontFamily,
    int fontSize,
  });
  Future<DeviceTier> benchmarkDeviceTier({required Directory workingDirectory});
}

class FfmpegKitService implements FfmpegService {
  FfmpegKitService({
    Future<FFmpegSession> Function(String command)? ffmpegExecutor,
    Future<MediaInformationSession> Function(String path)? mediaInfoProbe,
  }) : _ffmpegExecutor = ffmpegExecutor ?? FFmpegKit.execute,
       _mediaInfoProbe = mediaInfoProbe ?? FFprobeKit.getMediaInformation;

  final Future<FFmpegSession> Function(String command) _ffmpegExecutor;
  final Future<MediaInformationSession> Function(String path) _mediaInfoProbe;

  @override
  Future<VideoInfo> probeVideo(String videoPath) async {
    final mediaInfo = await _getMediaInformation(videoPath);
    final duration = _parseDuration(mediaInfo);

    var width = 0;
    var height = 0;
    for (final stream in mediaInfo.getStreams()) {
      if (stream.getType() == 'video') {
        width = stream.getWidth() ?? 0;
        height = stream.getHeight() ?? 0;
        break;
      }
    }

    final file = File(videoPath);
    final fileSize = await file.length();

    return VideoInfo(
      path: videoPath,
      duration: duration,
      width: width,
      height: height,
      fileSizeBytes: fileSize,
    );
  }

  @override
  Future<Duration> probeDuration(String videoPath) async {
    final mediaInfo = await _getMediaInformation(videoPath);
    return _parseDuration(mediaInfo);
  }

  @override
  Future<String> generatePreviewThumbnail({
    required String videoPath,
    required Directory outputDir,
    int width = 320,
    Duration at = const Duration(milliseconds: 500),
  }) async {
    await outputDir.create(recursive: true);

    final safeWidth = width < 120 ? 120 : width;
    final outputPath = p.join(
      outputDir.path,
      'preview_${videoPath.hashCode.abs()}_$safeWidth.jpg',
    );

    final command = FfmpegCommands.previewThumbnail(
      inputPath: videoPath,
      outputPath: outputPath,
      width: safeWidth,
      seek: at,
    );

    await _run(command);

    final output = File(outputPath);
    if (!output.existsSync() || output.lengthSync() == 0) {
      throw const FfmpegFailure(
        command: 'generatePreviewThumbnail',
        returnCode: -1,
        output: 'Preview thumbnail generation produced no file.',
      );
    }

    return outputPath;
  }

  @override
  Future<List<String>> extractFrames({
    required String videoPath,
    required Directory outputDir,
    double fps = 2.0,
  }) async {
    await outputDir.create(recursive: true);
    final framePattern = p.join(outputDir.path, 'frame_%06d.jpg');

    final command =
        '-y -i "${_escape(videoPath)}" -vf fps=$fps "${_escape(framePattern)}"';
    await _run(command);

    final frames =
        outputDir
            .listSync()
            .whereType<File>()
            .where((file) => p.extension(file.path).toLowerCase() == '.jpg')
            .map((file) => file.path)
            .toList(growable: false)
          ..sort();

    if (frames.isEmpty) {
      throw const FfmpegFailure(
        command: 'extractFrames',
        returnCode: -1,
        output: 'Frame extraction completed with no frame files produced.',
      );
    }

    return frames;
  }

  @override
  Future<List<String>> generateTimelineThumbnails({
    required String videoPath,
    required Directory outputDir,
    double fps = 1.0,
    int width = 180,
  }) async {
    await outputDir.create(recursive: true);
    final framePattern = p.join(outputDir.path, 'thumb_%06d.jpg');

    final command = FfmpegCommands.timelineThumbnails(
      inputPath: videoPath,
      outputPattern: framePattern,
      fps: fps,
      width: width,
    );

    await _run(command);

    final thumbs =
        outputDir
            .listSync()
            .whereType<File>()
            .where((file) => p.extension(file.path).toLowerCase() == '.jpg')
            .map((file) => file.path)
            .toList(growable: false)
          ..sort();

    if (thumbs.isEmpty) {
      throw const FfmpegFailure(
        command: 'generateTimelineThumbnails',
        returnCode: -1,
        output: 'Timeline thumbnail extraction produced no files.',
      );
    }

    return thumbs;
  }

  @override
  Future<String> extractAudioPcm({
    required String videoPath,
    required Directory outputDir,
    int sampleRate = 8000,
  }) async {
    await outputDir.create(recursive: true);
    final outputPath = p.join(outputDir.path, 'audio_mono.pcm');
    final command =
        '-y -i "${_escape(videoPath)}" -vn -ac 1 -ar $sampleRate -f s16le "${_escape(outputPath)}"';

    await _run(command);
    return outputPath;
  }

  @override
  Future<String> cutClip({
    required String inputPath,
    required Segment segment,
    required String outputPath,
    RenderMode renderMode = RenderMode.fast,
  }) async {
    await _assertFileExists(inputPath, context: 'cutClip input');
    await Directory(p.dirname(outputPath)).create(recursive: true);

    if (segment.duration <= const Duration(milliseconds: 120)) {
      throw FfmpegFailure(
        command: 'cutClip',
        returnCode: -1,
        output:
            'Segment duration is too short (${segment.duration.inMilliseconds}ms).',
      );
    }

    _log(
      'cutClip mode=${renderMode.name} start=${FfmpegCommands.formatTimestamp(segment.start)} '
      'duration=${FfmpegCommands.formatTimestamp(segment.duration)} output=$outputPath',
    );

    if (renderMode == RenderMode.fast) {
      final command = FfmpegCommands.cutStreamCopy(
        inputPath: inputPath,
        segment: segment,
        outputPath: outputPath,
      );

      var streamCopyWorked = false;
      try {
        await _run(command);
        streamCopyWorked = true;
      } on FfmpegFailure {
        streamCopyWorked = false;
      }

      if (!streamCopyWorked || !await _hasUsableOutput(outputPath)) {
        final adjustedSegment = _segmentWithFastPreroll(segment);
        final fallbackCommand = FfmpegCommands.cutLightReencode(
          inputPath: inputPath,
          segment: adjustedSegment,
          outputPath: outputPath,
        );
        _log('Fast cut fallback to light re-encode for output=$outputPath');
        await _run(fallbackCommand);
      }
    } else {
      final command = FfmpegCommands.cutLightReencode(
        inputPath: inputPath,
        segment: segment,
        outputPath: outputPath,
      );
      await _run(command);
    }

    await _assertOutputUsable(outputPath, context: 'cutClip output');
    _log('cutClip output ready: $outputPath');
    return outputPath;
  }

  @override
  Future<String> concatClips({
    required List<String> clipPaths,
    required String outputPath,
  }) async {
    if (clipPaths.isEmpty) {
      throw const FfmpegFailure(
        command: 'concatClips',
        returnCode: -1,
        output: 'No clip paths were supplied.',
      );
    }

    await Directory(p.dirname(outputPath)).create(recursive: true);

    for (var i = 0; i < clipPaths.length; i++) {
      await _assertOutputUsable(
        clipPaths[i],
        context: 'concat input clip index $i',
      );
    }

    if (clipPaths.length == 1) {
      final source = File(clipPaths.first);
      await source.copy(outputPath);
      await _assertOutputUsable(
        outputPath,
        context: 'concat single copy output',
      );
      return outputPath;
    }

    final concatListPath = p.join(
      p.dirname(outputPath),
      'concat_${DateTime.now().microsecondsSinceEpoch}.txt',
    );

    final listFile = File(concatListPath);
    try {
      final content = StringBuffer();
      for (final clip in clipPaths) {
        final normalized = _normalizeConcatPath(clip).replaceAll("'", r"'\\''");
        content.writeln("file '$normalized'");
      }
      await listFile.writeAsString(content.toString());

      final command = FfmpegCommands.concatDemuxer(
        concatFilePath: concatListPath,
        outputPath: outputPath,
      );
      _log('concatClips clipCount=${clipPaths.length} output=$outputPath');
      await _run(command);
    } finally {
      if (listFile.existsSync()) {
        await listFile.delete();
      }
    }

    await _assertOutputUsable(outputPath, context: 'concat output');
    _log('concatClips output ready: $outputPath');

    return outputPath;
  }

  @override
  Future<String> normalizeForPlayback({
    required String inputPath,
    required String outputPath,
    int fps = 30,
  }) async {
    await _assertOutputUsable(inputPath, context: 'normalize input');
    await Directory(p.dirname(outputPath)).create(recursive: true);

    final command = FfmpegCommands.normalizePlayback(
      inputPath: inputPath,
      outputPath: outputPath,
      fps: fps,
    );

    _log('normalizeForPlayback fps=$fps output=$outputPath');
    await _run(command);
    await _assertOutputUsable(outputPath, context: 'normalize output');
    _log('normalizeForPlayback output ready: $outputPath');
    return outputPath;
  }

  @override
  Future<String> applyPlaybackSpeed({
    required String inputPath,
    required String outputPath,
    required double speed,
  }) async {
    if ((speed - 1.0).abs() < 0.001) {
      await Directory(p.dirname(outputPath)).create(recursive: true);
      await File(inputPath).copy(outputPath);
      await _assertOutputUsable(outputPath, context: 'speed copy output');
      return outputPath;
    }

    await _assertOutputUsable(inputPath, context: 'speed input');
    await Directory(p.dirname(outputPath)).create(recursive: true);

    final command = FfmpegCommands.applyPlaybackSpeed(
      inputPath: inputPath,
      outputPath: outputPath,
      speed: speed,
    );

    _log(
      'applyPlaybackSpeed speed=${speed.toStringAsFixed(2)} output=$outputPath',
    );
    await _run(command);
    await _assertOutputUsable(outputPath, context: 'speed output');
    return outputPath;
  }

  @override
  Future<String> resizeToAspect({
    required String inputPath,
    required String outputPath,
    required int targetWidth,
    required int targetHeight,
  }) async {
    await _assertOutputUsable(inputPath, context: 'resize input');
    await Directory(p.dirname(outputPath)).create(recursive: true);

    final command = FfmpegCommands.resizeToAspect(
      inputPath: inputPath,
      outputPath: outputPath,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );

    _log('resizeToAspect ${targetWidth}x$targetHeight output=$outputPath');
    await _run(command);
    await _assertOutputUsable(outputPath, context: 'resize output');
    return outputPath;
  }

  @override
  Future<String> joinClipsWithTransition({
    required List<String> clipPaths,
    required String outputPath,
    required DeviceTier deviceTier,
    Duration transition = const Duration(milliseconds: 200),
  }) async {
    if (clipPaths.isEmpty) {
      throw const FfmpegFailure(
        command: 'joinClipsWithTransition',
        returnCode: -1,
        output: 'No clip paths were supplied.',
      );
    }

    await Directory(p.dirname(outputPath)).create(recursive: true);

    final verifiedClipPaths = <String>[];
    for (var i = 0; i < clipPaths.length; i++) {
      await _assertOutputUsable(
        clipPaths[i],
        context: 'join input clip index $i',
      );
      verifiedClipPaths.add(clipPaths[i]);
    }

    _log(
      'joinClipsWithTransition clipCount=${verifiedClipPaths.length} '
      'transitionMs=${transition.inMilliseconds} deviceTier=${deviceTier.name}',
    );

    if (verifiedClipPaths.length == 1) {
      return normalizeForPlayback(
        inputPath: verifiedClipPaths.first,
        outputPath: outputPath,
        fps: 30,
      );
    }

    final allHaveAudio = await _allHaveAudioStreams(verifiedClipPaths);

    final workDir = await Directory.systemTemp.createTemp('clipzy_xfade_');
    try {
      var currentPath = verifiedClipPaths.first;
      var currentDuration = await probeDuration(currentPath);

      for (var i = 1; i < verifiedClipPaths.length; i++) {
        final nextPath = verifiedClipPaths[i];
        final nextDuration = await probeDuration(nextPath);
        final isLast = i == verifiedClipPaths.length - 1;
        final joinedPath = isLast
            ? outputPath
            : p.join(workDir.path, 'joined_$i.mp4');

        final effectiveTransition = _safeTransitionDuration(
          requested: transition,
          clipA: currentDuration,
          clipB: nextDuration,
        );

        final command = FfmpegCommands.transitionXfade(
          clipAPath: currentPath,
          clipBPath: nextPath,
          clipADuration: currentDuration,
          transition: effectiveTransition,
          outputPath: joinedPath,
          transitionType: 'fade',
          videoEncoder: 'libx264',
          preset: 'veryfast',
          fps: 30,
          fpsMode: 'cfr',
          includeAudio: allHaveAudio,
        );

        await _run(command);

        if (currentPath != verifiedClipPaths.first &&
            currentPath != outputPath) {
          final stale = File(currentPath);
          if (stale.existsSync()) {
            await stale.delete();
          }
        }

        currentDuration = currentDuration + nextDuration - effectiveTransition;
        if (currentDuration <= Duration.zero) {
          currentDuration = nextDuration > Duration.zero
              ? nextDuration
              : const Duration(milliseconds: 250);
        }
        currentPath = joinedPath;
      }

      await _assertOutputUsable(outputPath, context: 'transition join output');
      _log('joinClipsWithTransition output ready: $outputPath');
      return outputPath;
    } finally {
      if (workDir.existsSync()) {
        await workDir.delete(recursive: true);
      }
    }
  }

  @override
  Future<String> overlayCaption({
    required String inputPath,
    required String outputPath,
    required String text,
    required String fontColorHex,
    required String fontFamily,
    int fontSize = 46,
  }) async {
    await _assertOutputUsable(inputPath, context: 'caption input');
    await Directory(p.dirname(outputPath)).create(recursive: true);

    if (text.trim().isEmpty) {
      await File(inputPath).copy(outputPath);
      await _assertOutputUsable(outputPath, context: 'caption copy output');
      return outputPath;
    }

    final command = FfmpegCommands.overlayCaption(
      inputPath: inputPath,
      outputPath: outputPath,
      text: text,
      fontColorHex: fontColorHex,
      fontFamily: fontFamily,
      fontSize: fontSize,
    );

    await _run(command);
    await _assertOutputUsable(outputPath, context: 'caption output');
    return outputPath;
  }

  @override
  Future<DeviceTier> benchmarkDeviceTier({
    required Directory workingDirectory,
  }) async {
    if (!workingDirectory.existsSync()) {
      await workingDirectory.create(recursive: true);
    }

    final stopwatch = Stopwatch()..start();
    try {
      // A tiny synthetic transform provides a stable runtime signal for tiering.
      const command =
          '-y -f lavfi -i testsrc=size=320x180:rate=30 -t 1 -vf scale=160:90 -f null -';
      await _run(command);
    } catch (_) {
      return DeviceTier.mid;
    } finally {
      stopwatch.stop();
    }

    return DeviceTierRule.fromBenchmarkMs(stopwatch.elapsedMilliseconds);
  }

  Future<MediaInformation> _getMediaInformation(String videoPath) async {
    final session = await _mediaInfoProbe(videoPath);
    final mediaInfo = session.getMediaInformation();
    if (mediaInfo == null) {
      throw const FfmpegFailure(
        command: 'ffprobe',
        returnCode: -1,
        output: 'Media information probe returned null.',
      );
    }
    return mediaInfo;
  }

  Duration _parseDuration(MediaInformation mediaInfo) {
    final seconds = double.tryParse(mediaInfo.getDuration() ?? '0') ?? 0;
    if (seconds <= 0) {
      return Duration.zero;
    }
    return Duration(milliseconds: (seconds * 1000).round());
  }

  Future<void> _run(String command) async {
    _log('ffmpeg command: $command');
    final session = await _ffmpegExecutor(command);
    final returnCode = await session.getReturnCode();

    if (ReturnCode.isSuccess(returnCode)) {
      _log('ffmpeg command succeeded');
      return;
    }

    final output =
        await session.getAllLogsAsString() ??
        await session.getFailStackTrace() ??
        'No log output captured.';
    throw FfmpegFailure(
      command: command,
      returnCode: returnCode?.getValue(),
      output: output,
    );
  }

  String _escape(String path) {
    return path.replaceAll('"', '\\"');
  }

  String _normalizeConcatPath(String path) {
    final absolute = File(path).absolute.path;
    return p.normalize(absolute).replaceAll('\\', '/');
  }

  Future<void> _assertFileExists(String path, {required String context}) async {
    final file = File(path);
    if (!await file.exists()) {
      throw FfmpegFailure(
        command: context,
        returnCode: -1,
        output: 'Missing file: $path',
      );
    }
  }

  Future<bool> _hasUsableOutput(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return false;
    }

    final length = await file.length();
    return length > 0;
  }

  Future<void> _assertOutputUsable(
    String path, {
    required String context,
  }) async {
    if (!await _hasUsableOutput(path)) {
      throw FfmpegFailure(
        command: context,
        returnCode: -1,
        output: 'Output is missing or empty: $path',
      );
    }
  }

  Future<bool> _allHaveAudioStreams(List<String> clipPaths) async {
    for (final path in clipPaths) {
      final mediaInfo = await _getMediaInformation(path);
      final hasAudio = mediaInfo.getStreams().any(
        (s) => s.getType() == 'audio',
      );
      if (!hasAudio) {
        return false;
      }
    }
    return true;
  }

  Segment _segmentWithFastPreroll(Segment segment) {
    const preRoll = Duration(milliseconds: 200);
    final effectivePreRoll = segment.start < preRoll ? segment.start : preRoll;
    return Segment(
      start: segment.start - effectivePreRoll,
      end: segment.end,
      score: segment.score,
    );
  }

  Duration _safeTransitionDuration({
    required Duration requested,
    required Duration clipA,
    required Duration clipB,
  }) {
    final maxA = math.max(60, clipA.inMilliseconds - 40);
    final maxB = math.max(60, clipB.inMilliseconds - 40);
    final upperBoundMs = math.min(maxA, maxB);
    final requestedMs = requested.inMilliseconds;
    final safeMs = requestedMs > upperBoundMs ? upperBoundMs : requestedMs;
    return Duration(milliseconds: safeMs);
  }

  void _log(String message) {
    debugPrint('[ClipzyFFmpeg] $message');
  }
}
