import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clipzy_short_videos_converter/engine/analyzer_isolate.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Analyzer isolate computes frame scores and segments', () async {
    final temp = await Directory.systemTemp.createTemp('clipzy_analyzer_test_');
    final framesDir = Directory(p.join(temp.path, 'frames'));
    await framesDir.create(recursive: true);

    try {
      final framePaths = <String>[];
      for (var i = 0; i < 12; i++) {
        final frame = img.Image(width: 96, height: 54);
        for (var y = 0; y < frame.height; y++) {
          for (var x = 0; x < frame.width; x++) {
            final wave = ((math.sin((x + i * 4) / 8) + 1) * 90).round();
            final pulse = ((math.cos((y + i * 3) / 7) + 1) * 55).round();
            frame.setPixelRgba(
              x,
              y,
              (40 + wave).clamp(0, 255),
              (60 + pulse).clamp(0, 255),
              (120 + (i * 6)).clamp(0, 255),
              255,
            );
          }
        }

        final framePath = p.join(
          framesDir.path,
          'frame_${i.toString().padLeft(4, '0')}.jpg',
        );
        await File(framePath).writeAsBytes(img.encodeJpg(frame, quality: 85));
        framePaths.add(framePath);
      }

      final audioPath = p.join(temp.path, 'audio.pcm');
      await _writeFakePcmAudio(
        outputPath: audioPath,
        sampleRate: 8000,
        durationSeconds: 6,
      );

      final engine = AnalyzerIsolateEngine();
      AnalyzerResult? result;
      try {
        await for (final update in engine.analyze(
          AnalyzerRequest(
            framePaths: framePaths,
            audioPcmPath: audioPath,
            sourceDuration: const Duration(seconds: 6),
            fps: 2,
          ),
        )) {
          if (update.result != null) {
            result = update.result;
          }
        }
      } finally {
        await engine.dispose();
      }

      final resolved = result;
      if (resolved == null) {
        fail('Analyzer returned null result.');
      }

      expect(resolved.frameScores.length, framePaths.length);
      expect(resolved.segments, isNotEmpty);
      expect(resolved.frameScores.any((entry) => entry.combined > 0.1), isTrue);
      expect(
        resolved.frameScores.any((entry) => entry.saliency > 0.001),
        isTrue,
      );
    } finally {
      if (temp.existsSync()) {
        await temp.delete(recursive: true);
      }
    }
  });
}

Future<void> _writeFakePcmAudio({
  required String outputPath,
  required int sampleRate,
  required int durationSeconds,
}) async {
  final totalSamples = sampleRate * durationSeconds;
  final byteData = ByteData(totalSamples * 2);

  for (var i = 0; i < totalSamples; i++) {
    final time = i / sampleRate;
    final envelope = (math.sin(time * math.pi * 2 * 1.2).abs() * 0.65) + 0.15;
    final sample = (math.sin(time * math.pi * 2 * 220) * envelope * 32767)
        .round()
        .clamp(-32768, 32767);
    byteData.setInt16(i * 2, sample, Endian.little);
  }

  await File(outputPath).writeAsBytes(byteData.buffer.asUint8List());
}
