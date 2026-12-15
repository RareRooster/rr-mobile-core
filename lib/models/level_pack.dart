/// Categories of puzzle packs available in a game catalog.
enum PackType {
  /// Permanent free pack available to all players.
  free,

  /// Permanent premium pack unlocked by premium access.
  pro,

  /// Rotating active seasonal pack (available to all players while active).
  seasonalActive,

  /// Past seasonal pack archived behind premium access.
  seasonalArchive,

  /// Upcoming teaser pack (not yet playable).
  teaser,
}

/// Pure domain model describing a contiguous slice of levels in a game catalog.
///
/// Presentation metadata (icons, accent colors, localized fallback badges) lives
/// in each game's own presentation/registry layer.
class LevelPack {
  final String id;
  final String title;
  final String subtitle;
  final PackType type;
  final int startIndex;
  final int count;
  final String? badgeText;

  const LevelPack({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.type,
    required this.startIndex,
    required this.count,
    this.badgeText,
  }) : assert(startIndex >= 0, 'startIndex must be non-negative'),
       assert(count >= 0, 'count must be non-negative');

  /// Inclusive ending global level index of this pack.
  ///
  /// For empty/teaser packs with `count == 0`, this evaluates to `startIndex - 1`.
  int get endIndex => startIndex + count - 1;

  /// Whether [globalIndex] belongs to this pack.
  bool containsIndex(int globalIndex) =>
      count > 0 && globalIndex >= startIndex && globalIndex <= endIndex;

  /// Converts a 0-based global level index into a 1-based pack level number.
  int levelNumberFor(int globalIndex) => (globalIndex - startIndex) + 1;

  /// Converts a 1-based pack level number into a 0-based global level index.
  int globalIndexFor(int packLevelNumber) => startIndex + (packLevelNumber - 1);

  /// Counts how many levels in this pack appear in [completedIndices].
  int completedCount(Set<int> completedIndices) {
    if (count <= 0) return 0;
    int completed = 0;
    for (int i = startIndex; i <= endIndex; i++) {
      if (completedIndices.contains(i)) {
        completed++;
      }
    }
    return completed;
  }

  /// Calculates the completion ratio in the range `0.0..1.0`.
  double completionRate(Set<int> completedIndices) {
    if (count <= 0) return 0.0;
    return (completedCount(completedIndices) / count).clamp(0.0, 1.0);
  }

  /// Whether all levels in this pack have been completed.
  ///
  /// Returns `false` for empty/teaser packs (`count == 0`).
  bool isFullyCompleted(Set<int> completedIndices) =>
      count > 0 && completedCount(completedIndices) == count;

  /// Returns the first global level index in this pack absent from
  /// [completedIndices], or `null` if all levels are completed or `count == 0`.
  int? firstUncompletedIndex(Set<int> completedIndices) {
    if (count <= 0) return null;
    for (int i = startIndex; i <= endIndex; i++) {
      if (!completedIndices.contains(i)) {
        return i;
      }
    }
    return null;
  }

  /// Whether the player can play levels in this pack given [isPremium].
  bool isUnlocked({required bool isPremium}) => switch (type) {
    PackType.free || PackType.seasonalActive => true,
    PackType.pro || PackType.seasonalArchive => isPremium,
    PackType.teaser => false,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LevelPack &&
          id == other.id &&
          title == other.title &&
          subtitle == other.subtitle &&
          type == other.type &&
          startIndex == other.startIndex &&
          count == other.count &&
          badgeText == other.badgeText;

  @override
  int get hashCode =>
      Object.hash(id, title, subtitle, type, startIndex, count, badgeText);

  @override
  String toString() =>
      'LevelPack(id: $id, type: $type, startIndex: $startIndex, count: $count)';
}
