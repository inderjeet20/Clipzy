import 'package:clipzy_short_videos_converter/core/score_weights.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ScoreWeights.adaptive', () {
    test('drops subject signal when faces are absent', () {
      final weights = ScoreWeights.adaptive(
        hasFaces: false,
        hasDialogue: true,
        highMotionProfile: false,
      );

      expect(weights.subjectPresence, 0);
      expect(weights.audioEnergy, greaterThan(weights.sceneChange));
    });

    test('prioritizes motion for high-motion profiles', () {
      final weights = ScoreWeights.adaptive(
        hasFaces: false,
        hasDialogue: false,
        highMotionProfile: true,
      );

      expect(weights.motion, greaterThan(weights.audioEnergy));
      expect(
        weights.sceneChange +
            weights.audioEnergy +
            weights.motion +
            weights.subjectPresence,
        closeTo(1.0, 0.00001),
      );
    });
  });
}
