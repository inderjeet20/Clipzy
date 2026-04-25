class Segment {
  const Segment({required this.start, required this.end, required this.score});

  final Duration start;
  final Duration end;
  final double score;

  Duration get duration => end - start;
}
