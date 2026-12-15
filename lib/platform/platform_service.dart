import 'platform_detector.dart';

/// Instance-based service for detecting target store/device environment
/// (e.g. Amazon Fire OS or `--dart-define=AMAZON_BUILD=true`).
///
/// Share a single instance across [PurchaseService] and [AdsService] so device
/// detection runs at most once per app launch.
class PlatformService {
  final PlatformDetector _detector;
  final bool _isAmazonBuildOverride;

  bool? _cachedIsAmazon;
  Future<bool>? _inFlightCheck;

  PlatformService({
    PlatformDetector? detector,
    bool isAmazonBuildOverride = const bool.fromEnvironment(
      'AMAZON_BUILD',
      defaultValue: false,
    ),
  }) : _detector = detector ?? DeviceInfoPlatformDetector(),
       _isAmazonBuildOverride = isAmazonBuildOverride;

  /// Whether this build was explicitly flagged for Amazon via compile-time or
  /// constructor override.
  bool get isAmazonBuildOverride => _isAmazonBuildOverride;

  /// Returns the cached detection result if already resolved, or `null` if
  /// [isAmazon] has not finished yet (returns `true` immediately when
  /// [isAmazonBuildOverride] is `true`).
  bool? get cachedIsAmazon => _isAmazonBuildOverride ? true : _cachedIsAmazon;

  /// Returns `true` if built for Amazon or running on an Amazon Fire OS / Fire TV
  /// device. Caches the result per instance and coalesces concurrent calls.
  Future<bool> isAmazon() {
    if (_isAmazonBuildOverride) {
      return Future<bool>.value(true);
    }
    if (_cachedIsAmazon != null) {
      return Future<bool>.value(_cachedIsAmazon!);
    }
    return _inFlightCheck ??= _detectAmazon();
  }

  Future<bool> _detectAmazon() async {
    try {
      final result = await _detector.isAmazonDevice();
      _cachedIsAmazon = result;
      return result;
    } catch (_) {
      _cachedIsAmazon = false;
      return false;
    } finally {
      _inFlightCheck = null;
    }
  }
}
