class VideoInfo {
  const VideoInfo({
    required this.path,
    required this.duration,
    required this.width,
    required this.height,
    required this.fileSizeBytes,
  });

  final String path;
  final Duration duration;
  final int width;
  final int height;
  final int fileSizeBytes;

  double get aspectRatio {
    if (height == 0) {
      return 0;
    }
    return width / height;
  }

  String get sizeLabel {
    const kb = 1024;
    const mb = 1024 * 1024;

    if (fileSizeBytes >= mb) {
      return '${(fileSizeBytes / mb).toStringAsFixed(1)} MB';
    }
    if (fileSizeBytes >= kb) {
      return '${(fileSizeBytes / kb).toStringAsFixed(0)} KB';
    }
    return '$fileSizeBytes B';
  }
}
