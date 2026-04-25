import 'package:clipzy_short_videos_converter/core/duration_rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DurationRule.targetDuration', () {
    test('caps reel length at 90 seconds', () {
      final result = DurationRule.targetDuration(const Duration(hours: 10));
      expect(result, const Duration(seconds: 90));
    });

    test('uses one third of short videos', () {
      final result = DurationRule.targetDuration(const Duration(seconds: 60));
      expect(result, const Duration(seconds: 20));
    });

    test('respects custom ratio', () {
      final result = DurationRule.targetDuration(
        const Duration(seconds: 100),
        ratio: 0.25,
      );
      expect(result, const Duration(seconds: 25));
    });
  });
}
