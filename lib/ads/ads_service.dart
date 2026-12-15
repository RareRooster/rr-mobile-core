import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../platform/platform_service.dart';
import '../purchases/entitlement_readable.dart';
import 'ad_gate_store.dart';
import 'ad_trigger_policy.dart';
import 'ads_config.dart';
import 'ads_gateway.dart';

/// Manages interstitial & rewarded ad loading, Google UMP consent, retry
/// backoff, premium suppression, and presentation lifecycle.
class AdsService {
  final EntitlementReadable _entitlement;
  final AdGateStore _adGateStore;
  final AdsConfig _config;
  final AdTriggerPolicy _triggerPolicy;
  final PlatformService _platformService;
  final void Function(bool isAdActive)? _onAdActiveChanged;
  final DateTime Function() _clock;
  final AdsGateway _gateway;
  final Duration _consentTimeout;
  final Duration _rewardedLoadWaitTimeout;

  _LoadedAd<InterstitialAdHandle>? _interstitialAd;
  _LoadedAd<InterstitialAdHandle>? _activeInterstitialAd;
  bool _isAdLoaded = false;
  bool _isAdLoading = false;
  int _interstitialRetryAttempt = 0;
  int _interstitialLoadGeneration = 0;
  Timer? _interstitialRetryTimer;

  _LoadedAd<RewardedAdHandle>? _rewardedAd;
  _LoadedAd<RewardedAdHandle>? _activeRewardedAd;
  bool _isRewardedAdLoaded = false;
  bool _isRewardedAdLoading = false;
  int _rewardedRetryAttempt = 0;
  Timer? _rewardedRetryTimer;
  Completer<bool>? _rewardedAdCompleter;
  Completer<bool>? _consentUpdateCompleter;

  bool _isInitialized = false;
  bool _initAttempted = false;
  bool _disposed = false;
  bool _isAmazon;
  Future<void>? _initFuture;
  Future<void>? _mobileAdsInitFuture;

  final ValueNotifier<bool> _privacyOptionsRequiredNotifier =
      ValueNotifier<bool>(false);

  /// Whether running on an Amazon Fire OS device or built for Amazon.
  bool get isAmazon => _isAmazon;

  /// Whether Google UMP requires displaying a privacy options entry point.
  bool get isPrivacyOptionsRequired => _privacyOptionsRequiredNotifier.value;

  /// Observable notifier emitting whether privacy options entry point is required.
  ValueListenable<bool> get privacyOptionsRequiredNotifier =>
      _privacyOptionsRequiredNotifier;

  /// Whether the underlying Mobile Ads SDK has been initialized.
  bool get isInitialized => _isInitialized;

  /// Whether [init] has been attempted at least once.
  @visibleForTesting
  bool get initAttempted => _initAttempted;

  /// Whether an interstitial load is currently in flight.
  @visibleForTesting
  bool get isAdLoading => _isAdLoading;

  /// Whether a rewarded ad load is currently in flight.
  @visibleForTesting
  bool get isRewardedAdLoading => _isRewardedAdLoading;

  /// Whether an interstitial ad is loaded and eligible to display.
  bool get isInterstitialAdLoaded =>
      !_disposed &&
      !kIsWeb &&
      !_isAmazon &&
      !_entitlement.isPremium &&
      _config.interstitialUnitIds != null &&
      _isAdLoaded &&
      _interstitialAd != null;

  /// Whether this configuration and platform support rewarded video ads.
  ///
  /// Requires configured [AdsConfig.rewardedUnitIds] and a non-Web, non-Amazon
  /// platform.
  bool get canWatchRewardedAd =>
      _config.rewardedUnitIds != null && !kIsWeb && !_isAmazon;

  /// Whether a rewarded video ad is loaded and ready to display immediately.
  bool get isRewardedAdAvailable =>
      !_disposed &&
      canWatchRewardedAd &&
      _isRewardedAdLoaded &&
      _rewardedAd != null;

  AdsService({
    required EntitlementReadable entitlement,
    required AdGateStore adGateStore,
    required AdsConfig config,
    AdTriggerPolicy triggerPolicy = const CooldownAndIntervalAdPolicy(),
    required PlatformService platformService,
    void Function(bool isAdActive)? onAdActiveChanged,
    DateTime Function() clock = DateTime.now,
    AdsGateway? gateway,
    Duration consentTimeout = const Duration(seconds: 10),
    Duration rewardedLoadWaitTimeout = const Duration(seconds: 5),
  }) : _entitlement = entitlement,
       _adGateStore = adGateStore,
       _config = config,
       _triggerPolicy = triggerPolicy,
       _platformService = platformService,
       _onAdActiveChanged = onAdActiveChanged,
       _clock = clock,
       _gateway = gateway ?? GoogleMobileAdsGateway(),
       _consentTimeout = consentTimeout,
       _rewardedLoadWaitTimeout = rewardedLoadWaitTimeout,
       _isAmazon =
           platformService.cachedIsAmazon ??
           platformService.isAmazonBuildOverride {
    _entitlement.addListener(_onEntitlementChanged);
  }

  void _onEntitlementChanged() {
    if (_disposed) return;
    if (_entitlement.isPremium) {
      _interstitialLoadGeneration++;
      _interstitialRetryTimer?.cancel();
      _interstitialRetryAttempt = 0;
      _isAdLoading = false;
      _isAdLoaded = false;
      final idle = _interstitialAd;
      _interstitialAd = null;
      if (idle != null && !idle.finished) {
        idle.finished = true;
        idle.handle.dispose();
      }
    }
  }

  void _setPrivacyOptionsRequired(bool value) {
    if (_disposed) return;
    _privacyOptionsRequiredNotifier.value = value;
  }

  void _setAdActive(bool active) {
    _onAdActiveChanged?.call(active);
  }

  bool get _isAnyAdActive =>
      _activeInterstitialAd != null || _activeRewardedAd != null;

  /// Initializes UMP consent and Mobile Ads once (concurrent calls coalesce).
  Future<void> init() {
    if (kIsWeb || _disposed || _isInitialized) return Future<void>.value();
    return _initFuture ??= _performInit().whenComplete(() {
      _initFuture = null;
    });
  }

  Future<void> _performInit() async {
    if (kIsWeb || _disposed) return;
    _initAttempted = true;
    _isAmazon = await _platformService.isAmazon();
    if (_isAmazon || _disposed) {
      // Amazon Fire OS devices do not support Google Play Services / AdMob.
      return;
    }

    bool canRequest = false;
    bool umpSupported = true;
    try {
      canRequest = await _gateway.canRequestAds();
    } on MissingPluginException {
      umpSupported = false;
    } catch (e) {
      debugPrint('UMP canRequestAds error: $e');
    }

    if (canRequest && !_disposed) {
      await _initializeMobileAdsOnce();
    }

    if (umpSupported && !_disposed) {
      final consentAllowsAds = await _gatherConsent();
      if (consentAllowsAds) {
        canRequest = true;
      }
    }

    if ((canRequest || !umpSupported) && !_disposed) {
      await _initializeMobileAdsOnce();
    }
  }

  Future<bool> _gatherConsent() async {
    final updateCompleter = Completer<bool>();
    _consentUpdateCompleter = updateCompleter;
    var updateTimedOut = false;

    try {
      try {
        _gateway.requestConsentInfoUpdate(
          onSuccess: () async {
            if (!updateTimedOut && !updateCompleter.isCompleted) {
              updateCompleter.complete(true);
              return;
            }
            // If the consent info update completes after timeout, still show any
            // required consent form and initialize MobileAds if now allowed.
            if (updateTimedOut && !_disposed) {
              await _showConsentFormAndRefresh();
              if (_disposed) return;
              try {
                if (await _gateway.canRequestAds() && !_disposed) {
                  await _initializeMobileAdsOnce();
                }
              } catch (e) {
                debugPrint('UMP late canRequestAds error: $e');
              }
            }
          },
          onFailure: (String message) {
            debugPrint('UMP consent info update failed: $message');
            if (!updateCompleter.isCompleted) {
              updateCompleter.complete(false);
            }
          },
        );
      } on MissingPluginException {
        return true;
      } catch (e) {
        debugPrint('UMP requestConsentInfoUpdate error: $e');
        return false;
      }

      final updated = await updateCompleter.future.timeout(
        _consentTimeout,
        onTimeout: () {
          updateTimedOut = true;
          if (!updateCompleter.isCompleted) {
            updateCompleter.complete(false);
          }
          return false;
        },
      );

      if (_disposed) return false;

      if (updated) {
        await _showConsentFormAndRefresh();
      } else {
        await _refreshPrivacyOptionsStatus();
      }

      if (_disposed) return false;

      try {
        return await _gateway.canRequestAds();
      } catch (e) {
        debugPrint('UMP canRequestAds post-consent error: $e');
        return false;
      }
    } finally {
      if (identical(_consentUpdateCompleter, updateCompleter)) {
        _consentUpdateCompleter = null;
      }
    }
  }

  Future<void> _showConsentFormAndRefresh() async {
    try {
      await _gateway.loadAndShowConsentFormIfRequired();
      await _refreshPrivacyOptionsStatus();
    } on MissingPluginException {
      _setPrivacyOptionsRequired(false);
    } catch (e) {
      debugPrint('UMP post-update error: $e');
    }
  }

  Future<void> _refreshPrivacyOptionsStatus() async {
    try {
      final required = await _gateway.isPrivacyOptionsRequired();
      _setPrivacyOptionsRequired(required);
    } on MissingPluginException {
      _setPrivacyOptionsRequired(false);
    } catch (e) {
      debugPrint('UMP privacy options status error: $e');
    }
  }

  /// Presents Google UMP's privacy options form for users in regulated regions.
  Future<void> showPrivacyOptionsForm() async {
    if (kIsWeb || _disposed) return;
    _isAmazon = await _platformService.isAmazon();
    if (_isAmazon || _disposed) return;
    try {
      await _gateway.showPrivacyOptionsForm();
      await _refreshPrivacyOptionsStatus();
      if (_disposed) return;
      final allowed = await _gateway.canRequestAds();
      if (allowed && !_disposed) {
        await _initializeMobileAdsOnce();
      }
    } on MissingPluginException {
      // Unsupported on platforms without UMP channel.
    } catch (e) {
      debugPrint('Error showing privacy options form: $e');
    }
  }

  Future<void> _initializeMobileAdsOnce() {
    if (_isInitialized || _disposed || kIsWeb || _isAmazon) {
      return Future<void>.value();
    }
    return _mobileAdsInitFuture ??= _runInitializeMobileAds().whenComplete(() {
      _mobileAdsInitFuture = null;
    });
  }

  Future<void> _runInitializeMobileAds() async {
    if (_isInitialized || _disposed || kIsWeb || _isAmazon) return;
    try {
      await _gateway.initializeMobileAds();
      if (_disposed) return;
      _isInitialized = true;
      if (!_entitlement.isPremium && _config.interstitialUnitIds != null) {
        _loadInterstitialAd();
      }
      if (_config.rewardedUnitIds != null) {
        _loadRewardedAd();
      }
    } catch (e) {
      debugPrint('MobileAds initialization error: $e');
    }
  }

  void _scheduleInterstitialRetry() {
    if (_disposed ||
        !_isInitialized ||
        _entitlement.isPremium ||
        _config.interstitialUnitIds == null ||
        _interstitialRetryAttempt >= _config.retryDelays.length) {
      return;
    }
    final delay = _config.retryDelays[_interstitialRetryAttempt];
    _interstitialRetryAttempt++;
    _interstitialRetryTimer?.cancel();
    _interstitialRetryTimer = Timer(delay, () {
      if (!_disposed) _loadInterstitialAd();
    });
  }

  void _scheduleRewardedRetry() {
    if (_disposed ||
        !_isInitialized ||
        !canWatchRewardedAd ||
        _rewardedRetryAttempt >= _config.retryDelays.length) {
      return;
    }
    final delay = _config.retryDelays[_rewardedRetryAttempt];
    _rewardedRetryAttempt++;
    _rewardedRetryTimer?.cancel();
    _rewardedRetryTimer = Timer(delay, () {
      if (!_disposed) _loadRewardedAd();
    });
  }

  void _loadInterstitialAd() {
    final unitIds = _config.interstitialUnitIds;
    if (unitIds == null ||
        _disposed ||
        !_isInitialized ||
        kIsWeb ||
        _isAmazon ||
        _entitlement.isPremium ||
        _isAdLoading ||
        (_isAdLoaded && _interstitialAd != null)) {
      return;
    }
    _interstitialRetryTimer?.cancel();
    _isAdLoading = true;
    final loadGeneration = ++_interstitialLoadGeneration;

    try {
      _gateway.loadInterstitialAd(
        adUnitId: unitIds.resolve(),
        nonPersonalizedAds: _config.nonPersonalizedAds,
        onLoaded: (ad) {
          if (_disposed ||
              _entitlement.isPremium ||
              loadGeneration != _interstitialLoadGeneration) {
            ad.dispose();
            if (loadGeneration == _interstitialLoadGeneration) {
              _isAdLoading = false;
              _isAdLoaded = false;
            }
            return;
          }
          final entry = _LoadedAd<InterstitialAdHandle>(ad);
          _interstitialAd = entry;
          _isAdLoaded = true;
          _isAdLoading = false;
          _interstitialRetryAttempt = 0;
          ad.setFullScreenCallbacks(
            onShowed: () {
              if (!_disposed) _setAdActive(true);
            },
            onDismissed: () => _onInterstitialFinished(entry),
            onFailedToShow: (error) {
              debugPrint('Interstitial failed to show: $error');
              entry.failedToShow = true;
              _onInterstitialFinished(entry);
            },
          );
        },
        onFailedToLoad: (error) {
          if (_disposed ||
              _entitlement.isPremium ||
              loadGeneration != _interstitialLoadGeneration) {
            return;
          }
          debugPrint('Interstitial failed to load: $error');
          _interstitialAd = null;
          _isAdLoaded = false;
          _isAdLoading = false;
          _scheduleInterstitialRetry();
        },
      );
    } catch (e) {
      debugPrint('Error loading interstitial ad: $e');
      _interstitialAd = null;
      _isAdLoaded = false;
      _isAdLoading = false;
      _scheduleInterstitialRetry();
    }
  }

  void _onInterstitialFinished(_LoadedAd<InterstitialAdHandle> entry) {
    if (entry.finished) return;
    entry.finished = true;
    entry.handle.dispose();
    if (identical(_interstitialAd, entry)) {
      _interstitialAd = null;
      _isAdLoaded = false;
    }
    if (identical(_activeInterstitialAd, entry)) {
      _activeInterstitialAd = null;
    }
    if (_disposed) return;
    _setAdActive(false);
    if (!_entitlement.isPremium) {
      _loadInterstitialAd();
    }
  }

  void _loadRewardedAd() {
    final unitIds = _config.rewardedUnitIds;
    if (unitIds == null ||
        _disposed ||
        !_isInitialized ||
        !canWatchRewardedAd ||
        _isRewardedAdLoading ||
        (_isRewardedAdLoaded && _rewardedAd != null)) {
      return;
    }

    _rewardedRetryTimer?.cancel();
    _isRewardedAdLoading = true;
    final completer = Completer<bool>();
    _rewardedAdCompleter = completer;

    try {
      _gateway.loadRewardedAd(
        adUnitId: unitIds.resolve(),
        nonPersonalizedAds: _config.nonPersonalizedAds,
        onLoaded: (ad) {
          if (_disposed) {
            ad.dispose();
            _isRewardedAdLoading = false;
            _isRewardedAdLoaded = false;
            if (!completer.isCompleted) {
              completer.complete(false);
            }
            return;
          }
          final entry = _LoadedAd<RewardedAdHandle>(ad);
          _rewardedAd = entry;
          _isRewardedAdLoaded = true;
          _isRewardedAdLoading = false;
          _rewardedRetryAttempt = 0;
          if (!completer.isCompleted) {
            completer.complete(true);
          }
          ad.setFullScreenCallbacks(
            onShowed: () {
              if (!_disposed) _setAdActive(true);
            },
            onDismissed: () => _onRewardedFinished(entry),
            onFailedToShow: (error) {
              debugPrint('Rewarded failed to show: $error');
              entry.failedToShow = true;
              _onRewardedFinished(entry);
            },
          );
        },
        onFailedToLoad: (error) {
          if (_disposed) return;
          debugPrint('Rewarded failed to load: $error');
          _rewardedAd = null;
          _isRewardedAdLoaded = false;
          _isRewardedAdLoading = false;
          if (!completer.isCompleted) {
            completer.complete(false);
          }
          _scheduleRewardedRetry();
        },
      );
    } catch (e) {
      debugPrint('Error loading rewarded ad: $e');
      _rewardedAd = null;
      _isRewardedAdLoaded = false;
      _isRewardedAdLoading = false;
      if (!completer.isCompleted) {
        completer.complete(false);
      }
      _scheduleRewardedRetry();
    }
  }

  void _onRewardedFinished(_LoadedAd<RewardedAdHandle> entry) {
    if (entry.finished) return;
    entry.finished = true;
    entry.handle.dispose();
    if (identical(_rewardedAd, entry)) {
      _rewardedAd = null;
      _isRewardedAdLoaded = false;
    }
    if (identical(_activeRewardedAd, entry)) {
      _activeRewardedAd = null;
    }
    if (_disposed) return;
    _setAdActive(false);
    if (canWatchRewardedAd) {
      _loadRewardedAd();
    }
  }

  /// Attempts to show an interstitial ad, respecting premium suppression,
  /// background preloading, and [AdTriggerPolicy].
  ///
  /// Checks unloaded ad state and triggers background preloading BEFORE
  /// evaluating [AdTriggerPolicy] so free users always keep an interstitial
  /// preloaded.
  Future<bool> maybeShowAd() async {
    if (kIsWeb ||
        _isAmazon ||
        _disposed ||
        _entitlement.isPremium ||
        _config.interstitialUnitIds == null ||
        _isAnyAdActive) {
      return false;
    }

    if (!_isAdLoaded || _interstitialAd == null) {
      if (_isInitialized) {
        _interstitialRetryAttempt = 0;
        _loadInterstitialAd();
      } else if (_initAttempted) {
        unawaited(init());
      }
      return false;
    }

    if (!_triggerPolicy.shouldShowInterstitial(
      store: _adGateStore,
      now: _clock(),
    )) {
      return false;
    }

    final entry = _interstitialAd!;
    _interstitialAd = null;
    _isAdLoaded = false;
    _activeInterstitialAd = entry;

    try {
      await _adGateStore.recordAdShown();
    } catch (e) {
      debugPrint('Failed to record interstitial ad shown: $e');
      if (identical(_activeInterstitialAd, entry)) {
        _activeInterstitialAd = null;
      }
      if (!_disposed &&
          !_entitlement.isPremium &&
          !entry.finished &&
          _interstitialAd == null) {
        _interstitialAd = entry;
        _isAdLoaded = true;
      } else if (!entry.finished) {
        entry.finished = true;
        entry.handle.dispose();
      }
      return false;
    }

    if (_disposed ||
        _entitlement.isPremium ||
        !identical(_activeInterstitialAd, entry) ||
        _activeRewardedAd != null ||
        entry.finished) {
      if (identical(_activeInterstitialAd, entry)) {
        _activeInterstitialAd = null;
      }
      if (!entry.finished) {
        entry.finished = true;
        entry.handle.dispose();
      }
      return false;
    }

    _setAdActive(true);
    try {
      await entry.handle.show();
      return !entry.failedToShow;
    } catch (e) {
      debugPrint('Failed to show interstitial ad: $e');
      _onInterstitialFinished(entry);
      return false;
    }
  }

  /// Shows a rewarded ad, bypassing premium and interstitial cooldown gating.
  Future<bool> showRewardedAd({required VoidCallback onReward}) async {
    if (!canWatchRewardedAd || _disposed || _isAnyAdActive) {
      return false;
    }

    if (!_isInitialized && _initAttempted) {
      await init();
    }
    if (_disposed || !canWatchRewardedAd || _isAnyAdActive) {
      return false;
    }

    if ((!_isRewardedAdLoaded || _rewardedAd == null) &&
        !_isRewardedAdLoading &&
        _isInitialized) {
      _rewardedRetryAttempt = 0;
      _loadRewardedAd();
    }

    // If a load is currently in flight, wait up to the configured timeout.
    if ((!_isRewardedAdLoaded || _rewardedAd == null) &&
        _isRewardedAdLoading &&
        _rewardedAdCompleter != null) {
      try {
        await _rewardedAdCompleter!.future.timeout(
          _rewardedLoadWaitTimeout,
          onTimeout: () => false,
        );
      } catch (_) {}
    }

    if (_disposed ||
        !_isRewardedAdLoaded ||
        _rewardedAd == null ||
        _isAnyAdActive) {
      return false;
    }

    final entry = _rewardedAd!;
    _rewardedAd = null;
    _isRewardedAdLoaded = false;
    _activeRewardedAd = entry;

    _setAdActive(true);
    try {
      await entry.handle.show(onUserEarnedReward: onReward);
      return !entry.failedToShow;
    } catch (e) {
      debugPrint('Failed to show rewarded ad: $e');
      _onRewardedFinished(entry);
      return false;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _interstitialLoadGeneration++;
    _entitlement.removeListener(_onEntitlementChanged);
    _interstitialRetryTimer?.cancel();
    _rewardedRetryTimer?.cancel();
    _setAdActive(false);

    _disposeLoadedAd(_interstitialAd);
    _interstitialAd = null;
    _disposeLoadedAd(_activeInterstitialAd);
    _activeInterstitialAd = null;
    _isAdLoaded = false;
    _isAdLoading = false;

    _disposeLoadedAd(_rewardedAd);
    _rewardedAd = null;
    _disposeLoadedAd(_activeRewardedAd);
    _activeRewardedAd = null;
    _isRewardedAdLoaded = false;
    _isRewardedAdLoading = false;

    if (_consentUpdateCompleter != null &&
        !_consentUpdateCompleter!.isCompleted) {
      _consentUpdateCompleter!.complete(false);
    }
    _consentUpdateCompleter = null;

    if (_rewardedAdCompleter != null && !_rewardedAdCompleter!.isCompleted) {
      _rewardedAdCompleter!.complete(false);
    }
    _rewardedAdCompleter = null;

    _privacyOptionsRequiredNotifier.dispose();
  }

  static void _disposeLoadedAd<T extends Object>(_LoadedAd<T>? entry) {
    if (entry == null || entry.finished) return;
    entry.finished = true;
    final handle = entry.handle;
    if (handle is InterstitialAdHandle) {
      handle.dispose();
    } else if (handle is RewardedAdHandle) {
      handle.dispose();
    }
  }
}

class _LoadedAd<T> {
  final T handle;
  bool finished = false;
  bool failedToShow = false;

  _LoadedAd(this.handle);
}
