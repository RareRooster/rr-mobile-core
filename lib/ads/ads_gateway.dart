import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// SDK-agnostic handle to a loaded interstitial ad.
abstract class InterstitialAdHandle {
  /// Attaches full-screen presentation lifecycle callbacks.
  void setFullScreenCallbacks({
    VoidCallback? onShowed,
    VoidCallback? onDismissed,
    void Function(String error)? onFailedToShow,
  });

  /// Presents the interstitial ad full screen.
  Future<void> show();

  /// Releases native ad resources.
  void dispose();
}

/// SDK-agnostic handle to a loaded rewarded ad.
abstract class RewardedAdHandle {
  /// Attaches full-screen presentation lifecycle callbacks.
  void setFullScreenCallbacks({
    VoidCallback? onShowed,
    VoidCallback? onDismissed,
    void Function(String error)? onFailedToShow,
  });

  /// Presents the rewarded ad full screen, invoking [onUserEarnedReward] when
  /// the user earns the reward.
  Future<void> show({required VoidCallback onUserEarnedReward});

  /// Releases native ad resources.
  void dispose();
}

/// Thin SDK gateway interface wrapping Google Mobile Ads and Google UMP consent
/// APIs so [AdsService] can be tested deterministically without platform channels.
abstract class AdsGateway {
  /// Returns whether UMP consent currently permits requesting ads.
  ///
  /// May throw `MissingPluginException` on platforms without UMP support.
  Future<bool> canRequestAds();

  /// Requests an asynchronous consent info update from UMP.
  void requestConsentInfoUpdate({
    required VoidCallback onSuccess,
    required void Function(String message) onFailure,
  });

  /// Loads and displays a UMP consent form if required.
  Future<void> loadAndShowConsentFormIfRequired();

  /// Returns whether UMP requires displaying a privacy options entry point.
  Future<bool> isPrivacyOptionsRequired();

  /// Presents the UMP privacy options form.
  Future<void> showPrivacyOptionsForm();

  /// Initializes the underlying Mobile Ads SDK.
  Future<void> initializeMobileAds();

  /// Initiates an interstitial ad load.
  void loadInterstitialAd({
    required String adUnitId,
    required bool nonPersonalizedAds,
    required void Function(InterstitialAdHandle ad) onLoaded,
    required void Function(String error) onFailedToLoad,
  });

  /// Initiates a rewarded ad load.
  void loadRewardedAd({
    required String adUnitId,
    required bool nonPersonalizedAds,
    required void Function(RewardedAdHandle ad) onLoaded,
    required void Function(String error) onFailedToLoad,
  });
}

class _GoogleInterstitialAdHandle implements InterstitialAdHandle {
  final InterstitialAd _ad;

  _GoogleInterstitialAdHandle(this._ad);

  @override
  void setFullScreenCallbacks({
    VoidCallback? onShowed,
    VoidCallback? onDismissed,
    void Function(String error)? onFailedToShow,
  }) {
    _ad.fullScreenContentCallback = FullScreenContentCallback<InterstitialAd>(
      onAdShowedFullScreenContent: (_) => onShowed?.call(),
      onAdDismissedFullScreenContent: (_) => onDismissed?.call(),
      onAdFailedToShowFullScreenContent:
          (_, error) => onFailedToShow?.call(error.toString()),
    );
  }

  @override
  Future<void> show() => _ad.show();

  @override
  void dispose() {
    _ad.dispose();
  }
}

class _GoogleRewardedAdHandle implements RewardedAdHandle {
  final RewardedAd _ad;

  _GoogleRewardedAdHandle(this._ad);

  @override
  void setFullScreenCallbacks({
    VoidCallback? onShowed,
    VoidCallback? onDismissed,
    void Function(String error)? onFailedToShow,
  }) {
    _ad.fullScreenContentCallback = FullScreenContentCallback<RewardedAd>(
      onAdShowedFullScreenContent: (_) => onShowed?.call(),
      onAdDismissedFullScreenContent: (_) => onDismissed?.call(),
      onAdFailedToShowFullScreenContent:
          (_, error) => onFailedToShow?.call(error.toString()),
    );
  }

  @override
  Future<void> show({required VoidCallback onUserEarnedReward}) =>
      _ad.show(onUserEarnedReward: (_, _) => onUserEarnedReward());

  @override
  void dispose() {
    _ad.dispose();
  }
}

/// Production [AdsGateway] backed by `google_mobile_ads` (AdMob + Google UMP).
class GoogleMobileAdsGateway implements AdsGateway {
  @override
  Future<bool> canRequestAds() => ConsentInformation.instance.canRequestAds();

  @override
  void requestConsentInfoUpdate({
    required VoidCallback onSuccess,
    required void Function(String message) onFailure,
  }) {
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      onSuccess,
      (FormError error) => onFailure(error.message),
    );
  }

  @override
  Future<void> loadAndShowConsentFormIfRequired() async {
    await ConsentForm.loadAndShowConsentFormIfRequired((FormError? formError) {
      if (formError != null) {
        debugPrint('UMP consent form error: ${formError.message}');
      }
    });
  }

  @override
  Future<bool> isPrivacyOptionsRequired() async {
    final status =
        await ConsentInformation.instance.getPrivacyOptionsRequirementStatus();
    return status == PrivacyOptionsRequirementStatus.required;
  }

  @override
  Future<void> showPrivacyOptionsForm() async {
    await ConsentForm.showPrivacyOptionsForm((FormError? formError) {
      if (formError != null) {
        debugPrint('UMP privacy options form error: ${formError.message}');
      }
    });
  }

  @override
  Future<void> initializeMobileAds() async {
    await MobileAds.instance.initialize();
  }

  @override
  void loadInterstitialAd({
    required String adUnitId,
    required bool nonPersonalizedAds,
    required void Function(InterstitialAdHandle ad) onLoaded,
    required void Function(String error) onFailedToLoad,
  }) {
    InterstitialAd.load(
      adUnitId: adUnitId,
      request: AdRequest(nonPersonalizedAds: nonPersonalizedAds),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) => onLoaded(_GoogleInterstitialAdHandle(ad)),
        onAdFailedToLoad: (error) => onFailedToLoad(error.toString()),
      ),
    );
  }

  @override
  void loadRewardedAd({
    required String adUnitId,
    required bool nonPersonalizedAds,
    required void Function(RewardedAdHandle ad) onLoaded,
    required void Function(String error) onFailedToLoad,
  }) {
    RewardedAd.load(
      adUnitId: adUnitId,
      request: AdRequest(nonPersonalizedAds: nonPersonalizedAds),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) => onLoaded(_GoogleRewardedAdHandle(ad)),
        onAdFailedToLoad: (error) => onFailedToLoad(error.toString()),
      ),
    );
  }
}
