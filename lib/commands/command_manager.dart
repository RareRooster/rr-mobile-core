import 'package:flutter/foundation.dart';

import 'command.dart';

/// Manages the undo/redo history stack for a game session.
class CommandManager extends ChangeNotifier {
  final List<Command> _undoStack = [];
  final List<Command> _redoStack = [];

  /// Whether there is at least one command available to undo.
  bool get canUndo => _undoStack.isNotEmpty;

  /// Whether there is at least one command available to redo.
  bool get canRedo => _redoStack.isNotEmpty;

  /// Number of commands currently on the undo stack.
  int get undoCount => _undoStack.length;

  /// Number of commands currently on the redo stack.
  int get redoCount => _redoStack.length;

  /// Executes [command], pushes it onto the undo stack, and clears redo history.
  ///
  /// If [command.execute] throws, neither stack is modified.
  void execute(Command command) {
    command.execute();
    _undoStack.add(command);
    _redoStack.clear();
    notifyListeners();
  }

  /// Undoes the most recently executed command and pushes it onto the redo stack.
  ///
  /// Does nothing if [canUndo] is `false`. If [Command.undo] throws, stack state
  /// remains unchanged.
  void undo() {
    if (!canUndo) return;
    final command = _undoStack.last;
    command.undo();
    _undoStack.removeLast();
    _redoStack.add(command);
    notifyListeners();
  }

  /// Re-applies the most recently undone command and pushes it onto the undo stack.
  ///
  /// Does nothing if [canRedo] is `false`. If [Command.execute] throws, stack
  /// state remains unchanged.
  void redo() {
    if (!canRedo) return;
    final command = _redoStack.last;
    command.execute();
    _redoStack.removeLast();
    _undoStack.add(command);
    notifyListeners();
  }

  /// Clears both undo and redo stacks and notifies listeners.
  void clear() {
    _undoStack.clear();
    _redoStack.clear();
    notifyListeners();
  }
}
