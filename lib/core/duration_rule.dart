class DurationRule {
  const DurationRule._();

  static const double defaultRatio = 1.0 / 3.0;
  static const int maxReelSeconds = 90;

  static Duration targetDuration(
    Duration sourceDuration, {
    double ratio = defaultRatio,
    int maxSeconds = maxReelSeconds,
  }) {
    if (sourceDuration <= Duration.zero) {
      return Duration.zero;
    }

    final safeRatio = ratio.clamp(0.05, 1.0);
    final rawSeconds = sourceDuration.inMilliseconds / 1000.0 * safeRatio;
    final boundedSeconds = rawSeconds > maxSeconds ? maxSeconds : rawSeconds;
    return Duration(seconds: boundedSeconds.round());
  }

  static String format(Duration duration) {
    final total = duration.inSeconds;
    final minutes = total ~/ 60;
    final seconds = total % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}
