import 'dart:math';

/// Creates stable, collision-resistant local identifiers without adding a
/// package dependency. IDs are unique within the local notes database.
class NoteIdGenerator {
  NoteIdGenerator._();

  static final Random _random = Random.secure();

  static String create(String prefix) {
    final timestamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final entropy = List<int>.generate(16, (_) => _random.nextInt(16))
        .map((value) => value.toRadixString(16))
        .join();
    return '${prefix}_$timestamp$entropy';
  }
}
