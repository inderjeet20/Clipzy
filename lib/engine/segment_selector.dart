import '../models/segment.dart';

class SegmentSelector {
  const SegmentSelector();

  List<Segment> selectTopMoments({
    required List<Segment> candidates,
    required Duration targetDuration,
    Duration minGap = const Duration(seconds: 2),
    Duration minDuration = const Duration(seconds: 2),
    Duration maxDuration = const Duration(days: 3650),
    Duration longPeakThreshold = const Duration(seconds: 3),
    int maxSegments = 8,
  }) {
    if (candidates.isEmpty || targetDuration <= Duration.zero) {
      return const [];
    }

    final viable = candidates
        .map((candidate) => _limitSegmentDuration(candidate, maxDuration))
        .where((candidate) => candidate.duration >= minDuration)
        .toList(growable: false);

    if (viable.isEmpty) {
      return const [];
    }

    final sorted = List<Segment>.from(viable)
      ..sort((a, b) {
        final effectiveA = _effectiveScore(
          a,
          longPeakThreshold: longPeakThreshold,
        );
        final effectiveB = _effectiveScore(
          b,
          longPeakThreshold: longPeakThreshold,
        );
        final byScore = effectiveB.compareTo(effectiveA);
        if (byScore != 0) {
          return byScore;
        }
        return a.start.compareTo(b.start);
      });

    final selected = <Segment>[];
    var total = Duration.zero;

    for (final candidate in sorted) {
      if (_conflicts(candidate, selected, minGap)) {
        continue;
      }

      selected.add(candidate);
      total += candidate.duration;

      if (total >= targetDuration || selected.length >= maxSegments) {
        break;
      }
    }

    selected.sort((a, b) => a.start.compareTo(b.start));
    return selected;
  }

  Segment _limitSegmentDuration(Segment segment, Duration maxDuration) {
    if (segment.duration <= maxDuration) {
      return segment;
    }

    return Segment(
      start: segment.start,
      end: segment.start + maxDuration,
      score: segment.score,
    );
  }

  bool _conflicts(Segment candidate, List<Segment> selected, Duration minGap) {
    for (final current in selected) {
      final hasOverlap =
          candidate.start < current.end && candidate.end > current.start;

      if (hasOverlap) {
        return true;
      }

      final gapBefore = current.start - candidate.end;
      final gapAfter = candidate.start - current.end;
      final tooClose =
          (gapBefore > Duration.zero && gapBefore < minGap) ||
          (gapAfter > Duration.zero && gapAfter < minGap);

      if (tooClose) {
        return true;
      }
    }

    return false;
  }

  double _effectiveScore(
    Segment segment, {
    required Duration longPeakThreshold,
  }) {
    if (segment.duration >= longPeakThreshold) {
      return segment.score * 1.1;
    }
    return segment.score;
  }
}
