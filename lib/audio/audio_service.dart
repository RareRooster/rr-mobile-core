import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'audio_backend.dart';
import 'audio_config.dart';
import 'audio_settings_store.dart';

/// Config-driven studio audio service managing preloaded channel-aware SFX,
/// background music playlists, app lifecycle & ad pausing, and haptics.
class AudioService {
  final AudioSettingsStore _settings;
  final AudioConfig _config;
  final AudioBackend _backend;

  /// Deduplicated pool of SFX players keyed by `(resolvedAssetPath, channel)` to
  /// minimize native `MediaPlayer` instances while keeping channel volumes
  /// independent.
  final Map<(String, SfxChannel), SfxPlayer> _sfxPool = {};

  /// Maps logical SFX IDs from [AudioConfig.sfxCatalog] to their resolved player.
  final Map<String, SfxPlayer> _sfxById = {};

  /// All active player completion subscriptions, cancelled on [dispose].
  final List<StreamSubscription<void>> _subscriptions = [];

  MusicPlayer? _musicPlayer;
  AppLifecycleListener? _lifecycleListener;

  Future<void>? _initFuture;
  bool _isInitialized = false;
  bool _disposed = false;
  bool _isAppActive = true;
  bool _isAdActive = false;
  bool _isMusicPaused = false;

  List<String> _playlist = [];
  String? _currentTrackFile;
  String? _loadedTrackFile;
  int _playbackGeneration = 0;

  double _lastMusicVolume = -1;
  double _lastSfxVolume = -1;
  double _lastCelebrationVolume = -1;

  final ValueNotifier<String?> _currentTrackNotifier = ValueNotifier<String?>(
    null,
  );

  /// Whether [init] has completed successfully.
  bool get isInitialized => _isInitialized;

  /// Whether the app is currently in the foreground (`resumed`).
  bool get isAppActive => _isAppActive;

  /// Whether a full-screen ad is currently active.
  bool get isAdActive => _isAdActive;

  /// Whether background music is temporarily paused (e.g. during a gameplay
  /// pause dialog) without blocking SFX or haptics.
  bool get isMusicPaused => _isMusicPaused;

  /// True only when not disposed, app is in foreground, and no ad is active.
  bool get canPlayAudio => !_disposed && _isAppActive && !_isAdActive;

  bool get _canPlayMusic => canPlayAudio && !_isMusicPaused;

  /// Observable title of the currently playing background music track, or `null`
  /// when music is stopped, disabled, or empty.
  ValueListenable<String?> get currentTrackNotifier => _currentTrackNotifier;

  /// Title of the currently active track, or `null` if inactive.
  String? get currentTrackTitle => _currentTrackNotifier.value;

  /// Asset path of the currently active track, or `null` if none.
  @visibleForTesting
  String? get currentTrackFile => _currentTrackFile;

  bool get soundEnabled => _settings.soundEnabled;
  bool get celebrationSoundEnabled => _settings.celebrationSoundEnabled;
  bool get musicEnabled => _settings.musicEnabled;
  bool get hapticsEnabled => _settings.hapticsEnabled;

  AudioService({
    required AudioSettingsStore settings,
    required AudioConfig config,
    AudioBackend? backend,
  }) : _settings = settings,
       _config = config,
       _backend = backend ?? AudioPlayersBackend() {
    _settings.addListener(_onSettingsChanged);
    _rebuildPlaylist();
    _currentTrackFile = _playlist.isNotEmpty ? _playlist.first : null;
    _updateCurrentTrack();
  }

  static double _clampVolume(double volume) =>
      volume.isNaN ? 0.0 : volume.clamp(0.0, 1.0);

  double _volumeForChannel(SfxChannel channel) => switch (channel) {
    SfxChannel.sfx => _clampVolume(_settings.sfxVolume),
    SfxChannel.celebration => _clampVolume(_settings.celebrationVolume),
  };

  /// Initializes global audio context, preloads configured SFX (trying primary
  /// first and fallback only on failure), initializes the BGM player, and binds
  /// app lifecycle pause/resume.
  ///
  /// Idempotent and safe against concurrent calls and mid-[init] disposal.
  Future<void> init() {
    if (_disposed || _isInitialized) return Future<void>.value();
    return _initFuture ??= _performInit().whenComplete(() {
      _initFuture = null;
    });
  }

  Future<void> _performInit() async {
    if (_disposed || _isInitialized) return;

    if (kIsWeb) {
      _isInitialized = true;
      _rebuildPlaylist();
      if (_currentTrackFile == null && _playlist.isNotEmpty) {
        _currentTrackFile = _playlist.first;
      }
      _updateCurrentTrack();
      return;
    }

    final initialLifecycle = WidgetsBinding.instance.lifecycleState;
    if (initialLifecycle != null) {
      _isAppActive = initialLifecycle == AppLifecycleState.resumed;
    }

    _lifecycleListener ??= AppLifecycleListener(
      onStateChange: _onAppLifecycleStateChanged,
      onResume: () => _setAppActive(true),
      onInactive: () => _setAppActive(false),
      onPause: () => _setAppActive(false),
      onHide: () => _setAppActive(false),
      onDetach: () => _setAppActive(false),
    );

    try {
      await _backend.configureGlobalAudioContext();
    } catch (e) {
      debugPrint('Audio global context error: $e');
    }
    if (_disposed) return;

    _lastSfxVolume = _clampVolume(_settings.sfxVolume);
    _lastCelebrationVolume = _clampVolume(_settings.celebrationVolume);

    final failedAssets = <String>{};
    for (final entry in _config.sfxCatalog.entries) {
      if (_disposed) return;
      final player = await _resolveSfxPlayer(entry.value, failedAssets);
      if (_disposed) return;
      if (player != null) {
        _sfxById[entry.key] = player;
      }
    }

    MusicPlayer? createdMusicPlayer;
    var musicPlayerRegistered = false;
    try {
      createdMusicPlayer = await _backend.createMusicPlayer();
      if (_disposed) {
        await createdMusicPlayer.dispose();
        return;
      }
      final appliedMusicVol = _clampVolume(_settings.musicVolume);
      await createdMusicPlayer.setVolume(appliedMusicVol);
      if (_disposed) {
        await createdMusicPlayer.dispose();
        return;
      }
      _lastMusicVolume = appliedMusicVol;
      _musicPlayer = createdMusicPlayer;
      musicPlayerRegistered = true;
      final musicSub = createdMusicPlayer.onComplete.listen((_) {
        _onTrackComplete();
      });
      _subscriptions.add(musicSub);

      final latestMusicVol = _clampVolume(_settings.musicVolume);
      if (latestMusicVol != _lastMusicVolume) {
        _lastMusicVolume = latestMusicVol;
        try {
          await createdMusicPlayer.setVolume(latestMusicVol);
        } catch (e) {
          debugPrint('Audio music volume error: $e');
        }
        if (_disposed) return;
      }
    } catch (e) {
      debugPrint('Audio music player init error: $e');
      if (createdMusicPlayer != null && !musicPlayerRegistered) {
        try {
          await createdMusicPlayer.dispose();
        } catch (_) {}
      }
      if (_disposed) return;
    }

    if (_disposed) return;

    _isInitialized = true;

    _rebuildPlaylist();
    if (_currentTrackFile == null && _playlist.isNotEmpty) {
      _currentTrackFile = _playlist.first;
    }
    _updateCurrentTrack();
    if (_canPlayMusic && musicEnabled) {
      await startBackgroundMusic();
    }
  }

  Future<SfxPlayer?> _resolveSfxPlayer(
    SfxSpec spec,
    Set<String> failedAssets,
  ) async {
    final primary = await _getOrLoadSfxPlayer(
      spec.primaryAsset,
      spec.channel,
      failedAssets,
    );
    if (primary != null || _disposed) return primary;

    final fallback = spec.fallbackAsset;
    if (fallback != null && fallback != spec.primaryAsset) {
      return _getOrLoadSfxPlayer(fallback, spec.channel, failedAssets);
    }
    return null;
  }

  Future<SfxPlayer?> _getOrLoadSfxPlayer(
    String assetPath,
    SfxChannel channel,
    Set<String> failedAssets,
  ) async {
    if (_disposed) return null;
    final poolKey = (assetPath, channel);
    final existing = _sfxPool[poolKey];
    if (existing != null) return existing;
    if (failedAssets.contains(assetPath)) return null;

    SfxPlayer? player;
    var playerRegistered = false;
    try {
      player = await _backend.createSfxPlayer();
      if (_disposed) {
        await player.dispose();
        return null;
      }
      final appliedVolume = _volumeForChannel(channel);
      await player.setVolume(appliedVolume);
      if (_disposed) {
        await player.dispose();
        return null;
      }
      await player.setAssetSource(assetPath);
      if (_disposed) {
        await player.dispose();
        return null;
      }

      final boundPlayer = player;
      final sub = boundPlayer.onComplete.listen((_) {
        if (_disposed) return;
        unawaited(boundPlayer.seekToStart().catchError((Object _) {}));
        unawaited(boundPlayer.pause().catchError((Object _) {}));
      });
      _subscriptions.add(sub);
      _sfxPool[poolKey] = boundPlayer;
      playerRegistered = true;

      final latestVolume = _volumeForChannel(channel);
      if (latestVolume != appliedVolume) {
        try {
          await boundPlayer.setVolume(latestVolume);
        } catch (e) {
          debugPrint('Audio SFX volume error ($assetPath): $e');
        }
        if (_disposed) return null;
      }

      return boundPlayer;
    } catch (e) {
      debugPrint('Audio asset load error ($assetPath): $e');
      if (!playerRegistered) {
        failedAssets.add(assetPath);
        if (player != null) {
          try {
            await player.dispose();
          } catch (_) {}
        }
      }
      return null;
    }
  }

  // ── Lifecycle & Ad Coordination ───────────────────────────────────────────

  /// Pauses all audio when a full-screen ad becomes active and resumes BGM once
  /// dismissed (if app is active and music is enabled).
  void setAdActive(bool active) {
    if (_disposed || _isAdActive == active) return;
    _isAdActive = active;

    if (_isAdActive) {
      unawaited(pauseBackgroundMusic());
      stopAllSfx();
    } else if (_canPlayMusic && musicEnabled) {
      unawaited(startBackgroundMusic());
    }
  }

  /// Temporarily pauses or resumes background music (for example while a
  /// gameplay pause menu is open) without blocking UI sound effects or haptics.
  void setMusicPaused(bool paused) {
    if (_disposed || _isMusicPaused == paused) return;
    _isMusicPaused = paused;

    if (_isMusicPaused) {
      unawaited(pauseBackgroundMusic());
    } else if (_canPlayMusic && musicEnabled) {
      unawaited(startBackgroundMusic());
    }
  }

  void _setAppActive(bool active) {
    if (_disposed || _isAppActive == active) return;
    _isAppActive = active;

    if (!_isAppActive) {
      unawaited(pauseBackgroundMusic());
      stopAllSfx();
    } else if (_canPlayMusic && musicEnabled) {
      unawaited(startBackgroundMusic());
    }
  }

  @visibleForTesting
  void handleLifecycleChange(AppLifecycleState state) {
    _onAppLifecycleStateChanged(state);
  }

  void _onAppLifecycleStateChanged(AppLifecycleState state) {
    _setAppActive(state == AppLifecycleState.resumed);
  }

  // ── Settings Reactions ────────────────────────────────────────────────────

  void _onSettingsChanged() {
    if (_disposed) return;
    final oldPlaylist = List<String>.from(_playlist);
    _rebuildPlaylist();

    final musicVol = _clampVolume(_settings.musicVolume);
    if (_musicPlayer != null && musicVol != _lastMusicVolume) {
      _lastMusicVolume = musicVol;
      unawaited(
        _musicPlayer!.setVolume(musicVol).catchError((Object e) {
          debugPrint('Audio music volume error: $e');
        }),
      );
    }
    _updateSfxVolumes();

    final playlistChanged = !listEquals(oldPlaylist, _playlist);

    if (!musicEnabled) {
      // Keep _currentTrackFile synchronized with playlist edits made while
      // music is disabled so re-enabling music never plays a deselected track.
      if (_currentTrackFile != null && !_playlist.contains(_currentTrackFile)) {
        _currentTrackFile = _nextSelectedTrackAfter(_currentTrackFile);
      } else if (_currentTrackFile == null && _playlist.isNotEmpty) {
        _currentTrackFile = _playlist.first;
      }
      unawaited(stopBackgroundMusic());
      if (!_disposed) {
        _currentTrackNotifier.value = null;
      }
      return;
    }

    if (playlistChanged) {
      final wasCurrentTrackDeselected =
          _currentTrackFile != null &&
          oldPlaylist.contains(_currentTrackFile) &&
          !_playlist.contains(_currentTrackFile);

      if (wasCurrentTrackDeselected) {
        final nextTrack = _nextSelectedTrackAfter(_currentTrackFile);
        _currentTrackFile = nextTrack;
        _updateCurrentTrack();
        if (nextTrack == null) {
          unawaited(stopBackgroundMusic());
        } else if (_isInitialized && _canPlayMusic) {
          unawaited(_playFile(nextTrack));
        }
      } else if (_currentTrackFile == null && _playlist.isNotEmpty) {
        _currentTrackFile = _playlist.first;
        _updateCurrentTrack();
        if (_isInitialized && _canPlayMusic) {
          unawaited(_playFile(_currentTrackFile!));
        }
      } else {
        _updateCurrentTrack();
        if (_isInitialized &&
            _musicPlayer != null &&
            _musicPlayer!.state != AudioPlaybackState.playing &&
            _currentTrackFile != null &&
            _canPlayMusic) {
          unawaited(startBackgroundMusic());
        }
      }
    } else {
      if (_currentTrackFile == null && _playlist.isNotEmpty) {
        _currentTrackFile = _playlist.first;
      }
      _updateCurrentTrack();
      if (_isInitialized &&
          _musicPlayer != null &&
          _musicPlayer!.state != AudioPlaybackState.playing &&
          _currentTrackFile != null &&
          _canPlayMusic) {
        unawaited(startBackgroundMusic());
      }
    }
  }

  /// Rebuilds the active playlist from [AudioSettingsStore.selectedBgTracks],
  /// filtering out any stale or unknown track paths absent from
  /// [AudioConfig.bgTracks].
  void _rebuildPlaylist() {
    final validFiles = _config.canonicalTrackFiles.toSet();
    final seen = <String>{};
    _playlist = [
      for (final file in _settings.selectedBgTracks)
        if (validFiles.contains(file) && seen.add(file)) file,
    ];
  }

  /// Returns the next selected track after [fromFile] following canonical
  /// [AudioConfig.bgTracks] order, wrapping around to `_playlist.first`.
  String? _nextSelectedTrackAfter(String? fromFile) {
    if (_playlist.isEmpty) return null;
    if (fromFile == null) return _playlist.first;

    final currentIdxInPlaylist = _playlist.indexOf(fromFile);
    if (currentIdxInPlaylist != -1) {
      return _playlist[(currentIdxInPlaylist + 1) % _playlist.length];
    }

    final canonicalOrder = _config.canonicalTrackFiles;
    final fromCanonicalIdx = canonicalOrder.indexOf(fromFile);
    if (fromCanonicalIdx != -1) {
      final selectedSet = _playlist.toSet();
      for (int i = fromCanonicalIdx + 1; i < canonicalOrder.length; i++) {
        if (selectedSet.contains(canonicalOrder[i])) {
          return canonicalOrder[i];
        }
      }
      for (int i = 0; i < fromCanonicalIdx; i++) {
        if (selectedSet.contains(canonicalOrder[i])) {
          return canonicalOrder[i];
        }
      }
    }

    return _playlist.first;
  }

  void _updateCurrentTrack() {
    if (_disposed) return;
    if (_currentTrackFile == null || !musicEnabled || kIsWeb) {
      _currentTrackNotifier.value = null;
    } else {
      _currentTrackNotifier.value =
          _config.trackTitleForFile(_currentTrackFile!) ?? _currentTrackFile;
    }
  }

  @visibleForTesting
  void setCurrentTrackForTesting(String? title) {
    if (_disposed) return;
    _currentTrackNotifier.value = title;
  }

  @visibleForTesting
  void onTrackCompleteForTesting() {
    _onTrackComplete();
  }

  // ── Background Music ──────────────────────────────────────────────────────

  /// Immediately switches to and plays [file] when music is enabled.
  Future<void> playTrack(String file) async {
    if (_disposed || !musicEnabled || kIsWeb) return;

    _currentTrackFile = file;
    _updateCurrentTrack();

    if (!_canPlayMusic) return;
    await _playFile(file);
  }

  Future<void> _playFile(String file, {bool stopFirst = true}) async {
    final player = _musicPlayer;
    if (player == null ||
        !_isInitialized ||
        _disposed ||
        !_canPlayMusic ||
        !musicEnabled ||
        kIsWeb) {
      return;
    }
    final generation = ++_playbackGeneration;
    try {
      if (stopFirst) {
        _loadedTrackFile = null;
        await player.stop();
        if (_disposed ||
            generation != _playbackGeneration ||
            !musicEnabled ||
            !_canPlayMusic) {
          return;
        }
      }
      _loadedTrackFile = null;
      await player.playAsset(file);
      if (_disposed || generation != _playbackGeneration) return;
      _loadedTrackFile = file;
      if (!_canPlayMusic || !musicEnabled) {
        await player.pause();
      }
    } catch (e) {
      debugPrint('Audio music play error: $e');
    }
  }

  /// Starts or resumes background music for the active playlist track.
  Future<void> startBackgroundMusic() async {
    if (_disposed ||
        !_isInitialized ||
        !_canPlayMusic ||
        !musicEnabled ||
        kIsWeb) {
      _updateCurrentTrack();
      return;
    }
    if (_currentTrackFile == null) {
      if (_playlist.isEmpty) {
        _updateCurrentTrack();
        return;
      }
      _currentTrackFile = _playlist.first;
    }

    final player = _musicPlayer;
    if (player == null) {
      _updateCurrentTrack();
      return;
    }

    if (player.state == AudioPlaybackState.playing &&
        _loadedTrackFile == _currentTrackFile) {
      _updateCurrentTrack();
      return;
    }

    if (player.state == AudioPlaybackState.paused &&
        _loadedTrackFile == _currentTrackFile) {
      final generation = ++_playbackGeneration;
      try {
        await player.resume();
        if (_disposed || generation != _playbackGeneration) return;
        if (!_canPlayMusic || !musicEnabled) {
          await player.pause();
        } else {
          _updateCurrentTrack();
        }
        return;
      } catch (e) {
        debugPrint('Audio music resume error: $e');
      }
    }

    _updateCurrentTrack();
    await _playFile(
      _currentTrackFile!,
      stopFirst: player.state != AudioPlaybackState.stopped,
    );
  }

  /// Pauses background music without resetting track position.
  Future<void> pauseBackgroundMusic() async {
    final player = _musicPlayer;
    if (_disposed || player == null) return;
    try {
      await player.pause();
    } catch (e) {
      debugPrint('Audio music pause error: $e');
    }
  }

  /// Stops background music and clears [currentTrackNotifier].
  Future<void> stopBackgroundMusic() async {
    if (_disposed) return;
    final generation = ++_playbackGeneration;
    _loadedTrackFile = null;
    _currentTrackNotifier.value = null;
    try {
      await _musicPlayer?.stop();
      if (!_disposed && generation == _playbackGeneration) {
        _currentTrackNotifier.value = null;
      }
    } catch (e) {
      debugPrint('Audio music stop error: $e');
    }
  }

  void _onTrackComplete() {
    if (_disposed) return;
    final nextTrack = _nextSelectedTrackAfter(_currentTrackFile);
    _currentTrackFile = nextTrack;
    _updateCurrentTrack();
    if (nextTrack == null) {
      unawaited(stopBackgroundMusic());
      return;
    }
    if (_canPlayMusic && musicEnabled) {
      unawaited(_playFile(nextTrack, stopFirst: false));
    }
  }

  // ── Sound Effects ─────────────────────────────────────────────────────────

  /// Plays the registered sound effect identified by [id].
  ///
  /// Respects `soundEnabled` for [SfxChannel.sfx] and `celebrationSoundEnabled`
  /// for [SfxChannel.celebration]. Unknown IDs trigger a debug `assert` and
  /// safely no-op in release builds.
  void playSfx(String id) {
    final spec = _config.sfxCatalog[id];
    assert(
      spec != null,
      'Unknown SFX id "$id". Register it in AudioConfig.sfxCatalog.',
    );
    if (spec == null || _disposed || !canPlayAudio || kIsWeb) return;

    final channelEnabled = switch (spec.channel) {
      SfxChannel.sfx => soundEnabled,
      SfxChannel.celebration => celebrationSoundEnabled,
    };
    if (!channelEnabled) return;

    final player = _sfxById[id];
    if (player == null) return;

    try {
      unawaited(
        player.seekToStart().catchError((Object e) {
          debugPrint('Audio SFX seek error ($id): $e');
        }),
      );
      unawaited(
        player.resume().catchError((Object e) {
          debugPrint('Audio SFX resume error ($id): $e');
        }),
      );
    } catch (e) {
      debugPrint('Audio SFX error ($id): $e');
    }
  }

  /// Immediately stops and rewinds all active SFX players.
  void stopAllSfx() {
    if (_disposed) return;
    for (final player in _sfxPool.values) {
      try {
        unawaited(
          player.pause().catchError((Object e) {
            debugPrint('Audio error pausing SFX: $e');
          }),
        );
        unawaited(
          player.seekToStart().catchError((Object e) {
            debugPrint('Audio error rewinding SFX: $e');
          }),
        );
      } catch (e) {
        debugPrint('Audio error stopping SFX: $e');
      }
    }
  }

  void _updateSfxVolumes() {
    final sfxVol = _clampVolume(_settings.sfxVolume);
    final celebVol = _clampVolume(_settings.celebrationVolume);
    final sfxChanged = sfxVol != _lastSfxVolume;
    final celebChanged = celebVol != _lastCelebrationVolume;
    if (!sfxChanged && !celebChanged) return;
    _lastSfxVolume = sfxVol;
    _lastCelebrationVolume = celebVol;

    for (final entry in _sfxPool.entries) {
      final isCelebration = entry.key.$2 == SfxChannel.celebration;
      if (isCelebration ? !celebChanged : !sfxChanged) continue;
      final volume = isCelebration ? celebVol : sfxVol;
      unawaited(
        entry.value.setVolume(volume).catchError((Object e) {
          debugPrint('Audio SFX volume error: $e');
        }),
      );
    }
  }

  // ── Haptics ───────────────────────────────────────────────────────────────

  Future<void> hapticLight() async {
    if (!canPlayAudio || !hapticsEnabled) return;
    await _backend.lightImpact();
  }

  Future<void> hapticMedium() async {
    if (!canPlayAudio || !hapticsEnabled) return;
    await _backend.mediumImpact();
  }

  Future<void> hapticHeavy() async {
    if (!canPlayAudio || !hapticsEnabled) return;
    await _backend.heavyImpact();
  }

  Future<void> hapticSelection() async {
    if (!canPlayAudio || !hapticsEnabled) return;
    await _backend.selectionClick();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _playbackGeneration++;
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    _settings.removeListener(_onSettingsChanged);

    for (final sub in _subscriptions) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
    _subscriptions.clear();

    for (final player in _sfxPool.values) {
      unawaited(player.dispose().catchError((Object _) {}));
    }
    _sfxPool.clear();
    _sfxById.clear();

    final musicPlayer = _musicPlayer;
    _musicPlayer = null;
    if (musicPlayer != null) {
      unawaited(musicPlayer.dispose().catchError((Object _) {}));
    }

    _currentTrackNotifier.dispose();
  }
}
