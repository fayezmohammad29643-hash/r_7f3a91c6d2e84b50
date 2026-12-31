import 'dart:io';

import 'package:flutter/foundation.dart';

/// Shares layout-directory initialization across concurrent page loads and
/// retains a small LRU of resolved directories for subsequent page requests.
class QuranLayoutDirectoryCache {
  QuranLayoutDirectoryCache({this.maxEntries = 8})
      : assert(maxEntries > 0);

  final int maxEntries;
  final Map<String, Directory> _resolved = <String, Directory>{};
  final Map<String, Future<Directory>> _inFlight =
      <String, Future<Directory>>{};

  Future<Directory> get(
    String key, {
    required Future<Directory> Function() create,
  }) async {
    final cached = _resolved.remove(key);
    if (cached != null) {
      // Reinsert to mark this entry as most recently used.
      _resolved[key] = cached;
      return cached;
    }

    final pending = _inFlight[key];
    if (pending != null) return pending;

    final initialization = Future<Directory>.sync(create);
    _inFlight[key] = initialization;
    try {
      final directory = await initialization;
      _resolved.remove(key);
      _resolved[key] = directory;
      while (_resolved.length > maxEntries) {
        _resolved.remove(_resolved.keys.first);
      }
      return directory;
    } finally {
      // Failed initializations are not cached, so a later request can retry.
      if (identical(_inFlight[key], initialization)) {
        _inFlight.remove(key);
      }
    }
  }

  @visibleForTesting
  int get resolvedEntryCount => _resolved.length;

  @visibleForTesting
  int get inFlightEntryCount => _inFlight.length;
}
