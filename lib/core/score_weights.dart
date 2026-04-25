class ScoreWeights {
  const ScoreWeights({
    required this.sceneChange,
    required this.audioEnergy,
    required this.motion,
    required this.subjectPresence,
  });

  final double sceneChange;
  final double audioEnergy;
  final double motion;
  final double subjectPresence;

  factory ScoreWeights.adaptive({
    required bool hasFaces,
    required bool hasDialogue,
    required bool highMotionProfile,
  }) {
    double scene = 0.20;
    double audio = hasDialogue ? 0.40 : 0.25;
    double motion = highMotionProfile ? 0.45 : 0.30;
    double subject = hasFaces ? 0.15 : 0.0;

    final total = scene + audio + motion + subject;
    if (total == 0) {
      return const ScoreWeights(
        sceneChange: 0.25,
        audioEnergy: 0.25,
        motion: 0.50,
        subjectPresence: 0.0,
      );
    }

    scene /= total;
    audio /= total;
    motion /= total;
    subject /= total;

    return ScoreWeights(
      sceneChange: scene,
      audioEnergy: audio,
      motion: motion,
      subjectPresence: subject,
    );
  }
}
