import 'dart:io';

import 'package:clipzy_short_videos_converter/engine/analyzer_isolate.dart';
import 'package:clipzy_short_videos_converter/engine/processing_pipeline.dart';
import 'package:clipzy_short_videos_converter/ffmpeg/ffmpeg_service.dart';
import 'package:clipzy_short_videos_converter/models/processing_state.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Vertical pipeline builds preview from a small synthetic video', (
    WidgetTester tester,
  ) async {
    if (!(Platform.isAndroid || Platform.isIOS)) {
      return;
    }

    final temp = await Directory.systemTemp.createTemp('clipzy_pipeline_it_');
    final sourcePath = p.join(temp.path, 'source.mp4');

    try {
      final seedSession = await FFmpegKit.execute(
        '-y '
        '-f lavfi -i testsrc=size=320x180:rate=24 '
        '-f lavfi -i sine=frequency=440:sample_rate=8000 '
        '-t 4 '
        '"$sourcePath"',
      );

      final seedCode = await seedSession.getReturnCode();
      expect(
        ReturnCode.isSuccess(seedCode),
        isTrue,
        reason: await seedSession.getAllLogsAsString(),
      );

      final ffmpeg = FfmpegKitService();
      final analyzer = AnalyzerIsolateEngine();
      final pipeline = ProcessingPipeline(
        ffmpegService: ffmpeg,
        analyzer: analyzer,
      );

      final video = await ffmpeg.probeVideo(sourcePath);
      PipelineUpdate? last;

      await for (final update in pipeline.run(
        video: video,
        targetDuration: const Duration(seconds: 12),
      )) {
        last = update;
      }

      expect(last, isNotNull);
      expect(last!.stage, ProcessingStage.done);
      expect(last.outputVideoPath, isNotNull);
      expect(File(last.outputVideoPath!).existsSync(), isTrue);

      await pipeline.dispose();
    } finally {
      if (temp.existsSync()) {
        await temp.delete(recursive: true);
      }
    }
  });
}
