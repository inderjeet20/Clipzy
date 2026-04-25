import 'dart:io';

import 'package:clipzy_short_videos_converter/core/device_tier.dart';
import 'package:clipzy_short_videos_converter/engine/analyzer_isolate.dart';
import 'package:clipzy_short_videos_converter/engine/processing_pipeline.dart';
import 'package:clipzy_short_videos_converter/ffmpeg/ffmpeg_service.dart';
import 'package:clipzy_short_videos_converter/models/frame_score.dart';
import 'package:clipzy_short_videos_converter/models/generation_mode.dart';
import 'package:clipzy_short_videos_converter/models/processing_state.dart';
import 'package:clipzy_short_videos_converter/models/render_mode.dart';
import 'package:clipzy_short_videos_converter/models/segment.dart';
import 'package:clipzy_short_videos_converter/models/video_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Processing pipeline completes vertical slice with mock dependencies',
    () async {
      final ffmpeg = _FakeFfmpegService();
      final analyzer = _FakeAnalyzerEngine();
      final pipeline = ProcessingPipeline(
        ffmpegService: ffmpeg,
        analyzer: analyzer,
      );

      final updates = <PipelineUpdate>[];
      await for (final update in pipeline.run(
        video: const VideoInfo(
          path: '/tmp/input.mp4',
          duration: Duration(seconds: 120),
          width: 1280,
          height: 720,
          fileSizeBytes: 42,
        ),
        targetDuration: const Duration(seconds: 40),
      )) {
        updates.add(update);
      }

      expect(updates, isNotEmpty);
      expect(updates.any((u) => u.stage == ProcessingStage.analyzing), isTrue);
      expect(updates.any((u) => u.stage == ProcessingStage.selecting), isTrue);
      expect(updates.any((u) => u.stage == ProcessingStage.processing), isTrue);

      final last = updates.last;
      expect(last.stage, ProcessingStage.done);
      expect(last.outputVideoPath, isNotNull);
      expect(ffmpeg.cutCalls, greaterThan(0));
      expect(ffmpeg.concatCalls, 1);
      expect(ffmpeg.normalizeCalls, 1);
      expect(ffmpeg.joinCalls, 0);

      await pipeline.dispose();
    },
  );

  test(
    'Processing pipeline falls back to fast output when quality transition fails',
    () async {
      final ffmpeg = _FakeFfmpegService(failTransitionJoin: true);
      final analyzer = _FakeAnalyzerEngine();
      final pipeline = ProcessingPipeline(
        ffmpegService: ffmpeg,
        analyzer: analyzer,
      );

      final updates = <PipelineUpdate>[];
      await for (final update in pipeline.run(
        video: const VideoInfo(
          path: '/tmp/input.mp4',
          duration: Duration(seconds: 120),
          width: 1280,
          height: 720,
          fileSizeBytes: 42,
        ),
        targetDuration: const Duration(seconds: 40),
        renderMode: RenderMode.quality,
      )) {
        updates.add(update);
      }

      final last = updates.last;
      expect(last.stage, ProcessingStage.done);
      expect(ffmpeg.joinCalls, 1);
      expect(ffmpeg.concatCalls, 1);
      expect(ffmpeg.normalizeCalls, 1);

      await pipeline.dispose();
    },
  );

  test(
    'Processing pipeline builds three continuous viral clips without join stage',
    () async {
      final ffmpeg = _FakeFfmpegService();
      final analyzer = _FakeAnalyzerEngine();
      final pipeline = ProcessingPipeline(
        ffmpegService: ffmpeg,
        analyzer: analyzer,
      );

      final updates = <PipelineUpdate>[];
      await for (final update in pipeline.run(
        video: const VideoInfo(
          path: '/tmp/input.mp4',
          duration: Duration(seconds: 120),
          width: 1280,
          height: 720,
          fileSizeBytes: 42,
        ),
        targetDuration: const Duration(seconds: 40),
        generationMode: GenerationMode.viralClips,
      )) {
        updates.add(update);
      }

      final last = updates.last;
      expect(last.stage, ProcessingStage.done);
      expect(last.outputVideoPaths, isNotNull);
      expect(last.outputVideoPaths, hasLength(3));
      expect(last.selectedSegments, isNotNull);
      expect(last.selectedSegments, hasLength(3));
      expect(
        last.selectedSegments!.every(
          (segment) => segment.duration == const Duration(seconds: 40),
        ),
        isTrue,
      );
      expect(ffmpeg.cutCalls, 3);
      expect(ffmpeg.joinCalls, 0);
      expect(ffmpeg.concatCalls, 0);
      expect(ffmpeg.normalizeCalls, 3);

      await pipeline.dispose();
    },
  );
}

class _FakeAnalyzerEngine implements AnalyzerEngine {
  @override
  Stream<AnalyzerUpdate> analyze(AnalyzerRequest request) async* {
    yield const AnalyzerUpdate(progress: 0.3, message: 'mock progress');

    yield AnalyzerUpdate(
      progress: 1.0,
      message: 'mock complete',
      result: AnalyzerResult(
        frameScores: List<FrameScore>.generate(
          20,
          (index) => FrameScore(
            timestamp: Duration(milliseconds: index * 500),
            sceneChange: 0.2,
            audioEnergy: index.isEven ? 0.8 : 0.3,
            motion: 0.4,
            saliency: index.isEven ? 0.55 : 0.25,
            facePresence: 0.0,
            combined: index.isEven ? 0.82 : 0.31,
          ),
        ),
        segments: const [
          Segment(
            start: Duration(seconds: 2),
            end: Duration(seconds: 8),
            score: 0.91,
          ),
          Segment(
            start: Duration(seconds: 12),
            end: Duration(seconds: 19),
            score: 0.89,
          ),
          Segment(
            start: Duration(seconds: 24),
            end: Duration(seconds: 31),
            score: 0.83,
          ),
        ],
      ),
    );
  }

  @override
  Future<void> dispose() async {}
}

class _FakeFfmpegService implements FfmpegService {
  _FakeFfmpegService({this.failTransitionJoin = false});

  final bool failTransitionJoin;
  int cutCalls = 0;
  int joinCalls = 0;
  int concatCalls = 0;
  int normalizeCalls = 0;

  @override
  Future<DeviceTier> benchmarkDeviceTier({
    required Directory workingDirectory,
  }) async {
    return DeviceTier.mid;
  }

  @override
  Future<String> concatClips({
    required List<String> clipPaths,
    required String outputPath,
  }) async {
    concatCalls++;
    final file = File(outputPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(const [1, 2, 3, 4]);
    return outputPath;
  }

  @override
  Future<String> cutClip({
    required String inputPath,
    required Segment segment,
    required String outputPath,
    RenderMode renderMode = RenderMode.fast,
  }) async {
    cutCalls++;
    final file = File(outputPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(const [1, 2, 3, 4]);
    return outputPath;
  }

  @override
  Future<String> extractAudioPcm({
    required String videoPath,
    required Directory outputDir,
    int sampleRate = 8000,
  }) async {
    return '${outputDir.path}/audio.pcm';
  }

  @override
  Future<List<String>> extractFrames({
    required String videoPath,
    required Directory outputDir,
    double fps = 2.0,
  }) async {
    return List<String>.generate(
      16,
      (index) => '${outputDir.path}/frame_$index.jpg',
    );
  }

  @override
  Future<String> generatePreviewThumbnail({
    required String videoPath,
    required Directory outputDir,
    int width = 320,
    Duration at = const Duration(milliseconds: 500),
  }) async {
    final file = File('${outputDir.path}/preview.jpg');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(const [1, 2, 3, 4]);
    return file.path;
  }

  @override
  Future<List<String>> generateTimelineThumbnails({
    required String videoPath,
    required Directory outputDir,
    double fps = 1.0,
    int width = 180,
  }) async {
    return List<String>.generate(
      10,
      (index) => '${outputDir.path}/thumb_$index.jpg',
    );
  }

  @override
  Future<String> joinClipsWithTransition({
    required List<String> clipPaths,
    required String outputPath,
    required DeviceTier deviceTier,
    Duration transition = const Duration(milliseconds: 200),
  }) async {
    joinCalls++;
    if (failTransitionJoin) {
      throw const FfmpegFailure(
        command: 'joinClipsWithTransition',
        returnCode: -1,
        output: 'forced transition failure',
      );
    }
    final file = File(outputPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(const [1, 2, 3, 4]);
    return outputPath;
  }

  @override
  Future<String> normalizeForPlayback({
    required String inputPath,
    required String outputPath,
    int fps = 30,
  }) async {
    normalizeCalls++;
    final file = File(outputPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(const [1, 2, 3, 4]);
    return outputPath;
  }

  @override
  Future<String> applyPlaybackSpeed({
    required String inputPath,
    required String outputPath,
    required double speed,
  }) async {
    final file = File(outputPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(const [1, 2, 3, 4]);
    return outputPath;
  }

  @override
  Future<String> resizeToAspect({
    required String inputPath,
    required String outputPath,
    required int targetWidth,
    required int targetHeight,
  }) async {
    final file = File(outputPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(const [1, 2, 3, 4]);
    return outputPath;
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
    final file = File(outputPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(const [1, 2, 3, 4]);
    return outputPath;
  }

  @override
  Future<Duration> probeDuration(String videoPath) async {
    return const Duration(seconds: 120);
  }

  @override
  Future<VideoInfo> probeVideo(String videoPath) async {
    return VideoInfo(
      path: videoPath,
      duration: const Duration(seconds: 120),
      width: 1280,
      height: 720,
      fileSizeBytes: 10,
    );
  }
}
