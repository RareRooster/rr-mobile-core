import 'ad_gate_store.dart';

/// Strategy deciding whether an interstitial ad should be shown given current
/// pacing state and time.
abstract class AdTriggerPolicy {
  bool shouldShowInterstitial({
    required AdGateStore store,
    required DateTime now,
  });
}

/// Default interstitial pacing policy requiring both a positive event interval
/// multiple and a minimum elapsed cooldown since the last interstitial ad.
class CooldownAndIntervalAdPolicy implements AdTriggerPolicy {
  /// Minimum elapsed seconds between consecutive interstitial ads.
  final int cooldownSeconds;

  /// Show an interstitial every [eventInterval] qualifying events (e.g. every
  /// 3rd completed level). Must be positive.
  final int eventInterval;

  const CooldownAndIntervalAdPolicy({
    this.cooldownSeconds = 300,
    this.eventInterval = 3,
  }) : assert(cooldownSeconds >= 0, 'cooldownSeconds must be non-negative'),
       assert(eventInterval > 0, 'eventInterval must be positive');

  @override
  bool shouldShowInterstitial({
    required AdGateStore store,
    required DateTime now,
  }) {
    if (store.adEventCount <= 0 || store.adEventCount % eventInterval != 0) {
      return false;
    }
    final lastAd = store.lastAdTime;
    if (lastAd != null) {
      final elapsedSeconds = now.difference(lastAd).inSeconds;
      if (elapsedSeconds < cooldownSeconds) {
        return false;
      }
    }
    return true;
  }
}
