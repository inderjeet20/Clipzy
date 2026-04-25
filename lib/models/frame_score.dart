class FrameScore {
  const FrameScore({
    required this.timestamp,
    required this.sceneChange,
    required this.audioEnergy,
    required this.motion,
    this.saliency = 0.0,
    required this.facePresence,
    required this.combined,
  });

  final Duration timestamp;
  final double sceneChange;
  final double audioEnergy;
  final double motion;
  final double saliency;
  final double facePresence;
  final double combined;

  Map<String, Object> toMap() {
    return {
      'timestampMs': timestamp.inMilliseconds,
      'sceneChange': sceneChange,
      'audioEnergy': audioEnergy,
      'motion': motion,
      'saliency': saliency,
      'facePresence': facePresence,
      'combined': combined,
    };
  }

  factory FrameScore.fromMap(Map<String, Object?> map) {
    return FrameScore(
      timestamp: Duration(milliseconds: map['timestampMs']! as int),
      sceneChange: (map['sceneChange']! as num).toDouble(),
      audioEnergy: (map['audioEnergy']! as num).toDouble(),
      motion: (map['motion']! as num).toDouble(),
      saliency: ((map['saliency'] ?? 0) as num).toDouble(),
      facePresence: (map['facePresence']! as num).toDouble(),
      combined: (map['combined']! as num).toDouble(),
    );
  }
}
