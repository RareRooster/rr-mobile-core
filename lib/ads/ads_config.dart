import 'package:flutter/foundation.dart';

/// Platform- and build-mode-specific ad unit IDs for a single ad format.
class AdUnitIds {
  final String androidRelease;
  final String iosRelease;
  final String androidTest;
  final String iosTest;

  const AdUnitIds({
    required this.androidRelease,
    required this.iosRelease,
    required this.androidTest,
    required this.iosTest,
  });

  /// Resolves the unit ID for the active build mode and target platform.
  ///
  /// Optional [isReleaseMode] and [platform] parameters allow deterministic
  /// testing without relying on compile-time mode constants.
  String resolve({bool? isReleaseMode, TargetPlatform? platform}) {
    final release = isReleaseMode ?? kReleaseMode;
    final target = platform ?? defaultTargetPlatform;
    final isAndroid = target == TargetPlatform.android;
    if (!release) {
      return isAndroid ? androidTest : iosTest;
    }
    return isAndroid ? androidRelease : iosRelease;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AdUnitIds &&
          androidRelease == other.androidRelease &&
          iosRelease == other.iosRelease &&
          androidTest == other.androidTest &&
          iosTest == other.iosTest;

  @override
  int get hashCode =>
      Object.hash(androidRelease, iosRelease, androidTest, iosTest);
}

/// Configuration for [AdsService].
///
/// Both [interstitialUnitIds] and [rewardedUnitIds] are optional so games can
/// run ad-free, interstitial-only, or rewarded-only configurations cleanly.
class AdsConfig {
  static const List<Duration> defaultRetryDelays = [
    Duration(seconds: 10),
    Duration(seconds: 30),
    Duration(seconds: 60),
  ];

  /// Optional ad unit IDs for interstitial ads. When `null`, interstitial
  /// preloading and display are skipped completely.
  final AdUnitIds? interstitialUnitIds;

  /// Optional ad unit IDs for rewarded ads. When `null`, rewarded preloading
  /// and display are skipped and `canWatchRewardedAd` returns `false`.
  final AdUnitIds? rewardedUnitIds;

  /// Whether ad requests specify non-personalized ads (defaults to `true`).
  final bool nonPersonalizedAds;

  /// Exponential/stepped retry backoff schedule after ad load failures.
  final List<Duration> retryDelays;

  const AdsConfig({
    this.interstitialUnitIds,
    this.rewardedUnitIds,
    this.nonPersonalizedAds = true,
    this.retryDelays = defaultRetryDelays,
  });
}
