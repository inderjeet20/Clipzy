import '../models/segment.dart';

class FfmpegCommands {
  const FfmpegCommands._();

  static String timelineThumbnails({
    required String inputPath,
    required String outputPattern,
    double fps = 1.0,
    int width = 180,
  }) {
    final safeFps = fps <= 0 ? 0.2 : fps;
    final fpsText = safeFps
        .toStringAsFixed(4)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');

    return '-y '
        '-i "${_escapePath(inputPath)}" '
        '-vf "fps=$fpsText,scale=$width:-2:flags=lanczos" '
        '"${_escapePath(outputPattern)}"';
  }

  static String previewThumbnail({
    required String inputPath,
    required String outputPath,
    int width = 320,
    Duration seek = const Duration(milliseconds: 500),
  }) {
    final safeSeek = seek < Duration.zero ? Duration.zero : seek;

    return '-y '
        '-ss ${_formatTimestamp(safeSeek)} '
        '-i "${_escapePath(inputPath)}" '
        '-frames:v 1 '
        '-vf "scale=$width:-2:flags=lanczos" '
        '"${_escapePath(outputPath)}"';
  }

  static String cutStreamCopy({
    required String inputPath,
    required Segment segment,
    required String outputPath,
    Duration preRoll = const Duration(milliseconds: 200),
  }) {
    final effectivePreRoll = segment.start < preRoll ? segment.start : preRoll;
    final adjustedStart = segment.start - effectivePreRoll;
    final adjustedDuration = segment.duration + effectivePreRoll;
    final start = _formatTimestamp(adjustedStart);
    final duration = _formatTimestamp(adjustedDuration);

    return '-y '
        '-ss $start '
        '-i "${_escapePath(inputPath)}" '
        '-t $duration '
        '-avoid_negative_ts make_zero '
        '-reset_timestamps 1 '
        '-c copy '
        '"${_escapePath(outputPath)}"';
  }

  static String cutLightReencode({
    required String inputPath,
    required Segment segment,
    required String outputPath,
    String videoEncoder = 'libx264',
    String preset = 'ultrafast',
    String audioEncoder = 'aac',
  }) {
    final start = _formatTimestamp(segment.start);
    final duration = _formatTimestamp(segment.duration);

    return '-y '
        '-ss $start '
        '-i "${_escapePath(inputPath)}" '
        '-t $duration '
        '-c:v $videoEncoder '
        '-preset $preset '
        '-c:a $audioEncoder '
        '"${_escapePath(outputPath)}"';
  }

  static String concatDemuxer({
    required String concatFilePath,
    required String outputPath,
  }) {
    return '-y '
        '-f concat '
        '-safe 0 '
        '-i "${_escapePath(concatFilePath)}" '
        '-c copy '
        '-fflags +genpts '
        '-movflags +faststart '
        '"${_escapePath(outputPath)}"';
  }

  static String normalizePlayback({
    required String inputPath,
    required String outputPath,
    int fps = 30,
    String fpsMode = 'cfr',
    String videoEncoder = 'libx264',
    String preset = 'veryfast',
    String audioEncoder = 'aac',
  }) {
    return '-y '
        '-i "${_escapePath(inputPath)}" '
        '-fps_mode $fpsMode '
        '-r $fps '
        '-c:v $videoEncoder '
        '-preset $preset '
        '-c:a $audioEncoder '
        '-movflags +faststart '
        '"${_escapePath(outputPath)}"';
  }

  static String transitionXfade({
    required String clipAPath,
    required String clipBPath,
    required Duration clipADuration,
    required Duration transition,
    required String outputPath,
    String transitionType = 'fade',
    String videoEncoder = 'libx264',
    String audioEncoder = 'aac',
    String preset = 'veryfast',
    int fps = 30,
    String fpsMode = 'cfr',
    bool includeAudio = true,
  }) {
    final safeOffset = clipADuration > transition
        ? clipADuration - transition
        : Duration.zero;
    final offset = _formatSeconds(safeOffset);
    final transitionSeconds = _formatSeconds(transition);

    final filter = includeAudio
        ? '[0:v][1:v]xfade=transition=$transitionType:duration=$transitionSeconds:offset=$offset[v];[0:a][1:a]acrossfade=d=$transitionSeconds[a]'
        : '[0:v][1:v]xfade=transition=$transitionType:duration=$transitionSeconds:offset=$offset[v]';
    final audioMapping = includeAudio
        ? '-map "[a]" -c:a $audioEncoder '
        : '-an ';

    return '-y '
        '-i "${_escapePath(clipAPath)}" '
        '-i "${_escapePath(clipBPath)}" '
        '-filter_complex "$filter" '
        '-map "[v]" '
        '$audioMapping'
        '-fps_mode $fpsMode '
        '-r $fps '
        '-c:v $videoEncoder '
        '-preset $preset '
        '-movflags +faststart '
        '"${_escapePath(outputPath)}"';
  }

  static String overlayCaption({
    required String inputPath,
    required String outputPath,
    required String text,
    required String fontColorHex,
    required String fontFamily,
    int fontSize = 46,
  }) {
    final escapedText = _escapeDrawText(text);
    final escapedFont = _escapeDrawText(fontFamily);
    final filter =
        "drawtext=font='$escapedFont':text='$escapedText':fontcolor=$fontColorHex:fontsize=$fontSize:x=(w-text_w)/2:y=h-(text_h*2):box=1:boxcolor=black@0.35:boxborderw=18";

    return '-y '
        '-i "${_escapePath(inputPath)}" '
        '-vf "$filter" '
        '-c:a copy '
        '"${_escapePath(outputPath)}"';
  }

  static String applyPlaybackSpeed({
    required String inputPath,
    required String outputPath,
    required double speed,
    String videoEncoder = 'libx264',
    String audioEncoder = 'aac',
    String preset = 'veryfast',
  }) {
    final normalizedSpeed = speed <= 0 ? 1.0 : speed;
    final atempo = _buildAtempoFilter(normalizedSpeed);

    return '-y '
        '-i "${_escapePath(inputPath)}" '
        '-filter:v "setpts=PTS/$normalizedSpeed" '
        '-filter:a "$atempo" '
        '-c:v $videoEncoder '
        '-preset $preset '
        '-c:a $audioEncoder '
        '-movflags +faststart '
        '"${_escapePath(outputPath)}"';
  }

  static String resizeToAspect({
    required String inputPath,
    required String outputPath,
    required int targetWidth,
    required int targetHeight,
    String videoEncoder = 'libx264',
    String audioEncoder = 'aac',
    String preset = 'veryfast',
  }) {
    final safeWidth = targetWidth < 2 ? 2 : targetWidth;
    final safeHeight = targetHeight < 2 ? 2 : targetHeight;
    final scalePadFilter =
        "scale=w='if(gt(a,${safeWidth}/${safeHeight}),${safeWidth},-2)':h='if(gt(a,${safeWidth}/${safeHeight}),-2,${safeHeight})',pad=${safeWidth}:${safeHeight}:(ow-iw)/2:(oh-ih)/2:color=black";

    return '-y '
        '-i "${_escapePath(inputPath)}" '
        '-vf "$scalePadFilter" '
        '-c:v $videoEncoder '
        '-preset $preset '
        '-c:a $audioEncoder '
        '-movflags +faststart '
        '"${_escapePath(outputPath)}"';
  }

  static String formatTimestamp(Duration value) {
    return _formatTimestamp(value);
  }

  static String _escapePath(String path) {
    return path.replaceAll('"', '\\"');
  }

  static String _escapeDrawText(String input) {
    return input
        .replaceAll('\\', r'\\')
        .replaceAll(':', r'\:')
        .replaceAll("'", r"\'")
        .replaceAll('%', r'\%');
  }

  static String _formatTimestamp(Duration value) {
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60);
    final seconds = value.inSeconds.remainder(60);
    final millis = value.inMilliseconds.remainder(1000);

    final h = hours.toString().padLeft(2, '0');
    final m = minutes.toString().padLeft(2, '0');
    final s = seconds.toString().padLeft(2, '0');
    final ms = millis.toString().padLeft(3, '0');
    return '$h:$m:$s.$ms';
  }

  static String _formatSeconds(Duration value) {
    final seconds = value.inMilliseconds / 1000.0;
    return seconds.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  static String _buildAtempoFilter(double speed) {
    // FFmpeg atempo supports 0.5..2.0, so compose if outside that window.
    var remaining = speed;
    final parts = <double>[];

    while (remaining > 2.0) {
      parts.add(2.0);
      remaining /= 2.0;
    }

    while (remaining < 0.5) {
      parts.add(0.5);
      remaining /= 0.5;
    }

    parts.add(remaining);

    return parts
        .map(
          (value) =>
              'atempo=${value.toStringAsFixed(4).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')}',
        )
        .join(',');
  }
}
