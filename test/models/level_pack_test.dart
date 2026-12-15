import 'package:flutter_test/flutter_test.dart';
import 'package:rr_mobile_core/rr_mobile_core.dart';

void main() {
  group('LevelPack', () {
    const pack = LevelPack(
      id: 'vol_1',
      title: 'Volume 1',
      subtitle: '100 Puzzles',
      type: PackType.pro,
      startIndex: 50,
      count: 100,
      badgeText: 'PRO',
    );

    test('computes endIndex, containsIndex, and index conversions', () {
      expect(pack.endIndex, 149);
      expect(pack.containsIndex(49), isFalse);
      expect(pack.containsIndex(50), isTrue);
      expect(pack.containsIndex(99), isTrue);
      expect(pack.containsIndex(149), isTrue);
      expect(pack.containsIndex(150), isFalse);

      expect(pack.levelNumberFor(50), 1);
      expect(pack.levelNumberFor(149), 100);
      expect(pack.globalIndexFor(1), 50);
      expect(pack.globalIndexFor(100), 149);
    });

    test(
      'computes completion metrics ignoring indices outside pack bounds',
      () {
        const smallPack = LevelPack(
          id: 'small',
          title: 'Small',
          subtitle: '5 Levels',
          type: PackType.free,
          startIndex: 10,
          count: 5,
        );

        final partial = {0, 9, 10, 12, 15, 99};
        expect(smallPack.completedCount(partial), 2);
        expect(smallPack.completionRate(partial), closeTo(0.4, 1e-9));
        expect(smallPack.isFullyCompleted(partial), isFalse);
        expect(smallPack.firstUncompletedIndex(partial), 11);

        final full = {10, 11, 12, 13, 14};
        expect(smallPack.completedCount(full), 5);
        expect(smallPack.completionRate(full), 1.0);
        expect(smallPack.isFullyCompleted(full), isTrue);
        expect(smallPack.firstUncompletedIndex(full), isNull);
      },
    );

    test(
      'count == 0 teaser pack is never fully completed or containing indices',
      () {
        const teaser = LevelPack(
          id: 'season_teaser',
          title: 'Spring Season',
          subtitle: 'Coming soon',
          type: PackType.teaser,
          startIndex: 0,
          count: 0,
          badgeText: 'SOON',
        );

        expect(teaser.endIndex, -1);
        expect(teaser.containsIndex(0), isFalse);
        expect(teaser.completedCount({0, 1, 2}), 0);
        expect(teaser.completionRate({0, 1, 2}), 0.0);
        expect(teaser.isFullyCompleted({}), isFalse);
        expect(teaser.isFullyCompleted({0}), isFalse);
        expect(teaser.firstUncompletedIndex({}), isNull);
      },
    );

    test('isUnlocked enforces access rules for all PackType variants', () {
      LevelPack make(PackType type) => LevelPack(
        id: type.name,
        title: type.name,
        subtitle: '',
        type: type,
        startIndex: 0,
        count: type == PackType.teaser ? 0 : 10,
      );

      expect(make(PackType.free).isUnlocked(isPremium: false), isTrue);
      expect(make(PackType.free).isUnlocked(isPremium: true), isTrue);

      expect(
        make(PackType.seasonalActive).isUnlocked(isPremium: false),
        isTrue,
      );
      expect(make(PackType.seasonalActive).isUnlocked(isPremium: true), isTrue);

      expect(make(PackType.pro).isUnlocked(isPremium: false), isFalse);
      expect(make(PackType.pro).isUnlocked(isPremium: true), isTrue);

      expect(
        make(PackType.seasonalArchive).isUnlocked(isPremium: false),
        isFalse,
      );
      expect(
        make(PackType.seasonalArchive).isUnlocked(isPremium: true),
        isTrue,
      );

      expect(make(PackType.teaser).isUnlocked(isPremium: false), isFalse);
      expect(make(PackType.teaser).isUnlocked(isPremium: true), isFalse);
    });

    test('supports value equality, hashCode, and constructor assertions', () {
      const same = LevelPack(
        id: 'vol_1',
        title: 'Volume 1',
        subtitle: '100 Puzzles',
        type: PackType.pro,
        startIndex: 50,
        count: 100,
        badgeText: 'PRO',
      );
      const differentBadge = LevelPack(
        id: 'vol_1',
        title: 'Volume 1',
        subtitle: '100 Puzzles',
        type: PackType.pro,
        startIndex: 50,
        count: 100,
        badgeText: 'NEW',
      );

      expect(pack, equals(same));
      expect(pack.hashCode, equals(same.hashCode));
      expect(pack, isNot(equals(differentBadge)));
      expect(pack.toString(), contains('vol_1'));

      expect(
        () => LevelPack(
          id: 'bad',
          title: 'Bad',
          subtitle: '',
          type: PackType.free,
          startIndex: -1,
          count: 10,
        ),
        throwsAssertionError,
      );
      expect(
        () => LevelPack(
          id: 'bad',
          title: 'Bad',
          subtitle: '',
          type: PackType.free,
          startIndex: 0,
          count: -1,
        ),
        throwsAssertionError,
      );
    });
  });
}
