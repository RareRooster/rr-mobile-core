import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rr_mobile_core/rr_mobile_core.dart';

void main() {
  group('GridDirection', () {
    test('has expected row and column deltas', () {
      expect((GridDirection.up.dRow, GridDirection.up.dCol), (-1, 0));
      expect((GridDirection.right.dRow, GridDirection.right.dCol), (0, 1));
      expect((GridDirection.down.dRow, GridDirection.down.dCol), (1, 0));
      expect((GridDirection.left.dRow, GridDirection.left.dCol), (0, -1));
    });

    test('opposite, turnLeft, and turnRight satisfy rotation identities', () {
      for (final dir in GridDirection.values) {
        expect(dir.opposite.opposite, dir);
        expect(dir.turnLeft.turnRight, dir);
        expect(dir.turnRight.turnLeft, dir);
        expect(dir.turnRight.turnRight, dir.opposite);
        expect(dir.turnLeft.turnLeft, dir.opposite);
        expect(dir.turnRight.turnRight.turnRight.turnRight, dir);
      }
      expect(GridDirection.up.turnRight, GridDirection.right);
      expect(GridDirection.up.turnLeft, GridDirection.left);
    });
  });

  group('GridCoord', () {
    test('supports value equality, hashCode, and toString', () {
      const a = GridCoord(2, 4);
      const b = GridCoord(2, 4);
      const c = GridCoord(4, 2);

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
      expect(a.toString(), 'GridCoord(2, 4)');
    });

    test('neighbours returns all 8 surrounding cells', () {
      const center = GridCoord(3, 5);
      expect(center.neighbours, const [
        GridCoord(2, 4),
        GridCoord(2, 5),
        GridCoord(2, 6),
        GridCoord(3, 4),
        GridCoord(3, 6),
        GridCoord(4, 4),
        GridCoord(4, 5),
        GridCoord(4, 6),
      ]);
    });

    test('orthogonalNeighbours returns the 4 cardinal neighbours', () {
      const center = GridCoord(3, 5);
      expect(center.orthogonalNeighbours, const [
        GridCoord(2, 5),
        GridCoord(3, 6),
        GridCoord(4, 5),
        GridCoord(3, 4),
      ]);
    });

    test('step translates by direction and step count', () {
      const origin = GridCoord(2, 3);
      expect(origin.step(GridDirection.up), const GridCoord(1, 3));
      expect(origin.step(GridDirection.right, 3), const GridCoord(2, 6));
      expect(origin.step(GridDirection.down, 0), origin);
      expect(origin.step(GridDirection.left, -2), const GridCoord(2, 5));
    });

    test('isInBounds handles rectangular grids and boundaries', () {
      expect(const GridCoord(0, 0).isInBounds(3, 5), isTrue);
      expect(const GridCoord(2, 4).isInBounds(3, 5), isTrue);
      expect(const GridCoord(-1, 0).isInBounds(3, 5), isFalse);
      expect(const GridCoord(0, -1).isInBounds(3, 5), isFalse);
      expect(const GridCoord(3, 4).isInBounds(3, 5), isFalse);
      expect(const GridCoord(2, 5).isInBounds(3, 5), isFalse);
      expect(const GridCoord(0, 0).isInBounds(0, 0), isFalse);
    });
  });

  group('GridGeometry', () {
    test('enforces positive dimensions and finite positive cellSize', () {
      expect(
        () => GridGeometry(rows: 0, cols: 4, cellSize: 32),
        throwsAssertionError,
      );
      expect(
        () => GridGeometry(rows: 4, cols: 0, cellSize: 32),
        throwsAssertionError,
      );
      expect(
        () => GridGeometry(rows: 4, cols: 4, cellSize: 0),
        throwsAssertionError,
      );
      expect(
        () => GridGeometry(rows: 4, cols: 4, cellSize: -10),
        throwsAssertionError,
      );
      expect(
        () => GridGeometry(rows: 4, cols: 4, cellSize: double.infinity),
        throwsAssertionError,
      );
      expect(
        () => GridGeometry(rows: 4, cols: 4, cellSize: double.nan),
        throwsAssertionError,
      );
    });

    test('computes dimensions, isInBounds, cellToRect, and equality', () {
      const geom = GridGeometry(rows: 3, cols: 5, cellSize: 40.0);
      expect(geom.width, 200.0);
      expect(geom.height, 120.0);
      expect(geom.size, const Size(200.0, 120.0));
      expect(geom.isInBounds(const GridCoord(2, 4)), isTrue);
      expect(geom.isInBounds(const GridCoord(3, 4)), isFalse);
      expect(geom.isInBounds(const GridCoord(2, 5)), isFalse);

      expect(
        geom.cellToRect(const GridCoord(1, 3)),
        const Rect.fromLTWH(120.0, 40.0, 40.0, 40.0),
      );

      const same = GridGeometry(rows: 3, cols: 5, cellSize: 40.0);
      const diff = GridGeometry(rows: 5, cols: 3, cellSize: 40.0);
      expect(geom, equals(same));
      expect(geom.hashCode, equals(same.hashCode));
      expect(geom, isNot(equals(diff)));
    });

    test('offsetToCell without edgeBuffer uses half-open board bounds', () {
      const geom = GridGeometry(rows: 3, cols: 5, cellSize: 40.0);

      expect(geom.offsetToCell(Offset.zero), const GridCoord(0, 0));
      expect(
        geom.offsetToCell(const Offset(39.99, 39.99)),
        const GridCoord(0, 0),
      );
      expect(
        geom.offsetToCell(const Offset(40.0, 40.0)),
        const GridCoord(1, 1),
      );
      expect(
        geom.offsetToCell(const Offset(199.999999999999, 119.999999999999)),
        const GridCoord(2, 4),
      );

      // Exact outer boundary and negatives return null when edgeBuffer == 0
      expect(geom.offsetToCell(const Offset(200.0, 10.0)), isNull);
      expect(geom.offsetToCell(const Offset(10.0, 120.0)), isNull);
      expect(geom.offsetToCell(const Offset(-0.01, 10.0)), isNull);
      expect(geom.offsetToCell(const Offset(10.0, -0.01)), isNull);
    });

    test(
      'offsetToCell with edgeBuffer clamps near-edge offsets to border cells',
      () {
        const geom = GridGeometry(rows: 3, cols: 5, cellSize: 40.0);

        expect(
          geom.offsetToCell(const Offset(-40.0, -40.0), edgeBuffer: 40.0),
          const GridCoord(0, 0),
        );
        expect(
          geom.offsetToCell(const Offset(200.0, 120.0), edgeBuffer: 40.0),
          const GridCoord(2, 4),
        );
        expect(
          geom.offsetToCell(const Offset(240.0, 160.0), edgeBuffer: 40.0),
          const GridCoord(2, 4),
        );
        expect(
          geom.offsetToCell(const Offset(-40.01, 10.0), edgeBuffer: 40.0),
          isNull,
        );
        expect(
          geom.offsetToCell(const Offset(240.01, 10.0), edgeBuffer: 40.0),
          isNull,
        );
        expect(
          geom.offsetToCell(const Offset(10.0, 160.01), edgeBuffer: 40.0),
          isNull,
        );
      },
    );

    test('offsetToCell rejects non-finite offsets and invalid edgeBuffer', () {
      const geom = GridGeometry(rows: 3, cols: 5, cellSize: 40.0);

      expect(geom.offsetToCell(const Offset(double.nan, 10)), isNull);
      expect(geom.offsetToCell(const Offset(10, double.infinity)), isNull);
      expect(
        geom.offsetToCell(const Offset(double.negativeInfinity, 10)),
        isNull,
      );
      expect(
        () => geom.offsetToCell(const Offset(10, 10), edgeBuffer: -1.0),
        throwsArgumentError,
      );
      expect(
        () => geom.offsetToCell(
          const Offset(10, 10),
          edgeBuffer: double.infinity,
        ),
        throwsArgumentError,
      );
    });
  });

  group('LineInterpolator', () {
    test('interpolating identical start and end returns single cell', () {
      expect(
        LineInterpolator.interpolate(
          const GridCoord(2, 3),
          const GridCoord(2, 3),
        ),
        const [GridCoord(2, 3)],
      );
    });

    test('interpolates horizontal and vertical lines in both directions', () {
      expect(
        LineInterpolator.interpolate(
          const GridCoord(1, 0),
          const GridCoord(1, 4),
        ),
        const [
          GridCoord(1, 0),
          GridCoord(1, 1),
          GridCoord(1, 2),
          GridCoord(1, 3),
          GridCoord(1, 4),
        ],
      );

      expect(
        LineInterpolator.interpolate(
          const GridCoord(1, 4),
          const GridCoord(1, 0),
        ),
        const [
          GridCoord(1, 4),
          GridCoord(1, 3),
          GridCoord(1, 2),
          GridCoord(1, 1),
          GridCoord(1, 0),
        ],
      );

      expect(
        LineInterpolator.interpolate(
          const GridCoord(0, 3),
          const GridCoord(3, 3),
        ),
        const [
          GridCoord(0, 3),
          GridCoord(1, 3),
          GridCoord(2, 3),
          GridCoord(3, 3),
        ],
      );

      expect(
        LineInterpolator.interpolate(
          const GridCoord(3, 3),
          const GridCoord(0, 3),
        ),
        const [
          GridCoord(3, 3),
          GridCoord(2, 3),
          GridCoord(1, 3),
          GridCoord(0, 3),
        ],
      );
    });

    test('interpolates diagonals and arbitrary slopes without gaps', () {
      expect(
        LineInterpolator.interpolate(
          const GridCoord(0, 0),
          const GridCoord(3, 3),
        ),
        const [
          GridCoord(0, 0),
          GridCoord(1, 1),
          GridCoord(2, 2),
          GridCoord(3, 3),
        ],
      );

      final shallow = LineInterpolator.interpolate(
        const GridCoord(0, 0),
        const GridCoord(2, 6),
      );
      expect(shallow.first, const GridCoord(0, 0));
      expect(shallow.last, const GridCoord(2, 6));
      for (int i = 0; i < shallow.length - 1; i++) {
        final dr = (shallow[i + 1].row - shallow[i].row).abs();
        final dc = (shallow[i + 1].col - shallow[i].col).abs();
        expect(max(dr, dc), 1);
      }

      final steepNegative = LineInterpolator.interpolate(
        const GridCoord(5, 2),
        const GridCoord(-1, 0),
      );
      expect(steepNegative.first, const GridCoord(5, 2));
      expect(steepNegative.last, const GridCoord(-1, 0));
      for (int i = 0; i < steepNegative.length - 1; i++) {
        final dr = (steepNegative[i + 1].row - steepNegative[i].row).abs();
        final dc = (steepNegative[i + 1].col - steepNegative[i].col).abs();
        expect(max(dr, dc), 1);
      }
    });
  });
}
