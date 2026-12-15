# rr-mobile-core (`rr_mobile_core`)

Shared Flutter/Dart studio core package for Rare Rooster mobile games.

`rr_mobile_core` provides reusable, dependency-inverted studio services (in-app purchases, ads & UMP consent, channel-aware audio & haptics, Amazon Fire OS platform detection), generic game primitives (undo/redo commands, 2D grid coordinates/directions/geometry/line interpolation), pure domain pack models, and shared test fakes—while staying **persistence-, state-management-, theme-, and game-agnostic**.

## Architecture Principles

Built in strict order of precedence:

1. **Separation of Concerns (SoC)** — Pure domain models and grid math stay decoupled from UI, themes, and persistence; SDK calls sit behind thin gateways.
2. **SOLID (Dependency Inversion)** — Games inject narrow store interfaces (`EntitlementStore`, `AdGateStore`, `AudioSettingsStore`), declarative configs (`PurchaseConfig`, `AdsConfig`, `AudioConfig`), policies (`AdTriggerPolicy`), callbacks, and optional SDK gateways.
3. **Clean Code** — Explicit error handling, lifecycle/disposal safety, and generation-guarded async flows.
4. **DRY** — Shared studio infrastructure extracted without coupling divergent game rules.

### Package Boundaries

- **Included dependencies:** Flutter SDK (`foundation`, `services`, `widgets`), `audioplayers`, `device_info_plus`, `google_mobile_ads`, `purchases_flutter`.
- **Intentionally excluded:** `shared_preferences`, `provider`, `flame`, `flutter_svg`, `wakelock_plus`, `material.dart`, and `dart:io`.
  - Games own their storage keys, persistence schemas, themes, localized copy, and asset manifests.
  - Platform checks use Flutter's `kIsWeb` and `defaultTargetPlatform` (Web-safe and testable via `debugDefaultTargetPlatformOverride`).

## Installation

Add `rr_mobile_core` to your game's `pubspec.yaml` using a sibling path dependency during local multi-repo development:

```yaml
dependencies:
  rr_mobile_core:
    path: ../rr-mobile-core
```

Or pin to a Git ref/tag for CI and releases:

```yaml
dependencies:
  rr_mobile_core:
    git:
      url: https://github.com/RareRooster/rr-mobile-core.git
      ref: main
```

### Barrels

- **Production code:** `import 'package:rr_mobile_core/rr_mobile_core.dart';` (excludes test fakes)
- **Tests:** `import 'package:rr_mobile_core/testing.dart';` (exports shared fake gateways and backends)

## Modules Overview

| Module | Path | Key Types |
| :--- | :--- | :--- |
| **Platform** | `lib/platform/` | `PlatformService`, `PlatformDetector`, `DeviceInfoPlatformDetector` |
| **Purchases** | `lib/purchases/` | `PurchaseService`, `PurchaseStatus`, `PurchaseConfig`, `PurchaseProductSpec`, `PurchaseOutcome`, `RestoreOutcome`, `EntitlementReadable`, `EntitlementStore`, `PurchasesGateway`, `RevenueCatPurchasesGateway` |
| **Ads & UMP** | `lib/ads/` | `AdsService`, `AdsConfig`, `AdUnitIds`, `AdGateStore`, `AdTriggerPolicy`, `CooldownAndIntervalAdPolicy`, `AdsGateway`, `GoogleMobileAdsGateway` |
| **Audio & Haptics** | `lib/audio/` | `AudioService`, `AudioConfig`, `SfxSpec`, `SfxChannel`, `AudioTrack`, `AudioSettingsStore`, `AudioBackend`, `AudioPlayersBackend`, `HapticsBackend`, `FlutterHapticsBackend` |
| **Commands** | `lib/commands/` | `Command`, `CommandManager` |
| **Grid Primitives** | `lib/grid/` | `GridCoord`, `GridDirection`, `LineInterpolator` (pure Dart), `GridGeometry` (`dart:ui` pixel-to-cell mapping) |
| **Models** | `lib/models/` | `LevelPack`, `PackType` (pure Dart domain model) |
| **Testing** | `lib/testing/` | `FakePlatformDetector`, `FakePurchasesGateway`, `FakeAdsGateway`, `FakeInterstitialAdHandle`, `FakeRewardedAdHandle`, `FakeAudioBackend`, `FakeSfxPlayer`, `FakeMusicPlayer` |

## Quick Start

### 1. Implement the Narrow Store Interfaces

Your game's persistence layer implements the narrow store interfaces (either on a single facade or on dedicated stores):

- `EntitlementStore` (`isPremium`, `setPremium(bool)`)
- `AdGateStore` (`adEventCount`, `lastAdTime`, `recordAdShown()`)
- `AudioSettingsStore` (`soundEnabled`, `musicEnabled`, `hapticsEnabled`, `musicVolume`, `sfxVolume`; defaults `selectedBgTracks`, `celebrationSoundEnabled`, and `celebrationVolume` when mixed in via `with AudioSettingsStore`)

### 2. Wire Studio Services

Share a single `PlatformService` instance across `PurchaseService` and `AdsService` so device detection runs once per launch:

```dart
import 'package:rr_mobile_core/rr_mobile_core.dart';

final platformService = PlatformService(); // honors --dart-define=AMAZON_BUILD=true

final purchaseStatus = PurchaseStatus(persistence); // deduplicates isPremium notifications

final purchaseService = PurchaseService(
  entitlementStore: persistence,
  platformService: platformService,
  config: const PurchaseConfig(
    appleApiKey: 'appl_...',
    googleApiKey: 'goog_...',
    amazonApiKey: 'amzn_...',
    primaryEntitlementId: 'pro',
    products: [
      PurchaseProductSpec(
        id: 'pro',
        storeProductId: 'my_game_pro',
        packageIdentifiers: ['pro', r'$rc_lifetime'],
        entitlementId: 'pro',
        preferLifetime: true,
        fallbackPrice: r'$1.99',
      ),
      PurchaseProductSpec(
        id: 'hints_10',
        storeProductId: 'my_game_hints_10',
        isConsumable: true,
        fallbackPrice: r'$0.99',
      ),
    ],
  ),
  onConsumablePurchased: (productId) async {
    if (productId == 'hints_10') {
      await persistence.addHints(10);
    }
  },
);

final audioService = AudioService(
  settings: persistence,
  config: const AudioConfig(
    sfxCatalog: {
      'tap': SfxSpec(primaryAsset: 'audio/tap.wav'),
      'win': SfxSpec(
        primaryAsset: 'audio/win_v2.wav',
        fallbackAsset: 'audio/win.wav',
        channel: SfxChannel.celebration,
      ),
    },
    bgTracks: [
      AudioTrack(file: 'audio/bg1.mp3', title: 'Track One'),
      AudioTrack(file: 'audio/bg2.mp3', title: 'Track Two'),
    ],
  ),
);

final adsService = AdsService(
  entitlement: purchaseStatus,
  adGateStore: persistence,
  platformService: platformService,
  triggerPolicy: const CooldownAndIntervalAdPolicy(
    cooldownSeconds: 300,
    eventInterval: 3,
  ),
  onAdActiveChanged: audioService.setAdActive,
  config: const AdsConfig(
    interstitialUnitIds: AdUnitIds(
      androidRelease: 'ca-app-pub-.../...',
      iosRelease: 'ca-app-pub-.../...',
      androidTest: 'ca-app-pub-3940256099942544/1033173712',
      iosTest: 'ca-app-pub-3940256099942544/4411468910',
    ),
    rewardedUnitIds: AdUnitIds(
      androidRelease: 'ca-app-pub-.../...',
      iosRelease: 'ca-app-pub-.../...',
      androidTest: 'ca-app-pub-3940256099942544/5224354917',
      iosTest: 'ca-app-pub-3940256099942544/1712485313',
    ),
  ),
);
```

Both `interstitialUnitIds` and `rewardedUnitIds` in `AdsConfig` are optional, supporting ad-free, interstitial-only, or rewarded-only games.

### 3. Deterministic Testing with Shared Fakes

Import `package:rr_mobile_core/testing.dart` in unit or widget tests to inject controllable fakes without touching platform channels:

```dart
import 'package:rr_mobile_core/rr_mobile_core.dart';
import 'package:rr_mobile_core/testing.dart';

final platform = PlatformService(detector: FakePlatformDetector(isAmazon: false));
final adsGateway = FakeAdsGateway();
final audioBackend = FakeAudioBackend();
final purchasesGateway = FakePurchasesGateway();
```

## Development & Verification

Run all Flutter/Dart checks from inside `rr-mobile-core/`:

```bash
flutter pub get
flutter analyze
flutter test
dart format --output=none --set-exit-if-changed lib test
```

## Requirements

- Dart SDK `^3.7.2`
- Flutter SDK (compatible with Dart `^3.7.2`)
