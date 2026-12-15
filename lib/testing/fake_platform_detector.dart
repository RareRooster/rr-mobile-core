import 'dart:async';

import '../platform/platform_detector.dart';

/// Controllable [PlatformDetector] fake for unit and widget tests.
class FakePlatformDetector implements PlatformDetector {
  /// Result returned by [isAmazonDevice] when [errorToThrow] is `null`.
  bool isAmazon;

  /// Optional error thrown when [isAmazonDevice] is called.
  Object? errorToThrow;

  /// Optional completer awaited before returning, useful for testing concurrent
  /// `PlatformService.isAmazon()` coalescing.
  Completer<bool>? pendingCompleter;

  /// Number of times [isAmazonDevice] has been invoked.
  int callCount = 0;

  FakePlatformDetector({
    this.isAmazon = false,
    this.errorToThrow,
    this.pendingCompleter,
  });

  @override
  Future<bool> isAmazonDevice() async {
    callCount++;
    if (pendingCompleter != null) {
      return pendingCompleter!.future;
    }
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    return isAmazon;
  }
}
