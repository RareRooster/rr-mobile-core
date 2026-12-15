import 'dart:async';

import 'package:flutter/services.dart';

import '../ads/ads_gateway.dart';

/// Controllable fake [InterstitialAdHandle] for tests.
class FakeInterstitialAdHandle implements InterstitialAdHandle {
  /// When `true`, [show] automatically triggers `onShowed` and `onDismissed`
  /// (unless [failToShowError] or [showError] is configured).
  bool autoShowAndDismiss;

  /// Optional error emitted via `onFailedToShow` when [show] is called.
  String? failToShowError;

  /// Optional exception thrown directly by [show].
  Object? showError;

  int showCount = 0;
  int disposeCount = 0;
  bool disposed = false;

  VoidCallback? _onShowed;
  VoidCallback? _onDismissed;
  void Function(String error)? _onFailedToShow;

  FakeInterstitialAdHandle({
    this.autoShowAndDismiss = true,
    this.failToShowError,
    this.showError,
  });

  @override
  void setFullScreenCallbacks({
    VoidCallback? onShowed,
    VoidCallback? onDismissed,
    void Function(String error)? onFailedToShow,
  }) {
    _onShowed = onShowed;
    _onDismissed = onDismissed;
    _onFailedToShow = onFailedToShow;
  }

  void triggerShowed() => _onShowed?.call();
  void triggerDismissed() => _onDismissed?.call();
  void triggerFailedToShow([String error = 'failed to show']) =>
      _onFailedToShow?.call(error);

  @override
  Future<void> show() async {
    showCount++;
    if (showError != null) {
      throw showError!;
    }
    if (failToShowError != null) {
      _onFailedToShow?.call(failToShowError!);
      return;
    }
    if (autoShowAndDismiss) {
      _onShowed?.call();
      _onDismissed?.call();
    }
  }

  @override
  void dispose() {
    disposeCount++;
    disposed = true;
  }
}

/// Controllable fake [RewardedAdHandle] for tests.
class FakeRewardedAdHandle implements RewardedAdHandle {
  /// Whether [show] invokes `onUserEarnedReward` when [autoShowAndDismiss] is true.
  bool grantsReward;

  /// When `true`, [show] automatically triggers `onShowed`, reward (if
  /// [grantsReward]), and `onDismissed`.
  bool autoShowAndDismiss;

  /// Optional error emitted via `onFailedToShow` when [show] is called.
  String? failToShowError;

  /// Optional exception thrown directly by [show].
  Object? showError;

  int showCount = 0;
  int disposeCount = 0;
  bool disposed = false;

  VoidCallback? _onShowed;
  VoidCallback? _onDismissed;
  void Function(String error)? _onFailedToShow;
  VoidCallback? _pendingRewardCallback;

  FakeRewardedAdHandle({
    this.grantsReward = true,
    this.autoShowAndDismiss = true,
    this.failToShowError,
    this.showError,
  });

  @override
  void setFullScreenCallbacks({
    VoidCallback? onShowed,
    VoidCallback? onDismissed,
    void Function(String error)? onFailedToShow,
  }) {
    _onShowed = onShowed;
    _onDismissed = onDismissed;
    _onFailedToShow = onFailedToShow;
  }

  void triggerShowed() => _onShowed?.call();
  void triggerReward() => _pendingRewardCallback?.call();
  void triggerDismissed() => _onDismissed?.call();
  void triggerFailedToShow([String error = 'failed to show']) =>
      _onFailedToShow?.call(error);

  @override
  Future<void> show({required VoidCallback onUserEarnedReward}) async {
    showCount++;
    _pendingRewardCallback = onUserEarnedReward;
    if (showError != null) {
      throw showError!;
    }
    if (failToShowError != null) {
      _onFailedToShow?.call(failToShowError!);
      return;
    }
    if (autoShowAndDismiss) {
      _onShowed?.call();
      if (grantsReward) {
        onUserEarnedReward();
      }
      _onDismissed?.call();
    }
  }

  @override
  void dispose() {
    disposeCount++;
    disposed = true;
  }
}

/// Controllable [AdsGateway] fake for unit and widget tests.
class FakeAdsGateway implements AdsGateway {
  /// Whether UMP APIs are supported (throws [MissingPluginException] when false).
  bool umpSupported;

  /// Return value for [canRequestAds].
  bool canRequestAdsResult;

  /// Return value for [isPrivacyOptionsRequired].
  bool privacyOptionsRequired;

  /// Whether [requestConsentInfoUpdate] invokes `onSuccess` (otherwise `onFailure`).
  bool consentUpdateSucceeds;

  /// When `true`, [requestConsentInfoUpdate] stores callbacks for manual
  /// invocation (useful for simulating UMP timeouts and late callbacks).
  bool deferConsentUpdate;

  /// Optional error thrown by [initializeMobileAds].
  Object? initializeError;

  /// Optional gate to pause [initializeMobileAds] for concurrency tests.
  Completer<void>? initializeGate;

  /// Optional error thrown by [showPrivacyOptionsForm].
  Object? privacyFormError;

  /// Optional synchronous error thrown inside [loadInterstitialAd].
  Object? loadInterstitialThrowError;

  /// Optional synchronous error thrown inside [loadRewardedAd].
  Object? loadRewardedThrowError;

  /// When `true`, [loadInterstitialAd] resolves immediately according to
  /// [interstitialLoadSucceeds]. When `false`, call
  /// [completePendingInterstitialLoad] or [failPendingInterstitialLoad].
  bool autoLoadInterstitial;
  bool interstitialLoadSucceeds;

  /// When `true`, [loadRewardedAd] resolves immediately according to
  /// [rewardedLoadSucceeds]. When `false`, call [completePendingRewardedLoad]
  /// or [failPendingRewardedLoad].
  bool autoLoadRewarded;
  bool rewardedLoadSucceeds;

  /// Optional factories for creating custom ad handles on each load.
  FakeInterstitialAdHandle Function()? interstitialFactory;
  FakeRewardedAdHandle Function()? rewardedFactory;

  int initializeCount = 0;
  int consentUpdateCount = 0;
  int consentFormCount = 0;
  int privacyOptionsFormCount = 0;

  final List<({String adUnitId, bool nonPersonalizedAds})>
  interstitialLoadRequests = [];
  final List<({String adUnitId, bool nonPersonalizedAds})>
  rewardedLoadRequests = [];
  final List<FakeInterstitialAdHandle> createdInterstitialAds = [];
  final List<FakeRewardedAdHandle> createdRewardedAds = [];

  VoidCallback? pendingConsentSuccess;
  void Function(String message)? pendingConsentFailure;

  void Function(InterstitialAdHandle ad)? _pendingInterstitialOnLoaded;
  void Function(String error)? _pendingInterstitialOnFailed;

  void Function(RewardedAdHandle ad)? _pendingRewardedOnLoaded;
  void Function(String error)? _pendingRewardedOnFailed;

  FakeAdsGateway({
    this.umpSupported = true,
    this.canRequestAdsResult = true,
    this.privacyOptionsRequired = false,
    this.consentUpdateSucceeds = true,
    this.deferConsentUpdate = false,
    this.autoLoadInterstitial = true,
    this.interstitialLoadSucceeds = true,
    this.autoLoadRewarded = true,
    this.rewardedLoadSucceeds = true,
    this.interstitialFactory,
    this.rewardedFactory,
  });

  /// Completes a deferred interstitial load with [handle] (or a fresh handle).
  FakeInterstitialAdHandle completePendingInterstitialLoad([
    FakeInterstitialAdHandle? handle,
  ]) {
    final onLoaded = _pendingInterstitialOnLoaded;
    _pendingInterstitialOnLoaded = null;
    _pendingInterstitialOnFailed = null;
    final ad =
        handle ?? (interstitialFactory?.call() ?? FakeInterstitialAdHandle());
    createdInterstitialAds.add(ad);
    onLoaded?.call(ad);
    return ad;
  }

  /// Fails a deferred interstitial load.
  void failPendingInterstitialLoad([String error = 'load failed']) {
    final onFailed = _pendingInterstitialOnFailed;
    _pendingInterstitialOnLoaded = null;
    _pendingInterstitialOnFailed = null;
    onFailed?.call(error);
  }

  /// Completes a deferred rewarded load with [handle] (or a fresh handle).
  FakeRewardedAdHandle completePendingRewardedLoad([
    FakeRewardedAdHandle? handle,
  ]) {
    final onLoaded = _pendingRewardedOnLoaded;
    _pendingRewardedOnLoaded = null;
    _pendingRewardedOnFailed = null;
    final ad = handle ?? (rewardedFactory?.call() ?? FakeRewardedAdHandle());
    createdRewardedAds.add(ad);
    onLoaded?.call(ad);
    return ad;
  }

  /// Fails a deferred rewarded load.
  void failPendingRewardedLoad([String error = 'load failed']) {
    final onFailed = _pendingRewardedOnFailed;
    _pendingRewardedOnLoaded = null;
    _pendingRewardedOnFailed = null;
    onFailed?.call(error);
  }

  @override
  Future<bool> canRequestAds() async {
    if (!umpSupported) {
      throw MissingPluginException('UMP not supported');
    }
    return canRequestAdsResult;
  }

  @override
  void requestConsentInfoUpdate({
    required VoidCallback onSuccess,
    required void Function(String message) onFailure,
  }) {
    if (!umpSupported) {
      throw MissingPluginException('UMP not supported');
    }
    consentUpdateCount++;
    if (deferConsentUpdate) {
      pendingConsentSuccess = onSuccess;
      pendingConsentFailure = onFailure;
      return;
    }
    if (consentUpdateSucceeds) {
      onSuccess();
    } else {
      onFailure('consent update failed');
    }
  }

  @override
  Future<void> loadAndShowConsentFormIfRequired() async {
    if (!umpSupported) {
      throw MissingPluginException('UMP not supported');
    }
    consentFormCount++;
  }

  @override
  Future<bool> isPrivacyOptionsRequired() async {
    if (!umpSupported) {
      throw MissingPluginException('UMP not supported');
    }
    return privacyOptionsRequired;
  }

  @override
  Future<void> showPrivacyOptionsForm() async {
    if (!umpSupported) {
      throw MissingPluginException('UMP not supported');
    }
    privacyOptionsFormCount++;
    if (privacyFormError != null) {
      throw privacyFormError!;
    }
  }

  @override
  Future<void> initializeMobileAds() async {
    initializeCount++;
    if (initializeGate != null) {
      await initializeGate!.future;
    }
    if (initializeError != null) {
      throw initializeError!;
    }
  }

  @override
  void loadInterstitialAd({
    required String adUnitId,
    required bool nonPersonalizedAds,
    required void Function(InterstitialAdHandle ad) onLoaded,
    required void Function(String error) onFailedToLoad,
  }) {
    interstitialLoadRequests.add((
      adUnitId: adUnitId,
      nonPersonalizedAds: nonPersonalizedAds,
    ));
    if (loadInterstitialThrowError != null) {
      throw loadInterstitialThrowError!;
    }
    if (!autoLoadInterstitial) {
      _pendingInterstitialOnLoaded = onLoaded;
      _pendingInterstitialOnFailed = onFailedToLoad;
      return;
    }
    if (interstitialLoadSucceeds) {
      final ad = interstitialFactory?.call() ?? FakeInterstitialAdHandle();
      createdInterstitialAds.add(ad);
      onLoaded(ad);
    } else {
      onFailedToLoad('interstitial load failed');
    }
  }

  @override
  void loadRewardedAd({
    required String adUnitId,
    required bool nonPersonalizedAds,
    required void Function(RewardedAdHandle ad) onLoaded,
    required void Function(String error) onFailedToLoad,
  }) {
    rewardedLoadRequests.add((
      adUnitId: adUnitId,
      nonPersonalizedAds: nonPersonalizedAds,
    ));
    if (loadRewardedThrowError != null) {
      throw loadRewardedThrowError!;
    }
    if (!autoLoadRewarded) {
      _pendingRewardedOnLoaded = onLoaded;
      _pendingRewardedOnFailed = onFailedToLoad;
      return;
    }
    if (rewardedLoadSucceeds) {
      final ad = rewardedFactory?.call() ?? FakeRewardedAdHandle();
      createdRewardedAds.add(ad);
      onLoaded(ad);
    } else {
      onFailedToLoad('rewarded load failed');
    }
  }
}
