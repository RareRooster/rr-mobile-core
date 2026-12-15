import 'dart:async';

import '../audio/audio_backend.dart';

/// Controllable fake [SfxPlayer] recording asset loads, volume updates, plays,
/// stops, and disposal.
class FakeSfxPlayer implements SfxPlayer {
  final Set<String> _failingAssets;
  final StreamController<void> _completeController =
      StreamController<void>.broadcast();

  String? loadedAsset;
  double volume = 1.0;
  int setVolumeCount = 0;
  int seekToStartCount = 0;
  int resumeCount = 0;
  int pauseCount = 0;
  int disposeCount = 0;
  bool disposed = false;

  /// Optional gate to suspend [setAssetSource] for testing async init races.
  Completer<void>? setAssetSourceGate;

  /// Optional gate to suspend [setVolume] for testing async init volume races.
  Completer<void>? setVolumeGate;

  FakeSfxPlayer({
    Set<String>? failingAssets,
    this.setAssetSourceGate,
    this.setVolumeGate,
  }) : _failingAssets = failingAssets ?? const {};

  /// Whether at least one listener is currently subscribed to [onComplete].
  bool get hasCompleteListener => _completeController.hasListener;

  /// Simulates playback completion for this SFX player.
  void emitComplete() {
    if (!_completeController.isClosed) {
      _completeController.add(null);
    }
  }

  @override
  Stream<void> get onComplete => _completeController.stream;

  @override
  Future<void> setVolume(double volume) async {
    this.volume = volume;
    setVolumeCount++;
    final gate = setVolumeGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
  }

  @override
  Future<void> setAssetSource(String assetPath) async {
    if (setAssetSourceGate != null) {
      await setAssetSourceGate!.future;
    }
    if (_failingAssets.contains(assetPath)) {
      throw StateError('Simulated asset load failure for $assetPath');
    }
    loadedAsset = assetPath;
  }

  @override
  Future<void> seekToStart() async {
    seekToStartCount++;
  }

  @override
  Future<void> resume() async {
    resumeCount++;
  }

  @override
  Future<void> pause() async {
    pauseCount++;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
    disposed = true;
    if (!_completeController.isClosed) {
      await _completeController.close();
    }
  }
}

/// Controllable fake [MusicPlayer] recording playback state, played tracks,
/// volume updates, and disposal.
class FakeMusicPlayer implements MusicPlayer {
  final StreamController<void> _completeController =
      StreamController<void>.broadcast();

  AudioPlaybackState _state = AudioPlaybackState.stopped;
  String? currentAsset;
  double volume = 1.0;
  int setVolumeCount = 0;
  int resumeCount = 0;
  int pauseCount = 0;
  int stopCount = 0;
  int disposeCount = 0;
  bool disposed = false;

  final List<String> playedAssets = [];

  /// Optional gates to suspend [stop], [playAsset], [resume], or [setVolume]
  /// for testing generation guards and async races.
  Completer<void>? stopGate;
  Completer<void>? playGate;
  Completer<void>? resumeGate;
  Completer<void>? setVolumeGate;

  FakeMusicPlayer({this.setVolumeGate});

  /// Whether at least one listener is currently subscribed to [onComplete].
  bool get hasCompleteListener => _completeController.hasListener;

  /// Simulates natural end-of-track completion.
  void emitComplete() {
    _state = AudioPlaybackState.stopped;
    if (!_completeController.isClosed) {
      _completeController.add(null);
    }
  }

  @override
  AudioPlaybackState get state => _state;

  @override
  Stream<void> get onComplete => _completeController.stream;

  @override
  Future<void> setVolume(double volume) async {
    this.volume = volume;
    setVolumeCount++;
    final gate = setVolumeGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
  }

  @override
  Future<void> playAsset(String assetPath) async {
    if (playGate != null) {
      await playGate!.future;
    }
    currentAsset = assetPath;
    playedAssets.add(assetPath);
    _state = AudioPlaybackState.playing;
  }

  @override
  Future<void> resume() async {
    resumeCount++;
    if (resumeGate != null) {
      await resumeGate!.future;
    }
    _state = AudioPlaybackState.playing;
  }

  @override
  Future<void> pause() async {
    pauseCount++;
    if (_state == AudioPlaybackState.playing) {
      _state = AudioPlaybackState.paused;
    }
  }

  @override
  Future<void> stop() async {
    stopCount++;
    if (stopGate != null) {
      await stopGate!.future;
    }
    _state = AudioPlaybackState.stopped;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
    disposed = true;
    _state = AudioPlaybackState.stopped;
    if (!_completeController.isClosed) {
      await _completeController.close();
    }
  }
}

/// Controllable [AudioBackend] fake for unit and widget tests.
class FakeAudioBackend implements AudioBackend {
  /// Asset paths that should throw when [FakeSfxPlayer.setAssetSource] is called.
  final Set<String> failingAssets;

  /// Optional gates to pause [AudioService.init] mid-flight (e.g. to verify
  /// disposal safety).
  Completer<void>? configureContextGate;
  Completer<void>? createSfxPlayerGate;
  Completer<void>? setSfxVolumeGate;
  Completer<void>? setSfxAssetSourceGate;
  Completer<void>? createMusicPlayerGate;
  Completer<void>? setMusicVolumeGate;

  int configureGlobalContextCount = 0;
  final List<FakeSfxPlayer> createdSfxPlayers = [];
  final List<FakeMusicPlayer> createdMusicPlayers = [];
  final List<String> hapticCalls = [];

  /// Convenience getter for the most recently created [FakeMusicPlayer].
  FakeMusicPlayer? get musicPlayer =>
      createdMusicPlayers.isEmpty ? null : createdMusicPlayers.last;

  /// All active (non-disposed) SFX players loaded with [assetPath].
  List<FakeSfxPlayer> sfxPlayersForAsset(String assetPath) => [
    for (final player in createdSfxPlayers)
      if (player.loadedAsset == assetPath) player,
  ];

  FakeAudioBackend({Set<String>? failingAssets})
    : failingAssets = failingAssets ?? <String>{};

  @override
  Future<void> configureGlobalAudioContext() async {
    configureGlobalContextCount++;
    if (configureContextGate != null) {
      await configureContextGate!.future;
    }
  }

  @override
  Future<SfxPlayer> createSfxPlayer() async {
    if (createSfxPlayerGate != null) {
      await createSfxPlayerGate!.future;
    }
    final player = FakeSfxPlayer(
      failingAssets: failingAssets,
      setAssetSourceGate: setSfxAssetSourceGate,
      setVolumeGate: setSfxVolumeGate,
    );
    createdSfxPlayers.add(player);
    return player;
  }

  @override
  Future<MusicPlayer> createMusicPlayer() async {
    if (createMusicPlayerGate != null) {
      await createMusicPlayerGate!.future;
    }
    final player = FakeMusicPlayer(setVolumeGate: setMusicVolumeGate);
    createdMusicPlayers.add(player);
    return player;
  }

  @override
  Future<void> lightImpact() async {
    hapticCalls.add('light');
  }

  @override
  Future<void> mediumImpact() async {
    hapticCalls.add('medium');
  }

  @override
  Future<void> heavyImpact() async {
    hapticCalls.add('heavy');
  }

  @override
  Future<void> selectionClick() async {
    hapticCalls.add('selection');
  }
}
