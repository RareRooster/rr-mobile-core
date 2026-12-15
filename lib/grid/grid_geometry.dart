import 'dart:ui';

import 'grid_coord.dart';

/// Pure rectangular grid layout geometry mapping between local pixel [Offset]s
/// and discrete [GridCoord] cells.
class GridGeometry {
  /// Number of rows in the grid (must be positive).
  final int rows;

  /// Number of columns in the grid (must be positive).
  final int cols;

  /// Side length of each square cell in logical pixels (must be positive and finite).
  final double cellSize;

  const GridGeometry({
    required this.rows,
    required this.cols,
    required this.cellSize,
  }) : assert(rows > 0, 'rows must be greater than 0'),
       assert(cols > 0, 'cols must be greater than 0'),
       assert(
         cellSize > 0 && cellSize < double.infinity,
         'cellSize must be finite and greater than 0',
       );

  /// Total grid width in logical pixels.
  double get width => cols * cellSize;

  /// Total grid height in logical pixels.
  double get height => rows * cellSize;

  /// Total grid dimensions in logical pixels.
  Size get size => Size(width, height);

  /// Whether [cell] lies within `[0, rows) x [0, cols)`.
  bool isInBounds(GridCoord cell) => cell.isInBounds(rows, cols);

  /// Returns the bounding [Rect] in grid-local coordinates for [cell].
  Rect cellToRect(GridCoord cell) => Rect.fromLTWH(
    cell.col * cellSize,
    cell.row * cellSize,
    cellSize,
    cellSize,
  );

  /// Maps a grid-local [offset] to its containing [GridCoord], or `null` if
  /// outside the grid bounds (expanded by [edgeBuffer] on all four sides).
  ///
  /// When [edgeBuffer] is `0.0`, uses half-open `[0, width) x [0, height)` bounds.
  /// When [edgeBuffer] is positive, offsets within `[-edgeBuffer, width + edgeBuffer]`
  /// and `[-edgeBuffer, height + edgeBuffer]` clamp to the nearest border cell.
  GridCoord? offsetToCell(Offset offset, {double edgeBuffer = 0.0}) {
    if (!offset.dx.isFinite || !offset.dy.isFinite) {
      return null;
    }
    if (edgeBuffer < 0 || !edgeBuffer.isFinite) {
      throw ArgumentError.value(
        edgeBuffer,
        'edgeBuffer',
        'must be finite and non-negative',
      );
    }

    final totalWidth = width;
    final totalHeight = height;

    if (edgeBuffer == 0.0) {
      if (offset.dx < 0 ||
          offset.dx >= totalWidth ||
          offset.dy < 0 ||
          offset.dy >= totalHeight) {
        return null;
      }
    } else {
      if (offset.dx < -edgeBuffer ||
          offset.dx > totalWidth + edgeBuffer ||
          offset.dy < -edgeBuffer ||
          offset.dy > totalHeight + edgeBuffer) {
        return null;
      }
    }

    final col = (offset.dx / cellSize).floor().clamp(0, cols - 1);
    final row = (offset.dy / cellSize).floor().clamp(0, rows - 1);
    return GridCoord(row, col);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GridGeometry &&
          rows == other.rows &&
          cols == other.cols &&
          cellSize == other.cellSize;

  @override
  int get hashCode => Object.hash(rows, cols, cellSize);

  @override
  String toString() =>
      'GridGeometry(rows: $rows, cols: $cols, cellSize: $cellSize)';
}
