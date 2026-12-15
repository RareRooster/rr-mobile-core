import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

/// SDK-agnostic customer entitlement and purchase history snapshot.
class PurchaseCustomerInfo {
  /// Entitlement identifiers currently marked active.
  final Set<String> activeEntitlementIds;

  /// All store product identifiers ever purchased by this customer.
  final Set<String> purchasedProductIds;

  const PurchaseCustomerInfo({
    this.activeEntitlementIds = const {},
    this.purchasedProductIds = const {},
  });
}

/// SDK-agnostic metadata for a purchasable package in an offering.
class PurchasePackageInfo {
  final String identifier;
  final String storeProductId;
  final String priceString;
  final bool isLifetime;
  final String? offeringIdentifier;

  const PurchasePackageInfo({
    required this.identifier,
    required this.storeProductId,
    required this.priceString,
    this.isLifetime = false,
    this.offeringIdentifier,
  });
}

/// SDK-agnostic representation of a single store offering.
class PurchaseOfferingInfo {
  final String identifier;
  final PurchasePackageInfo? lifetime;
  final List<PurchasePackageInfo> availablePackages;

  const PurchaseOfferingInfo({
    required this.identifier,
    this.lifetime,
    this.availablePackages = const [],
  });
}

/// SDK-agnostic collection of offerings returned by [PurchasesGateway].
class PurchaseOfferingsInfo {
  final PurchaseOfferingInfo? current;
  final List<PurchaseOfferingInfo> all;

  const PurchaseOfferingsInfo({this.current, this.all = const []});
}

/// Low-level result status returned by [PurchasesGateway] purchase methods.
enum PurchaseGatewayStatus { purchased, cancelled, failed, notFound }

/// Result returned by [PurchasesGateway.purchasePackage] and
/// [PurchasesGateway.purchaseStoreProduct].
class PurchaseGatewayResult {
  final PurchaseGatewayStatus status;
  final PurchaseCustomerInfo? customerInfo;

  const PurchaseGatewayResult({required this.status, this.customerInfo});

  const PurchaseGatewayResult.purchased(PurchaseCustomerInfo info)
    : status = PurchaseGatewayStatus.purchased,
      customerInfo = info;

  const PurchaseGatewayResult.cancelled()
    : status = PurchaseGatewayStatus.cancelled,
      customerInfo = null;

  const PurchaseGatewayResult.failed()
    : status = PurchaseGatewayStatus.failed,
      customerInfo = null;

  const PurchaseGatewayResult.notFound()
    : status = PurchaseGatewayStatus.notFound,
      customerInfo = null;
}

/// Callback signature for customer info updates emitted by [PurchasesGateway].
typedef CustomerInfoUpdateCallback = void Function(PurchaseCustomerInfo info);

/// Thin SDK gateway interface isolating [PurchaseService] from RevenueCat types
/// and platform channels.
abstract class PurchasesGateway {
  /// Enables or disables verbose SDK debug logging.
  Future<void> setDebugLogging(bool enabled);

  /// Configures the underlying IAP SDK with [apiKey].
  Future<void> configure({
    required String apiKey,
    required bool useAmazonStore,
  });

  /// Registers a listener for customer entitlement updates.
  void addCustomerInfoUpdateListener(CustomerInfoUpdateCallback listener);

  /// Unregisters a previously registered customer entitlement update listener.
  void removeCustomerInfoUpdateListener(CustomerInfoUpdateCallback listener);

  /// Fetches the current customer's entitlement/purchase snapshot.
  Future<PurchaseCustomerInfo> getCustomerInfo();

  /// Fetches available store offerings and localized prices.
  Future<PurchaseOfferingsInfo> getOfferings();

  /// Purchases a specific [package] returned from [getOfferings].
  Future<PurchaseGatewayResult> purchasePackage(PurchasePackageInfo package);

  /// Fallback direct store product purchase when no matching offering package
  /// was found.
  Future<PurchaseGatewayResult> purchaseStoreProduct(String storeProductId);

  /// Restores prior non-consumable / subscription purchases.
  Future<PurchaseCustomerInfo> restorePurchases();
}

class _RevenueCatPackageInfo extends PurchasePackageInfo {
  final Package nativePackage;

  _RevenueCatPackageInfo.fromPackage(
    this.nativePackage, {
    required super.isLifetime,
    super.offeringIdentifier,
  }) : super(
         identifier: nativePackage.identifier,
         storeProductId: nativePackage.storeProduct.identifier,
         priceString: nativePackage.storeProduct.priceString,
       );
}

/// Production [PurchasesGateway] backed by `purchases_flutter` (RevenueCat).
class RevenueCatPurchasesGateway implements PurchasesGateway {
  final Map<CustomerInfoUpdateCallback, CustomerInfoUpdateListener> _listeners =
      {};

  @override
  Future<void> setDebugLogging(bool enabled) async {
    await Purchases.setLogLevel(enabled ? LogLevel.debug : LogLevel.info);
  }

  @override
  Future<void> configure({
    required String apiKey,
    required bool useAmazonStore,
  }) async {
    final configuration =
        useAmazonStore
            ? AmazonConfiguration(apiKey)
            : PurchasesConfiguration(apiKey);
    await Purchases.configure(configuration);
  }

  @override
  void addCustomerInfoUpdateListener(CustomerInfoUpdateCallback listener) {
    if (_listeners.containsKey(listener)) return;
    void wrapped(CustomerInfo info) => listener(_mapCustomerInfo(info));
    _listeners[listener] = wrapped;
    Purchases.addCustomerInfoUpdateListener(wrapped);
  }

  @override
  void removeCustomerInfoUpdateListener(CustomerInfoUpdateCallback listener) {
    final wrapped = _listeners.remove(listener);
    if (wrapped != null) {
      Purchases.removeCustomerInfoUpdateListener(wrapped);
    }
  }

  @override
  Future<PurchaseCustomerInfo> getCustomerInfo() async {
    final info = await Purchases.getCustomerInfo();
    return _mapCustomerInfo(info);
  }

  @override
  Future<PurchaseOfferingsInfo> getOfferings() async {
    final offerings = await Purchases.getOfferings();
    return PurchaseOfferingsInfo(
      current:
          offerings.current != null ? _mapOffering(offerings.current!) : null,
      all: [
        for (final offering in offerings.all.values) _mapOffering(offering),
      ],
    );
  }

  @override
  Future<PurchaseGatewayResult> purchasePackage(
    PurchasePackageInfo package,
  ) async {
    if (package is! _RevenueCatPackageInfo) {
      return purchaseStoreProduct(package.storeProductId);
    }
    try {
      final result = await Purchases.purchase(
        PurchaseParams.package(package.nativePackage),
      );
      return PurchaseGatewayResult.purchased(
        _mapCustomerInfo(result.customerInfo),
      );
    } on PlatformException catch (e) {
      return _handlePlatformException(e, 'purchasePackage');
    } catch (e) {
      debugPrint('RevenueCat purchasePackage unexpected error: $e');
      return const PurchaseGatewayResult.failed();
    }
  }

  @override
  Future<PurchaseGatewayResult> purchaseStoreProduct(
    String storeProductId,
  ) async {
    try {
      final products = await Purchases.getProducts([
        storeProductId,
      ], productCategory: ProductCategory.nonSubscription);
      if (products.isEmpty) {
        return const PurchaseGatewayResult.notFound();
      }
      final result = await Purchases.purchase(
        PurchaseParams.storeProduct(products.first),
      );
      return PurchaseGatewayResult.purchased(
        _mapCustomerInfo(result.customerInfo),
      );
    } on PlatformException catch (e) {
      return _handlePlatformException(e, 'purchaseStoreProduct');
    } catch (e) {
      debugPrint('RevenueCat purchaseStoreProduct unexpected error: $e');
      return const PurchaseGatewayResult.failed();
    }
  }

  @override
  Future<PurchaseCustomerInfo> restorePurchases() async {
    final info = await Purchases.restorePurchases();
    return _mapCustomerInfo(info);
  }

  static PurchaseGatewayResult _handlePlatformException(
    PlatformException e,
    String contextLabel,
  ) {
    try {
      final errorCode = PurchasesErrorHelper.getErrorCode(e);
      if (errorCode == PurchasesErrorCode.purchaseCancelledError) {
        return const PurchaseGatewayResult.cancelled();
      }
    } catch (_) {
      // Non-numeric error codes cannot be parsed by PurchasesErrorHelper.
    }
    debugPrint('RevenueCat $contextLabel failed: $e');
    return const PurchaseGatewayResult.failed();
  }

  static PurchaseCustomerInfo _mapCustomerInfo(CustomerInfo info) {
    final activeIds = <String>{
      for (final entry in info.entitlements.all.entries)
        if (entry.value.isActive) entry.key,
      ...info.entitlements.active.keys,
    };
    return PurchaseCustomerInfo(
      activeEntitlementIds: activeIds,
      purchasedProductIds: info.allPurchasedProductIdentifiers.toSet(),
    );
  }

  static PurchaseOfferingInfo _mapOffering(Offering offering) {
    return PurchaseOfferingInfo(
      identifier: offering.identifier,
      lifetime:
          offering.lifetime != null
              ? _RevenueCatPackageInfo.fromPackage(
                offering.lifetime!,
                isLifetime: true,
                offeringIdentifier: offering.identifier,
              )
              : null,
      availablePackages: [
        for (final pkg in offering.availablePackages)
          _RevenueCatPackageInfo.fromPackage(
            pkg,
            isLifetime: pkg.packageType == PackageType.lifetime,
            offeringIdentifier: offering.identifier,
          ),
      ],
    );
  }
}
