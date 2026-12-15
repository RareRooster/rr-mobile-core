import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rr_mobile_core/rr_mobile_core.dart';

class InMemoryEntitlementStore extends ChangeNotifier
    implements EntitlementStore {
  bool _isPremium;
  int setPremiumCalls = 0;

  InMemoryEntitlementStore({bool isPremium = false}) : _isPremium = isPremium;

  @override
  bool get isPremium => _isPremium;

  @override
  Future<void> setPremium(bool value) async {
    setPremiumCalls++;
    _isPremium = value;
    notifyListeners();
  }

  /// Triggers a listener notification without changing [isPremium], simulating
  /// unrelated persistence mutations (e.g. audio volume or hint changes).
  void notifyUnrelatedChange() {
    notifyListeners();
  }
}

class InMemoryAdGateStore implements AdGateStore {
  int _adEventCount;
  DateTime? _lastAdTime;
  final DateTime Function() _clock;
  int recordAdShownCalls = 0;
  Completer<void>? recordAdShownGate;
  Object? recordAdShownError;

  InMemoryAdGateStore({
    int adEventCount = 0,
    DateTime? lastAdTime,
    DateTime Function()? clock,
  }) : _adEventCount = adEventCount,
       _lastAdTime = lastAdTime,
       _clock = clock ?? DateTime.now;

  @override
  int get adEventCount => _adEventCount;

  set adEventCount(int value) => _adEventCount = value;

  @override
  DateTime? get lastAdTime => _lastAdTime;

  set lastAdTime(DateTime? value) => _lastAdTime = value;

  @override
  Future<void> recordAdShown() async {
    recordAdShownCalls++;
    if (recordAdShownGate != null) {
      await recordAdShownGate!.future;
    }
    if (recordAdShownError != null) {
      throw recordAdShownError!;
    }
    _lastAdTime = _clock();
  }
}

/// Minimal store using `with AudioSettingsStore` to verify default mixin getters.
class MixinAudioSettingsStore extends ChangeNotifier with AudioSettingsStore {
  bool _soundEnabled = true;
  bool _musicEnabled = true;
  bool _hapticsEnabled = true;
  double _musicVolume = 0.5;
  double _sfxVolume = 0.75;

  @override
  bool get soundEnabled => _soundEnabled;
  @override
  bool get musicEnabled => _musicEnabled;
  @override
  bool get hapticsEnabled => _hapticsEnabled;
  @override
  double get musicVolume => _musicVolume;
  @override
  double get sfxVolume => _sfxVolume;

  void update({
    bool? soundEnabled,
    bool? musicEnabled,
    bool? hapticsEnabled,
    double? musicVolume,
    double? sfxVolume,
  }) {
    if (soundEnabled != null) _soundEnabled = soundEnabled;
    if (musicEnabled != null) _musicEnabled = musicEnabled;
    if (hapticsEnabled != null) _hapticsEnabled = hapticsEnabled;
    if (musicVolume != null) _musicVolume = musicVolume;
    if (sfxVolume != null) _sfxVolume = sfxVolume;
    notifyListeners();
  }
}

/// Full facade store using `implements AudioSettingsStore` with independent
/// celebration settings and track selection.
class FullAudioSettingsStore extends ChangeNotifier
    implements AudioSettingsStore {
  bool _soundEnabled;
  bool _celebrationSoundEnabled;
  bool _musicEnabled;
  bool _hapticsEnabled;
  double _musicVolume;
  double _sfxVolume;
  double _celebrationVolume;
  List<String> _selectedBgTracks;

  FullAudioSettingsStore({
    bool soundEnabled = true,
    bool celebrationSoundEnabled = true,
    bool musicEnabled = true,
    bool hapticsEnabled = true,
    double musicVolume = 0.5,
    double sfxVolume = 0.75,
    double celebrationVolume = 1.0,
    List<String> selectedBgTracks = const [],
  }) : _soundEnabled = soundEnabled,
       _celebrationSoundEnabled = celebrationSoundEnabled,
       _musicEnabled = musicEnabled,
       _hapticsEnabled = hapticsEnabled,
       _musicVolume = musicVolume,
       _sfxVolume = sfxVolume,
       _celebrationVolume = celebrationVolume,
       _selectedBgTracks = List<String>.from(selectedBgTracks);

  @override
  bool get soundEnabled => _soundEnabled;
  @override
  bool get celebrationSoundEnabled => _celebrationSoundEnabled;
  @override
  bool get musicEnabled => _musicEnabled;
  @override
  bool get hapticsEnabled => _hapticsEnabled;
  @override
  double get musicVolume => _musicVolume;
  @override
  double get sfxVolume => _sfxVolume;
  @override
  double get celebrationVolume => _celebrationVolume;
  @override
  List<String> get selectedBgTracks => List.unmodifiable(_selectedBgTracks);

  void setSoundEnabled(bool value) {
    _soundEnabled = value;
    notifyListeners();
  }

  void setCelebrationSoundEnabled(bool value) {
    _celebrationSoundEnabled = value;
    notifyListeners();
  }

  void setMusicEnabled(bool value) {
    _musicEnabled = value;
    notifyListeners();
  }

  void setHapticsEnabled(bool value) {
    _hapticsEnabled = value;
    notifyListeners();
  }

  void setMusicVolume(double value) {
    _musicVolume = value;
    notifyListeners();
  }

  void setSfxVolume(double value) {
    _sfxVolume = value;
    notifyListeners();
  }

  void setCelebrationVolume(double value) {
    _celebrationVolume = value;
    notifyListeners();
  }

  void setSelectedBgTracks(List<String> tracks) {
    _selectedBgTracks = List<String>.from(tracks);
    notifyListeners();
  }

  /// Atomically updates multiple audio settings in a single listener notification.
  void update({
    bool? soundEnabled,
    bool? celebrationSoundEnabled,
    bool? musicEnabled,
    bool? hapticsEnabled,
    double? musicVolume,
    double? sfxVolume,
    double? celebrationVolume,
    List<String>? selectedBgTracks,
  }) {
    if (soundEnabled != null) _soundEnabled = soundEnabled;
    if (celebrationSoundEnabled != null) {
      _celebrationSoundEnabled = celebrationSoundEnabled;
    }
    if (musicEnabled != null) _musicEnabled = musicEnabled;
    if (hapticsEnabled != null) _hapticsEnabled = hapticsEnabled;
    if (musicVolume != null) _musicVolume = musicVolume;
    if (sfxVolume != null) _sfxVolume = sfxVolume;
    if (celebrationVolume != null) _celebrationVolume = celebrationVolume;
    if (selectedBgTracks != null) {
      _selectedBgTracks = List<String>.from(selectedBgTracks);
    }
    notifyListeners();
  }
}
