import 'package:flutter/foundation.dart';

import 'entitlement_readable.dart';

/// Observable premium status wrapper that deduplicates notifications so
/// listeners are only notified when [isPremium] actually changes value.
class PurchaseStatus extends ChangeNotifier implements EntitlementReadable {
  final EntitlementReadable _source;
  bool _lastIsPremium;
  bool _disposed = false;

  PurchaseStatus(this._source) : _lastIsPremium = _source.isPremium {
    _source.addListener(_onSourceChanged);
  }

  @override
  bool get isPremium => _source.isPremium;

  void _onSourceChanged() {
    if (_disposed) return;
    final current = _source.isPremium;
    if (current != _lastIsPremium) {
      _lastIsPremium = current;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _source.removeListener(_onSourceChanged);
    super.dispose();
  }
}
