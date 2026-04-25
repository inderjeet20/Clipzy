import 'package:clipzy_short_videos_converter/ffmpeg/ffmpeg_commands.dart';
import 'package:clipzy_short_videos_converter/models/segment.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FfmpegCommands', () {
    test('builds stream-copy cut command', () {
      const segment = Segment(
        start: Duration(seconds: 14, milliseconds: 250),
        end: Duration(seconds: 22, milliseconds: 900),
        score: 0.8,
      );

      final command = FfmpegCommands.cutStreamCopy(
        inputPath: r'D:\videos\input.mp4',
        segment: segment,
        outputPath: r'D:\videos\clip_a.mp4',
      );

      expect(command, contains('-ss 00:00:14.050'));
      expect(command, contains('-t 00:00:08.850'));
      expect(command, contains('-avoid_negative_ts make_zero'));
      expect(command, contains('-reset_timestamps 1'));
      expect(command, contains('-c copy'));
    });

    test('builds xfade transition command', () {
      final command = FfmpegCommands.transitionXfade(
        clipAPath: r'D:\videos\a.mp4',
        clipBPath: r'D:\videos\b.mp4',
        clipADuration: const Duration(seconds: 8, milliseconds: 200),
        transition: const Duration(milliseconds: 300),
        outputPath: r'D:\videos\joined.mp4',
      );

      expect(command, contains('xfade=transition=fade'));
      expect(command, contains('duration=0.3'));
      expect(command, contains('offset=7.9'));
      expect(command, contains('-fps_mode cfr'));
      expect(command, contains('-r 30'));
      expect(command, contains('-c:v libx264'));
    });

    test('builds playback normalization command', () {
      final command = FfmpegCommands.normalizePlayback(
        inputPath: r'D:\videos\temp.mp4',
        outputPath: r'D:\videos\output.mp4',
      );

      expect(command, contains('-fps_mode cfr'));
      expect(command, contains('-r 30'));
      expect(command, contains('-preset veryfast'));
      expect(command, contains('-c:a aac'));
    });
  });
}
