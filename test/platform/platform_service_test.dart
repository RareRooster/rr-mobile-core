import 'dart:async';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rr_mobile_core/rr_mobile_core.dart';
import 'package:rr_mobile_core/testing.dart';

class _StubDeviceInfoPlugin extends DeviceInfoPlugin {
  final Future<AndroidDeviceInfo> Function() _androidInfoFactory;

  _StubDeviceInfoPlugin(this._androidInfoFactory);

  @override
  Future<AndroidDeviceInfo> get androidInfo => _androidInfoFactory();
}

AndroidDeviceInfo _mockAndroidInfo({
  required String manufacturer,
  required String brand,
  required String model,
}) {
  return AndroidDeviceInfo.setMockInitialValues(
    version: AndroidBuildVersion.setMockInitialValues(
      baseOS: '',
      codename: 'REL',
      incremental: '1',
      previewSdkInt: 0,
      release: '14',
      sdkInt: 34,
      securityPatch: '2026-01-01',
    ),
    board: 'board',
    bootloader: 'bootloader',
    brand: brand,
    device: 'device',
    display: 'display',
    fingerprint: 'fp',
    hardware: 'hw',
    host: 'host',
    id: 'id',
    manufacturer: manufacturer,
    model: model,
    product: 'product',
    name: 'name',
    supported32BitAbis: const [],
    supported64BitAbis: const [],
    supportedAbis: const [],
    tags: 'release-keys',
    time: 0,
    type: 'user',
    isPhysicalDevice: true,
    freeDiskSize: 1024,
    totalDiskSize: 2048,
    systemFeatures: const [],
    isLowRamDevice: false,
    physicalRamSize: 4096,
    availableRamSize: 2048,
  );
}

void main() {
  group('PlatformService', () {
    test(
      'returns true immediately when isAmazonBuildOverride is true without calling detector',
      () async {
        final detector = FakePlatformDetector(isAmazon: false);
        final service = PlatformService(
          detector: detector,
          isAmazonBuildOverride: true,
        );

        expect(service.isAmazonBuildOverride, isTrue);
        expect(service.cachedIsAmazon, isTrue);
        expect(await service.isAmazon(), isTrue);
        expect(detector.callCount, 0);
      },
    );

    test(
      'caches detection result per instance with no shared global state',
      () async {
        final amazonDetector = FakePlatformDetector(isAmazon: true);
        final playDetector = FakePlatformDetector(isAmazon: false);

        final amazonService = PlatformService(
          detector: amazonDetector,
          isAmazonBuildOverride: false,
        );
        final playService = PlatformService(
          detector: playDetector,
          isAmazonBuildOverride: false,
        );

        expect(amazonService.cachedIsAmazon, isNull);
        expect(await amazonService.isAmazon(), isTrue);
        expect(await amazonService.isAmazon(), isTrue);
        expect(amazonDetector.callCount, 1);
        expect(amazonService.cachedIsAmazon, isTrue);

        expect(await playService.isAmazon(), isFalse);
        expect(await playService.isAmazon(), isFalse);
        expect(playDetector.callCount, 1);
        expect(playService.cachedIsAmazon, isFalse);
      },
    );

    test(
      'coalesces concurrent isAmazon() calls into a single detector lookup',
      () async {
        final completer = Completer<bool>();
        final detector = FakePlatformDetector(pendingCompleter: completer);
        final service = PlatformService(
          detector: detector,
          isAmazonBuildOverride: false,
        );

        final futureA = service.isAmazon();
        final futureB = service.isAmazon();
        expect(detector.callCount, 1);

        completer.complete(true);
        expect(await Future.wait([futureA, futureB]), [true, true]);
        expect(detector.callCount, 1);
      },
    );

    test('falls back to false and caches it when detector throws', () async {
      final detector = FakePlatformDetector(
        errorToThrow: StateError('plugin error'),
      );
      final service = PlatformService(
        detector: detector,
        isAmazonBuildOverride: false,
      );

      expect(await service.isAmazon(), isFalse);
      expect(await service.isAmazon(), isFalse);
      expect(detector.callCount, 1);
      expect(service.cachedIsAmazon, isFalse);
    });
  });

  group('DeviceInfoPlatformDetector', () {
    test(
      'isAmazonDeviceInfo detects manufacturer, brand, Fire TV, and Fire tablet models',
      () {
        expect(
          DeviceInfoPlatformDetector.isAmazonDeviceInfo(
            manufacturer: 'Amazon',
            brand: 'Generic',
            model: 'Unknown',
          ),
          isTrue,
        );
        expect(
          DeviceInfoPlatformDetector.isAmazonDeviceInfo(
            manufacturer: 'Generic',
            brand: 'AMAZON',
            model: 'Unknown',
          ),
          isTrue,
        );
        expect(
          DeviceInfoPlatformDetector.isAmazonDeviceInfo(
            manufacturer: 'Generic',
            brand: 'Generic',
            model: 'AFTMM',
          ),
          isTrue,
        );
        expect(
          DeviceInfoPlatformDetector.isAmazonDeviceInfo(
            manufacturer: 'Generic',
            brand: 'Generic',
            model: 'KFTRWI',
          ),
          isTrue,
        );
        expect(
          DeviceInfoPlatformDetector.isAmazonDeviceInfo(
            manufacturer: 'Google',
            brand: 'google',
            model: 'Pixel 9',
          ),
          isFalse,
        );
        expect(
          DeviceInfoPlatformDetector.isAmazonDeviceInfo(
            manufacturer: 'Samsung',
            brand: 'samsung',
            model: 'SM-S928U',
          ),
          isFalse,
        );
      },
    );

    test(
      'returns false on non-Android platforms without invoking device_info_plus',
      () async {
        final detector = DeviceInfoPlatformDetector();
        for (final platform in [
          TargetPlatform.iOS,
          TargetPlatform.macOS,
          TargetPlatform.windows,
          TargetPlatform.linux,
          TargetPlatform.fuchsia,
        ]) {
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          expect(await detector.isAmazonDevice(), isFalse);
        }
        debugDefaultTargetPlatformOverride = null;
      },
    );

    test(
      'evaluates AndroidDeviceInfo on Android and falls back to false on plugin error',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final fireDetector = DeviceInfoPlatformDetector(
          deviceInfoPlugin: _StubDeviceInfoPlugin(
            () async => _mockAndroidInfo(
              manufacturer: 'Amazon',
              brand: 'Amazon',
              model: 'KFTRWI',
            ),
          ),
        );
        expect(await fireDetector.isAmazonDevice(), isTrue);

        final pixelDetector = DeviceInfoPlatformDetector(
          deviceInfoPlugin: _StubDeviceInfoPlugin(
            () async => _mockAndroidInfo(
              manufacturer: 'Google',
              brand: 'google',
              model: 'Pixel 9',
            ),
          ),
        );
        expect(await pixelDetector.isAmazonDevice(), isFalse);

        final failingDetector = DeviceInfoPlatformDetector(
          deviceInfoPlugin: _StubDeviceInfoPlugin(
            () async => throw StateError('channel unavailable'),
          ),
        );
        expect(await failingDetector.isAmazonDevice(), isFalse);
      },
    );
  });
}
