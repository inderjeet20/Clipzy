import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/frame_score.dart';
import '../models/segment.dart';
import '../models/style_mode.dart';

class AnalyzerRequest {
  const AnalyzerRequest({
    required this.framePaths,
    required this.audioPcmPath,
    required this.sourceDuration,
    this.fps = 2.0,
    this.enableFaceSignal = false,
    this.styleMode = StyleMode.fast,
  });

  final List<String> framePaths;
  final String audioPcmPath;
  final Duration sourceDuration;
  final double fps;
  final bool enableFaceSignal;
  final StyleMode styleMode;

  Map<String, Object> toMessage(int requestId, SendPort responsePort) {
    return {
      'type': 'analyze',
      'requestId': requestId,
      'framePaths': framePaths,
      'audioPcmPath': audioPcmPath,
      'sourceDurationMs': sourceDuration.inMilliseconds,
      'fps': fps,
      'enableFaceSignal': enableFaceSignal,
      'styleModeIndex': styleMode.index,
      'responsePort': responsePort,
    };
  }
}

class AnalyzerResult {
  const AnalyzerResult({required this.frameScores, required this.segments});

  final List<FrameScore> frameScores;
  final List<Segment> segments;
}

class AnalyzerUpdate {
  const AnalyzerUpdate({
    required this.progress,
    required this.message,
    this.result,
    this.error,
  });

  final double progress;
  final String message;
  final AnalyzerResult? result;
  final Object? error;

  bool get isDone => result != null;
  bool get hasError => error != null;
}

abstract class AnalyzerEngine {
  Stream<AnalyzerUpdate> analyze(AnalyzerRequest request);
  Future<void> dispose();
}

class AnalyzerIsolateEngine implements AnalyzerEngine {
  Isolate? _isolate;
  SendPort? _commandPort;
  int _requestId = 0;

  Future<void> _ensureStarted() async {
    if (_commandPort != null) {
      return;
    }

    final readyPort = ReceivePort();
    _isolate = await Isolate.spawn<SendPort>(_entryPoint, readyPort.sendPort);
    _commandPort = await readyPort.first as SendPort;
    readyPort.close();
  }

  @override
  Stream<AnalyzerUpdate> analyze(AnalyzerRequest request) async* {
    await _ensureStarted();

    final responsePort = ReceivePort();
    final requestId = _requestId++;
    _commandPort!.send(request.toMessage(requestId, responsePort.sendPort));

    try {
      await for (final message in responsePort) {
        if (message is! Map) {
          continue;
        }

        final type = message['type'];
        final messageRequestId = message['requestId'];
        if (messageRequestId != requestId) {
          continue;
        }

        if (type == 'progress') {
          yield AnalyzerUpdate(
            progress: (message['progress'] as num).toDouble(),
            message: message['message'] as String,
          );
          continue;
        }

        if (type == 'error') {
          yield AnalyzerUpdate(
            progress: (message['progress'] as num?)?.toDouble() ?? 0,
            message: message['message'] as String? ?? 'Analyzer failed',
            error: message['error'],
          );
          break;
        }

        if (type == 'result') {
          final frameMaps = (message['frameScores'] as List<Object?>)
              .map((raw) => Map<String, Object?>.from(raw! as Map))
              .toList(growable: false);
          final segmentMaps = (message['segments'] as List<Object?>)
              .map((raw) => Map<String, Object?>.from(raw! as Map))
              .toList(growable: false);

          final frameScores = frameMaps
              .map((item) => FrameScore.fromMap(item))
              .toList(growable: false);
          final segments = segmentMaps
              .map(_segmentFromMap)
              .toList(growable: false);

          yield AnalyzerUpdate(
            progress: 1.0,
            message: 'Analysis complete',
            result: AnalyzerResult(
              frameScores: frameScores,
              segments: segments,
            ),
          );
          break;
        }
      }
    } finally {
      responsePort.close();
    }
  }

  @override
  Future<void> dispose() async {
    _commandPort?.send(const {'type': 'shutdown'});
    _commandPort = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
  }

  static void _entryPoint(SendPort rootSendPort) {
    final commandPort = ReceivePort();
    rootSendPort.send(commandPort.sendPort);

    commandPort.listen((dynamic message) async {
      if (message is! Map) {
        return;
      }

      final type = message['type'];
      if (type == 'shutdown') {
        commandPort.close();
        return;
      }

      if (type != 'analyze') {
        return;
      }

      final responsePort = message['responsePort'] as SendPort;
      final requestId = message['requestId'] as int;

      void sendProgress(double progress, String status) {
        responsePort.send({
          'type': 'progress',
          'requestId': requestId,
          'progress': progress.clamp(0.0, 1.0),
          'message': status,
        });
      }

      try {
        final framePaths =
            (message['framePaths'] as List<Object?>).cast<String>().toList(
              growable: false,
            )..sort();
        final audioPcmPath = message['audioPcmPath'] as String;
        final sourceDurationMs = message['sourceDurationMs'] as int;
        final fps = (message['fps'] as num).toDouble();
        final styleModeIndex = (message['styleModeIndex'] as num?)?.toInt();
        final styleMode =
            styleModeIndex != null &&
                styleModeIndex >= 0 &&
                styleModeIndex < StyleMode.values.length
            ? StyleMode.values[styleModeIndex]
            : StyleMode.fast;

        if (framePaths.isEmpty) {
          throw StateError('No extracted frames were found for analysis.');
        }

        sendProgress(0.08, 'Loading audio timeline');
        final audioEnergy = _computeAudioEnergy(
          audioPcmPath: audioPcmPath,
          sampleRate: 8000,
          fps: fps,
          expectedBuckets: framePaths.length,
        );

        sendProgress(0.16, 'Computing visual signals');
        final sceneSignal = <double>[];
        final motionSignal = <double>[];
        final saliencySignal = <double>[];

        _FrameDigest? previous;
        for (var i = 0; i < framePaths.length; i++) {
          final digest = _decodeFrame(framePaths[i]);
          if (digest == null) {
            sceneSignal.add(0.0);
            motionSignal.add(0.0);
            saliencySignal.add(0.0);
            continue;
          }

          saliencySignal.add(_computeSaliency(digest));
          if (previous == null) {
            sceneSignal.add(0.0);
            motionSignal.add(0.0);
          } else {
            sceneSignal.add(_computeSceneChange(previous, digest));
            motionSignal.add(_computeMotion(previous, digest));
          }
          previous = digest;

          if (i % 6 == 0 || i == framePaths.length - 1) {
            final ratio = (i + 1) / framePaths.length;
            sendProgress(
              0.16 + ratio * 0.54,
              'Scoring frames ${(ratio * 100).round()}%',
            );
          }
        }

        final activeWeights = _resolveWeights(
          includeFaceSignal: false,
          styleMode: styleMode,
        );
        final effectiveSaliency = List<double>.generate(framePaths.length, (i) {
          final raw = i < saliencySignal.length ? saliencySignal[i] : 0.0;
          final scene = i < sceneSignal.length ? sceneSignal[i] : 0.0;
          final motion = i < motionSignal.length ? motionSignal[i] : 0.0;
          final visualActivity = ((scene + motion) * 0.5).clamp(0.0, 1.0);
          final fallback = visualActivity <= 0
              ? 0.0
              : (0.02 + visualActivity * 0.45).clamp(0.0, 1.0);

          // Edge density is primary saliency. This fallback keeps the signal
          // informative on very smooth/low-contrast content.
          return math.max(raw, fallback);
        });

        final combined = <double>[];
        final faceSignal = List<double>.filled(framePaths.length, 0.0);
        for (var i = 0; i < framePaths.length; i++) {
          final scene = i < sceneSignal.length ? sceneSignal[i] : 0.0;
          final motion = i < motionSignal.length ? motionSignal[i] : 0.0;
          final saliency = i < effectiveSaliency.length
              ? effectiveSaliency[i]
              : 0.0;
          final audio = i < audioEnergy.length
              ? audioEnergy[i]
              : (audioEnergy.isNotEmpty ? audioEnergy.last : 0.0);

          final total =
              scene * activeWeights.scene +
              audio * activeWeights.audio +
              motion * activeWeights.motion +
              saliency * activeWeights.saliency +
              faceSignal[i] * activeWeights.face;
          combined.add(total.clamp(0.0, 1.0));
        }

        sendProgress(0.74, 'Smoothing score timeline');
        final smoothedCombined = _smoothSignal(
          combined,
          radius: math.max(
            1,
            (fps * (0.75 * styleMode.smoothingFactor)).round(),
          ),
        );
        final smoothedSaliency = _smoothSignal(
          effectiveSaliency,
          radius: math.max(
            1,
            (fps * (0.5 * styleMode.smoothingFactor)).round(),
          ),
        );

        final frameScores = <FrameScore>[];
        for (var i = 0; i < smoothedCombined.length; i++) {
          final timestampMs = (1000 * i / fps).round();
          frameScores.add(
            FrameScore(
              timestamp: Duration(milliseconds: timestampMs),
              sceneChange: i < sceneSignal.length ? sceneSignal[i] : 0.0,
              audioEnergy: i < audioEnergy.length
                  ? audioEnergy[i]
                  : (audioEnergy.isNotEmpty ? audioEnergy.last : 0.0),
              motion: i < motionSignal.length ? motionSignal[i] : 0.0,
              saliency: i < smoothedSaliency.length
                  ? smoothedSaliency[i]
                  : (smoothedSaliency.isNotEmpty ? smoothedSaliency.last : 0.0),
              facePresence: faceSignal[i],
              combined: smoothedCombined[i],
            ),
          );
        }

        sendProgress(0.88, 'Generating candidate segments');
        final segments = _buildCandidateSegments(
          frameScores: frameScores,
          sourceDurationMs: sourceDurationMs,
          fps: fps,
          styleMode: styleMode,
        );

        sendProgress(0.98, 'Packaging analysis result');
        responsePort.send({
          'type': 'result',
          'requestId': requestId,
          'frameScores': frameScores.map((item) => item.toMap()).toList(),
          'segments': segments.map(_segmentToMap).toList(),
        });
      } catch (error) {
        responsePort.send({
          'type': 'error',
          'requestId': requestId,
          'progress': 1.0,
          'message': 'Analyzer isolate failed',
          'error': error.toString(),
        });
      }
    });
  }

  static List<double> _computeAudioEnergy({
    required String audioPcmPath,
    required int sampleRate,
    required double fps,
    required int expectedBuckets,
  }) {
    final file = File(audioPcmPath);
    if (!file.existsSync()) {
      return List<double>.filled(expectedBuckets, 0.0);
    }

    final bytes = file.readAsBytesSync();
    if (bytes.length < 2) {
      return List<double>.filled(expectedBuckets, 0.0);
    }

    final bytesPerSample = 2;
    final totalSamples = bytes.length ~/ bytesPerSample;
    final samplesPerBucket = math.max(1, (sampleRate / fps).round());
    final bucketCount = math.max(1, (totalSamples / samplesPerBucket).ceil());

    final energies = List<double>.filled(bucketCount, 0.0);
    for (var bucket = 0; bucket < bucketCount; bucket++) {
      final start = bucket * samplesPerBucket;
      final end = math.min(totalSamples, start + samplesPerBucket);
      if (end <= start) {
        continue;
      }

      var sumSquares = 0.0;
      for (var i = start; i < end; i++) {
        final offset = i * 2;
        final lo = bytes[offset];
        final hi = bytes[offset + 1];
        var sample = (hi << 8) | lo;
        if (sample & 0x8000 != 0) {
          sample -= 0x10000;
        }

        final normalized = sample / 32768.0;
        sumSquares += normalized * normalized;
      }

      final rms = math.sqrt(sumSquares / (end - start));
      energies[bucket] = rms.clamp(0.0, 1.0);
    }

    return _resizeSignal(energies, expectedBuckets);
  }

  static _FrameDigest? _decodeFrame(String path) {
    final bytes = File(path).readAsBytesSync();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return null;
    }

    final resized = img.copyResize(
      decoded,
      width: 96,
      height: 54,
      interpolation: img.Interpolation.average,
    );

    final luma = Uint8List(resized.width * resized.height);
    var cursor = 0;
    for (var y = 0; y < resized.height; y++) {
      for (var x = 0; x < resized.width; x++) {
        final pixel = resized.getPixel(x, y);
        final r = pixel.r.toInt();
        final g = pixel.g.toInt();
        final b = pixel.b.toInt();
        luma[cursor] = ((r * 77 + g * 150 + b * 29) >> 8).clamp(0, 255);
        cursor++;
      }
    }

    return _FrameDigest(
      width: resized.width,
      height: resized.height,
      luma: luma,
    );
  }

  static double _computeSceneChange(_FrameDigest a, _FrameDigest b) {
    final binsA = List<int>.filled(32, 0);
    final binsB = List<int>.filled(32, 0);

    for (var i = 0; i < a.luma.length; i++) {
      binsA[a.luma[i] >> 3]++;
      binsB[b.luma[i] >> 3]++;
    }

    var difference = 0.0;
    for (var i = 0; i < binsA.length; i++) {
      difference += (binsA[i] - binsB[i]).abs();
    }

    final normalized = difference / (a.luma.length * 2);
    return normalized.clamp(0.0, 1.0);
  }

  static double _computeMotion(_FrameDigest a, _FrameDigest b) {
    var difference = 0.0;
    for (var i = 0; i < a.luma.length; i++) {
      difference += (a.luma[i] - b.luma[i]).abs();
    }

    final normalized = difference / (a.luma.length * 255);
    return normalized.clamp(0.0, 1.0);
  }

  static double _computeSaliency(_FrameDigest frame) {
    if (frame.width < 3 || frame.height < 3) {
      return 0.0;
    }

    var edgePixels = 0;
    var totalPixels = 0;
    for (var y = 1; y < frame.height - 1; y++) {
      final row = y * frame.width;
      for (var x = 1; x < frame.width - 1; x++) {
        final idx = row + x;

        final center = frame.luma[idx];
        final left = frame.luma[idx - 1];
        final right = frame.luma[idx + 1];
        final up = frame.luma[idx - frame.width];
        final down = frame.luma[idx + frame.width];

        final localContrast =
            (center - left).abs() +
            (center - right).abs() +
            (center - up).abs() +
            (center - down).abs();

        if (localContrast >= 48) {
          edgePixels++;
        }
        totalPixels++;
      }
    }

    if (totalPixels == 0) {
      return 0.0;
    }
    return (edgePixels / totalPixels).clamp(0.0, 1.0);
  }

  static _SignalWeights _resolveWeights({
    required bool includeFaceSignal,
    required StyleMode styleMode,
  }) {
    final profile = switch (styleMode) {
      StyleMode.fast => _SignalWeights(
        audio: 0.24,
        motion: 0.30,
        scene: 0.16,
        saliency: 0.20,
        face: 0.10,
      ),
      StyleMode.cinematic => _SignalWeights(
        audio: 0.16,
        motion: 0.18,
        scene: 0.30,
        saliency: 0.24,
        face: 0.12,
      ),
      StyleMode.viral => _SignalWeights(
        audio: 0.34,
        motion: 0.34,
        scene: 0.10,
        saliency: 0.18,
        face: 0.04,
      ),
    };

    final activeFace = includeFaceSignal ? profile.face : 0.0;
    final total =
        profile.audio +
        profile.motion +
        profile.scene +
        profile.saliency +
        activeFace;
    return _SignalWeights(
      audio: profile.audio / total,
      motion: profile.motion / total,
      scene: profile.scene / total,
      saliency: profile.saliency / total,
      face: activeFace / total,
    );
  }

  static List<double> _smoothSignal(
    List<double> signal, {
    required int radius,
  }) {
    if (signal.isEmpty) {
      return const [];
    }

    final smoothed = List<double>.filled(signal.length, 0.0);
    for (var i = 0; i < signal.length; i++) {
      final start = math.max(0, i - radius);
      final end = math.min(signal.length - 1, i + radius);
      var total = 0.0;
      for (var j = start; j <= end; j++) {
        total += signal[j];
      }
      smoothed[i] = total / (end - start + 1);
    }
    return smoothed;
  }

  static List<double> _resizeSignal(List<double> source, int expectedSize) {
    if (expectedSize <= 0) {
      return const [];
    }

    if (source.isEmpty) {
      return List<double>.filled(expectedSize, 0.0);
    }

    if (source.length == expectedSize) {
      return source;
    }

    final resized = List<double>.filled(expectedSize, 0.0);
    for (var i = 0; i < expectedSize; i++) {
      final ratio = i / expectedSize;
      final sourceIndex = (ratio * source.length).floor().clamp(
        0,
        source.length - 1,
      );
      resized[i] = source[sourceIndex];
    }
    return resized;
  }

  static List<Segment> _buildCandidateSegments({
    required List<FrameScore> frameScores,
    required int sourceDurationMs,
    required double fps,
    required StyleMode styleMode,
  }) {
    if (frameScores.isEmpty) {
      return const [];
    }

    final stepFrames = math.max(1, (fps * 0.9).round());
    final windowFrames = math.max(
      2,
      (fps * styleMode.analyzerWindowSeconds).round(),
    );
    final minDuration = styleMode.minClipLength;
    final maxDuration = Duration(milliseconds: sourceDurationMs);

    final candidates = <Segment>[];
    for (var start = 0; start < frameScores.length; start += stepFrames) {
      final endExclusive = math.min(frameScores.length, start + windowFrames);
      if (endExclusive - start < 2) {
        continue;
      }

      var sum = 0.0;
      for (var i = start; i < endExclusive; i++) {
        sum += frameScores[i].combined;
      }
      final avg = sum / (endExclusive - start);

      final startMs = (start * 1000 / fps).round();
      final endMs = (endExclusive * 1000 / fps).round();
      final segmentStart = Duration(milliseconds: startMs);
      var segmentEnd = Duration(milliseconds: endMs);

      if (segmentStart > maxDuration) {
        continue;
      }
      if (segmentEnd > maxDuration) {
        segmentEnd = maxDuration;
      }
      if (segmentEnd <= segmentStart) {
        continue;
      }

      var segmentDuration = segmentEnd - segmentStart;
      if (segmentDuration < minDuration) {
        continue;
      }

      if (segmentDuration > styleMode.maxClipLength) {
        segmentEnd = segmentStart + styleMode.maxClipLength;
        if (segmentEnd > maxDuration) {
          segmentEnd = maxDuration;
        }
        segmentDuration = segmentEnd - segmentStart;
        if (segmentDuration < minDuration) {
          continue;
        }
      }

      final durationSeconds = segmentDuration.inMilliseconds / 1000.0;
      final durationBonus = durationSeconds >= 3.0 ? 1.10 : 1.0;

      candidates.add(
        Segment(
          start: segmentStart,
          end: segmentEnd,
          score: (avg * durationBonus).clamp(0.0, 1.0),
        ),
      );
    }

    candidates.sort((a, b) => b.score.compareTo(a.score));
    return candidates.take(280).toList(growable: false);
  }

  static Map<String, Object> _segmentToMap(Segment segment) {
    return {
      'startMs': segment.start.inMilliseconds,
      'endMs': segment.end.inMilliseconds,
      'score': segment.score,
    };
  }

  static Segment _segmentFromMap(Map<String, Object?> map) {
    return Segment(
      start: Duration(milliseconds: map['startMs']! as int),
      end: Duration(milliseconds: map['endMs']! as int),
      score: (map['score']! as num).toDouble(),
    );
  }
}

class _FrameDigest {
  const _FrameDigest({
    required this.width,
    required this.height,
    required this.luma,
  });

  final int width;
  final int height;
  final Uint8List luma;
}

class _SignalWeights {
  const _SignalWeights({
    required this.audio,
    required this.motion,
    required this.scene,
    required this.saliency,
    required this.face,
  });

  final double audio;
  final double motion;
  final double scene;
  final double saliency;
  final double face;
}
