import 'package:flutter/foundation.dart';

/// Read-only observable view of whether the user holds the primary premium
/// entitlement.
abstract class EntitlementReadable implements Listenable {
  /// Whether the user has unlocked premium access.
  bool get isPremium;
}
