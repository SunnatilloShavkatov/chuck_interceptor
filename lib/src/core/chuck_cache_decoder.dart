import 'dart:convert';

import 'package:chuck_interceptor/src/core/chuck_core.dart';
import 'package:chuck_interceptor/src/core/chuck_utils.dart';
import 'package:chuck_interceptor/src/model/chuck_http_call.dart';
import 'package:hive_ce/hive_ce.dart';

/// Decodes the json payloads persisted in the cache box and memoizes the result per box key.
///
/// A [LazyBox] keeps only its keys in memory and reads every value from disk, so without the memo each refresh
/// would read and decode the whole box again. A key is decoded once and reused until [invalidate] drops it, which
/// the core does whenever that key is written or deleted.
class ChuckCacheDecoder {
  final Map<dynamic, ChuckHttpCall> _entries = <dynamic, ChuckHttpCall>{};

  /// Decoded calls of [box], in box key order (oldest first).
  ///
  /// Entries that can't be decoded (corrupted or written by an incompatible version) are skipped, and memoized
  /// entries whose key left the box are dropped.
  Future<List<ChuckHttpCall>> decodeCalls(LazyBox<dynamic> box) async {
    final List<dynamic> keys = box.keys.where(isChuckCacheCallKey).toList();
    final List<ChuckHttpCall> calls = <ChuckHttpCall>[];

    for (final dynamic key in keys) {
      ChuckHttpCall? call = _entries[key];
      if (call == null) {
        final dynamic raw = await box.get(key);
        if (raw is! String) {
          continue;
        }
        try {
          call = ChuckHttpCall.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        } catch (e) {
          ChuckUtils.log('Chuck skipped an unreadable cache entry: $e');
          continue;
        }
        _entries[key] = call;
      }
      calls.add(call);
    }

    if (keys.length != _entries.length) {
      final Set<dynamic> keySet = keys.toSet();
      _entries.removeWhere((dynamic key, _) => !keySet.contains(key));
    }
    return calls;
  }

  /// Forget the memoized call of [key], so the next [decodeCalls] reads it again.
  void invalidate(dynamic key) {
    _entries.remove(key);
  }

  /// Drop every memoized call.
  void clear() {
    _entries.clear();
  }
}
