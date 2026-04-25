enum DeviceTier { slow, mid, fast }

class DeviceTierRule {
  const DeviceTierRule._();

  static DeviceTier fromBenchmarkMs(int elapsedMs) {
    if (elapsedMs <= 800) {
      return DeviceTier.fast;
    }
    if (elapsedMs <= 2000) {
      return DeviceTier.mid;
    }
    return DeviceTier.slow;
  }
}
