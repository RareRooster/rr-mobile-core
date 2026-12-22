import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rr_mobile_core/rr_mobile_core.dart';
import 'package:rr_mobile_core/testing.dart';

import '../support/fake_stores.dart';

const _t0 = 'audio/bg1.mp3';
const _t1 = 'audio/bg2.mp3';
const _t2 = 'audio/bg3.mp3';

const _sampleConfig = AudioConfig(
  sfxCatalog: {
    'dot': SfxSpec(
      primaryAsset: 'audio/v2/dot.wav',
      fallbackAsset: 'audio/legacy/dot.wav',
      channel: SfxChannel.sfx,
    ),
    'hint': SfxSpec(
      primaryAsset: 'audio/v2/hint.wav',
      fallbackAsset: 'audio/legacy/dot.wav',
      channel: SfxChannel.sfx,
    ),
    'win': SfxSpec(
      primaryAsset: 'audio/v2/win.wav',
      fallbackAsset: 'audio/legacy/win.wav',
      channel: SfxChannel.celebration,
    ),
  },
  bgTracks: [
    AudioTrack(file: _t0, title: 'Track Zero'),
    AudioTrack(file: _t1, title: 'Track One'),
    AudioTrack(file: _t2, title: 'Track Two'),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AudioConfig & AudioSettingsStore defaults', () {
    test(
      'AudioConfig resolves track titles by exact match and suffix match',
      () {
        expect(_sampleConfig.trackTitleForFile(_t0), 'Track Zero');
        expect(_sampleConfig.trackTitleForFile('assets/$_t1'), 'Track One');
        expect(_sampleConfig.trackTitleForFile('audio/unknown.mp3'), isNull);
        expect(_sampleConfig.trackTitleForFile(''), isNull);
        expect(_sampleConfig.canonicalTrackFiles, [_t0, _t1, _t2]);
      },
    );

    test(
      'AudioSettingsStore mixin defaults celebration settings to SFX settings',
      () {
        final store = MixinAudioSettingsStore();
        addTearDown(store.dispose);

        expect(store.selectedBgTracks, isEmpty);
        expect(store.celebrationSoundEnabled, store.soundEnabled);
        expect(store.celebrationVolume, store.sfxVolume);

        store.update(soundEnabled: false, sfxVolume: 0.3);
        expect(store.celebrationSoundEnabled, isFalse);
        expect(store.celebrationVolume, 0.3);
      },
    );

    test(
      'AudioPlayersBackend constructs lazily without touching platform channels',
      () {
        expect(() => AudioPlayersBackend(), returnsNormally);
      },
    );
  });

  group('AudioService SFX pool hygiene & channel isolation', () {
    test(
      'loads only primaryAsset when available and skips fallbackAsset',
      () async {
        final store = FullAudioSettingsStore(selectedBgTracks: const [_t0]);
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        // Lazy creation: no players created before init().
        expect(backend.createdSfxPlayers, isEmpty);
        expect(backend.createdMusicPlayers, isEmpty);

        await service.init();

        expect(service.isInitialized, isTrue);
        // 3 distinct primary assets -> exactly 3 SFX players, zero fallback players!
        expect(backend.createdSfxPlayers, hasLength(3));
        expect(backend.createdSfxPlayers.map((p) => p.loadedAsset).toSet(), {
          'audio/v2/dot.wav',
          'audio/v2/hint.wav',
          'audio/v2/win.wav',
        });
      },
    );

    test(
      'falls back only on primary failure and deduplicates by (assetPath, channel)',
      () async {
        final store = FullAudioSettingsStore(
          sfxVolume: 0.6,
          celebrationVolume: 0.9,
        );
        final backend = FakeAudioBackend(
          failingAssets: {'audio/v2/dot.wav', 'audio/v2/hint.wav'},
        );
        const config = AudioConfig(
          sfxCatalog: {
            'dot': SfxSpec(
              primaryAsset: 'audio/v2/dot.wav',
              fallbackAsset: 'audio/legacy/shared.wav',
              channel: SfxChannel.sfx,
            ),
            'hint': SfxSpec(
              primaryAsset: 'audio/v2/hint.wav',
              fallbackAsset: 'audio/legacy/shared.wav',
              channel: SfxChannel.sfx,
            ),
            // Same resolved asset path, but different channel -> separate player!
            'win': SfxSpec(
              primaryAsset: 'audio/legacy/shared.wav',
              channel: SfxChannel.celebration,
            ),
          },
        );
        final service = AudioService(
          settings: store,
          config: config,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();

        final activePlayers =
            backend.createdSfxPlayers.where((p) => !p.disposed).toList();
        // 'dot' and 'hint' share 1 player on SfxChannel.sfx; 'win' has its own on SfxChannel.celebration.
        expect(activePlayers, hasLength(2));

        final sfxPlayer = activePlayers.firstWhere((p) => p.volume == 0.6);
        final celebPlayer = activePlayers.firstWhere((p) => p.volume == 0.9);

        service.playSfx('dot');
        service.playSfx('hint');
        expect(sfxPlayer.resumeCount, 2);
        expect(celebPlayer.resumeCount, 0);

        service.playSfx('win');
        expect(celebPlayer.resumeCount, 1);

        // Failed primary attempts were cleanly disposed.
        final disposedPlayers =
            backend.createdSfxPlayers.where((p) => p.disposed).toList();
        expect(disposedPlayers, hasLength(2));
      },
    );

    test(
      'channel-aware playback isolates celebrationSoundEnabled from soundEnabled',
      () async {
        final store = FullAudioSettingsStore(
          soundEnabled: false,
          celebrationSoundEnabled: true,
        );
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();

        final dotPlayer = backend.sfxPlayersForAsset('audio/v2/dot.wav').single;
        final winPlayer = backend.sfxPlayersForAsset('audio/v2/win.wav').single;

        // SFX muted, celebration enabled -> celebration MUST play!
        service.playSfx('dot');
        service.playSfx('win');
        expect(dotPlayer.resumeCount, 0);
        expect(winPlayer.resumeCount, 1);

        // Flip toggles: SFX enabled, celebration muted
        store.setSoundEnabled(true);
        store.setCelebrationSoundEnabled(false);

        service.playSfx('dot');
        service.playSfx('win');
        expect(dotPlayer.resumeCount, 1);
        expect(winPlayer.resumeCount, 1);
      },
    );

    test(
      'clamps music, SFX, and celebration volumes to 0.0..1.0 and asserts on unknown SFX IDs',
      () async {
        final store = FullAudioSettingsStore(
          musicVolume: 1.8,
          sfxVolume: -0.5,
          celebrationVolume: double.nan,
        );
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();

        final dotPlayer = backend.sfxPlayersForAsset('audio/v2/dot.wav').single;
        final winPlayer = backend.sfxPlayersForAsset('audio/v2/win.wav').single;
        final musicPlayer = backend.musicPlayer!;

        expect(musicPlayer.volume, 1.0);
        expect(dotPlayer.volume, 0.0);
        expect(winPlayer.volume, 0.0);

        // Dynamic volume updates stay clamped too
        store.setMusicVolume(-2.0);
        store.setSfxVolume(2.5);
        store.setCelebrationVolume(0.4);
        expect(musicPlayer.volume, 0.0);
        expect(dotPlayer.volume, 1.0);
        expect(winPlayer.volume, 0.4);

        // Unknown SFX ID triggers debug assert
        expect(() => service.playSfx('unregistered_sfx'), throwsAssertionError);
      },
    );

    test(
      'SFX onComplete rewinds and pauses, and stopAllSfx stops every pooled player once',
      () async {
        final store = FullAudioSettingsStore();
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();
        final dotPlayer = backend.sfxPlayersForAsset('audio/v2/dot.wav').single;
        expect(dotPlayer.hasCompleteListener, isTrue);

        dotPlayer.emitComplete();
        await Future<void>.delayed(Duration.zero);
        expect(dotPlayer.seekToStartCount, 1);
        expect(dotPlayer.pauseCount, 1);

        service.stopAllSfx();
        expect(dotPlayer.pauseCount, 2);
        expect(dotPlayer.seekToStartCount, 2);
      },
    );
  });

  group('AudioService playlist, generation guards, lifecycle, and haptics', () {
    test(
      'filters stale unknown tracks from selectedBgTracks and wraps in canonical order',
      () async {
        final store = FullAudioSettingsStore(
          selectedBgTracks: const [
            'audio/deleted_old_track.mp3',
            _t0,
            _t1,
            _t2,
          ],
        );
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        // Unknown track was filtered out; initial track is _t0
        expect(service.currentTrackFile, _t0);
        expect(service.currentTrackTitle, 'Track Zero');

        await service.init();
        final musicPlayer = backend.musicPlayer!;
        expect(musicPlayer.playedAssets, [_t0]);
        expect(musicPlayer.state, AudioPlaybackState.playing);

        // Switch directly to _t1
        await service.playTrack(_t1);
        expect(service.currentTrackFile, _t1);
        expect(service.currentTrackTitle, 'Track One');

        // Deselect non-playing track _t0 -> does NOT interrupt _t1
        final stopsBefore = musicPlayer.stopCount;
        store.setSelectedBgTracks(const [_t1, _t2]);
        expect(service.currentTrackFile, _t1);
        expect(musicPlayer.stopCount, stopsBefore);

        // Deselect currently playing _t1 -> advances in canonical order to _t2
        store.setSelectedBgTracks(const [_t0, _t2]);
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackFile, _t2);
        expect(service.currentTrackTitle, 'Track Two');

        // Natural completion of _t2 wraps to _t0
        musicPlayer.emitComplete();
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackFile, _t0);
        expect(service.currentTrackTitle, 'Track Zero');

        // Deselecting all tracks stops playback; re-selecting starts playing
        store.setSelectedBgTracks(const []);
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackTitle, isNull);
        expect(musicPlayer.state, AudioPlaybackState.stopped);

        store.setSelectedBgTracks(const [_t2]);
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackFile, _t2);
        expect(service.currentTrackTitle, 'Track Two');
        expect(musicPlayer.state, AudioPlaybackState.playing);
      },
    );

    test(
      'generation-guarded async playTrack prevents stale track from starting after newer playTrack',
      () async {
        final store = FullAudioSettingsStore(
          selectedBgTracks: const [_t0, _t1, _t2],
        );
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();
        final musicPlayer = backend.musicPlayer!;
        musicPlayer.playedAssets.clear();

        // Pause first playTrack on stop()
        final stopGate = Completer<void>();
        musicPlayer.stopGate = stopGate;
        final firstPlay = service.playTrack(_t1);

        await Future<void>.delayed(Duration.zero);

        // Start a newer playTrack(_t2) without gate
        musicPlayer.stopGate = null;
        await service.playTrack(_t2);

        // Now unblock firstPlay's stop() -> stale generation MUST NOT play _t1!
        stopGate.complete();
        await firstPlay;

        expect(musicPlayer.playedAssets, [_t2]);
        expect(service.currentTrackFile, _t2);
      },
    );

    test(
      'ad active and app lifecycle pause/resume interact safely and gate haptics',
      () async {
        final store = FullAudioSettingsStore(selectedBgTracks: const [_t0]);
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();
        final musicPlayer = backend.musicPlayer!;
        expect(musicPlayer.state, AudioPlaybackState.playing);

        // Haptics fire when enabled and audio allowed
        await service.hapticLight();
        await service.hapticMedium();
        await service.hapticHeavy();
        await service.hapticSelection();
        expect(backend.hapticCalls, ['light', 'medium', 'heavy', 'selection']);

        // Ad starts -> pauses music, blocks audio & haptics
        service.setAdActive(true);
        await Future<void>.delayed(Duration.zero);
        expect(service.canPlayAudio, isFalse);
        expect(musicPlayer.state, AudioPlaybackState.paused);

        await service.hapticLight();
        expect(backend.hapticCalls, hasLength(4));

        // Background while ad active, then ad ends -> still blocked because app backgrounded
        service.handleLifecycleChange(AppLifecycleState.paused);
        service.setAdActive(false);
        expect(service.canPlayAudio, isFalse);
        expect(musicPlayer.state, AudioPlaybackState.paused);

        // App resumes -> resumes same paused track without restarting
        final playedCountBeforeResume = musicPlayer.playedAssets.length;
        service.handleLifecycleChange(AppLifecycleState.resumed);
        await Future<void>.delayed(Duration.zero);
        expect(service.canPlayAudio, isTrue);
        expect(musicPlayer.state, AudioPlaybackState.playing);
        expect(musicPlayer.resumeCount, 1);
        expect(musicPlayer.playedAssets.length, playedCountBeforeResume);

        // Disabling haptics blocks haptics even when active
        store.setHapticsEnabled(false);
        await service.hapticSelection();
        expect(backend.hapticCalls, hasLength(4));
      },
    );

    test(
      'previewing an unselected track, toggling musicEnabled, and switching tracks during ad pause work cleanly',
      () async {
        final store = FullAudioSettingsStore(
          selectedBgTracks: const [_t0, _t2],
        );
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();
        final musicPlayer = backend.musicPlayer!;
        expect(service.currentTrackFile, _t0);

        // Preview unselected track _t1 -> completion advances to _t2 (next in canonical order)
        await service.playTrack(_t1);
        expect(service.currentTrackTitle, 'Track One');
        musicPlayer.emitComplete();
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackFile, _t2);
        expect(service.currentTrackTitle, 'Track Two');

        // Pause due to ad while playing _t2, switch track to _t0, then dismiss ad -> plays _t0 (not stale _t2)
        service.setAdActive(true);
        await Future<void>.delayed(Duration.zero);
        expect(musicPlayer.state, AudioPlaybackState.paused);

        await service.playTrack(_t0);
        expect(service.currentTrackFile, _t0);
        expect(musicPlayer.state, AudioPlaybackState.paused);

        service.setAdActive(false);
        await Future<void>.delayed(Duration.zero);
        expect(musicPlayer.currentAsset, _t0);
        expect(musicPlayer.state, AudioPlaybackState.playing);

        // Toggle musicEnabled off -> clears title and stops; toggle on -> restarts
        store.setMusicEnabled(false);
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackTitle, isNull);
        expect(musicPlayer.state, AudioPlaybackState.stopped);

        store.setMusicEnabled(true);
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackTitle, 'Track Zero');
        expect(musicPlayer.state, AudioPlaybackState.playing);
      },
    );

    test(
      'AudioService works end-to-end with AudioSettingsStore mixin defaults',
      () async {
        final store = MixinAudioSettingsStore();
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();
        final winPlayer = backend.sfxPlayersForAsset('audio/v2/win.wav').single;
        expect(winPlayer.volume, 0.75);

        service.playSfx('win');
        expect(winPlayer.resumeCount, 1);

        store.update(soundEnabled: false);
        service.playSfx('win');
        expect(winPlayer.resumeCount, 1);
      },
    );

    test(
      'init is idempotent, cancels subscriptions on dispose, and guards mid-init disposal',
      () async {
        final store = FullAudioSettingsStore(selectedBgTracks: const [_t0]);
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );

        // Concurrent & repeated init calls only initialize once
        await Future.wait([service.init(), service.init()]);
        await service.init();
        expect(backend.configureGlobalContextCount, 1);
        expect(backend.createdMusicPlayers, hasLength(1));

        final musicPlayer = backend.musicPlayer!;
        final sfxPlayers = List<FakeSfxPlayer>.from(backend.createdSfxPlayers);
        expect(musicPlayer.hasCompleteListener, isTrue);

        service.dispose();
        service.dispose(); // idempotent
        await Future<void>.delayed(Duration.zero);

        expect(musicPlayer.disposed, isTrue);
        expect(musicPlayer.hasCompleteListener, isFalse);
        for (final p in sfxPlayers) {
          expect(p.disposed, isTrue);
          expect(p.hasCompleteListener, isFalse);
        }

        // Mid-init disposal leaves zero leaked players or listeners
        final midBackend = FakeAudioBackend();
        final musicGate = Completer<void>();
        midBackend.createMusicPlayerGate = musicGate;

        final midService = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: midBackend,
        );
        final initFuture = midService.init();

        // Wait until SFX are created and init is suspended awaiting music player
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(midBackend.createdSfxPlayers, isNotEmpty);

        midService.dispose();
        musicGate.complete();
        await initFuture;
        await Future<void>.delayed(Duration.zero);

        expect(midService.isInitialized, isFalse);
        for (final p in midBackend.createdSfxPlayers) {
          expect(p.disposed, isTrue);
          expect(p.hasCompleteListener, isFalse);
        }
        for (final m in midBackend.createdMusicPlayers) {
          expect(m.disposed, isTrue);
          expect(m.hasCompleteListener, isFalse);
        }

        store.dispose();
      },
    );

    test(
      'reconciles playlist edits made while musicEnabled is false so deselected tracks never play on re-enable',
      () async {
        final store = FullAudioSettingsStore(
          musicEnabled: true,
          selectedBgTracks: const [_t0],
        );
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();
        final musicPlayer = backend.musicPlayer!;
        expect(service.currentTrackFile, _t0);

        // Disable music, swap selection to _t1, then re-enable -> must play _t1 (NOT stale _t0)
        store.setMusicEnabled(false);
        await Future<void>.delayed(Duration.zero);
        store.setSelectedBgTracks(const [_t1]);
        store.setMusicEnabled(true);
        await Future<void>.delayed(Duration.zero);

        expect(service.currentTrackFile, _t1);
        expect(service.currentTrackTitle, 'Track One');
        expect(musicPlayer.currentAsset, _t1);
        expect(musicPlayer.state, AudioPlaybackState.playing);

        // Disable music, clear all tracks, then re-enable -> must stay stopped & null
        store.setMusicEnabled(false);
        await Future<void>.delayed(Duration.zero);
        store.setSelectedBgTracks(const []);
        store.setMusicEnabled(true);
        await Future<void>.delayed(Duration.zero);

        expect(service.currentTrackFile, isNull);
        expect(service.currentTrackTitle, isNull);
        expect(musicPlayer.state, AudioPlaybackState.stopped);
      },
    );

    test(
      'advances and wraps in canonical bgTracks order even when selectedBgTracks is unsorted',
      () async {
        const t3 = 'audio/bg4.mp3';
        const fourTrackConfig = AudioConfig(
          bgTracks: [
            AudioTrack(file: _t0, title: 'Zero'),
            AudioTrack(file: _t1, title: 'One'),
            AudioTrack(file: _t2, title: 'Two'),
            AudioTrack(file: t3, title: 'Three'),
          ],
        );

        // Unsorted selection: [t3, _t2, _t0]
        final store = FullAudioSettingsStore(
          selectedBgTracks: const [t3, _t2, _t0],
        );
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: fourTrackConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();
        final musicPlayer = backend.musicPlayer!;

        // Preview _t1 -> canonical next selected track after _t1 is _t2 (not t3!)
        await service.playTrack(_t1);
        musicPlayer.emitComplete();
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackFile, _t2);

        // Preview t3 -> deselect t3 -> canonical wrap from t3 goes to _t0 (not _t2!)
        store.setSelectedBgTracks(const [_t2, _t0]);
        await service.playTrack(t3);
        musicPlayer.emitComplete();
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackFile, _t0);
      },
    );

    test(
      'volume updates occurring mid-init are not lost on in-flight SFX or music players',
      () async {
        final store = FullAudioSettingsStore(
          sfxVolume: 0.2,
          musicVolume: 0.3,
          selectedBgTracks: const [_t0],
        );
        final backend = FakeAudioBackend();
        final assetGate = Completer<void>();
        final musicGate = Completer<void>();
        backend.setSfxAssetSourceGate = assetGate;
        backend.createMusicPlayerGate = musicGate;

        const singleSfxConfig = AudioConfig(
          sfxCatalog: {'dot': SfxSpec(primaryAsset: 'audio/v2/dot.wav')},
          bgTracks: [AudioTrack(file: _t0, title: 'Track Zero')],
        );

        final service = AudioService(
          settings: store,
          config: singleSfxConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        final initFuture = service.init();
        await Future<void>.delayed(Duration.zero);

        // Change SFX volume while setAssetSource is still awaiting
        store.setSfxVolume(0.85);
        assetGate.complete();
        await Future<void>.delayed(Duration.zero);

        // Change music volume while createMusicPlayer is awaiting
        store.setMusicVolume(0.95);
        musicGate.complete();
        await initFuture;

        expect(backend.createdSfxPlayers.single.volume, 0.85);
        expect(backend.musicPlayer!.volume, 0.95);
      },
    );

    test(
      'simultaneous musicEnabled false->true and playlist addition starts playback without interrupting active music',
      () async {
        final store = FullAudioSettingsStore(
          musicEnabled: false,
          selectedBgTracks: const [_t0],
        );
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();
        final musicPlayer = backend.musicPlayer!;
        expect(musicPlayer.state, AudioPlaybackState.stopped);
        expect(service.currentTrackFile, _t0);
        expect(service.currentTrackTitle, isNull);

        // Flip musicEnabled false -> true AND add _t1 in one notification.
        store.update(musicEnabled: true, selectedBgTracks: const [_t0, _t1]);
        await Future<void>.delayed(Duration.zero);

        expect(service.currentTrackFile, _t0);
        expect(service.currentTrackTitle, 'Track Zero');
        expect(musicPlayer.currentAsset, _t0);
        expect(musicPlayer.state, AudioPlaybackState.playing);

        // Adding another track while already playing must NOT restart _t0.
        final playCountBefore = musicPlayer.playedAssets.length;
        store.setSelectedBgTracks(const [_t0, _t1, _t2]);
        await Future<void>.delayed(Duration.zero);
        expect(musicPlayer.playedAssets.length, playCountBefore);
        expect(musicPlayer.state, AudioPlaybackState.playing);

        // Simultaneous enable + playlist edit while ad is active defers playback.
        store.setMusicEnabled(false);
        await Future<void>.delayed(Duration.zero);
        expect(musicPlayer.state, AudioPlaybackState.stopped);

        service.setAdActive(true);
        store.update(musicEnabled: true, selectedBgTracks: const [_t0, _t2]);
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackTitle, 'Track Zero');
        expect(musicPlayer.state, AudioPlaybackState.stopped);

        service.setAdActive(false);
        await Future<void>.delayed(Duration.zero);
        expect(musicPlayer.currentAsset, _t0);
        expect(musicPlayer.state, AudioPlaybackState.playing);
      },
    );

    test(
      'volume updates arriving during final mid-init setVolume are applied after player registration',
      () async {
        final store = FullAudioSettingsStore(
          sfxVolume: 0.2,
          musicVolume: 0.3,
          selectedBgTracks: const [_t0],
        );
        final backend = FakeAudioBackend();
        final sfxVolGate1 = Completer<void>();
        final musicVolGate1 = Completer<void>();
        backend.setSfxVolumeGate = sfxVolGate1;
        backend.setMusicVolumeGate = musicVolGate1;

        const singleSfxConfig = AudioConfig(
          sfxCatalog: {'dot': SfxSpec(primaryAsset: 'audio/v2/dot.wav')},
          bgTracks: [AudioTrack(file: _t0, title: 'Track Zero')],
        );

        final service = AudioService(
          settings: store,
          config: singleSfxConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        final initFuture = service.init();
        await Future<void>.delayed(Duration.zero);

        // First SFX setVolume(0.2) is suspended at sfxVolGate1.
        final sfxPlayer = backend.createdSfxPlayers.single;
        expect(sfxPlayer.volume, 0.2);

        // Trigger a volume update during initial setVolume and gate the follow-up setVolume too.
        store.setSfxVolume(0.6);
        final sfxVolGate2 = Completer<void>();
        sfxPlayer.setVolumeGate = sfxVolGate2;
        sfxVolGate1.complete();
        await Future<void>.delayed(Duration.zero);

        // Now SFX follow-up setVolume(0.6) is suspended; mutate volume AGAIN before it completes!
        expect(sfxPlayer.volume, 0.6);
        sfxPlayer.setVolumeGate = null;
        store.setSfxVolume(0.85);
        sfxVolGate2.complete();
        await Future<void>.delayed(Duration.zero);

        // First music setVolume(0.3) is now suspended at musicVolGate1.
        final musicPlayer = backend.musicPlayer!;
        expect(musicPlayer.volume, 0.3);

        // Trigger a music volume update during initial setVolume and gate the follow-up setVolume too.
        store.setMusicVolume(0.7);
        final musicVolGate2 = Completer<void>();
        musicPlayer.setVolumeGate = musicVolGate2;
        musicVolGate1.complete();
        await Future<void>.delayed(Duration.zero);

        // Mutate music volume AGAIN while follow-up setVolume(0.7) is suspended!
        expect(musicPlayer.volume, 0.7);
        musicPlayer.setVolumeGate = null;
        store.setMusicVolume(0.95);
        musicVolGate2.complete();

        await initFuture;
        expect(sfxPlayer.volume, 0.85);
        expect(musicPlayer.volume, 0.95);
      },
    );

    test(
      'non-resumed cold start does not start music when settings fire during mid-init follow-up setVolume',
      () async {
        final binding = TestWidgetsFlutterBinding.instance;
        binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        addTearDown(() {
          if (binding.lifecycleState == AppLifecycleState.paused) {
            binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          }
          if (binding.lifecycleState == AppLifecycleState.hidden) {
            binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          }
          if (binding.lifecycleState != AppLifecycleState.resumed) {
            binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          }
        });

        final store = FullAudioSettingsStore(
          musicEnabled: true,
          musicVolume: 0.3,
          selectedBgTracks: const [_t0],
        );
        final backend = FakeAudioBackend();
        final musicVolGate1 = Completer<void>();
        backend.setMusicVolumeGate = musicVolGate1;

        const musicOnlyConfig = AudioConfig(
          bgTracks: [AudioTrack(file: _t0, title: 'Track Zero')],
        );

        final service = AudioService(
          settings: store,
          config: musicOnlyConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        final initFuture = service.init();
        await Future<void>.delayed(Duration.zero);

        final musicPlayer = backend.musicPlayer!;
        // Trigger a volume update during initial setVolume and gate follow-up setVolume.
        store.setMusicVolume(0.7);
        final musicVolGate2 = Completer<void>();
        musicPlayer.setVolumeGate = musicVolGate2;
        musicVolGate1.complete();
        await Future<void>.delayed(Duration.zero);

        // Unrelated settings update arrives while follow-up setVolume is suspended
        // on a paused cold start: music MUST NOT start playing!
        musicPlayer.setVolumeGate = null;
        store.setSfxVolume(0.5);
        await Future<void>.delayed(Duration.zero);
        expect(musicPlayer.state, AudioPlaybackState.stopped);
        expect(musicPlayer.playedAssets, isEmpty);

        musicVolGate2.complete();
        await initFuture;

        expect(service.isInitialized, isTrue);
        expect(service.isAppActive, isFalse);
        expect(musicPlayer.state, AudioPlaybackState.stopped);
        expect(musicPlayer.playedAssets, isEmpty);
        expect(musicPlayer.volume, 0.7);

        // Once app resumes via Flutter's valid lifecycle transitions, music starts cleanly.
        binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await Future<void>.delayed(Duration.zero);
        expect(service.isAppActive, isTrue);
        expect(musicPlayer.state, AudioPlaybackState.playing);
        expect(musicPlayer.playedAssets, [_t0]);
      },
    );

    test(
      'dispose during post-registration follow-up setVolume never double-disposes SFX or music players',
      () async {
        // 1. Dispose during SFX post-registration follow-up setVolume.
        final sfxStore = FullAudioSettingsStore(sfxVolume: 0.2);
        final sfxBackend = FakeAudioBackend();
        final sfxVolGate1 = Completer<void>();
        sfxBackend.setSfxVolumeGate = sfxVolGate1;

        const singleSfxConfig = AudioConfig(
          sfxCatalog: {'dot': SfxSpec(primaryAsset: 'audio/v2/dot.wav')},
          bgTracks: [AudioTrack(file: _t0, title: 'Track Zero')],
        );

        final sfxService = AudioService(
          settings: sfxStore,
          config: singleSfxConfig,
          backend: sfxBackend,
        );
        addTearDown(sfxStore.dispose);

        final sfxInitFuture = sfxService.init();
        await Future<void>.delayed(Duration.zero);
        final sfxPlayer = sfxBackend.createdSfxPlayers.single;

        sfxStore.setSfxVolume(0.6);
        final sfxVolGate2 = Completer<void>();
        sfxPlayer.setVolumeGate = sfxVolGate2;
        sfxVolGate1.complete();
        await Future<void>.delayed(Duration.zero);

        // Dispose while suspended in post-registration follow-up setVolume.
        sfxService.dispose();
        sfxVolGate2.complete();
        await sfxInitFuture;
        await Future<void>.delayed(Duration.zero);

        expect(sfxService.isInitialized, isFalse);
        expect(sfxPlayer.disposeCount, 1);
        expect(sfxPlayer.hasCompleteListener, isFalse);
        expect(sfxBackend.createdMusicPlayers, isEmpty);

        // 2. Dispose during music post-registration follow-up setVolume.
        final musicStore = FullAudioSettingsStore(
          musicVolume: 0.3,
          selectedBgTracks: const [_t0],
        );
        final musicBackend = FakeAudioBackend();
        final musicVolGate1 = Completer<void>();
        musicBackend.setMusicVolumeGate = musicVolGate1;

        final musicService = AudioService(
          settings: musicStore,
          config: const AudioConfig(
            bgTracks: [AudioTrack(file: _t0, title: 'Track Zero')],
          ),
          backend: musicBackend,
        );
        addTearDown(musicStore.dispose);

        final musicInitFuture = musicService.init();
        await Future<void>.delayed(Duration.zero);
        final musicPlayer = musicBackend.musicPlayer!;

        musicStore.setMusicVolume(0.8);
        final musicVolGate2 = Completer<void>();
        musicPlayer.setVolumeGate = musicVolGate2;
        musicVolGate1.complete();
        await Future<void>.delayed(Duration.zero);

        musicService.dispose();
        musicVolGate2.complete();
        await musicInitFuture;
        await Future<void>.delayed(Duration.zero);

        expect(musicService.isInitialized, isFalse);
        expect(musicPlayer.disposeCount, 1);
        expect(musicPlayer.hasCompleteListener, isFalse);
      },
    );

    test(
      'simultaneous musicEnabled false->true with current-track deselection or empty playlist reconciles cleanly',
      () async {
        final store = FullAudioSettingsStore(
          musicEnabled: false,
          selectedBgTracks: const [_t0, _t1],
        );
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();
        final musicPlayer = backend.musicPlayer!;
        expect(service.currentTrackFile, _t0);
        expect(musicPlayer.state, AudioPlaybackState.stopped);

        // Enable music AND deselect _t0 in one notification -> advances to _t1 and plays it.
        store.update(musicEnabled: true, selectedBgTracks: const [_t1]);
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackFile, _t1);
        expect(service.currentTrackTitle, 'Track One');
        expect(musicPlayer.currentAsset, _t1);
        expect(musicPlayer.state, AudioPlaybackState.playing);

        // Disable, then simultaneously enable AND empty selectedBgTracks -> stays stopped & null.
        store.setMusicEnabled(false);
        await Future<void>.delayed(Duration.zero);
        expect(musicPlayer.state, AudioPlaybackState.stopped);

        store.update(musicEnabled: true, selectedBgTracks: const []);
        await Future<void>.delayed(Duration.zero);
        expect(service.currentTrackFile, isNull);
        expect(service.currentTrackTitle, isNull);
        expect(musicPlayer.state, AudioPlaybackState.stopped);
      },
    );

    test(
      'celebrationVolume updates mid-init and dynamic channel volume updates stay isolated per channel',
      () async {
        final store = FullAudioSettingsStore(
          sfxVolume: 0.4,
          celebrationVolume: 0.2,
        );
        final backend = FakeAudioBackend();
        final volGate = Completer<void>();
        backend.setSfxVolumeGate = volGate;

        const twoChannelConfig = AudioConfig(
          sfxCatalog: {
            'win': SfxSpec(
              primaryAsset: 'audio/v2/win.wav',
              channel: SfxChannel.celebration,
            ),
            'dot': SfxSpec(
              primaryAsset: 'audio/v2/dot.wav',
              channel: SfxChannel.sfx,
            ),
          },
        );

        final service = AudioService(
          settings: store,
          config: twoChannelConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        final initFuture = service.init();
        await Future<void>.delayed(Duration.zero);

        final winPlayer = backend.createdSfxPlayers.single;
        expect(winPlayer.volume, 0.2);

        // Mutate celebrationVolume while winPlayer's initial setVolume is suspended.
        store.setCelebrationVolume(0.9);
        backend.setSfxVolumeGate = null;
        volGate.complete();
        await initFuture;

        final dotPlayer = backend.sfxPlayersForAsset('audio/v2/dot.wav').single;
        expect(winPlayer.volume, 0.9);
        expect(dotPlayer.volume, 0.4);

        // Updating only sfxVolume must not spuriously call setVolume on celebration player.
        final winCallsBefore = winPlayer.setVolumeCount;
        final dotCallsBefore = dotPlayer.setVolumeCount;
        store.setSfxVolume(0.7);
        expect(dotPlayer.volume, 0.7);
        expect(dotPlayer.setVolumeCount, dotCallsBefore + 1);
        expect(winPlayer.setVolumeCount, winCallsBefore);

        // Updating only celebrationVolume must not spuriously call setVolume on SFX player.
        final dotCallsBefore2 = dotPlayer.setVolumeCount;
        store.setCelebrationVolume(0.5);
        expect(winPlayer.volume, 0.5);
        expect(winPlayer.setVolumeCount, winCallsBefore + 1);
        expect(dotPlayer.setVolumeCount, dotCallsBefore2);
      },
    );

    test(
      'generation-guarded resume prevents stale startBackgroundMusic from clobbering stopBackgroundMusic',
      () async {
        final store = FullAudioSettingsStore(selectedBgTracks: const [_t0]);
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();
        final musicPlayer = backend.musicPlayer!;
        await service.pauseBackgroundMusic();
        expect(musicPlayer.state, AudioPlaybackState.paused);

        final resumeGate = Completer<void>();
        musicPlayer.resumeGate = resumeGate;
        final resumeFuture = service.startBackgroundMusic();
        await Future<void>.delayed(Duration.zero);

        // Stop music while resume() is suspended
        await service.stopBackgroundMusic();
        expect(service.currentTrackTitle, isNull);

        // Unblock stale resume() -> must NOT repopulate currentTrackTitle
        resumeGate.complete();
        await resumeFuture;
        expect(service.currentTrackTitle, isNull);
      },
    );

    test(
      'setMusicPaused pauses BGM without blocking SFX or haptics, ignores auto-resume events, and resumes on clear',
      () async {
        final store = FullAudioSettingsStore(selectedBgTracks: const [_t0]);
        final backend = FakeAudioBackend();
        final service = AudioService(
          settings: store,
          config: _sampleConfig,
          backend: backend,
        );
        addTearDown(() {
          service.dispose();
          store.dispose();
        });

        await service.init();
        final musicPlayer = backend.musicPlayer!;
        expect(musicPlayer.state, AudioPlaybackState.playing);
        expect(service.isMusicPaused, isFalse);

        // Pausing music holds BGM paused while keeping SFX/haptics available.
        service.setMusicPaused(true);
        await Future<void>.delayed(Duration.zero);
        expect(service.isMusicPaused, isTrue);
        expect(service.canPlayAudio, isTrue);
        expect(musicPlayer.state, AudioPlaybackState.paused);

        final dotPlayer = backend.sfxPlayersForAsset('audio/v2/dot.wav').single;
        service.playSfx('dot');
        await service.hapticLight();
        expect(dotPlayer.resumeCount, 1);
        expect(backend.hapticCalls, ['light']);

        // Settings updates, lifecycle resume, and ad dismissal must NOT unpause BGM.
        store.setMusicVolume(0.6);
        store.setSelectedBgTracks(const [_t0, _t1]);
        service.handleLifecycleChange(AppLifecycleState.paused);
        service.handleLifecycleChange(AppLifecycleState.resumed);
        service.setAdActive(true);
        service.setAdActive(false);
        await Future<void>.delayed(Duration.zero);
        expect(musicPlayer.state, AudioPlaybackState.paused);

        // Unpausing resumes BGM when musicEnabled && canPlayAudio.
        service.setMusicPaused(false);
        await Future<void>.delayed(Duration.zero);
        expect(service.isMusicPaused, isFalse);
        expect(musicPlayer.state, AudioPlaybackState.playing);

        // If ad is active when music is unpaused, BGM waits until ad ends.
        service.setMusicPaused(true);
        service.setAdActive(true);
        service.setMusicPaused(false);
        await Future<void>.delayed(Duration.zero);
        expect(musicPlayer.state, AudioPlaybackState.paused);

        service.setAdActive(false);
        await Future<void>.delayed(Duration.zero);
        expect(musicPlayer.state, AudioPlaybackState.playing);

        // If musicEnabled is false when music is unpaused, BGM stays stopped.
        service.setMusicPaused(true);
        store.setMusicEnabled(false);
        service.setMusicPaused(false);
        await Future<void>.delayed(Duration.zero);
        expect(musicPlayer.state, AudioPlaybackState.stopped);
      },
    );
  });

  group(
    'AudioPlayersBackend & FlutterHapticsBackend (MethodChannel adapters)',
    () {
      const globalChannel = MethodChannel('xyz.luan/audioplayers.global');
      const playerChannel = MethodChannel('xyz.luan/audioplayers');
      final recordedGlobalMethods = <String>[];
      final recordedPlayerMethods = <String>[];
      final recordedHaptics = <Object?>[];

      setUp(() {
        recordedGlobalMethods.clear();
        recordedPlayerMethods.clear();
        recordedHaptics.clear();

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(globalChannel, (call) async {
              recordedGlobalMethods.add(call.method);
              return 1;
            });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(playerChannel, (call) async {
              recordedPlayerMethods.add(call.method);
              return 1;
            });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'HapticFeedback.vibrate') {
                recordedHaptics.add(call.arguments);
              }
              return null;
            });
      });

      tearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(globalChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(playerChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      test(
        'routes haptics through SystemChannels.platform and configures global/player channels lazily',
        () async {
          final backend = AudioPlayersBackend();
          expect(recordedGlobalMethods, isEmpty);
          expect(recordedPlayerMethods, isEmpty);

          await backend.lightImpact();
          await backend.mediumImpact();
          await backend.heavyImpact();
          await backend.selectionClick();
          expect(recordedHaptics, [
            'HapticFeedbackType.lightImpact',
            'HapticFeedbackType.mediumImpact',
            'HapticFeedbackType.heavyImpact',
            'HapticFeedbackType.selectionClick',
          ]);

          await backend.configureGlobalAudioContext();
          expect(recordedGlobalMethods, contains('setAudioContext'));

          final sfx = await backend.createSfxPlayer();
          await sfx.setVolume(0.7);
          await sfx.resume();
          await sfx.pause();
          await sfx.dispose();

          final music = await backend.createMusicPlayer();
          expect(music.state, AudioPlaybackState.stopped);
          await music.setVolume(0.5);
          await music.resume();
          expect(music.state, AudioPlaybackState.playing);
          await music.pause();
          expect(music.state, AudioPlaybackState.paused);
          await music.stop();
          expect(music.state, AudioPlaybackState.stopped);
          await music.dispose();

          expect(
            recordedPlayerMethods,
            containsAll([
              'create',
              'setReleaseMode',
              'setAudioContext',
              'setVolume',
              'resume',
              'pause',
              'stop',
              'dispose',
            ]),
          );
        },
      );
    },
  );
}
