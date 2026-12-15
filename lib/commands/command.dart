/// Base interface for reversible user or game actions (Command pattern).
///
/// Wrap state mutations in a [Command] implementation so they can be executed,
/// undone, and redone via [CommandManager].
abstract class Command {
  /// Applies the action.
  void execute();

  /// Reverses the action.
  void undo();
}
