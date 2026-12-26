import 'dart:async';
import 'dart:collection';

/// Runs async critical sections one at a time, in call order.
class Mutex {
  final Queue<Completer<void>> _waiting = Queue();
  bool _locked = false;

  Future<T> run<T>(Future<T> Function() body) async {
    if (_locked) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _locked = true;
    }
    try {
      return await body();
    } finally {
      if (_waiting.isEmpty) {
        _locked = false;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }
}
