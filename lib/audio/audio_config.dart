/// Audio volume/mute channel for sound effects.
enum SfxChannel {
  /// Standard gameplay/UI sound effects controlled by `soundEnabled` and
  /// `sfxVolume`.
  sfx,

  /// Celebration/win fanfare controlled independently by
  /// `celebrationSoundEnabled` and `celebrationVolume`.
  celebration,
}

/// Configuration for a single logical sound effect entry.
class SfxSpec {
  /// Primary asset path attempted first during [AudioService.init].
  final String primaryAsset;

  /// Optional fallback asset path attempted only if [primaryAsset] fails to load.
  final String? fallbackAsset;

  /// Mute/volume channel governing this sound effect.
  final SfxChannel channel;

  const SfxSpec({
    required this.primaryAsset,
    this.fallbackAsset,
    this.channel = SfxChannel.sfx,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SfxSpec &&
          primaryAsset == other.primaryAsset &&
          fallbackAsset == other.fallbackAsset &&
          channel == other.channel;

  @override
  int get hashCode => Object.hash(primaryAsset, fallbackAsset, channel);

  @override
  String toString() =>
      'SfxSpec(primaryAsset: $primaryAsset, fallbackAsset: $fallbackAsset, channel: $channel)';
}

/// Metadata for a single background music track.
class AudioTrack {
  /// Asset path passed to the audio player (e.g. `'audio/bg1.mp3'`).
  final String file;

  /// Human-readable display title (e.g. `'Ambient Horizon'`).
  final String title;

  const AudioTrack({required this.file, required this.title});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AudioTrack && file == other.file && title == other.title;

  @override
  int get hashCode => Object.hash(file, title);

  @override
  String toString() => 'AudioTrack(file: $file, title: $title)';
}

/// Game-specific sound effect and background music catalog for [AudioService].
class AudioConfig {
  /// Map from logical SFX ID (e.g. `'tap'`, `'level_complete'`) to its
  /// [SfxSpec].
  final Map<String, SfxSpec> sfxCatalog;

  /// Ordered catalog of background music tracks (defines canonical playlist
  /// wrapping order).
  final List<AudioTrack> bgTracks;

  const AudioConfig({this.sfxCatalog = const {}, this.bgTracks = const []});

  /// Canonical ordered list of background music asset paths.
  List<String> get canonicalTrackFiles => [
    for (final track in bgTracks) track.file,
  ];

  /// Resolves the display title for [file], or `null` if unknown.
  ///
  /// Prefers exact match, falling back to suffix match for prefixed asset paths.
  String? trackTitleForFile(String file) {
    if (file.isEmpty) return null;
    for (final track in bgTracks) {
      if (track.file == file) return track.title;
    }
    for (final track in bgTracks) {
      if (track.file.isNotEmpty && file.endsWith(track.file)) {
        return track.title;
      }
    }
    return null;
  }
}
