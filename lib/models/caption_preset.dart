enum CaptionFontPreset { fancyBold, cleanMinimal, professional, handwritten }

extension CaptionFontPresetX on CaptionFontPreset {
  String get label {
    switch (this) {
      case CaptionFontPreset.fancyBold:
        return 'Fancy Bold';
      case CaptionFontPreset.cleanMinimal:
        return 'Clean Minimal';
      case CaptionFontPreset.professional:
        return 'Professional';
      case CaptionFontPreset.handwritten:
        return 'Handwritten';
    }
  }
}
