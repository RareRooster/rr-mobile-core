/// Specification for a single purchasable product in a game's store catalog.
class PurchaseProductSpec {
  /// Game-level logical product key (e.g. `'pro'`, `'coins_pack'`).
  final String id;

  /// Store product identifier in App Store Connect / Google Play / Amazon
  /// (e.g. `'studio_game_pro'`).
  final String storeProductId;

  /// Optional offering package identifier aliases (e.g. `['pro', r'$rc_lifetime']`).
  final List<String> packageIdentifiers;

  /// Whether this product is a repeatable consumable (e.g. hint pack, coin pack).
  final bool isConsumable;

  /// Entitlement identifier granted by this product, or `null` for consumables.
  final String? entitlementId;

  /// When `true`, prefers the offering's built-in `lifetime` package if present.
  final bool preferLifetime;

  /// Fallback localized price string displayed before store prices are fetched
  /// (e.g. `r'$1.99'`).
  final String fallbackPrice;

  const PurchaseProductSpec({
    required this.id,
    required this.storeProductId,
    this.packageIdentifiers = const [],
    this.isConsumable = false,
    this.entitlementId,
    this.preferLifetime = false,
    required this.fallbackPrice,
  });

  /// Returns `true` if [identifier] matches [storeProductId] directly or with
  /// a Play Billing base-plan suffix (`'$storeProductId:...'`).
  bool matchesStoreProductId(String identifier) =>
      identifier == storeProductId || identifier.startsWith('$storeProductId:');

  /// Returns `true` if a store package with [packageIdentifier] and
  /// [productIdentifier] corresponds to this product specification.
  bool matchesPackage({
    required String packageIdentifier,
    required String productIdentifier,
  }) =>
      packageIdentifiers.contains(packageIdentifier) ||
      packageIdentifier == storeProductId ||
      matchesStoreProductId(productIdentifier);
}

/// Store-agnostic configuration for [PurchaseService].
class PurchaseConfig {
  /// RevenueCat API key for Apple platforms (iOS / macOS).
  final String appleApiKey;

  /// RevenueCat API key for Google Play (Android).
  final String googleApiKey;

  /// RevenueCat API key for Amazon Appstore (Fire OS).
  final String amazonApiKey;

  /// Product catalog supported by the game.
  final List<PurchaseProductSpec> products;

  /// Primary premium entitlement identifier (e.g. `'pro'`).
  final String primaryEntitlementId;

  const PurchaseConfig({
    this.appleApiKey = '',
    this.googleApiKey = '',
    this.amazonApiKey = '',
    required this.products,
    required this.primaryEntitlementId,
  });

  /// Finds the [PurchaseProductSpec] matching [id], or `null` if absent.
  PurchaseProductSpec? productById(String id) {
    for (final product in products) {
      if (product.id == id) return product;
    }
    return null;
  }
}
