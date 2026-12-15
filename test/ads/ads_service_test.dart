import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rr_mobile_core/rr_mobile_core.dart';
import 'package:rr_mobile_core/testing.dart';

import '../support/fake_stores.dart';

class _MultiPendingInterstitialGateway extends FakeAdsGateway {
  final List<
    ({
      void Function(InterstitialAdHandle ad) onLoaded,
      void Function(String error) onFailedToLoad,
    })
  >
  pendingInterstitialLoads = [];

  _MultiPendingInterstitialGateway() : super(autoLoadInterstitial: false);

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
    pendingInterstitialLoads.add((
      onLoaded: onLoaded,
      onFailedToLoad: onFailedToLoad,
    ));
  }
}

class _TestUmpCodec extends StandardMessageCodec {
  @override
  dynamic readValueOfType(int type, ReadBuffer buffer) {
    if (type == 129) {
      // ConsentRequestParameters: (tagForUnderAgeOfConsent, consentDebugSettings)
      readValue(buffer);
      readValue(buffer);
      return const <String, Object?>{};
    }
    return super.readValueOfType(type, buffer);
  }
}

const _interstitialUnits = AdUnitIds(
  androidRelease: 'android-int-rel',
  iosRelease: 'ios-int-rel',
  androidTest: 'android-int-test',
  iosTest: 'ios-int-test',
);

const _rewardedUnits = AdUnitIds(
  androidRelease: 'android-rew-rel',
  iosRelease: 'ios-rew-rel',
  androidTest: 'android-rew-test',
  iosTest: 'ios-rew-test',
);

const _fullAdsConfig = AdsConfig(
  interstitialUnitIds: _interstitialUnits,
  rewardedUnitIds: _rewardedUnits,
);

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  group('AdUnitIds', () {
    test('resolves debug/release unit IDs for Android and iOS', () {
      expect(
        _interstitialUnits.resolve(
          isReleaseMode: false,
          platform: TargetPlatform.android,
        ),
        'android-int-test',
      );
      expect(
        _interstitialUnits.resolve(
          isReleaseMode: false,
          platform: TargetPlatform.iOS,
        ),
        'ios-int-test',
      );
      expect(
        _interstitialUnits.resolve(
          isReleaseMode: true,
          platform: TargetPlatform.android,
        ),
        'android-int-rel',
      );
      expect(
        _interstitialUnits.resolve(
          isReleaseMode: true,
          platform: TargetPlatform.iOS,
        ),
        'ios-int-rel',
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(_interstitialUnits.resolve(), 'ios-int-test');
    });
  });

  group('CooldownAndIntervalAdPolicy', () {
    const policy = CooldownAndIntervalAdPolicy(
      cooldownSeconds: 300,
      eventInterval: 3,
    );

    test(
      'returns false when adEventCount is 0 or negative (fixes 0 % 3 == 0 edge case)',
      () {
        final now = DateTime(2026, 6, 1, 12, 0, 0);
        expect(
          policy.shouldShowInterstitial(
            store: InMemoryAdGateStore(adEventCount: 0),
            now: now,
          ),
          isFalse,
        );
        expect(
          policy.shouldShowInterstitial(
            store: InMemoryAdGateStore(adEventCount: -3),
            now: now,
          ),
          isFalse,
        );
      },
    );

    test('checks event interval and cooldown boundaries accurately', () {
      final t0 = DateTime(2026, 6, 1, 12, 0, 0);
      final store = InMemoryAdGateStore(adEventCount: 1);

      expect(policy.shouldShowInterstitial(store: store, now: t0), isFalse);
      store.adEventCount = 2;
      expect(policy.shouldShowInterstitial(store: store, now: t0), isFalse);
      store.adEventCount = 3;
      expect(policy.shouldShowInterstitial(store: store, now: t0), isTrue);

      // Cooldown active for 299s, eligible at 300s
      store.lastAdTime = t0;
      store.adEventCount = 6;
      expect(
        policy.shouldShowInterstitial(
          store: store,
          now: t0.add(const Duration(seconds: 299)),
        ),
        isFalse,
      );
      expect(
        policy.shouldShowInterstitial(
          store: store,
          now: t0.add(const Duration(seconds: 300)),
        ),
        isTrue,
      );

      // Clock rollback (lastAdTime in the future) stays safe (false)
      expect(
        policy.shouldShowInterstitial(
          store: store,
          now: t0.subtract(const Duration(seconds: 10)),
        ),
        isFalse,
      );
    });
  });

  group('AdsService', () {
    late DateTime currentTime;
    late InMemoryEntitlementStore entitlementStore;
    late PurchaseStatus purchaseStatus;
    late InMemoryAdGateStore adGateStore;
    late FakePlatformDetector detector;
    late PlatformService platformService;
    late FakeAdsGateway gateway;
    late List<bool> adActiveHistory;

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      currentTime = DateTime(2026, 6, 1, 12, 0, 0);
      entitlementStore = InMemoryEntitlementStore();
      purchaseStatus = PurchaseStatus(entitlementStore);
      adGateStore = InMemoryAdGateStore(clock: () => currentTime);
      detector = FakePlatformDetector(isAmazon: false);
      platformService = PlatformService(
        detector: detector,
        isAmazonBuildOverride: false,
      );
      gateway = FakeAdsGateway();
      adActiveHistory = [];
    });

    tearDown(() {
      purchaseStatus.dispose();
      entitlementStore.dispose();
    });

    AdsService createService({
      AdsConfig config = _fullAdsConfig,
      AdTriggerPolicy policy = const CooldownAndIntervalAdPolicy(),
      PlatformService? customPlatformService,
      Duration consentTimeout = const Duration(seconds: 10),
      Duration rewardedLoadWaitTimeout = const Duration(seconds: 5),
    }) {
      return AdsService(
        entitlement: purchaseStatus,
        adGateStore: adGateStore,
        config: config,
        triggerPolicy: policy,
        platformService: customPlatformService ?? platformService,
        onAdActiveChanged: adActiveHistory.add,
        clock: () => currentTime,
        gateway: gateway,
        consentTimeout: consentTimeout,
        rewardedLoadWaitTimeout: rewardedLoadWaitTimeout,
      );
    }

    test(
      'uninitialized AdsService returns false immediately without loading',
      () async {
        final service = createService();
        addTearDown(service.dispose);

        expect(service.isInitialized, isFalse);
        expect(await service.maybeShowAd(), isFalse);
        expect(await service.showRewardedAd(onReward: () {}), isFalse);
        expect(gateway.interstitialLoadRequests, isEmpty);
        expect(gateway.rewardedLoadRequests, isEmpty);
      },
    );

    test(
      'canWatchRewardedAd requires rewardedUnitIds and non-Amazon platform',
      () async {
        final full = createService(config: _fullAdsConfig);
        addTearDown(full.dispose);
        expect(full.canWatchRewardedAd, isTrue);

        final noRewarded = createService(
          config: const AdsConfig(interstitialUnitIds: _interstitialUnits),
        );
        addTearDown(noRewarded.dispose);
        expect(noRewarded.canWatchRewardedAd, isFalse);

        final amazonBuild = createService(
          customPlatformService: PlatformService(isAmazonBuildOverride: true),
        );
        addTearDown(amazonBuild.dispose);
        expect(amazonBuild.isAmazon, isTrue);
        expect(amazonBuild.canWatchRewardedAd, isFalse);

        // Amazon detected dynamically during init()
        detector.isAmazon = true;
        final dynamicAmazon = createService();
        addTearDown(dynamicAmazon.dispose);
        await dynamicAmazon.init();
        expect(dynamicAmazon.isAmazon, isTrue);
        expect(dynamicAmazon.canWatchRewardedAd, isFalse);
        expect(gateway.initializeCount, 0);
      },
    );

    test(
      'optional ad unit IDs skip preloading for omitted ad formats',
      () async {
        // Ad-free config
        final adFree = createService(config: const AdsConfig());
        addTearDown(adFree.dispose);
        await adFree.init();
        expect(adFree.isInitialized, isTrue);
        expect(gateway.interstitialLoadRequests, isEmpty);
        expect(gateway.rewardedLoadRequests, isEmpty);

        // Rewarded-only config
        final rewardedOnly = createService(
          config: const AdsConfig(rewardedUnitIds: _rewardedUnits),
        );
        addTearDown(rewardedOnly.dispose);
        await rewardedOnly.init();
        expect(gateway.interstitialLoadRequests, isEmpty);
        expect(gateway.rewardedLoadRequests, hasLength(1));
        expect(await rewardedOnly.maybeShowAd(), isFalse);
      },
    );

    test(
      'UMP consent updates privacyOptionsRequiredNotifier and handles MissingPluginException fallback',
      () async {
        gateway.privacyOptionsRequired = true;
        final service = createService();
        addTearDown(service.dispose);

        final notifierEvents = <bool>[];
        service.privacyOptionsRequiredNotifier.addListener(() {
          notifierEvents.add(service.privacyOptionsRequiredNotifier.value);
        });

        await service.init();
        expect(service.isInitialized, isTrue);
        expect(service.isPrivacyOptionsRequired, isTrue);
        expect(notifierEvents, [true]);

        gateway.privacyOptionsRequired = false;
        await service.showPrivacyOptionsForm();
        expect(gateway.privacyOptionsFormCount, 1);
        expect(service.isPrivacyOptionsRequired, isFalse);
        expect(notifierEvents, [true, false]);

        // Platform without UMP plugin still initializes MobileAds cleanly
        final nonUmpGateway = FakeAdsGateway(umpSupported: false);
        final nonUmpService = AdsService(
          entitlement: purchaseStatus,
          adGateStore: adGateStore,
          config: _fullAdsConfig,
          platformService: platformService,
          gateway: nonUmpGateway,
        );
        addTearDown(nonUmpService.dispose);

        await nonUmpService.init();
        expect(nonUmpService.isInitialized, isTrue);
        expect(nonUmpGateway.initializeCount, 1);
      },
    );

    test(
      'UMP consent timeout still recovers if late consent callback completes',
      () async {
        gateway.canRequestAdsResult = false;
        gateway.deferConsentUpdate = true;

        final service = createService(
          consentTimeout: const Duration(milliseconds: 20),
        );
        addTearDown(service.dispose);

        await service.init();
        expect(service.isInitialized, isFalse);
        expect(gateway.pendingConsentSuccess, isNotNull);

        // Late consent update succeeds and permits ads
        gateway.canRequestAdsResult = true;
        gateway.privacyOptionsRequired = true;
        gateway.pendingConsentSuccess!.call();
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(service.isInitialized, isTrue);
        expect(service.isPrivacyOptionsRequired, isTrue);
      },
    );

    test(
      'maybeShowAd preloads unloaded interstitial BEFORE evaluating AdTriggerPolicy',
      () async {
        gateway.autoLoadInterstitial = false;
        final service = createService();
        addTearDown(service.dispose);

        await service.init();
        // Fail initial preload so interstitial is unloaded
        expect(gateway.interstitialLoadRequests, hasLength(1));
        gateway.failPendingInterstitialLoad();
        expect(service.isInterstitialAdLoaded, isFalse);
        expect(service.isAdLoading, isFalse);

        // adEventCount is 1 (policy would return false!), yet maybeShowAd must still preload!
        adGateStore.adEventCount = 1;
        expect(await service.maybeShowAd(), isFalse);
        expect(gateway.interstitialLoadRequests, hasLength(2));
        expect(service.isAdLoading, isTrue);
      },
    );

    test(
      'maybeShowAd shows interstitial when policy passes, coordinates adActive, and preloads next ad',
      () async {
        final service = createService();
        addTearDown(service.dispose);
        await service.init();
        expect(service.isInterstitialAdLoaded, isTrue);
        expect(gateway.interstitialLoadRequests, hasLength(1));

        // Event count 0 -> blocked by policy
        adGateStore.adEventCount = 0;
        expect(await service.maybeShowAd(), isFalse);
        expect(adGateStore.recordAdShownCalls, 0);

        // Event count 3 -> allowed!
        adGateStore.adEventCount = 3;
        expect(await service.maybeShowAd(), isTrue);
        expect(adGateStore.recordAdShownCalls, 1);
        expect(adGateStore.lastAdTime, currentTime);
        expect(adActiveHistory, [true, true, false]);
        expect(gateway.createdInterstitialAds.first.disposed, isTrue);
        // Automatically preloaded next interstitial after dismiss
        expect(gateway.interstitialLoadRequests, hasLength(2));

        // Immediately trying again at event 6 is blocked by cooldown
        adGateStore.adEventCount = 6;
        currentTime = currentTime.add(const Duration(seconds: 299));
        expect(await service.maybeShowAd(), isFalse);

        // 1 more second -> cooldown elapsed -> shows!
        currentTime = currentTime.add(const Duration(seconds: 1));
        expect(await service.maybeShowAd(), isTrue);
        expect(adGateStore.recordAdShownCalls, 2);
      },
    );

    test(
      'upgrading to Pro suppresses interstitials, disposes loaded ad, and allows rewarded ads',
      () async {
        final service = createService();
        addTearDown(service.dispose);
        await service.init();

        final loadedInterstitial = gateway.createdInterstitialAds.first;
        expect(service.isInterstitialAdLoaded, isTrue);

        await entitlementStore.setPremium(true);
        expect(loadedInterstitial.disposed, isTrue);
        expect(service.isInterstitialAdLoaded, isFalse);
        expect(service.isAdLoading, isFalse);

        adGateStore.adEventCount = 3;
        expect(await service.maybeShowAd(), isFalse);
        expect(gateway.interstitialLoadRequests, hasLength(1));

        // Rewarded ads still work for Pro users (opt-in voluntary ads)
        var rewarded = false;
        expect(
          await service.showRewardedAd(onReward: () => rewarded = true),
          isTrue,
        );
        expect(rewarded, isTrue);
      },
    );

    test(
      'showRewardedAd waits for in-flight load and times out cleanly if load stalls',
      () async {
        gateway.autoLoadRewarded = false;
        final service = createService(
          rewardedLoadWaitTimeout: const Duration(milliseconds: 30),
        );
        addTearDown(service.dispose);

        await service.init();
        expect(service.isRewardedAdLoading, isTrue);

        // Complete in-flight load while showRewardedAd is awaiting
        var rewardCount = 0;
        final showFuture = service.showRewardedAd(
          onReward: () => rewardCount++,
        );
        gateway.completePendingRewardedLoad();
        expect(await showFuture, isTrue);
        expect(rewardCount, 1);

        // Next load is in-flight and stalls -> times out cleanly returning false
        expect(service.isRewardedAdLoading, isTrue);
        expect(
          await service.showRewardedAd(onReward: () => rewardCount++),
          isFalse,
        );
        expect(rewardCount, 1);
      },
    );

    test(
      'show errors reset onAdActiveChanged(false) and preload replacement ad',
      () async {
        gateway.interstitialFactory =
            () =>
                FakeInterstitialAdHandle(showError: StateError('show failed'));
        gateway.rewardedFactory =
            () => FakeRewardedAdHandle(
              showError: StateError('rewarded show failed'),
            );

        final service = createService();
        addTearDown(service.dispose);
        await service.init();

        adGateStore.adEventCount = 3;
        expect(await service.maybeShowAd(), isFalse);
        expect(adActiveHistory.last, isFalse);
        expect(gateway.interstitialLoadRequests, hasLength(2));

        var rewarded = false;
        expect(
          await service.showRewardedAd(onReward: () => rewarded = true),
          isFalse,
        );
        expect(rewarded, isFalse);
        expect(adActiveHistory.last, isFalse);
        expect(gateway.rewardedLoadRequests, hasLength(2));
      },
    );

    testWidgets('retry backoff follows AdsConfig.retryDelays and caps retries', (
      tester,
    ) async {
      gateway.interstitialLoadSucceeds = false;
      gateway.rewardedLoadSucceeds = false;

      final service = createService(
        config: const AdsConfig(
          interstitialUnitIds: _interstitialUnits,
          rewardedUnitIds: _rewardedUnits,
          retryDelays: [
            Duration(seconds: 10),
            Duration(seconds: 30),
            Duration(seconds: 60),
          ],
        ),
      );
      addTearDown(service.dispose);

      await service.init();
      await tester.pump();
      expect(gateway.interstitialLoadRequests, hasLength(1));
      expect(gateway.rewardedLoadRequests, hasLength(1));

      // 9s -> no retry yet
      await tester.pump(const Duration(seconds: 9));
      expect(gateway.interstitialLoadRequests, hasLength(1));

      // +1s (10s total) -> retry #1
      await tester.pump(const Duration(seconds: 1));
      expect(gateway.interstitialLoadRequests, hasLength(2));
      expect(gateway.rewardedLoadRequests, hasLength(2));

      // +30s -> retry #2
      await tester.pump(const Duration(seconds: 30));
      expect(gateway.interstitialLoadRequests, hasLength(3));
      expect(gateway.rewardedLoadRequests, hasLength(3));

      // +60s -> retry #3
      await tester.pump(const Duration(seconds: 60));
      expect(gateway.interstitialLoadRequests, hasLength(4));
      expect(gateway.rewardedLoadRequests, hasLength(4));

      // Exhausted schedule -> no more automatic retries
      await tester.pump(const Duration(minutes: 10));
      expect(gateway.interstitialLoadRequests, hasLength(4));
      expect(gateway.rewardedLoadRequests, hasLength(4));

      // Reset debug override before testWidgets verifies foundation invariants.
      debugDefaultTargetPlatformOverride = null;
    });

    test(
      'concurrent init() calls coalesce and UMP update failure falls back to existing canRequestAds',
      () async {
        gateway.canRequestAdsResult = true;
        gateway.consentUpdateSucceeds = false;
        final service = createService();
        addTearDown(service.dispose);

        await Future.wait([service.init(), service.init()]);

        expect(service.isInitialized, isTrue);
        expect(gateway.initializeCount, 1);
        expect(gateway.consentUpdateCount, 1);
      },
    );

    test(
      'dispose resets adActive, disposes loaded ads, cancels timers, and is idempotent',
      () async {
        final service = createService();
        await service.init();

        final interstitial = gateway.createdInterstitialAds.first;
        final rewarded = gateway.createdRewardedAds.first;
        adActiveHistory.clear();

        service.dispose();
        service.dispose(); // idempotent

        expect(adActiveHistory, [false]);
        expect(interstitial.disposed, isTrue);
        expect(rewarded.disposed, isTrue);
        expect(service.isInterstitialAdLoaded, isFalse);
        expect(service.isRewardedAdAvailable, isFalse);
      },
    );

    test(
      'prevents double-show while an interstitial or rewarded ad is actively presenting',
      () async {
        gateway.interstitialFactory =
            () => FakeInterstitialAdHandle(autoShowAndDismiss: false);
        gateway.rewardedFactory =
            () => FakeRewardedAdHandle(autoShowAndDismiss: false);

        final service = createService(
          policy: const CooldownAndIntervalAdPolicy(
            cooldownSeconds: 0,
            eventInterval: 1,
          ),
        );
        addTearDown(service.dispose);
        await service.init();

        final interstitial = gateway.createdInterstitialAds.single;
        final rewarded = gateway.createdRewardedAds.single;

        // Interstitial: show once -> slot immediately detached, second call is blocked
        adGateStore.adEventCount = 1;
        expect(await service.maybeShowAd(), isTrue);
        expect(service.isInterstitialAdLoaded, isFalse);
        expect(interstitial.showCount, 1);

        expect(await service.maybeShowAd(), isFalse);
        expect(interstitial.showCount, 1);

        // Upgrading to Pro mid-presentation must NOT dispose the actively showing ad
        await entitlementStore.setPremium(true);
        expect(interstitial.disposed, isFalse);

        // Dismissing active interstitial disposes it cleanly and does NOT preload (now Pro)
        interstitial.triggerDismissed();
        expect(interstitial.disposed, isTrue);
        expect(gateway.interstitialLoadRequests, hasLength(1));

        // Rewarded: show once -> slot immediately detached, double-tap blocked
        var rewards = 0;
        expect(await service.showRewardedAd(onReward: () => rewards++), isTrue);
        expect(service.isRewardedAdAvailable, isFalse);
        expect(rewarded.showCount, 1);

        expect(
          await service.showRewardedAd(onReward: () => rewards++),
          isFalse,
        );
        expect(rewarded.showCount, 1);

        rewarded.triggerReward();
        rewarded.triggerDismissed();
        expect(rewards, 1);
        expect(rewarded.disposed, isTrue);
        expect(gateway.rewardedLoadRequests, hasLength(2));
      },
    );

    test(
      'prevents cross-format full-screen ad overlap and keeps onAdActiveChanged balanced',
      () async {
        gateway.interstitialFactory =
            () => FakeInterstitialAdHandle(autoShowAndDismiss: false);
        gateway.rewardedFactory =
            () => FakeRewardedAdHandle(autoShowAndDismiss: false);

        final service = createService(
          policy: const CooldownAndIntervalAdPolicy(
            cooldownSeconds: 0,
            eventInterval: 1,
          ),
        );
        addTearDown(service.dispose);
        await service.init();

        final firstInterstitial = gateway.createdInterstitialAds.single;
        final firstRewarded = gateway.createdRewardedAds.single;

        // 1. Interstitial active -> showRewardedAd must be blocked.
        adGateStore.adEventCount = 1;
        expect(await service.maybeShowAd(), isTrue);
        expect(adActiveHistory, [true]);
        expect(firstInterstitial.showCount, 1);

        var rewards = 0;
        expect(
          await service.showRewardedAd(onReward: () => rewards++),
          isFalse,
        );
        expect(firstRewarded.showCount, 0);
        expect(rewards, 0);
        expect(adActiveHistory, [true]);

        // Dismiss interstitial -> balanced false; now rewarded ad can show.
        firstInterstitial.triggerDismissed();
        expect(adActiveHistory, [true, false]);

        // 2. Rewarded active -> maybeShowAd must be blocked (and not record ad shown).
        final secondInterstitial = gateway.createdInterstitialAds.last;
        expect(await service.showRewardedAd(onReward: () => rewards++), isTrue);
        expect(adActiveHistory, [true, false, true]);
        expect(firstRewarded.showCount, 1);

        final recordCallsBefore = adGateStore.recordAdShownCalls;
        adGateStore.adEventCount = 2;
        expect(await service.maybeShowAd(), isFalse);
        expect(secondInterstitial.showCount, 0);
        expect(adGateStore.recordAdShownCalls, recordCallsBefore);
        expect(adActiveHistory, [true, false, true]);

        // Dismiss rewarded -> balanced false; now interstitial can show.
        firstRewarded.triggerReward();
        firstRewarded.triggerDismissed();
        expect(rewards, 1);
        expect(adActiveHistory, [true, false, true, false]);

        expect(await service.maybeShowAd(), isTrue);
        expect(secondInterstitial.showCount, 1);
        expect(adActiveHistory, [true, false, true, false, true]);
        secondInterstitial.triggerDismissed();
        expect(adActiveHistory, [true, false, true, false, true, false]);

        // 3. Async load-wait race: showRewardedAd awaiting in-flight rewarded load
        //    must abort if maybeShowAd presents an interstitial while waiting.
        gateway.autoLoadRewarded = false;
        final thirdRewarded = gateway.createdRewardedAds.last;
        // Consume already-loaded rewarded ad to kick off an in-flight deferred load.
        expect(await service.showRewardedAd(onReward: () => rewards++), isTrue);
        thirdRewarded.triggerDismissed();
        expect(service.isRewardedAdLoading, isTrue);

        adActiveHistory.clear();
        final pendingRewardedFuture = service.showRewardedAd(
          onReward: () => rewards++,
        );
        await Future<void>.delayed(Duration.zero);

        // Interstitial presents while showRewardedAd is awaiting rewarded load.
        final thirdInterstitial = gateway.createdInterstitialAds.last;
        adGateStore.adEventCount = 3;
        expect(await service.maybeShowAd(), isTrue);
        expect(adActiveHistory, [true]);

        // Rewarded load now finishes -> pending showRewardedAd MUST NOT overlap!
        final fourthRewarded = gateway.completePendingRewardedLoad();
        expect(await pendingRewardedFuture, isFalse);
        expect(fourthRewarded.showCount, 0);
        expect(adActiveHistory, [true]);

        thirdInterstitial.triggerDismissed();
        expect(adActiveHistory, [true, false]);
      },
    );

    test(
      'synchronous onFailedToShow returns false and never double-disposes or double-preloads',
      () async {
        gateway.interstitialFactory =
            () => FakeInterstitialAdHandle(
              failToShowError: 'native present failed',
            );
        gateway.rewardedFactory =
            () => FakeRewardedAdHandle(
              failToShowError: 'native rewarded present failed',
            );

        final service = createService();
        addTearDown(service.dispose);
        await service.init();

        adGateStore.adEventCount = 3;
        expect(await service.maybeShowAd(), isFalse);
        expect(adActiveHistory.last, isFalse);
        expect(gateway.interstitialLoadRequests, hasLength(2));

        var rewarded = false;
        expect(
          await service.showRewardedAd(onReward: () => rewarded = true),
          isFalse,
        );
        expect(rewarded, isFalse);
        expect(adActiveHistory.last, isFalse);
        expect(gateway.rewardedLoadRequests, hasLength(2));
      },
    );

    testWidgets(
      'disposing AdsService cancels pending UMP consent timeout timer cleanly',
      (tester) async {
        gateway.canRequestAdsResult = false;
        gateway.deferConsentUpdate = true;

        final service = createService(
          consentTimeout: const Duration(seconds: 10),
        );

        final initFuture = service.init();
        await tester.pump();

        service.dispose();
        await initFuture;
        expect(service.isInitialized, isFalse);

        debugDefaultTargetPlatformOverride = null;
      },
    );

    test(
      'concurrent MobileAds initialization requests coalesce into a single initializeMobileAds call',
      () async {
        gateway.canRequestAdsResult = false;
        gateway.deferConsentUpdate = true;

        final service = createService(
          consentTimeout: const Duration(milliseconds: 10),
        );
        addTearDown(service.dispose);

        await service.init();
        expect(service.isInitialized, isFalse);

        final initGate = Completer<void>();
        gateway.initializeGate = initGate;
        gateway.canRequestAdsResult = true;

        // Trigger late consent callback AND showPrivacyOptionsForm concurrently
        gateway.pendingConsentSuccess!.call();
        final privacyFuture = service.showPrivacyOptionsForm();
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(gateway.initializeCount, 1);

        initGate.complete();
        await privacyFuture;
        expect(service.isInitialized, isTrue);
        expect(gateway.initializeCount, 1);
      },
    );

    test(
      'maybeShowAd blocks concurrent showRewardedAd during async recordAdShown and recovers cleanly if recordAdShown throws',
      () async {
        gateway.interstitialFactory =
            () => FakeInterstitialAdHandle(autoShowAndDismiss: false);
        gateway.rewardedFactory =
            () => FakeRewardedAdHandle(autoShowAndDismiss: false);

        final service = createService(
          policy: const CooldownAndIntervalAdPolicy(
            cooldownSeconds: 0,
            eventInterval: 1,
          ),
        );
        addTearDown(service.dispose);
        await service.init();

        final interstitial = gateway.createdInterstitialAds.single;
        final rewarded = gateway.createdRewardedAds.single;

        // 1. Slow recordAdShown blocks concurrent showRewardedAd and second maybeShowAd.
        final recordGate = Completer<void>();
        adGateStore.recordAdShownGate = recordGate;
        adGateStore.adEventCount = 1;

        final interstitialFuture = service.maybeShowAd();
        await Future<void>.delayed(Duration.zero);

        var rewards = 0;
        expect(
          await service.showRewardedAd(onReward: () => rewards++),
          isFalse,
        );
        expect(await service.maybeShowAd(), isFalse);
        expect(rewarded.showCount, 0);
        expect(interstitial.showCount, 0);

        // 2. If recordAdShown throws, interstitial is restored (not disposed) and onAdActiveChanged stays clean.
        adGateStore.recordAdShownError = StateError('disk full');
        recordGate.complete();
        expect(await interstitialFuture, isFalse);
        expect(adActiveHistory, isEmpty);
        expect(interstitial.disposed, isFalse);
        expect(service.isInterstitialAdLoaded, isTrue);

        // 3. Clearing the error lets the restored interstitial present normally.
        adGateStore.recordAdShownGate = null;
        adGateStore.recordAdShownError = null;
        expect(await service.maybeShowAd(), isTrue);
        expect(interstitial.showCount, 1);
        expect(adActiveHistory, [true]);
        interstitial.triggerDismissed();
        expect(adActiveHistory, [true, false]);
        expect(interstitial.disposeCount, 1);

        // 4. Disposing while recordAdShown is awaiting and subsequently throws never double-disposes.
        final nextInterstitial = gateway.createdInterstitialAds.last;
        final disposeGate = Completer<void>();
        adGateStore.recordAdShownGate = disposeGate;
        adGateStore.recordAdShownError = StateError('closed during dispose');
        final midDisposeFuture = service.maybeShowAd();
        await Future<void>.delayed(Duration.zero);

        service.dispose();
        disposeGate.complete();
        expect(await midDisposeFuture, isFalse);
        expect(nextInterstitial.disposeCount, 1);
      },
    );

    test(
      'stale in-flight interstitial load after Pro toggle never leaks or clobbers newer loaded ad',
      () async {
        final multiGateway = _MultiPendingInterstitialGateway();
        final service = AdsService(
          entitlement: purchaseStatus,
          adGateStore: adGateStore,
          config: _fullAdsConfig,
          platformService: platformService,
          onAdActiveChanged: adActiveHistory.add,
          clock: () => currentTime,
          gateway: multiGateway,
        );
        addTearDown(service.dispose);

        await service.init();
        expect(multiGateway.pendingInterstitialLoads, hasLength(1));
        final staleLoad = multiGateway.pendingInterstitialLoads[0];

        // Upgrade to Pro cancels loading flag, then revert to non-Pro and start Load #2.
        await entitlementStore.setPremium(true);
        await entitlementStore.setPremium(false);

        adGateStore.adEventCount = 3;
        expect(await service.maybeShowAd(), isFalse);
        expect(multiGateway.pendingInterstitialLoads, hasLength(2));
        final freshLoad = multiGateway.pendingInterstitialLoads[1];

        // Load #2 succeeds first.
        final freshAd = FakeInterstitialAdHandle(autoShowAndDismiss: false);
        freshLoad.onLoaded(freshAd);
        expect(service.isInterstitialAdLoaded, isTrue);
        expect(freshAd.disposed, isFalse);

        // Stale Load #1 now finishes with onLoaded -> must dispose stale ad and preserve freshAd.
        final staleAd = FakeInterstitialAdHandle(autoShowAndDismiss: false);
        staleLoad.onLoaded(staleAd);
        expect(staleAd.disposeCount, 1);
        expect(freshAd.disposed, isFalse);
        expect(service.isInterstitialAdLoaded, isTrue);

        // Stale Load #1 onFailedToLoad must also be ignored and preserve freshAd.
        staleLoad.onFailedToLoad('stale timeout');
        expect(freshAd.disposed, isFalse);
        expect(service.isInterstitialAdLoaded, isTrue);
      },
    );

    test(
      'showPrivacyOptionsForm skips UMP on dynamically detected Amazon Fire OS even before init()',
      () async {
        detector.isAmazon = true;
        final service = createService();
        addTearDown(service.dispose);

        // Called before init() on a Fire OS device (not AMAZON_BUILD).
        await service.showPrivacyOptionsForm();
        expect(service.isAmazon, isTrue);
        expect(gateway.privacyOptionsFormCount, 0);
      },
    );
  });

  group('GoogleMobileAdsGateway (UMP MethodChannel adapter)', () {
    final umpChannel = MethodChannel(
      'plugins.flutter.io/google_mobile_ads/ump',
      StandardMethodCodec(_TestUmpCodec()),
    );

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(umpChannel, null);
    });

    test(
      'maps UMP consent methods, privacy options status, and update failure via UMP channel',
      () async {
        var updateShouldFail = false;
        var privacyStatusInt = 1; // required
        final invokedMethods = <String>[];

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(umpChannel, (call) async {
              invokedMethods.add(call.method);
              switch (call.method) {
                case 'ConsentInformation#canRequestAds':
                  return true;
                case 'ConsentInformation#requestConsentInfoUpdate':
                  if (updateShouldFail) {
                    throw PlatformException(code: '1', message: 'UMP offline');
                  }
                  return null;
                case 'UserMessagingPlatform#loadAndShowConsentFormIfRequired':
                  return null;
                case 'ConsentInformation#getPrivacyOptionsRequirementStatus':
                  return privacyStatusInt;
                case 'UserMessagingPlatform#showPrivacyOptionsForm':
                  return null;
                default:
                  return null;
              }
            });

        final gateway = GoogleMobileAdsGateway();
        expect(await gateway.canRequestAds(), isTrue);

        final successCompleter = Completer<bool>();
        gateway.requestConsentInfoUpdate(
          onSuccess: () => successCompleter.complete(true),
          onFailure: (_) => successCompleter.complete(false),
        );
        expect(await successCompleter.future, isTrue);

        updateShouldFail = true;
        final failureCompleter = Completer<String>();
        gateway.requestConsentInfoUpdate(
          onSuccess: () => failureCompleter.complete('unexpected'),
          onFailure: failureCompleter.complete,
        );
        expect(await failureCompleter.future, 'UMP offline');

        await gateway.loadAndShowConsentFormIfRequired();
        expect(await gateway.isPrivacyOptionsRequired(), isTrue);

        privacyStatusInt = 0; // notRequired
        await gateway.showPrivacyOptionsForm();
        expect(await gateway.isPrivacyOptionsRequired(), isFalse);
        expect(
          invokedMethods,
          containsAll([
            'ConsentInformation#canRequestAds',
            'ConsentInformation#requestConsentInfoUpdate',
            'UserMessagingPlatform#loadAndShowConsentFormIfRequired',
            'ConsentInformation#getPrivacyOptionsRequirementStatus',
            'UserMessagingPlatform#showPrivacyOptionsForm',
          ]),
        );
      },
    );
  });
}
