/// Narrow persistence interface for tracking interstitial ad pacing state.
abstract class AdGateStore {
  /// Number of qualifying game events (e.g. completed levels) used for
  /// interval-based ad gating.
  int get adEventCount;

  /// Timestamp when the most recent interstitial ad was shown, or `null` if
  /// none has been recorded yet.
  DateTime? get lastAdTime;

  /// Records that an interstitial ad is being displayed now.
  Future<void> recordAdShown();
}
