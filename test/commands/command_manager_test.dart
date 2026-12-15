import 'package:flutter_test/flutter_test.dart';
import 'package:rr_mobile_core/rr_mobile_core.dart';

class _AddValueCommand implements Command {
  final List<int> target;
  final int value;
  bool throwOnExecute;
  bool throwOnUndo = false;

  _AddValueCommand(this.target, this.value, {this.throwOnExecute = false});

  @override
  void execute() {
    if (throwOnExecute) throw StateError('execute boom');
    target.add(value);
  }

  @override
  void undo() {
    if (throwOnUndo) throw StateError('undo boom');
    target.removeLast();
  }
}

void main() {
  group('CommandManager', () {
    late List<int> state;
    late CommandManager manager;
    late int notifications;

    setUp(() {
      state = [];
      manager = CommandManager();
      notifications = 0;
      manager.addListener(() => notifications++);
    });

    tearDown(() {
      manager.dispose();
    });

    test('starts with empty undo and redo stacks', () {
      expect(manager.canUndo, isFalse);
      expect(manager.canRedo, isFalse);
      expect(manager.undoCount, 0);
      expect(manager.redoCount, 0);
    });

    test('undo and redo on empty stacks safely no-op without notifying', () {
      manager.undo();
      manager.redo();
      expect(notifications, 0);
      expect(state, isEmpty);
    });

    test(
      'execute, undo, and redo maintain LIFO order and notify listeners',
      () {
        manager.execute(_AddValueCommand(state, 1));
        manager.execute(_AddValueCommand(state, 2));
        manager.execute(_AddValueCommand(state, 3));

        expect(state, [1, 2, 3]);
        expect(manager.canUndo, isTrue);
        expect(manager.canRedo, isFalse);
        expect(manager.undoCount, 3);
        expect(manager.redoCount, 0);
        expect(notifications, 3);

        manager.undo();
        expect(state, [1, 2]);
        expect(manager.undoCount, 2);
        expect(manager.redoCount, 1);

        manager.undo();
        expect(state, [1]);
        expect(manager.undoCount, 1);
        expect(manager.redoCount, 2);

        manager.redo();
        expect(state, [1, 2]);
        expect(manager.undoCount, 2);
        expect(manager.redoCount, 1);
        expect(notifications, 6);
      },
    );

    test('executing a new command clears redo history', () {
      manager.execute(_AddValueCommand(state, 10));
      manager.execute(_AddValueCommand(state, 20));
      manager.undo();
      expect(manager.canRedo, isTrue);

      manager.execute(_AddValueCommand(state, 30));
      expect(state, [10, 30]);
      expect(manager.canRedo, isFalse);
      expect(manager.redoCount, 0);
    });

    test('clear empties both stacks and notifies listeners', () {
      manager.execute(_AddValueCommand(state, 1));
      manager.execute(_AddValueCommand(state, 2));
      manager.undo();
      notifications = 0;

      manager.clear();
      expect(manager.canUndo, isFalse);
      expect(manager.canRedo, isFalse);
      expect(manager.undoCount, 0);
      expect(manager.redoCount, 0);
      expect(notifications, 1);
    });

    test('throwing execute does not corrupt undo/redo stacks', () {
      manager.execute(_AddValueCommand(state, 1));
      manager.undo();
      notifications = 0;

      expect(
        () => manager.execute(_AddValueCommand(state, 2, throwOnExecute: true)),
        throwsStateError,
      );
      expect(manager.undoCount, 0);
      expect(manager.redoCount, 1);
      expect(notifications, 0);
    });

    test('throwing undo or redo leaves stacks intact', () {
      final cmd = _AddValueCommand(state, 1);
      manager.execute(cmd);
      notifications = 0;

      cmd.throwOnUndo = true;
      expect(() => manager.undo(), throwsStateError);
      expect(manager.undoCount, 1);
      expect(manager.redoCount, 0);
      expect(notifications, 0);

      cmd.throwOnUndo = false;
      manager.undo();
      expect(manager.undoCount, 0);
      expect(manager.redoCount, 1);
      notifications = 0;

      cmd.throwOnExecute = true;
      expect(() => manager.redo(), throwsStateError);
      expect(manager.undoCount, 0);
      expect(manager.redoCount, 1);
      expect(notifications, 0);
    });
  });
}
