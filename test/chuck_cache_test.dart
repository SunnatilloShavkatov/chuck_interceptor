import 'dart:convert';
import 'dart:io';

import 'package:chuck_interceptor/src/core/chuck_cache_decoder.dart';
import 'package:chuck_interceptor/src/core/chuck_core.dart';
import 'package:chuck_interceptor/src/model/chuck_form_data_file.dart';
import 'package:chuck_interceptor/src/model/chuck_from_data_field.dart';
import 'package:chuck_interceptor/src/model/chuck_http_call.dart';
import 'package:chuck_interceptor/src/model/chuck_http_error.dart';
import 'package:chuck_interceptor/src/model/chuck_http_request.dart';
import 'package:chuck_interceptor/src/model/chuck_http_response.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:material_ui/material_ui.dart';

String _key(DateTime time) => time.microsecondsSinceEpoch.toString().padLeft(19, '0');

ChuckHttpCall _call(int id, DateTime time) => ChuckHttpCall(id)
  ..createdTime = time
  ..method = 'GET'
  ..endpoint = '/e$id'
  ..server = 'example.com'
  ..request = ChuckHttpRequest(time: time);

void main() {
  late Directory dir;
  late LazyBox<dynamic> box;
  final List<ChuckCore> cores = [];

  ChuckCore core({int maxCacheCount = 100, bool enabled = true}) {
    final ChuckCore core = ChuckCore(
      GlobalKey<NavigatorState>(),
      showInspectorOnShake: false,
      maxCallsCount: 1000,
      enabled: enabled,
      // Reopens the box when an earlier core of the same test disposed (and so closed) it.
      openCacheBox: () => Hive.openLazyBox<dynamic>('calls'),
      maxCacheCount: maxCacheCount,
    );
    cores.add(core);
    return core;
  }

  /// Waits until queued cache operations, and refreshes triggered by box events, have finished.
  Future<void> settle(ChuckCore core) async {
    for (var i = 0; i < 5; i++) {
      await core.cacheIdle;
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chuck_cache_test');
    Hive.init(dir.path);
    box = await Hive.openLazyBox<dynamic>('calls');
  });

  tearDown(() async {
    for (final ChuckCore core in cores) {
      core.dispose();
    }
    cores.clear();
    await Hive.deleteFromDisk();
    await dir.delete(recursive: true);
  });

  group('json', () {
    test('call survives a round trip', () {
      final DateTime time = DateTime(2026, 1, 2, 3, 4, 5, 6, 7);
      final ChuckHttpCall call = _call(7, time)
        ..client = 'Dio'
        ..secure = true
        ..uri = 'https://example.com/e7?q=1'
        ..duration = 42
        ..loading = false
        ..request = ChuckHttpRequest(
          time: time,
          size: 10,
          headers: {'Accept': 'application/json'},
          body: {'a': 1},
          contentType: 'application/json',
          cookies: [Cookie('sid', 'v')..path = '/'],
          queryParameters: {'q': '1'},
          formDataFiles: [const ChuckFormDataFile('a.png', 'image/png', 3)],
          formDataFields: [const ChuckFormDataField('name', 'value')],
        )
        ..response = ChuckHttpResponse(status: 201, size: 5, time: time, body: [1, 2], headers: {'x': 'y'})
        ..error = ChuckHttpError<Object>(error: StateError('boom'), stackTrace: StackTrace.fromString('#0 main'));

      final ChuckHttpCall decoded = ChuckHttpCall.fromJson(
        jsonDecode(jsonEncode(call.toJson())) as Map<String, dynamic>,
      );

      expect(decoded.id, 7);
      expect(decoded.createdTime, time);
      expect(decoded.client, 'Dio');
      expect(decoded.secure, isTrue);
      expect(decoded.loading, isFalse);
      expect(decoded.uri, call.uri);
      expect(decoded.duration, 42);
      expect(decoded.request!.headers, {'Accept': 'application/json'});
      expect(decoded.request!.body, {'a': 1});
      expect(decoded.request!.time, time);
      expect(decoded.request!.cookies.single.name, 'sid');
      expect(decoded.request!.cookies.single.path, '/');
      expect(decoded.request!.queryParameters, {'q': '1'});
      expect(decoded.request!.formDataFiles!.single.fileName, 'a.png');
      expect(decoded.request!.formDataFields!.single.value, 'value');
      expect(decoded.response!.status, 201);
      expect(decoded.response!.body, [1, 2]);
      expect(decoded.response!.headers, {'x': 'y'});
      expect(decoded.error!.error, 'Bad state: boom');
      expect(decoded.error!.stackTrace.toString(), '#0 main');
      expect(decoded.getCurlCommand(), call.getCurlCommand());
    });
  });

  group('cache', () {
    test('finished calls are persisted and streamed, loading ones are not', () async {
      final ChuckCore chuck = core();
      final DateTime time = DateTime(2026);
      chuck.addCall(_call(1, time));
      await settle(chuck);
      expect(box.length, 0);

      chuck.addResponse(ChuckHttpResponse(status: 200, body: _Body()), 1);
      await settle(chuck);

      expect(box.keys, [_key(time)]);
      final List<ChuckHttpCall> cached = chuck.cachedCallsSubject.value;
      expect(cached.single.id, 1);
      expect(cached.single.response!.status, 200);
      // A body that is not json encodable falls back to its string form instead of failing the write.
      expect(cached.single.response!.body, 'custom body');
    });

    test('a later error overwrites the entry of the same call', () async {
      final ChuckCore chuck = core()
        ..addCall(_call(1, DateTime(2026)))
        ..addResponse(ChuckHttpResponse(status: 500), 1)
        ..addError(const ChuckHttpError<String>(error: 'failed'), 1);
      await settle(chuck);

      expect(box.length, 1);
      final ChuckHttpCall cached = chuck.cachedCallsSubject.value.single;
      expect(cached.response!.status, 500);
      expect(cached.error!.error, 'failed');
    });

    test('one step calls from the generic adapter are persisted', () async {
      final ChuckCore chuck = core()..addCall(_call(-1, DateTime(2026))..loading = false);
      await settle(chuck);
      expect(chuck.cachedCallsSubject.value.single.id, -1);
    });

    test('keeps only the newest maxCacheCount calls', () async {
      final ChuckCore chuck = core();
      final DateTime base = DateTime(2026);
      for (var i = 0; i < 103; i++) {
        chuck.addCall(_call(i, base.add(Duration(seconds: i)))..loading = false);
      }
      await settle(chuck);

      expect(box.length, 100);
      expect(chuck.cachedCallsSubject.value.first.id, 3);
      expect(chuck.cachedCallsSubject.value.last.id, 102);
    });

    test('is off by default: persists nothing and empties an earlier box', () async {
      await box.put(_key(DateTime(2025)), jsonEncode((_call(1, DateTime(2025))..loading = false).toJson()));

      final ChuckCore chuck = core(maxCacheCount: 0)..addCall(_call(2, DateTime(2026))..loading = false);
      await settle(chuck);

      expect(chuck.maxCacheCount, 0);
      expect(box.length, 0);
      expect(chuck.cachedCallsSubject.value, isEmpty);
    });

    test('a size picked by the user is persisted and wins over the default on next launch', () async {
      final ChuckCore first = core(maxCacheCount: 0);
      await first.setMaxCacheCount(200);
      first.addCall(_call(1, DateTime(2026))..loading = false);
      await settle(first);
      first.dispose();
      cores.remove(first);
      await first.cacheIdle;

      final ChuckCore second = core(maxCacheCount: 0);
      await settle(second);

      expect(second.maxCacheCount, 200);
      expect(second.cachedCallsSubject.value.single.id, 1);
    });

    test('a call finished before the stored size is restored is still persisted', () async {
      await box.put('__chuck_max_cache_count__', 100);

      final ChuckCore chuck = core(maxCacheCount: 0)..addCall(_call(1, DateTime(2026))..loading = false);
      await settle(chuck);

      expect(chuck.cachedCallsSubject.value.single.id, 1);
    });

    test('picking 0 empties the cache and keeps it off on next launch', () async {
      final ChuckCore first = core()..addCall(_call(1, DateTime(2026))..loading = false);
      await settle(first);
      await first.setMaxCacheCount(0);
      await settle(first);
      expect(first.cachedCallsSubject.value, isEmpty);
      first.dispose();
      cores.remove(first);
      await first.cacheIdle;

      final ChuckCore second = core()..addCall(_call(2, DateTime(2027))..loading = false);
      await settle(second);

      expect(second.maxCacheCount, 0);
      expect(second.cacheBox!.keys, ['__chuck_max_cache_count__']);
    });

    test('ignores sizes that are not offered', () async {
      final ChuckCore chuck = core(maxCacheCount: 7);
      await settle(chuck);
      expect(chuck.maxCacheCount, 0);

      await chuck.setMaxCacheCount(5);
      expect(chuck.maxCacheCount, 0);
    });

    test('a box that fails to open keeps the cache off without errors', () async {
      final ChuckCore chuck = ChuckCore(
        GlobalKey<NavigatorState>(),
        showInspectorOnShake: false,
        maxCallsCount: 1000,
        maxCacheCount: 100,
        openCacheBox: () async => null,
      )..addCall(_call(1, DateTime(2026))..loading = false);
      cores.add(chuck);
      await settle(chuck);
      await chuck.setMaxCacheCount(200);
      await chuck.clearCache();

      expect(chuck.cacheBox, isNull);
      expect(chuck.cachedCallsSubject.value, isEmpty);
    });

    test('disabled Chuck does not touch the box', () async {
      await box.put(_key(DateTime(2025)), jsonEncode((_call(1, DateTime(2025))..loading = false).toJson()));

      final ChuckCore chuck = core(enabled: false)..addCall(_call(2, DateTime(2026))..loading = false);
      await settle(chuck);

      expect(box.length, 1);
    });

    test('clearCache deletes every call', () async {
      final ChuckCore chuck = core()
        ..addCall(_call(1, DateTime(2026))..loading = false)
        ..addCall(_call(2, DateTime(2026, 1, 2))..loading = false);
      await settle(chuck);
      expect(box.length, 2);

      await chuck.setMaxCacheCount(300);
      await chuck.clearCache();
      await settle(chuck);

      expect(box.keys, ['__chuck_max_cache_count__'], reason: 'the picked size survives clearing');
      expect(chuck.maxCacheCount, 300);
      expect(chuck.cachedCallsSubject.value, isEmpty);
    });

    test('a closed box does not surface errors', () async {
      final ChuckCore chuck = core();
      await box.close();

      chuck.addCall(_call(1, DateTime(2026))..loading = false);
      await settle(chuck);
      await chuck.clearCache();
    });
  });

  group('decoder', () {
    test('skips unreadable entries and refreshes invalidated keys', () async {
      final DateTime time = DateTime(2026);
      await box.put('a', 'not json');
      await box.put('b', 42);
      await box.put(_key(time), jsonEncode(_call(1, time).toJson()));

      final ChuckCacheDecoder decoder = ChuckCacheDecoder();
      expect((await decoder.decodeCalls(box)).single.endpoint, '/e1');

      await box.put(_key(time), jsonEncode((_call(1, time)..endpoint = '/changed').toJson()));
      expect((await decoder.decodeCalls(box)).single.endpoint, '/e1', reason: 'memoized until invalidated');

      decoder.invalidate(_key(time));
      expect((await decoder.decodeCalls(box)).single.endpoint, '/changed');
    });
  });
}

class _Body {
  @override
  String toString() => 'custom body';
}
