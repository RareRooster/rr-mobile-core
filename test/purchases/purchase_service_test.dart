import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:rr_mobile_core/rr_mobile_core.dart';
import 'package:rr_mobile_core/testing.dart';

import '../support/fake_stores.dart';

const _defaultConfig = PurchaseConfig(
  appleApiKey: 'appl_key',
  googleApiKey: 'goog_key',
  amazonApiKey: 'amzn_key',
  primaryEntitlementId: 'pro',
  products: [
    PurchaseProductSpec(
      id: 'pro',
      storeProductId: 'game_pro',
      packageIdentifiers: ['pro', r'$rc_lifetime'],
      isConsumable: false,
      entitlementId: 'pro',
      preferLifetime: true,
      fallbackPrice: r'$1.99',
    ),
    PurchaseProductSpec(
      id: 'hints_10',
      storeProductId: 'game_hints_10',
      packageIdentifiers: ['hints_10', '10 Hint Pack'],
      isConsumable: true,
      fallbackPrice: r'$0.99',
    ),
  ],
);

PurchaseOfferingsInfo _sampleOfferings({
  String proPrice = '£1.79',
  String hintsPrice = '£0.89',
}) {
  final proPkg = PurchasePackageInfo(
    identifier: r'$rc_lifetime',
    storeProductId: 'game_pro',
    priceString: proPrice,
    isLifetime: true,
    offeringIdentifier: 'default',
  );
  final hintsPkg = PurchasePackageInfo(
    identifier: 'hints_10',
    storeProductId: 'game_hints_10',
    priceString: hintsPrice,
    offeringIdentifier: 'default',
  );
  final offering = PurchaseOfferingInfo(
    identifier: 'default',
    lifetime: proPkg,
    availablePackages: [proPkg, hintsPkg],
  );
  return PurchaseOfferingsInfo(current: offering, all: [offering]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  group('PurchaseStatus', () {
    test(
      'deduplicates notifications so listeners fire only when isPremium flips',
      () async {
        final store = InMemoryEntitlementStore(isPremium: false);
        final status = PurchaseStatus(store);
        addTearDown(() {
          status.dispose();
          store.dispose();
        });

        var notifyCount = 0;
        status.addListener(() => notifyCount++);

        expect(status.isPremium, isFalse);

        // Unrelated persistence change should NOT fire PurchaseStatus listeners.
        store.notifyUnrelatedChange();
        expect(notifyCount, 0);

        // Writing the same value should NOT fire.
        await store.setPremium(false);
        expect(notifyCount, 0);

        // Flipping false -> true fires once.
        await store.setPremium(true);
        expect(status.isPremium, isTrue);
        expect(notifyCount, 1);

        // Writing true again or unrelated changes should NOT fire.
        await store.setPremium(true);
        store.notifyUnrelatedChange();
        expect(notifyCount, 1);

        // Flipping true -> false fires once.
        await store.setPremium(false);
        expect(status.isPremium, isFalse);
        expect(notifyCount, 2);

        // Dispose is idempotent and stops forwarding.
        status.dispose();
        status.dispose();
        await store.setPremium(true);
        expect(notifyCount, 2);
      },
    );
  });

  group('PurchaseConfig & PurchaseProductSpec', () {
    test(
      'matches exact store product IDs and Play Billing base-plan suffixes',
      () {
        const spec = PurchaseProductSpec(
          id: 'pro',
          storeProductId: 'game_pro',
          packageIdentifiers: ['pro', r'$rc_lifetime'],
          fallbackPrice: r'$1.99',
        );

        expect(spec.matchesStoreProductId('game_pro'), isTrue);
        expect(spec.matchesStoreProductId('game_pro:lifetime-base'), isTrue);
        expect(spec.matchesStoreProductId('game_pro_2'), isFalse);

        expect(
          spec.matchesPackage(
            packageIdentifier: r'$rc_lifetime',
            productIdentifier: 'other',
          ),
          isTrue,
        );
        expect(
          spec.matchesPackage(
            packageIdentifier: 'game_pro',
            productIdentifier: 'other',
          ),
          isTrue,
        );
        expect(
          spec.matchesPackage(
            packageIdentifier: 'custom',
            productIdentifier: 'game_pro:base',
          ),
          isTrue,
        );
        expect(
          spec.matchesPackage(
            packageIdentifier: 'custom',
            productIdentifier: 'unrelated',
          ),
          isFalse,
        );
      },
    );

    test('duplicate product IDs in PurchaseConfig throw ArgumentError', () {
      final store = InMemoryEntitlementStore();
      addTearDown(store.dispose);

      expect(
        () => PurchaseService(
          entitlementStore: store,
          platformService: PlatformService(detector: FakePlatformDetector()),
          gateway: FakePurchasesGateway(),
          config: const PurchaseConfig(
            primaryEntitlementId: 'pro',
            products: [
              PurchaseProductSpec(
                id: 'dup',
                storeProductId: 'a',
                fallbackPrice: r'$1',
              ),
              PurchaseProductSpec(
                id: 'dup',
                storeProductId: 'b',
                fallbackPrice: r'$2',
              ),
            ],
          ),
        ),
        throwsArgumentError,
      );
    });
  });

  group('PurchaseService', () {
    late InMemoryEntitlementStore store;
    late FakePlatformDetector detector;
    late PlatformService platformService;
    late FakePurchasesGateway gateway;
    late PurchaseService service;
    late List<String> grantedConsumables;

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      store = InMemoryEntitlementStore();
      detector = FakePlatformDetector(isAmazon: false);
      platformService = PlatformService(
        detector: detector,
        isAmazonBuildOverride: false,
      );
      gateway = FakePurchasesGateway(offerings: _sampleOfferings());
      grantedConsumables = [];
      service = PurchaseService(
        entitlementStore: store,
        config: _defaultConfig,
        platformService: platformService,
        gateway: gateway,
        onConsumablePurchased: (productId) async {
          grantedConsumables.add(productId);
        },
      );
    });

    tearDown(() {
      service.dispose();
      store.dispose();
    });

    test(
      'priceFor returns fallback prices before init and localized prices after init',
      () async {
        expect(service.priceFor('pro'), r'$1.99');
        expect(service.priceFor('hints_10'), r'$0.99');

        await service.init();

        expect(service.isConfigured, isTrue);
        expect(service.priceFor('pro'), '£1.79');
        expect(service.priceFor('hints_10'), '£0.89');
        expect(gateway.lastConfiguredApiKey, 'goog_key');
        expect(gateway.lastConfiguredUseAmazonStore, isFalse);
        expect(gateway.activeListenerCount, 1);
      },
    );

    test(
      'priceFor and buyProduct throw ArgumentError for unknown product IDs',
      () {
        expect(() => service.priceFor('does_not_exist'), throwsArgumentError);
        expect(() => service.buyProduct('does_not_exist'), throwsArgumentError);
      },
    );

    test(
      'selects correct store API key per platform (iOS, macOS, Google Play, Amazon, unsupported)',
      () async {
        // iOS -> Apple key
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        final iosGateway = FakePurchasesGateway();
        final iosService = PurchaseService(
          entitlementStore: store,
          config: _defaultConfig,
          platformService: platformService,
          gateway: iosGateway,
        );
        addTearDown(iosService.dispose);
        await iosService.init();
        expect(iosGateway.lastConfiguredApiKey, 'appl_key');
        expect(iosGateway.lastConfiguredUseAmazonStore, isFalse);

        // Android Amazon -> Amazon key
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final amazonGateway = FakePurchasesGateway();
        final amazonService = PurchaseService(
          entitlementStore: store,
          config: _defaultConfig,
          platformService: PlatformService(
            detector: FakePlatformDetector(isAmazon: true),
            isAmazonBuildOverride: false,
          ),
          gateway: amazonGateway,
        );
        addTearDown(amazonService.dispose);
        await amazonService.init();
        expect(amazonGateway.lastConfiguredApiKey, 'amzn_key');
        expect(amazonGateway.lastConfiguredUseAmazonStore, isTrue);

        // Windows -> unsupported, cleanly unconfigured
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final winGateway = FakePurchasesGateway();
        final winService = PurchaseService(
          entitlementStore: store,
          config: _defaultConfig,
          platformService: platformService,
          gateway: winGateway,
        );
        addTearDown(winService.dispose);
        await winService.init();
        expect(winService.isConfigured, isFalse);
        expect(winGateway.configureCount, 0);
      },
    );

    test(
      'concurrent loadPrices waits for delayed configure before calling getOfferings',
      () async {
        final logGate = Completer<void>();
        gateway.debugLoggingGate = logGate;

        final initFuture = service.init();
        final loadFuture = service.loadPrices();

        await Future<void>.delayed(Duration.zero);
        expect(gateway.callLog, ['setDebugLogging']);

        logGate.complete();
        await Future.wait([initFuture, loadFuture]);

        final configIdx = gateway.callLog.indexOf('configure');
        final offeringsIdx = gateway.callLog.indexOf('getOfferings');
        expect(configIdx, isNonNegative);
        expect(offeringsIdx, greaterThan(configIdx));
        expect(service.priceFor('pro'), '£1.79');
      },
    );

    test('retryable init recovers after transient configure failure', () async {
      gateway.configureError = StateError('temporary network outage');

      await service.init();
      expect(service.isConfigured, isFalse);

      // Clear failure and trigger buyProduct -> retries configure automatically
      gateway.configureError = null;
      gateway.onPurchasePackage =
          (_) => const PurchaseGatewayResult.purchased(
            PurchaseCustomerInfo(activeEntitlementIds: {'pro'}),
          );

      final outcome = await service.buyProduct('pro');
      expect(outcome, PurchaseOutcome.purchased);
      expect(service.isConfigured, isTrue);
      expect(store.isPremium, isTrue);
      expect(gateway.configureCount, 1);
    });

    test(
      'buyProduct handles non-consumable purchased, cancelled, failed, and store-product-ID fallback',
      () async {
        // Cancelled
        gateway.onPurchasePackage =
            (_) => const PurchaseGatewayResult.cancelled();
        expect(await service.buyProduct('pro'), PurchaseOutcome.cancelled);
        expect(store.isPremium, isFalse);

        // Failed
        gateway.onPurchasePackage = (_) => const PurchaseGatewayResult.failed();
        expect(await service.buyProduct('pro'), PurchaseOutcome.failed);
        expect(store.isPremium, isFalse);

        // Purchased result without entitlement or matching product ID -> failed
        gateway.onPurchasePackage =
            (_) =>
                const PurchaseGatewayResult.purchased(PurchaseCustomerInfo());
        expect(await service.buyProduct('pro'), PurchaseOutcome.failed);
        expect(store.isPremium, isFalse);

        // Store product ID base-plan suffix fallback grants Pro even when active entitlements empty
        gateway.onPurchasePackage =
            (_) => const PurchaseGatewayResult.purchased(
              PurchaseCustomerInfo(
                purchasedProductIds: {'game_pro:lifetime-base'},
              ),
            );
        expect(await service.buyProduct('pro'), PurchaseOutcome.purchased);
        expect(store.isPremium, isTrue);
      },
    );

    test(
      'buyProduct falls back to direct store product lookup when offering has no matching package',
      () async {
        gateway.offerings = const PurchaseOfferingsInfo();
        gateway.onPurchaseStoreProduct = (storeProductId) {
          expect(storeProductId, 'game_pro');
          return const PurchaseGatewayResult.purchased(
            PurchaseCustomerInfo(activeEntitlementIds: {'pro'}),
          );
        };

        expect(await service.buyProduct('pro'), PurchaseOutcome.purchased);
        expect(store.isPremium, isTrue);
        expect(gateway.callLog, contains('purchaseStoreProduct:game_pro'));
      },
    );

    test(
      'consumable buyProduct awaits onConsumablePurchased before returning purchased',
      () async {
        final grantCompleter = Completer<void>();
        var grantFinished = false;

        final consumableService = PurchaseService(
          entitlementStore: store,
          config: _defaultConfig,
          platformService: platformService,
          gateway: gateway,
          onConsumablePurchased: (productId) async {
            expect(productId, 'hints_10');
            await grantCompleter.future;
            grantFinished = true;
          },
        );
        addTearDown(consumableService.dispose);

        gateway.onPurchasePackage =
            (_) =>
                const PurchaseGatewayResult.purchased(PurchaseCustomerInfo());

        final outcomeFuture = consumableService.buyProduct('hints_10');
        await Future<void>.delayed(Duration.zero);
        expect(grantFinished, isFalse);

        grantCompleter.complete();
        expect(await outcomeFuture, PurchaseOutcome.purchased);
        expect(grantFinished, isTrue);
        expect(store.isPremium, isFalse);

        // Cancelled consumable does NOT invoke callback
        gateway.onPurchasePackage =
            (_) => const PurchaseGatewayResult.cancelled();
        expect(await service.buyProduct('hints_10'), PurchaseOutcome.cancelled);
        expect(grantedConsumables, isEmpty);
      },
    );

    test(
      'restorePurchases returns restored, noPurchasesFound, failed, and preserves offline premium',
      () async {
        // No purchases found
        gateway.restoreCustomerInfo = const PurchaseCustomerInfo();
        expect(
          await service.restorePurchases(),
          RestoreOutcome.noPurchasesFound,
        );
        expect(store.isPremium, isFalse);

        // Error -> failed
        gateway.restoreError = StateError('offline');
        expect(await service.restorePurchases(), RestoreOutcome.failed);
        gateway.restoreError = null;

        // Restored via product ID fallback
        gateway.restoreCustomerInfo = const PurchaseCustomerInfo(
          purchasedProductIds: {'game_pro'},
        );
        expect(await service.restorePurchases(), RestoreOutcome.restored);
        expect(store.isPremium, isTrue);

        // Offline safety: server returning empty info NEVER revokes existing local premium
        gateway.restoreCustomerInfo = const PurchaseCustomerInfo();
        expect(await service.restorePurchases(), RestoreOutcome.restored);
        expect(store.isPremium, isTrue);
      },
    );

    test(
      'customer info listener updates grant premium and never revoke it',
      () async {
        await service.init();
        expect(store.isPremium, isFalse);

        gateway.emitCustomerInfoUpdate(
          const PurchaseCustomerInfo(activeEntitlementIds: {'pro'}),
        );
        await Future<void>.delayed(Duration.zero);
        expect(store.isPremium, isTrue);

        // Empty update never revokes premium
        gateway.emitCustomerInfoUpdate(const PurchaseCustomerInfo());
        await Future<void>.delayed(Duration.zero);
        expect(store.isPremium, isTrue);

        service.dispose();
        expect(gateway.activeListenerCount, 0);
      },
    );

    test('init awaits initial customer info sync before completing', () async {
      gateway.customerInfo = const PurchaseCustomerInfo(
        activeEntitlementIds: {'pro'},
      );
      expect(store.isPremium, isFalse);

      await service.init();

      expect(store.isPremium, isTrue);
    });

    test(
      'dispose before and during init is safe and cleans up listeners',
      () async {
        final gate = Completer<void>();
        gateway.configureGate = gate;

        final initFuture = service.init();
        await Future<void>.delayed(Duration.zero);

        service.dispose();
        service.dispose(); // idempotent
        gate.complete();
        await initFuture;

        expect(service.isConfigured, isFalse);
        expect(gateway.activeListenerCount, 0);
      },
    );

    test(
      'multi-product preferLifetime catalog routes each product to its matching package without misrouting',
      () async {
        const multiConfig = PurchaseConfig(
          googleApiKey: 'goog_key',
          primaryEntitlementId: 'pro',
          products: [
            PurchaseProductSpec(
              id: 'pro',
              storeProductId: 'game_pro',
              packageIdentifiers: ['pro', r'$rc_lifetime'],
              entitlementId: 'pro',
              preferLifetime: true,
              fallbackPrice: r'$1.99',
            ),
            PurchaseProductSpec(
              id: 'dlc',
              storeProductId: 'game_dlc_pack',
              packageIdentifiers: ['dlc_lifetime'],
              entitlementId: 'dlc',
              preferLifetime: true,
              fallbackPrice: r'$4.99',
            ),
          ],
        );

        final proPkg = PurchasePackageInfo(
          identifier: r'$rc_lifetime',
          storeProductId: 'game_pro',
          priceString: '£1.79',
          isLifetime: true,
          offeringIdentifier: 'default',
        );
        final dlcPkg = PurchasePackageInfo(
          identifier: 'dlc_lifetime',
          storeProductId: 'game_dlc_pack',
          priceString: '£4.49',
          isLifetime: true,
          offeringIdentifier: 'dlc_offering',
        );
        final defaultOffering = PurchaseOfferingInfo(
          identifier: 'default',
          lifetime: proPkg,
          availablePackages: [proPkg],
        );
        final dlcOffering = PurchaseOfferingInfo(
          identifier: 'dlc_offering',
          lifetime: dlcPkg,
          availablePackages: [dlcPkg],
        );
        gateway.offerings = PurchaseOfferingsInfo(
          current: defaultOffering,
          all: [defaultOffering, dlcOffering],
        );

        final multiService = PurchaseService(
          entitlementStore: store,
          config: multiConfig,
          platformService: platformService,
          gateway: gateway,
        );
        addTearDown(multiService.dispose);

        await multiService.init();
        expect(multiService.priceFor('pro'), '£1.79');
        expect(multiService.priceFor('dlc'), '£4.49');

        String? purchasedPkgId;
        gateway.onPurchasePackage = (pkg) {
          purchasedPkgId = pkg.identifier;
          return const PurchaseGatewayResult.purchased(
            PurchaseCustomerInfo(activeEntitlementIds: {'dlc'}),
          );
        };

        expect(await multiService.buyProduct('dlc'), PurchaseOutcome.purchased);
        expect(purchasedPkgId, 'dlc_lifetime');
        expect(store.isPremium, isFalse);
      },
    );

    test(
      'Pass 2 preferLifetime fallback skips lifetime packages matching another spec and still allows unrecognized aliases',
      () async {
        const multiConfig = PurchaseConfig(
          googleApiKey: 'goog_key',
          primaryEntitlementId: 'pro',
          products: [
            PurchaseProductSpec(
              id: 'pro',
              storeProductId: 'game_pro',
              packageIdentifiers: ['pro', r'$rc_lifetime'],
              entitlementId: 'pro',
              preferLifetime: true,
              fallbackPrice: r'$1.99',
            ),
            PurchaseProductSpec(
              id: 'dlc',
              storeProductId: 'game_dlc_pack',
              packageIdentifiers: ['dlc_lifetime'],
              entitlementId: 'dlc',
              preferLifetime: true,
              fallbackPrice: r'$4.99',
            ),
          ],
        );

        // 'pro' is offerings.current.lifetime, while 'dlc' is absent from all offerings.
        final proPkg = PurchasePackageInfo(
          identifier: r'$rc_lifetime',
          storeProductId: 'game_pro',
          priceString: '£1.79',
          isLifetime: true,
          offeringIdentifier: 'default',
        );
        final defaultOffering = PurchaseOfferingInfo(
          identifier: 'default',
          lifetime: proPkg,
          availablePackages: [proPkg],
        );
        gateway.offerings = PurchaseOfferingsInfo(
          current: defaultOffering,
          all: [defaultOffering],
        );

        final multiService = PurchaseService(
          entitlementStore: store,
          config: multiConfig,
          platformService: platformService,
          gateway: gateway,
        );
        addTearDown(multiService.dispose);

        await multiService.init();
        // 'dlc' MUST NOT hijack 'pro's lifetime package price or purchase flow.
        expect(multiService.priceFor('pro'), '£1.79');
        expect(multiService.priceFor('dlc'), r'$4.99');

        var purchasedByPackage = false;
        gateway.onPurchasePackage = (_) {
          purchasedByPackage = true;
          return const PurchaseGatewayResult.failed();
        };
        gateway.onPurchaseStoreProduct = (storeProductId) {
          expect(storeProductId, 'game_dlc_pack');
          return const PurchaseGatewayResult.purchased(
            PurchaseCustomerInfo(activeEntitlementIds: {'dlc'}),
          );
        };

        expect(await multiService.buyProduct('dlc'), PurchaseOutcome.purchased);
        expect(purchasedByPackage, isFalse);
        expect(gateway.callLog, contains('purchaseStoreProduct:game_dlc_pack'));

        // Unrecognized sandbox/alias lifetime package still works via Pass 2 fallback.
        const sandboxConfig = PurchaseConfig(
          googleApiKey: 'goog_key',
          primaryEntitlementId: 'pro',
          products: [
            PurchaseProductSpec(
              id: 'pro',
              storeProductId: 'game_pro',
              packageIdentifiers: ['pro'],
              entitlementId: 'pro',
              preferLifetime: true,
              fallbackPrice: r'$1.99',
            ),
          ],
        );
        final aliasLifetimePkg = PurchasePackageInfo(
          identifier: 'sandbox_lifetime_alias',
          storeProductId: 'sandbox_pro_alias',
          priceString: '£1.49',
          isLifetime: true,
          offeringIdentifier: 'sandbox',
        );
        final sandboxOffering = PurchaseOfferingInfo(
          identifier: 'sandbox',
          lifetime: aliasLifetimePkg,
          availablePackages: [aliasLifetimePkg],
        );
        final sandboxGateway = FakePurchasesGateway(
          offerings: PurchaseOfferingsInfo(
            current: sandboxOffering,
            all: [sandboxOffering],
          ),
        );
        String? boughtSandboxPkgId;
        sandboxGateway.onPurchasePackage = (pkg) {
          boughtSandboxPkgId = pkg.identifier;
          return const PurchaseGatewayResult.purchased(
            PurchaseCustomerInfo(activeEntitlementIds: {'pro'}),
          );
        };

        final sandboxService = PurchaseService(
          entitlementStore: store,
          config: sandboxConfig,
          platformService: platformService,
          gateway: sandboxGateway,
        );
        addTearDown(sandboxService.dispose);

        await sandboxService.init();
        expect(sandboxService.priceFor('pro'), '£1.49');
        expect(
          await sandboxService.buyProduct('pro'),
          PurchaseOutcome.purchased,
        );
        expect(boughtSandboxPkgId, 'sandbox_lifetime_alias');
      },
    );

    test(
      'Pass 1 does not misroute shared \$rc_lifetime alias to another product spec when storeProductId belongs to another spec',
      () async {
        const sharedAliasConfig = PurchaseConfig(
          googleApiKey: 'goog_key',
          primaryEntitlementId: 'pro',
          products: [
            PurchaseProductSpec(
              id: 'pro',
              storeProductId: 'game_pro',
              packageIdentifiers: ['pro', r'$rc_lifetime'],
              entitlementId: 'pro',
              preferLifetime: true,
              fallbackPrice: r'$1.99',
            ),
            PurchaseProductSpec(
              id: 'dlc',
              storeProductId: 'game_dlc_pack',
              packageIdentifiers: ['dlc', r'$rc_lifetime'],
              entitlementId: 'dlc',
              preferLifetime: true,
              fallbackPrice: r'$4.99',
            ),
          ],
        );

        final proPkg = PurchasePackageInfo(
          identifier: r'$rc_lifetime',
          storeProductId: 'game_pro',
          priceString: '£1.79',
          isLifetime: true,
          offeringIdentifier: 'default',
        );
        final dlcPkg = PurchasePackageInfo(
          identifier: r'$rc_lifetime',
          storeProductId: 'game_dlc_pack',
          priceString: '£4.49',
          isLifetime: true,
          offeringIdentifier: 'dlc_offering',
        );
        final defaultOffering = PurchaseOfferingInfo(
          identifier: 'default',
          lifetime: proPkg,
          availablePackages: [proPkg],
        );
        final dlcOffering = PurchaseOfferingInfo(
          identifier: 'dlc_offering',
          lifetime: dlcPkg,
          availablePackages: [dlcPkg],
        );

        // 1. Both offerings present, both using RevenueCat's standard $rc_lifetime ID.
        gateway.offerings = PurchaseOfferingsInfo(
          current: defaultOffering,
          all: [defaultOffering, dlcOffering],
        );

        final sharedAliasService = PurchaseService(
          entitlementStore: store,
          config: sharedAliasConfig,
          platformService: platformService,
          gateway: gateway,
        );
        addTearDown(sharedAliasService.dispose);

        await sharedAliasService.init();
        expect(sharedAliasService.priceFor('pro'), '£1.79');
        expect(sharedAliasService.priceFor('dlc'), '£4.49');

        String? boughtProductId;
        gateway.onPurchasePackage = (pkg) {
          boughtProductId = pkg.storeProductId;
          return const PurchaseGatewayResult.purchased(
            PurchaseCustomerInfo(activeEntitlementIds: {'dlc'}),
          );
        };
        expect(
          await sharedAliasService.buyProduct('dlc'),
          PurchaseOutcome.purchased,
        );
        expect(boughtProductId, 'game_dlc_pack');

        // 2. Only defaultOffering ('game_pro') present -> 'dlc' must fall back to store product!
        gateway.offerings = PurchaseOfferingsInfo(
          current: defaultOffering,
          all: [defaultOffering],
        );
        final absentDlcService = PurchaseService(
          entitlementStore: store,
          config: sharedAliasConfig,
          platformService: platformService,
          gateway: gateway,
        );
        addTearDown(absentDlcService.dispose);

        await absentDlcService.init();
        expect(absentDlcService.priceFor('pro'), '£1.79');
        expect(absentDlcService.priceFor('dlc'), r'$4.99');

        var boughtPackageCalled = false;
        gateway.onPurchasePackage = (_) {
          boughtPackageCalled = true;
          return const PurchaseGatewayResult.failed();
        };
        gateway.onPurchaseStoreProduct = (storeProductId) {
          expect(storeProductId, 'game_dlc_pack');
          return const PurchaseGatewayResult.purchased(
            PurchaseCustomerInfo(activeEntitlementIds: {'dlc'}),
          );
        };
        expect(
          await absentDlcService.buyProduct('dlc'),
          PurchaseOutcome.purchased,
        );
        expect(boughtPackageCalled, isFalse);
      },
    );

    test(
      'Pass 2 skips offerings.current.lifetime owned by another spec and uses unrecognized alias in offerings.all',
      () async {
        const multiConfig = PurchaseConfig(
          googleApiKey: 'goog_key',
          primaryEntitlementId: 'pro',
          products: [
            PurchaseProductSpec(
              id: 'pro',
              storeProductId: 'game_pro',
              packageIdentifiers: ['pro', r'$rc_lifetime'],
              entitlementId: 'pro',
              preferLifetime: true,
              fallbackPrice: r'$1.99',
            ),
            PurchaseProductSpec(
              id: 'dlc',
              storeProductId: 'game_dlc_pack',
              packageIdentifiers: ['dlc_lifetime'],
              entitlementId: 'dlc',
              preferLifetime: true,
              fallbackPrice: r'$4.99',
            ),
          ],
        );

        final proPkg = PurchasePackageInfo(
          identifier: r'$rc_lifetime',
          storeProductId: 'game_pro',
          priceString: '£1.79',
          isLifetime: true,
          offeringIdentifier: 'default',
        );
        final aliasDlcPkg = PurchasePackageInfo(
          identifier: 'sandbox_secondary_lifetime',
          storeProductId: 'sandbox_secondary_sku',
          priceString: '£3.99',
          isLifetime: true,
          offeringIdentifier: 'secondary',
        );
        final defaultOffering = PurchaseOfferingInfo(
          identifier: 'default',
          lifetime: proPkg,
          availablePackages: [proPkg],
        );
        final secondaryOffering = PurchaseOfferingInfo(
          identifier: 'secondary',
          lifetime: aliasDlcPkg,
          availablePackages: [aliasDlcPkg],
        );
        gateway.offerings = PurchaseOfferingsInfo(
          current: defaultOffering,
          all: [defaultOffering, secondaryOffering],
        );

        final multiService = PurchaseService(
          entitlementStore: store,
          config: multiConfig,
          platformService: platformService,
          gateway: gateway,
        );
        addTearDown(multiService.dispose);

        await multiService.init();
        expect(multiService.priceFor('pro'), '£1.79');
        expect(multiService.priceFor('dlc'), '£3.99');

        String? boughtPkgId;
        gateway.onPurchasePackage = (pkg) {
          boughtPkgId = pkg.identifier;
          return const PurchaseGatewayResult.purchased(
            PurchaseCustomerInfo(activeEntitlementIds: {'dlc'}),
          );
        };
        expect(await multiService.buyProduct('dlc'), PurchaseOutcome.purchased);
        expect(boughtPkgId, 'sandbox_secondary_lifetime');
      },
    );

    test(
      'buyProduct falls back to purchaseStoreProduct when getOfferings throws transiently',
      () async {
        gateway.getOfferingsError = StateError('offerings unavailable');
        gateway.onPurchaseStoreProduct = (storeProductId) {
          expect(storeProductId, 'game_pro');
          return const PurchaseGatewayResult.purchased(
            PurchaseCustomerInfo(activeEntitlementIds: {'pro'}),
          );
        };

        expect(await service.buyProduct('pro'), PurchaseOutcome.purchased);
        expect(store.isPremium, isTrue);
        expect(gateway.callLog, contains('purchaseStoreProduct:game_pro'));
      },
    );

    test(
      'dispose while native purchase sheet is open still fulfills a completed consumable purchase',
      () async {
        final purchaseGate = Completer<void>();
        gateway.purchaseGate = purchaseGate;
        gateway.onPurchasePackage =
            (_) =>
                const PurchaseGatewayResult.purchased(PurchaseCustomerInfo());

        await service.init();
        final outcomeFuture = service.buyProduct('hints_10');
        await Future<void>.delayed(Duration.zero);

        // Service is disposed while user completes payment in native sheet
        service.dispose();
        purchaseGate.complete();

        expect(await outcomeFuture, PurchaseOutcome.purchased);
        expect(grantedConsumables, ['hints_10']);
      },
    );
  });

  group('RevenueCatPurchasesGateway (MethodChannel adapter)', () {
    const purchasesChannel = MethodChannel('purchases_flutter');

    Map<String, dynamic> mockCustomerInfoMap({bool isPro = false}) {
      final proEntitlement = {
        'identifier': 'pro',
        'isActive': true,
        'willRenew': false,
        'latestPurchaseDate': '2026-11-22T12:00:00Z',
        'originalPurchaseDate': '2026-11-22T12:00:00Z',
        'productIdentifier': 'game_pro',
        'isSandbox': true,
      };
      return {
        'entitlements': {
          'all': isPro ? {'pro': proEntitlement} : <String, dynamic>{},
          'active': isPro ? {'pro': proEntitlement} : <String, dynamic>{},
        },
        'allPurchaseDates': <String, String?>{},
        'activeSubscriptions': <String>[],
        'allPurchasedProductIdentifiers': isPro ? ['game_pro'] : <String>[],
        'nonSubscriptionTransactions': <dynamic>[],
        'firstSeen': '2026-11-22T12:00:00Z',
        'originalAppUserId': 'test-user',
        'allExpirationDates': <String, String?>{},
        'requestDate': '2026-11-22T12:00:00Z',
      };
    }

    Map<String, dynamic> mockOfferingsMap() {
      final proPkg = {
        'identifier': r'$rc_lifetime',
        'packageType': 'LIFETIME',
        'product': {
          'identifier': 'game_pro',
          'description': 'Pro',
          'title': 'Pro',
          'price': 1.79,
          'priceString': '£1.79',
          'currencyCode': 'GBP',
          'productCategory': 'NON_SUBSCRIPTION',
        },
        'presentedOfferingContext': {
          'offeringIdentifier': 'default',
          'placementIdentifier': null,
          'targetingContext': null,
        },
      };
      final offering = {
        'identifier': 'default',
        'serverDescription': 'Default',
        'metadata': <String, Object>{},
        'availablePackages': [proPkg],
        'lifetime': proPkg,
      };
      return {
        'all': {'default': offering},
        'current': offering,
      };
    }

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(purchasesChannel, null);
    });

    test(
      'maps offerings, purchase cancellation, purchase success, and restore via purchases_flutter channel',
      () async {
        var mode = 'cancel';

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(purchasesChannel, (call) async {
              switch (call.method) {
                case 'setLogLevel':
                case 'setupPurchases':
                  return null;
                case 'getCustomerInfo':
                  return mockCustomerInfoMap();
                case 'getOfferings':
                  return mockOfferingsMap();
                case 'purchasePackage':
                  if (mode == 'cancel') {
                    throw PlatformException(
                      code:
                          PurchasesErrorCode.purchaseCancelledError.index
                              .toString(),
                      message: 'Cancelled',
                    );
                  }
                  return {
                    'customerInfo': mockCustomerInfoMap(isPro: true),
                    'transaction': {
                      'transactionIdentifier': 'tx_1',
                      'productIdentifier': 'game_pro',
                      'purchaseDate': '2026-11-22T12:00:00Z',
                    },
                  };
                case 'restorePurchases':
                  return mockCustomerInfoMap(isPro: true);
                default:
                  return null;
              }
            });

        final gateway = RevenueCatPurchasesGateway();
        await gateway.setDebugLogging(true);
        await gateway.configure(apiKey: 'appl_key', useAmazonStore: false);

        final offerings = await gateway.getOfferings();
        expect(offerings.current?.lifetime?.priceString, '£1.79');

        final cancelResult = await gateway.purchasePackage(
          offerings.current!.lifetime!,
        );
        expect(cancelResult.status, PurchaseGatewayStatus.cancelled);

        mode = 'success';
        final buyResult = await gateway.purchasePackage(
          offerings.current!.lifetime!,
        );
        expect(buyResult.status, PurchaseGatewayStatus.purchased);
        expect(buyResult.customerInfo?.activeEntitlementIds, contains('pro'));

        final restored = await gateway.restorePurchases();
        expect(restored.activeEntitlementIds, contains('pro'));
        expect(restored.purchasedProductIds, contains('game_pro'));
      },
    );

    test(
      'supports Amazon store configure, purchaseStoreProduct fallback/notFound, and customerInfo push listener',
      () async {
        bool? capturedUseAmazon;
        var returnProducts = true;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(purchasesChannel, (call) async {
              switch (call.method) {
                case 'setupPurchases':
                  capturedUseAmazon =
                      (call.arguments as Map)['useAmazon'] as bool?;
                  return null;
                case 'getProductInfo':
                  if (!returnProducts) return <dynamic>[];
                  return [
                    {
                      'identifier': 'game_pro',
                      'description': 'Pro',
                      'title': 'Pro',
                      'price': 1.99,
                      'priceString': r'$1.99',
                      'currencyCode': 'USD',
                      'productCategory': 'NON_SUBSCRIPTION',
                    },
                  ];
                case 'purchaseProduct':
                  return {
                    'customerInfo': mockCustomerInfoMap(isPro: true),
                    'transaction': {
                      'transactionIdentifier': 'tx_2',
                      'productIdentifier': 'game_pro',
                      'purchaseDate': '2026-11-22T12:00:00Z',
                    },
                  };
                default:
                  return null;
              }
            });

        final gateway = RevenueCatPurchasesGateway();
        await gateway.configure(apiKey: 'amzn_key', useAmazonStore: true);
        expect(capturedUseAmazon, isTrue);

        final directResult = await gateway.purchaseStoreProduct('game_pro');
        expect(directResult.status, PurchaseGatewayStatus.purchased);
        expect(
          directResult.customerInfo?.activeEntitlementIds,
          contains('pro'),
        );

        returnProducts = false;
        final missingResult = await gateway.purchaseStoreProduct('missing_id');
        expect(missingResult.status, PurchaseGatewayStatus.notFound);

        // Push customerInfo update from native side via BinaryMessenger
        final received = <PurchaseCustomerInfo>[];
        void onUpdate(PurchaseCustomerInfo info) => received.add(info);
        gateway.addCustomerInfoUpdateListener(onUpdate);
        // Duplicate add is idempotent
        gateway.addCustomerInfoUpdateListener(onUpdate);

        final encoded = const StandardMethodCodec().encodeMethodCall(
          MethodCall(
            'Purchases-CustomerInfoUpdated',
            mockCustomerInfoMap(isPro: true),
          ),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(purchasesChannel.name, encoded, (_) {});
        expect(received, hasLength(1));
        expect(received.single.activeEntitlementIds, contains('pro'));

        // Removing listener stops further callbacks
        gateway.removeCustomerInfoUpdateListener(onUpdate);
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(purchasesChannel.name, encoded, (_) {});
        expect(received, hasLength(1));
      },
    );
  });
}
