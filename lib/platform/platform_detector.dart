import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

/// Platform hardware/store environment detector abstraction.
abstract class PlatformDetector {
  /// Returns `true` if the current runtime device is an Amazon Fire OS / Fire TV
  /// device.
  Future<bool> isAmazonDevice();
}

/// Default [PlatformDetector] backed by `device_info_plus`.
///
/// Uses Flutter's [kIsWeb] and [defaultTargetPlatform] instead of `dart:io` so
/// it remains Web-safe and testable via `debugDefaultTargetPlatformOverride`.
class DeviceInfoPlatformDetector implements PlatformDetector {
  final DeviceInfoPlugin? _deviceInfoPlugin;

  DeviceInfoPlatformDetector({DeviceInfoPlugin? deviceInfoPlugin})
    : _deviceInfoPlugin = deviceInfoPlugin;

  /// Evaluates raw Android device metadata for Amazon Fire OS / Fire TV devices.
  static bool isAmazonDeviceInfo({
    required String manufacturer,
    required String brand,
    required String model,
  }) {
    final normalizedManufacturer = manufacturer.toLowerCase();
    final normalizedBrand = brand.toLowerCase();
    final normalizedModel = model.toLowerCase();
    return normalizedManufacturer.contains('amazon') ||
        normalizedBrand.contains('amazon') ||
        normalizedModel.contains('aft') ||
        normalizedModel.startsWith('kf');
  }

  @override
  Future<bool> isAmazonDevice() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final plugin = _deviceInfoPlugin ?? DeviceInfoPlugin();
      final androidInfo = await plugin.androidInfo;
      return isAmazonDeviceInfo(
        manufacturer: androidInfo.manufacturer,
        brand: androidInfo.brand,
        model: androidInfo.model,
      );
    } catch (_) {
      return false;
    }
  }
}
