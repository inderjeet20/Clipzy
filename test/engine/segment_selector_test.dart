import 'package:clipzy_short_videos_converter/engine/segment_selector.dart';
import 'package:clipzy_short_videos_converter/models/segment.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SegmentSelector.selectTopMoments', () {
    const selector = SegmentSelector();

    test('selects highest score windows up to target duration', () {
      final segments = selector.selectTopMoments(
        candidates: const [
          Segment(
            start: Duration(seconds: 0),
            end: Duration(seconds: 10),
            score: 0.4,
          ),
          Segment(
            start: Duration(seconds: 14),
            end: Duration(seconds: 22),
            score: 0.95,
          ),
          Segment(
            start: Duration(seconds: 25),
            end: Duration(seconds: 33),
            score: 0.92,
          ),
        ],
        targetDuration: const Duration(seconds: 15),
      );

      expect(segments.length, 2);
      expect(segments.first.start, const Duration(seconds: 14));
      expect(segments.last.start, const Duration(seconds: 25));
    });

    test('rejects overlap and min-gap violations', () {
      final segments = selector.selectTopMoments(
        candidates: const [
          Segment(
            start: Duration(seconds: 10),
            end: Duration(seconds: 20),
            score: 0.95,
          ),
          Segment(
            start: Duration(seconds: 19),
            end: Duration(seconds: 28),
            score: 0.94,
          ),
          Segment(
            start: Duration(seconds: 21),
            end: Duration(seconds: 29),
            score: 0.93,
          ),
          Segment(
            start: Duration(seconds: 35),
            end: Duration(seconds: 42),
            score: 0.90,
          ),
        ],
        targetDuration: const Duration(seconds: 20),
      );

      expect(segments.length, 2);
      expect(segments[0].start, const Duration(seconds: 10));
      expect(segments[1].start, const Duration(seconds: 35));
    });

    test('ignores tiny clips and prefers longer peaks', () {
      final segments = selector.selectTopMoments(
        candidates: const [
          Segment(
            start: Duration(seconds: 2),
            end: Duration(seconds: 3),
            score: 0.99,
          ),
          Segment(
            start: Duration(seconds: 10),
            end: Duration(seconds: 14),
            score: 0.84,
          ),
          Segment(
            start: Duration(seconds: 18),
            end: Duration(seconds: 21),
            score: 0.85,
          ),
        ],
        targetDuration: const Duration(seconds: 6),
      );

      expect(segments.length, 2);
      expect(segments.first.start, const Duration(seconds: 10));
      expect(segments.last.start, const Duration(seconds: 18));
      expect(
        segments.any(
          (segment) => segment.duration < const Duration(seconds: 2),
        ),
        isFalse,
      );
    });
  });
}
