import 'dart:async';

import '../purchases/purchases_gateway.dart';

/// Controllable [PurchasesGateway] fake for unit and widget tests.
class FakePurchasesGateway implements PurchasesGateway {
  /// Offerings returned by [getOfferings].
  PurchaseOfferingsInfo offerings;

  /// Customer info returned by [getCustomerInfo].
  PurchaseCustomerInfo customerInfo;

  /// Optional override returned by [restorePurchases]; defaults to [customerInfo].
  PurchaseCustomerInfo? restoreCustomerInfo;

  /// Optional callback producing purchase outcomes for [purchasePackage].
  PurchaseGatewayResult Function(PurchasePackageInfo package)?
  onPurchasePackage;

  /// Optional callback producing purchase outcomes for [purchaseStoreProduct].
  PurchaseGatewayResult Function(String storeProductId)? onPurchaseStoreProduct;

  /// Optional errors injected into gateway methods.
  Object? setDebugLoggingError;
  Object? configureError;
  Object? getCustomerInfoError;
  Object? getOfferingsError;
  Object? restoreError;

  /// Optional gates to pause async operations and test concurrency / ordering.
  Completer<void>? debugLoggingGate;
  Completer<void>? configureGate;
  Completer<void>? purchaseGate;

  /// Ordered log of method invocations for verifying call sequencing.
  final List<String> callLog = [];

  /// Most recent arguments passed to [configure].
  String? lastConfiguredApiKey;
  bool? lastConfiguredUseAmazonStore;
  int configureCount = 0;

  final List<CustomerInfoUpdateCallback> _listeners = [];

  /// Number of currently registered customer info listeners.
  int get activeListenerCount => _listeners.length;

  FakePurchasesGateway({
    this.offerings = const PurchaseOfferingsInfo(),
    this.customerInfo = const PurchaseCustomerInfo(),
    this.restoreCustomerInfo,
    this.onPurchasePackage,
    this.onPurchaseStoreProduct,
  });

  /// Simulates an asynchronous RevenueCat customer info push update.
  void emitCustomerInfoUpdate(PurchaseCustomerInfo info) {
    customerInfo = info;
    for (final listener in List<CustomerInfoUpdateCallback>.from(_listeners)) {
      listener(info);
    }
  }

  @override
  Future<void> setDebugLogging(bool enabled) async {
    callLog.add('setDebugLogging');
    if (debugLoggingGate != null) {
      await debugLoggingGate!.future;
    }
    if (setDebugLoggingError != null) {
      throw setDebugLoggingError!;
    }
  }

  @override
  Future<void> configure({
    required String apiKey,
    required bool useAmazonStore,
  }) async {
    callLog.add('configure');
    if (configureGate != null) {
      await configureGate!.future;
    }
    if (configureError != null) {
      throw configureError!;
    }
    configureCount++;
    lastConfiguredApiKey = apiKey;
    lastConfiguredUseAmazonStore = useAmazonStore;
  }

  @override
  void addCustomerInfoUpdateListener(CustomerInfoUpdateCallback listener) {
    if (!_listeners.contains(listener)) {
      _listeners.add(listener);
    }
  }

  @override
  void removeCustomerInfoUpdateListener(CustomerInfoUpdateCallback listener) {
    _listeners.remove(listener);
  }

  @override
  Future<PurchaseCustomerInfo> getCustomerInfo() async {
    callLog.add('getCustomerInfo');
    if (getCustomerInfoError != null) {
      throw getCustomerInfoError!;
    }
    return customerInfo;
  }

  @override
  Future<PurchaseOfferingsInfo> getOfferings() async {
    callLog.add('getOfferings');
    if (getOfferingsError != null) {
      throw getOfferingsError!;
    }
    return offerings;
  }

  @override
  Future<PurchaseGatewayResult> purchasePackage(
    PurchasePackageInfo package,
  ) async {
    callLog.add('purchasePackage:${package.identifier}');
    if (purchaseGate != null) {
      await purchaseGate!.future;
    }
    if (onPurchasePackage != null) {
      return onPurchasePackage!(package);
    }
    return PurchaseGatewayResult.purchased(customerInfo);
  }

  @override
  Future<PurchaseGatewayResult> purchaseStoreProduct(
    String storeProductId,
  ) async {
    callLog.add('purchaseStoreProduct:$storeProductId');
    if (purchaseGate != null) {
      await purchaseGate!.future;
    }
    if (onPurchaseStoreProduct != null) {
      return onPurchaseStoreProduct!(storeProductId);
    }
    return const PurchaseGatewayResult.notFound();
  }

  @override
  Future<PurchaseCustomerInfo> restorePurchases() async {
    callLog.add('restorePurchases');
    if (restoreError != null) {
      throw restoreError!;
    }
    return restoreCustomerInfo ?? customerInfo;
  }
}
