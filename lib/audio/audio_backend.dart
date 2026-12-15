import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

/// Explicit playback state for [MusicPlayer].
enum AudioPlaybackState { stopped, playing, paused }

/// Low-level preloaded sound-effect player handle.
abstract class SfxPlayer {
  Stream<void> get onComplete;
  Future<void> setVolume(double volume);
  Future<void> setAssetSource(String assetPath);
  Future<void> seekToStart();
  Future<void> resume();
  Future<void> pause();
  Future<void> dispose();
}

/// Low-level background music player handle.
abstract class MusicPlayer {
  AudioPlaybackState get state;
  Stream<void> get onComplete;
  Future<void> setVolume(double volume);
  Future<void> playAsset(String assetPath);
  Future<void> resume();
  Future<void> pause();
  Future<void> stop();
  Future<void> dispose();
}

/// Platform-agnostic haptic feedback interface.
abstract class HapticsBackend {
  Future<void> lightImpact();
  Future<void> mediumImpact();
  Future<void> heavyImpact();
  Future<void> selectionClick();
}

/// Production [HapticsBackend] backed by Flutter's [HapticFeedback].
class FlutterHapticsBackend implements HapticsBackend {
  const FlutterHapticsBackend();

  @override
  Future<void> lightImpact() => HapticFeedback.lightImpact();

  @override
  Future<void> mediumImpact() => HapticFeedback.mediumImpact();

  @override
  Future<void> heavyImpact() => HapticFeedback.heavyImpact();

  @override
  Future<void> selectionClick() => HapticFeedback.selectionClick();
}

/// Backend gateway creating audio players, configuring mixing context, and
/// triggering haptics.
abstract class AudioBackend implements HapticsBackend {
  /// Configures global mixing audio context so SFX do not steal focus from BGM.
  Future<void> configureGlobalAudioContext();

  /// Lazily creates and configures a new [SfxPlayer].
  Future<SfxPlayer> createSfxPlayer();

  /// Lazily creates and configures a new [MusicPlayer].
  Future<MusicPlayer> createMusicPlayer();
}

class _AudioPlayersSfxPlayer implements SfxPlayer {
  final AudioPlayer _player;

  _AudioPlayersSfxPlayer(this._player);

  @override
  Stream<void> get onComplete => _player.onPlayerComplete;

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> setAssetSource(String assetPath) =>
      _player.setSource(AssetSource(assetPath));

  @override
  Future<void> seekToStart() => _player.seek(Duration.zero);

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> dispose() => _player.dispose();
}

class _AudioPlayersMusicPlayer implements MusicPlayer {
  final AudioPlayer _player;

  _AudioPlayersMusicPlayer(this._player);

  @override
  AudioPlaybackState get state => switch (_player.state) {
    PlayerState.playing => AudioPlaybackState.playing,
    PlayerState.paused => AudioPlaybackState.paused,
    PlayerState.stopped ||
    PlayerState.completed ||
    PlayerState.disposed => AudioPlaybackState.stopped,
  };

  @override
  Stream<void> get onComplete => _player.onPlayerComplete;

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> playAsset(String assetPath) =>
      _player.play(AssetSource(assetPath));

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();
}

/// Production [AudioBackend] backed by `audioplayers` and [HapticFeedback].
///
/// Creates underlying `AudioPlayer` instances lazily only when
/// [createSfxPlayer] / [createMusicPlayer] are invoked during [AudioService.init].
class AudioPlayersBackend implements AudioBackend {
  final HapticsBackend _haptics;

  AudioPlayersBackend({HapticsBackend haptics = const FlutterHapticsBackend()})
    : _haptics = haptics;

  AudioContext get _mixingContext => AudioContext(
    android: AudioContextAndroid(audioFocus: AndroidAudioFocus.none),
    iOS: AudioContextIOS(options: const {AVAudioSessionOptions.mixWithOthers}),
  );

  @override
  Future<void> configureGlobalAudioContext() async {
    await AudioPlayer.global.setAudioContext(_mixingContext);
  }

  @override
  Future<SfxPlayer> createSfxPlayer() async {
    final player = AudioPlayer();
    try {
      await player.setReleaseMode(ReleaseMode.stop);
      await player.setAudioContext(_mixingContext);
      return _AudioPlayersSfxPlayer(player);
    } catch (_) {
      await player.dispose();
      rethrow;
    }
  }

  @override
  Future<MusicPlayer> createMusicPlayer() async {
    final player = AudioPlayer();
    try {
      await player.setReleaseMode(ReleaseMode.stop);
      await player.setAudioContext(_mixingContext);
      return _AudioPlayersMusicPlayer(player);
    } catch (_) {
      await player.dispose();
      rethrow;
    }
  }

  @override
  Future<void> lightImpact() => _haptics.lightImpact();

  @override
  Future<void> mediumImpact() => _haptics.mediumImpact();

  @override
  Future<void> heavyImpact() => _haptics.heavyImpact();

  @override
  Future<void> selectionClick() => _haptics.selectionClick();
}
