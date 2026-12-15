import 'grid_direction.dart';

/// Immutable zero-based `(row, col)` coordinate on a 2D grid.
class GridCoord {
  /// Zero-based row index (top-to-bottom).
  final int row;

  /// Zero-based column index (left-to-right).
  final int col;

  const GridCoord(this.row, this.col);

  /// All 8 surrounding cells (orthogonal and diagonal) in row-major order.
  List<GridCoord> get neighbours => [
    GridCoord(row - 1, col - 1),
    GridCoord(row - 1, col),
    GridCoord(row - 1, col + 1),
    GridCoord(row, col - 1),
    GridCoord(row, col + 1),
    GridCoord(row + 1, col - 1),
    GridCoord(row + 1, col),
    GridCoord(row + 1, col + 1),
  ];

  /// The 4 orthogonally adjacent cells (`up`, `right`, `down`, `left`).
  List<GridCoord> get orthogonalNeighbours => [
    for (final dir in GridDirection.values) step(dir),
  ];

  /// Whether this coordinate lies within a `[0, rows) x [0, cols)` grid.
  bool isInBounds(int rows, int cols) =>
      row >= 0 && row < rows && col >= 0 && col < cols;

  /// Returns a new coordinate translated by [steps] cells in [dir].
  GridCoord step(GridDirection dir, [int steps = 1]) =>
      GridCoord(row + dir.dRow * steps, col + dir.dCol * steps);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GridCoord && row == other.row && col == other.col;

  @override
  int get hashCode => Object.hash(row, col);

  @override
  String toString() => 'GridCoord($row, $col)';
}
