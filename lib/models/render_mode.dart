enum RenderMode { fast, quality }

extension RenderModeX on RenderMode {
  String get label {
    switch (this) {
      case RenderMode.fast:
        return 'Fast (Quick)';
      case RenderMode.quality:
        return 'Quality (Smooth)';
    }
  }

  String get description {
    switch (this) {
      case RenderMode.fast:
        return 'Hard cuts with the quickest processing path and final playback normalization.';
      case RenderMode.quality:
        return 'Applies smooth 0.2s fades between clips for polished transitions and stable playback.';
    }
  }
}
