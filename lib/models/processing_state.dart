enum ProcessingStage {
  idle,
  probing,
  analyzing,
  selecting,
  processing,
  previewBuild,
  finalRender,
  done,
  error,
}

class ProcessingStatus {
  const ProcessingStatus({
    required this.stage,
    required this.progress,
    required this.message,
    this.error,
  });

  final ProcessingStage stage;
  final double progress;
  final String message;
  final String? error;

  bool get isBusy =>
      stage != ProcessingStage.idle &&
      stage != ProcessingStage.done &&
      stage != ProcessingStage.error;

  factory ProcessingStatus.idle() {
    return const ProcessingStatus(
      stage: ProcessingStage.idle,
      progress: 0.0,
      message: 'Ready to create your reel',
    );
  }

  factory ProcessingStatus.error(String message) {
    return ProcessingStatus(
      stage: ProcessingStage.error,
      progress: 0.0,
      message: 'Something went wrong',
      error: message,
    );
  }
}
