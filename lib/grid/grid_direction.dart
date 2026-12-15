/// Cardinal directions on a 2D grid where rows increase downward and columns
/// increase rightward.
enum GridDirection {
  up(-1, 0),
  right(0, 1),
  down(1, 0),
  left(0, -1);

  const GridDirection(this.dRow, this.dCol);

  /// Row delta when stepping one cell in this direction.
  final int dRow;

  /// Column delta when stepping one cell in this direction.
  final int dCol;

  /// The direction 180 degrees opposite to this direction.
  GridDirection get opposite => switch (this) {
    GridDirection.up => GridDirection.down,
    GridDirection.right => GridDirection.left,
    GridDirection.down => GridDirection.up,
    GridDirection.left => GridDirection.right,
  };

  /// The direction 90 degrees counter-clockwise from this direction.
  GridDirection get turnLeft => switch (this) {
    GridDirection.up => GridDirection.left,
    GridDirection.left => GridDirection.down,
    GridDirection.down => GridDirection.right,
    GridDirection.right => GridDirection.up,
  };

  /// The direction 90 degrees clockwise from this direction.
  GridDirection get turnRight => switch (this) {
    GridDirection.up => GridDirection.right,
    GridDirection.right => GridDirection.down,
    GridDirection.down => GridDirection.left,
    GridDirection.left => GridDirection.up,
  };
}
