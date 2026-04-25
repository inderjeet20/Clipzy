enum StyleMode { fast, cinematic, viral }

extension StyleModeX on StyleMode {
  String get label {
    switch (this) {
      case StyleMode.fast:
        return 'Fast';
      case StyleMode.cinematic:
        return 'Cinematic';
      case StyleMode.viral:
        return 'Viral';
    }
  }

  String get description {
    switch (this) {
      case StyleMode.fast:
        return 'Quick cuts with more highlights';
      case StyleMode.cinematic:
        return 'Longer clips with smoother pacing';
      case StyleMode.viral:
        return 'Aggressive short moments with motion/audio priority';
    }
  }

  Duration get minClipLength {
    switch (this) {
      case StyleMode.fast:
        return const Duration(seconds: 2);
      case StyleMode.cinematic:
        return const Duration(seconds: 4);
      case StyleMode.viral:
        return const Duration(milliseconds: 1500);
    }
  }

  Duration get maxClipLength {
    switch (this) {
      case StyleMode.fast:
        return const Duration(seconds: 5);
      case StyleMode.cinematic:
        return const Duration(seconds: 10);
      case StyleMode.viral:
        return const Duration(seconds: 4);
    }
  }

  Duration get minGap {
    switch (this) {
      case StyleMode.fast:
        return const Duration(seconds: 1);
      case StyleMode.cinematic:
        return const Duration(seconds: 3);
      case StyleMode.viral:
        return const Duration(milliseconds: 900);
    }
  }

  Duration get longPeakThreshold {
    switch (this) {
      case StyleMode.fast:
        return const Duration(seconds: 3);
      case StyleMode.cinematic:
        return const Duration(seconds: 6);
      case StyleMode.viral:
        return const Duration(milliseconds: 2400);
    }
  }

  double get scoreThreshold {
    switch (this) {
      case StyleMode.fast:
        return 0.10;
      case StyleMode.cinematic:
        return 0.26;
      case StyleMode.viral:
        return 0.08;
    }
  }

  double get analyzerWindowSeconds {
    switch (this) {
      case StyleMode.fast:
        return 2.5;
      case StyleMode.cinematic:
        return 6.0;
      case StyleMode.viral:
        return 2.2;
    }
  }

  int get maxSegments {
    switch (this) {
      case StyleMode.fast:
        return 10;
      case StyleMode.cinematic:
        return 4;
      case StyleMode.viral:
        return 8;
    }
  }

  double get smoothingFactor {
    switch (this) {
      case StyleMode.fast:
        return 0.7;
      case StyleMode.cinematic:
        return 1.4;
      case StyleMode.viral:
        return 0.55;
    }
  }
}
