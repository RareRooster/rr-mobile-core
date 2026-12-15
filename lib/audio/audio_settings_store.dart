import 'package:flutter/foundation.dart';

/// Narrow observable settings interface consumed by [AudioService].
///
/// Games without separate celebration or playlist controls can mix this into a
/// [ChangeNotifier] (`class MySettings extends ChangeNotifier with AudioSettingsStore`)
/// to inherit defaults for [selectedBgTracks], [celebrationSoundEnabled], and
/// [celebrationVolume]. Games with an existing facade can `implements` it and
/// provide explicit getters.
abstract mixin class AudioSettingsStore implements Listenable {
  /// Whether standard SFX are enabled.
  bool get soundEnabled;

  /// Whether background music is enabled.
  bool get musicEnabled;

  /// Whether haptic feedback is enabled.
  bool get hapticsEnabled;

  /// Background music volume (clamped to `0.0..1.0` by [AudioService]).
  double get musicVolume;

  /// Standard SFX volume (clamped to `0.0..1.0` by [AudioService]).
  double get sfxVolume;

  /// Selected background music track asset paths.
  List<String> get selectedBgTracks => const [];

  /// Whether celebration-channel SFX are enabled.
  ///
  /// Defaults to [soundEnabled] for games without an independent toggle.
  bool get celebrationSoundEnabled => soundEnabled;

  /// Celebration-channel SFX volume (clamped to `0.0..1.0` by [AudioService]).
  ///
  /// Defaults to [sfxVolume] for games without an independent volume slider.
  double get celebrationVolume => sfxVolume;
}
