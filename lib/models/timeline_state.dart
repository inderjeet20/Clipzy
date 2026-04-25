import 'segment.dart';

class TimelineSegment {
  TimelineSegment({required this.start, required this.end, this.score = 0.0});

  double start;
  double end;
  double score;

  double get duration => end - start;

  TimelineSegment copy() {
    return TimelineSegment(start: start, end: end, score: score);
  }

  Segment toSegment() {
    return Segment(
      start: Duration(milliseconds: (start * 1000).round()),
      end: Duration(milliseconds: (end * 1000).round()),
      score: score,
    );
  }

  static TimelineSegment fromSegment(Segment segment) {
    return TimelineSegment(
      start: segment.start.inMilliseconds / 1000.0,
      end: segment.end.inMilliseconds / 1000.0,
      score: segment.score,
    );
  }
}

class TimelineState {
  TimelineState({required this.duration, required this.segments});

  final double duration;
  final List<TimelineSegment> segments;

  TimelineState copy() {
    return TimelineState(
      duration: duration,
      segments: segments.map((item) => item.copy()).toList(),
    );
  }
}
