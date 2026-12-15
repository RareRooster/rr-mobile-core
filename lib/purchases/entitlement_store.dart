import 'entitlement_readable.dart';

/// Narrow persistence interface for reading and writing the premium entitlement.
abstract class EntitlementStore implements EntitlementReadable {
  /// Persists the user's premium status and notifies listeners if applicable.
  Future<void> setPremium(bool value);
}
