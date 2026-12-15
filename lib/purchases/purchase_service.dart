import 'dart:async';

import 'package:flutter/foundation.dart';

import '../platform/platform_service.dart';
import 'entitlement_store.dart';
import 'purchase_config.dart';
import 'purchase_outcome.dart';
import 'purchases_gateway.dart';

/// Generic, config-driven In-App Purchase service supporting non-consumable
/// entitlements and repeatable consumables across iOS, Google Play, and Amazon.
class PurchaseService {
  final EntitlementStore _entitlementStore;
  final PurchaseConfig _config;
  final PlatformService _platformService;
  final PurchasesGateway _gateway;
  final Future<void> Function(String productId)? _onConsumablePurchased;

  final Map<String, PurchaseProductSpec> _specsById = {};
  final Map<String, String> _prices = {};

  Future<void>? _initFuture;
  Completer<bool>? _configureCompleter;
  bool _isConfigured = false;
  bool _disposed = false;

  /// Whether the underlying purchases SDK has been configured successfully.
  bool get isConfigured => _isConfigured;

  PurchaseService({
    required EntitlementStore entitlementStore,
    required PurchaseConfig config,
    required PlatformService platformService,
    PurchasesGateway? gateway,
    Future<void> Function(String productId)? onConsumablePurchased,
  }) : _entitlementStore = entitlementStore,
       _config = config,
       _platformService = platformService,
       _gateway = gateway ?? RevenueCatPurchasesGateway(),
       _onConsumablePurchased = onConsumablePurchased {
    for (final spec in _config.products) {
      if (_specsById.containsKey(spec.id)) {
        throw ArgumentError.value(
          spec.id,
          'config.products',
          'Duplicate product ID "${spec.id}" in PurchaseConfig',
        );
      }
      _specsById[spec.id] = spec;
      _prices[spec.id] = spec.fallbackPrice;
    }
  }

  /// Returns the localized display price for [productId], falling back to the
  /// spec's configured fallback price until store offerings are loaded.
  ///
  /// Throws [ArgumentError] if [productId] is not registered in [PurchaseConfig].
  String priceFor(String productId) {
    final spec = _requireSpec(productId);
    return _prices[spec.id] ?? spec.fallbackPrice;
  }

  /// Initializes and configures the purchases SDK once (safe to call
  /// concurrently; resets on configuration failure so later calls can retry).
  Future<void> init() {
    if (_disposed) return Future<void>.value();
    return _initFuture ??= _performInit();
  }

  Future<void> _performInit() async {
    final completer = Completer<bool>();
    _configureCompleter = completer;

    if (kIsWeb || _disposed) {
      completer.complete(false);
      return;
    }

    if (kDebugMode) {
      try {
        await _gateway.setDebugLogging(true);
      } catch (e) {
        debugPrint('Purchases setDebugLogging error: $e');
      }
    }

    if (_disposed) {
      if (!completer.isCompleted) completer.complete(false);
      return;
    }

    final platformConfig = await _resolvePlatformConfig();
    if (_disposed || platformConfig == null) {
      if (!completer.isCompleted) completer.complete(false);
      _initFuture = null;
      return;
    }

    try {
      await _gateway.configure(
        apiKey: platformConfig.apiKey,
        useAmazonStore: platformConfig.useAmazonStore,
      );
      if (_disposed) {
        if (!completer.isCompleted) completer.complete(false);
        return;
      }
      _isConfigured = true;
      _gateway.addCustomerInfoUpdateListener(_handleCustomerInfoUpdate);
      if (!completer.isCompleted) {
        completer.complete(true);
      }
    } catch (e) {
      debugPrint('Purchases configuration error: $e');
      if (!completer.isCompleted) {
        completer.complete(false);
      }
      _initFuture = null;
      return;
    }

    try {
      final customerInfo = await _gateway.getCustomerInfo();
      if (!_disposed) {
        await _syncEntitlementFromCustomerInfo(customerInfo);
      }
    } catch (e) {
      debugPrint('Purchases initial customer info error: $e');
    }

    if (!_disposed) {
      await _loadPricesInternal();
    }
  }

  Future<({String apiKey, bool useAmazonStore})?>
  _resolvePlatformConfig() async {
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        if (_config.appleApiKey.isEmpty) return null;
        return (apiKey: _config.appleApiKey, useAmazonStore: false);
      case TargetPlatform.android:
        final isAmazon = await _platformService.isAmazon();
        if (isAmazon) {
          if (_config.amazonApiKey.isEmpty) return null;
          return (apiKey: _config.amazonApiKey, useAmazonStore: true);
        }
        if (_config.googleApiKey.isEmpty) return null;
        return (apiKey: _config.googleApiKey, useAmazonStore: false);
      case TargetPlatform.fuchsia:
      case TargetPlatform.linux:
      case TargetPlatform.windows:
        return null;
    }
  }

  Future<bool> _ensureConfigured() async {
    if (_disposed) return false;
    if (_isConfigured) return true;
    if (kIsWeb) return false;
    if (_initFuture == null) {
      unawaited(init());
    }
    final configured =
        await (_configureCompleter?.future ?? Future<bool>.value(false));
    return configured && !_disposed;
  }

  /// Fetches offerings from the store to refresh localized display prices.
  Future<void> loadPrices() async {
    if (!await _ensureConfigured()) return;
    await _loadPricesInternal();
  }

  Future<void> _loadPricesInternal() async {
    if (kIsWeb || _disposed) return;
    try {
      final offerings = await _gateway.getOfferings();
      if (_disposed) return;
      for (final spec in _config.products) {
        final package = _findPackage(offerings, spec);
        if (package != null) {
          _prices[spec.id] = package.priceString;
        }
      }
    } catch (e) {
      debugPrint('Purchases loadPrices error: $e');
    }
  }

  /// Initiates the purchase flow for [productId].
  ///
  /// Throws [ArgumentError] immediately if [productId] is not registered in
  /// [PurchaseConfig]. For consumables, awaits [onConsumablePurchased] before
  /// returning [PurchaseOutcome.purchased].
  Future<PurchaseOutcome> buyProduct(String productId) async {
    final spec = _requireSpec(productId);
    if (_disposed || !await _ensureConfigured()) {
      return PurchaseOutcome.failed;
    }

    try {
      PurchasePackageInfo? packageToBuy;
      try {
        final offerings = await _gateway.getOfferings();
        packageToBuy = _findPackage(offerings, spec);
      } catch (e) {
        debugPrint(
          'Purchases buyProduct($productId) getOfferings error, falling back to store product: $e',
        );
      }
      if (_disposed) return PurchaseOutcome.failed;

      final PurchaseGatewayResult result;
      if (packageToBuy != null) {
        result = await _gateway.purchasePackage(packageToBuy);
      } else {
        result = await _gateway.purchaseStoreProduct(spec.storeProductId);
      }

      switch (result.status) {
        case PurchaseGatewayStatus.cancelled:
          return PurchaseOutcome.cancelled;
        case PurchaseGatewayStatus.failed:
        case PurchaseGatewayStatus.notFound:
          return PurchaseOutcome.failed;
        case PurchaseGatewayStatus.purchased:
          // Always fulfill an already-charged transaction even if dispose()
          // ran while the native store sheet was open.
          return await _completePurchase(spec, result.customerInfo);
      }
    } catch (e) {
      debugPrint('Purchases buyProduct($productId) error: $e');
      return PurchaseOutcome.failed;
    }
  }

  Future<PurchaseOutcome> _completePurchase(
    PurchaseProductSpec spec,
    PurchaseCustomerInfo? customerInfo,
  ) async {
    if (spec.isConsumable) {
      if (_onConsumablePurchased != null) {
        await _onConsumablePurchased(spec.id);
      }
      return PurchaseOutcome.purchased;
    }

    if (customerInfo == null) {
      return PurchaseOutcome.failed;
    }

    if (spec.entitlementId == _config.primaryEntitlementId) {
      if (_hasPrimaryEntitlement(customerInfo)) {
        await _entitlementStore.setPremium(true);
        return PurchaseOutcome.purchased;
      }
      return PurchaseOutcome.failed;
    }

    final granted =
        (spec.entitlementId != null &&
            customerInfo.activeEntitlementIds.contains(spec.entitlementId)) ||
        customerInfo.purchasedProductIds.any(spec.matchesStoreProductId);
    if (!granted) {
      return PurchaseOutcome.failed;
    }
    if (_hasPrimaryEntitlement(customerInfo)) {
      await _entitlementStore.setPremium(true);
    }
    return PurchaseOutcome.purchased;
  }

  /// Restores prior purchases and returns a typed [RestoreOutcome].
  ///
  /// Never revokes an already-`true` local [EntitlementStore.isPremium] flag
  /// so lifetime purchases remain unlocked safely offline.
  Future<RestoreOutcome> restorePurchases() async {
    if (_disposed || !await _ensureConfigured()) {
      return RestoreOutcome.failed;
    }

    try {
      final customerInfo = await _gateway.restorePurchases();
      if (_disposed) return RestoreOutcome.failed;

      final isPro = _hasPrimaryEntitlement(customerInfo);
      if (isPro) {
        await _entitlementStore.setPremium(true);
      }
      return (isPro || _entitlementStore.isPremium)
          ? RestoreOutcome.restored
          : RestoreOutcome.noPurchasesFound;
    } catch (e) {
      debugPrint('Purchases restorePurchases error: $e');
      return RestoreOutcome.failed;
    }
  }

  bool _hasPrimaryEntitlement(PurchaseCustomerInfo customerInfo) {
    if (customerInfo.activeEntitlementIds.contains(
      _config.primaryEntitlementId,
    )) {
      return true;
    }
    for (final spec in _config.products) {
      if (!spec.isConsumable &&
          spec.entitlementId == _config.primaryEntitlementId &&
          customerInfo.purchasedProductIds.any(spec.matchesStoreProductId)) {
        return true;
      }
    }
    return false;
  }

  PurchasePackageInfo? _findPackage(
    PurchaseOfferingsInfo offerings,
    PurchaseProductSpec spec,
  ) {
    // Pass 1: find an explicit spec match (preferring offering.lifetime when
    // spec.preferLifetime is true so multi-product catalogs never misroute).
    if (offerings.current != null) {
      final pkg = _findMatchingPackageInOffering(offerings.current!, spec);
      if (pkg != null) return pkg;
    }
    for (final offering in offerings.all) {
      final pkg = _findMatchingPackageInOffering(offering, spec);
      if (pkg != null) return pkg;
    }

    // Pass 2: fallback to an offering's lifetime package when preferLifetime is
    // enabled and no package matched by identifier (e.g. sandbox/store aliases),
    // skipping any package that explicitly matches another product spec.
    if (spec.preferLifetime) {
      final currentLifetime = offerings.current?.lifetime;
      if (currentLifetime != null &&
          !_matchesOtherSpec(currentLifetime, spec)) {
        return currentLifetime;
      }
      for (final offering in offerings.all) {
        final lifetime = offering.lifetime;
        if (lifetime != null && !_matchesOtherSpec(lifetime, spec)) {
          return lifetime;
        }
      }
    }
    return null;
  }

  bool _matchesOtherSpecByStoreProductId(
    PurchasePackageInfo pkg,
    PurchaseProductSpec currentSpec,
  ) {
    for (final other in _config.products) {
      if (other.id == currentSpec.id) continue;
      if (other.matchesStoreProductId(pkg.storeProductId) ||
          pkg.identifier == other.storeProductId) {
        return true;
      }
    }
    return false;
  }

  bool _matchesSpecInCatalog(
    PurchasePackageInfo pkg,
    PurchaseProductSpec spec,
  ) {
    if (spec.matchesStoreProductId(pkg.storeProductId) ||
        pkg.identifier == spec.storeProductId) {
      return true;
    }
    if (spec.packageIdentifiers.contains(pkg.identifier)) {
      return !_matchesOtherSpecByStoreProductId(pkg, spec);
    }
    return false;
  }

  bool _matchesOtherSpec(
    PurchasePackageInfo pkg,
    PurchaseProductSpec currentSpec,
  ) {
    for (final other in _config.products) {
      if (other.id == currentSpec.id) continue;
      if (other.matchesPackage(
        packageIdentifier: pkg.identifier,
        productIdentifier: pkg.storeProductId,
      )) {
        return true;
      }
    }
    return false;
  }

  PurchasePackageInfo? _findMatchingPackageInOffering(
    PurchaseOfferingInfo offering,
    PurchaseProductSpec spec,
  ) {
    final lifetime = offering.lifetime;
    if (spec.preferLifetime &&
        lifetime != null &&
        _matchesSpecInCatalog(lifetime, spec)) {
      return lifetime;
    }
    for (final pkg in offering.availablePackages) {
      if (_matchesSpecInCatalog(pkg, spec)) {
        return pkg;
      }
    }
    return null;
  }

  void _handleCustomerInfoUpdate(PurchaseCustomerInfo customerInfo) {
    if (_disposed) return;
    unawaited(_syncEntitlementFromCustomerInfo(customerInfo));
  }

  Future<void> _syncEntitlementFromCustomerInfo(
    PurchaseCustomerInfo customerInfo,
  ) async {
    if (_disposed) return;
    if (_hasPrimaryEntitlement(customerInfo)) {
      try {
        await _entitlementStore.setPremium(true);
      } catch (e) {
        debugPrint('Purchases setPremium update error: $e');
      }
    }
  }

  PurchaseProductSpec _requireSpec(String productId) {
    final spec = _specsById[productId];
    if (spec == null) {
      throw ArgumentError.value(
        productId,
        'productId',
        'Unknown product ID "$productId"',
      );
    }
    return spec;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_isConfigured) {
      _gateway.removeCustomerInfoUpdateListener(_handleCustomerInfoUpdate);
    }
    if (_configureCompleter != null && !_configureCompleter!.isCompleted) {
      _configureCompleter!.complete(false);
    }
  }
}
