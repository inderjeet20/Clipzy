enum GenerationMode { reel, viralClips }

extension GenerationModeX on GenerationMode {
  String get title {
    switch (this) {
      case GenerationMode.reel:
        return 'Make Reel';
      case GenerationMode.viralClips:
        return 'Make 3 Viral Clips';
    }
  }

  String get subtitle {
    switch (this) {
      case GenerationMode.reel:
        return 'Create one polished highlight reel from the full video.';
      case GenerationMode.viralClips:
        return 'Extract the top 3 viral moments as separate short clips.';
    }
  }

  String get actionLabel {
    switch (this) {
      case GenerationMode.reel:
        return 'Generate Reel';
      case GenerationMode.viralClips:
        return 'Generate 3 Clips';
    }
  }
}
