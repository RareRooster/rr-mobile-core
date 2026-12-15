import 'grid_coord.dart';

/// Interpolates all grid cells along a straight line segment using Bresenham's
/// line algorithm.
class LineInterpolator {
  LineInterpolator._();

  /// Returns every [GridCoord] traversed in order from [start] to [end],
  /// inclusive of both endpoints.
  static List<GridCoord> interpolate(GridCoord start, GridCoord end) {
    final cells = <GridCoord>[];
    int r0 = start.row;
    int c0 = start.col;
    final r1 = end.row;
    final c1 = end.col;

    final dr = (r1 - r0).abs();
    final dc = (c1 - c0).abs();
    final sr = r0 < r1 ? 1 : -1;
    final sc = c0 < c1 ? 1 : -1;
    int err = dr - dc;

    while (true) {
      cells.add(GridCoord(r0, c0));
      if (r0 == r1 && c0 == c1) break;
      final e2 = 2 * err;
      if (e2 > -dc) {
        err -= dc;
        r0 += sr;
      }
      if (e2 < dr) {
        err += dr;
        c0 += sc;
      }
    }
    return cells;
  }
}
