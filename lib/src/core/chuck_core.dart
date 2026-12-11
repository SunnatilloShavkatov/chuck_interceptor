import 'dart:async' show StreamSubscription, unawaited;
import 'dart:convert';

import 'package:chuck_interceptor/src/core/chuck_cache_decoder.dart';
import 'package:chuck_interceptor/src/core/chuck_utils.dart';
import 'package:chuck_interceptor/src/helper/chuck_save_helper.dart';
import 'package:chuck_interceptor/src/model/chuck_http_call.dart';
import 'package:chuck_interceptor/src/model/chuck_http_error.dart';
import 'package:chuck_interceptor/src/model/chuck_http_response.dart';
import 'package:chuck_interceptor/src/model/chuck_package_info.dart';
import 'package:chuck_interceptor/src/model/chuck_share_content.dart';
import 'package:chuck_interceptor/src/ui/page/chuck_calls_list_screen.dart';
import 'package:chuck_interceptor/src/utils/shake_detector.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';

/// Core class that manages HTTP call interception, storage, and UI navigation.
///
/// This class provides the main functionality for:
/// - Intercepting and storing HTTP requests/responses
/// - Handling shake-to-open functionality
/// - Memory management with configurable call limits
/// - Navigation to the inspector UI
///
/// The class uses RxDart's BehaviorSubject for reactive state management,
/// ensuring that UI components automatically update when new HTTP calls are added.
/// Width of the cache box keys, enough to hold any microsecond timestamp that fits in an int without ever changing
/// the number of digits.
const int _cacheKeyWidth = 19;

/// Box key under which the cache size picked by the user is persisted. Not a call key: call keys are
/// [_cacheKeyWidth] digits, so every read and trim path skips it.
const String _cacheCountKey = '__chuck_max_cache_count__';

/// Whether [key] holds a persisted call, as opposed to the stored cache size ([_cacheCountKey]).
bool isChuckCacheCallKey(Object? key) => key is String && key.length == _cacheKeyWidth && int.tryParse(key) != null;

class ChuckCore {
  /// Creates Chuck core instance
  new(
    this.navigatorKey, {
    required this.showInspectorOnShake,
    required this.maxCallsCount,
    this.enabled = true,
    this.maxBodySize = 1024 * 1024,
    this.packageInfoProvider,
    this.onShare,
    this.openCacheBox,
    int maxCacheCount = 0,
  }) {
    maxCacheCountNotifier.value = cacheCountOptions.contains(maxCacheCount) ? maxCacheCount : 0;
    if (enabled && showInspectorOnShake) {
      _shakeDetector = ShakeDetector.autoStart(
        onPhoneShake: () {
          navigateToCallListScreen();
        },
        shakeThresholdGravity: 5,
      );
    }
    _initCache();
  }

  /// Whether Chuck interceptor is enabled
  final bool enabled;

  /// Maximum size of request/response body in bytes to store in memory (default: 256 KB)
  final int maxBodySize;

  /// Supplies [ChuckPackageInfo] for the header of exported logs. Optional: logs omit app details without it.
  final Future<ChuckPackageInfo?> Function()? packageInfoProvider;

  /// Shares logs through the host app. Share actions are hidden when `null`.
  final ChuckShareCallback? onShare;

  /// Whether to open the inspector when the device is shaken (physical devices only)
  final bool showInspectorOnShake;

  /// Reactive stream containing all intercepted HTTP calls
  /// Uses BehaviorSubject to maintain the latest state and allow new subscribers
  /// to receive the current value immediately
  final BehaviorSubject<List<ChuckHttpCall>> callsSubject = BehaviorSubject.seeded([]);

  /// Maximum number of HTTP calls to store in memory
  /// When this limit is reached, the oldest calls are removed using FIFO policy
  final int maxCallsCount;

  GlobalKey<NavigatorState>? navigatorKey;
  ShakeDetector? _shakeDetector;

  /// Opens the box calls are persisted in (Chuck's own AES encrypted box, see `openChuckCacheBox`). Called once at
  /// startup; `null` turns the cache off. Once a cache size is picked ([setMaxCacheCount]), finished calls are
  /// persisted so they survive an app restart.
  final Future<LazyBox<dynamic>?> Function()? openCacheBox;

  LazyBox<dynamic>? _cacheBox;

  /// The open cache box; `null` until it is open, or when the cache is unavailable.
  LazyBox<dynamic>? get cacheBox => _cacheBox;

  /// Whether calls can be persisted at all. The cache size picker is shown only then.
  bool get cacheAvailable => enabled && openCacheBox != null;

  bool _disposed = false;

  /// Cache sizes the user can pick from in the inspector. Zero disables the cache entirely.
  static const List<int> cacheCountOptions = <int>[0, 100, 200, 300, 1000];

  /// Max number of calls persisted in [cacheBox]; oldest calls are deleted first. Zero, the default, disables the
  /// cache. A size picked by the user is persisted in the box and wins over the constructor default on next launch.
  final ValueNotifier<int> maxCacheCountNotifier = ValueNotifier<int>(0);

  /// Currently applied cache size. See [maxCacheCountNotifier].
  int get maxCacheCount => maxCacheCountNotifier.value;

  /// Set once the user picks a size, so restoring the stored size at startup does not overwrite it.
  bool _cacheCountPicked = false;
  bool _cacheCountRestored = false;

  /// Memoizes the decoded contents of [cacheBox], so a write only costs decoding the written entry.
  final ChuckCacheDecoder _cacheDecoder = ChuckCacheDecoder();

  /// Calls persisted in [cacheBox], oldest first. Empty without a box.
  final BehaviorSubject<List<ChuckHttpCall>> cachedCallsSubject = BehaviorSubject.seeded(const []);

  /// Reactive stream of the calls persisted in [cacheBox].
  Stream<List<ChuckHttpCall>> get cachedCallsStream => cachedCallsSubject.stream;

  /// Serializes every cache operation, so writes, evictions and refreshes never interleave on the box.
  Future<void> _cacheQueue = Future<void>.value();
  StreamSubscription<BoxEvent>? _cacheSubscription;
  bool _cacheRefreshQueued = false;

  /// Completes once every cache operation queued so far has finished. Meant for tests.
  @visibleForTesting
  Future<void> get cacheIdle => _cacheQueue;

  /// Whether the inspector screen is currently on top of the navigation stack.
  /// Listenable so UI (e.g. the floating Chuck button) can hide itself while it is open.
  final ValueNotifier<bool> inspectorOpened = ValueNotifier(false);

  /// Reactive stream of all intercepted HTTP calls.
  Stream<List<ChuckHttpCall>> get callsStream => callsSubject.stream;

  Future<ChuckPackageInfo?>? _packageInfo;

  /// Host application info from [packageInfoProvider], resolved once and cached. Returns `null` when no provider
  /// is set or it throws.
  Future<ChuckPackageInfo?> getPackageInfo() => _packageInfo ??= _loadPackageInfo();

  Future<ChuckPackageInfo?> _loadPackageInfo() async {
    try {
      return await packageInfoProvider?.call();
    } catch (e) {
      ChuckUtils.log('Error loading package info: $e');
      return null;
    }
  }

  /// Dispose subjects and subscriptions
  void dispose() {
    unawaited(callsSubject.close());
    _disposed = true;
    unawaited(_cacheSubscription?.cancel());
    // Chuck owns the box, so it closes it once queued operations are done.
    unawaited(_cacheQueue.then((_) => _cacheBox?.close()));
    maxCacheCountNotifier.dispose();
    unawaited(cachedCallsSubject.close());
    _shakeDetector?.stopListening();
    inspectorOpened.dispose();
  }

  /// Opens Http calls inspector. This will navigate user to the new fullscreen
  /// page where all listened http calls can be viewed.
  void navigateToCallListScreen() {
    final context = getContext();
    if (context == null) {
      ChuckUtils.log('Cant start Chuck HTTP Inspector. Please add NavigatorKey to your application');
      return;
    }
    if (!inspectorOpened.value) {
      inspectorOpened.value = true;
      Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (context) => ChuckCallsListScreen(this)),
      ).then((_) => inspectorOpened.value = false);
    }
  }

  /// Get context from navigator key. Used to open inspector route.
  BuildContext? getContext() => navigatorKey?.currentState?.overlay?.context;

  /// Add Chuck http call to calls subject with optimized memory management
  void addCall(ChuckHttpCall call) {
    if (!enabled) {
      return;
    }
    final List<ChuckHttpCall> currentCalls = List.of(callsSubject.value);

    if (currentCalls.length >= maxCallsCount) {
      currentCalls.removeAt(0);
    }
    currentCalls.add(call);
    callsSubject.add(List.unmodifiable(currentCalls));
    if (!call.loading) {
      _cacheCall(call);
    }
  }

  /// Add error to existing Chuck http call with improved error handling
  void addError(ChuckHttpError<dynamic> error, int requestId) {
    if (!enabled) {
      return;
    }
    try {
      final ChuckHttpCall? selectedCall = _selectCall(requestId);

      if (selectedCall == null) {
        ChuckUtils.log('Warning: Call with ID $requestId not found when adding error');
        return;
      }

      selectedCall
        ..loading = false
        ..error = error;
      if (selectedCall.duration == 0) {
        selectedCall.duration = DateTime.now().millisecondsSinceEpoch - selectedCall.createdTime.millisecondsSinceEpoch;
      }
      _cacheCall(selectedCall);
      // Trigger update with the modified call
      final List<ChuckHttpCall> currentCalls = List.of(callsSubject.value);
      callsSubject.add(List.unmodifiable(currentCalls));
    } catch (e) {
      ChuckUtils.log('Error adding error to call $requestId: $e');
    }
  }

  /// Add response to existing Chuck http call with improved error handling
  void addResponse(ChuckHttpResponse response, int requestId) {
    if (!enabled) {
      return;
    }
    try {
      final ChuckHttpCall? selectedCall = _selectCall(requestId);

      if (selectedCall == null) {
        ChuckUtils.log('Warning: Call with ID $requestId not found when adding response');
        return;
      }

      final requestTime = selectedCall.request?.time;
      final duration = requestTime != null
          ? response.time.millisecondsSinceEpoch - requestTime.millisecondsSinceEpoch
          : 0;

      selectedCall
        ..loading = false
        ..response = response
        ..duration = duration >= 0 ? duration : 0;
      _cacheCall(selectedCall);

      // Trigger update with the modified call
      final List<ChuckHttpCall> currentCalls = List.of(callsSubject.value);
      callsSubject.add(List.unmodifiable(currentCalls));
    } catch (e) {
      ChuckUtils.log('Error adding response to call $requestId: $e');
    }
  }

  /// Add Chuck http call to calls subject
  void addHttpCall(ChuckHttpCall chuckHttpCall) {
    if (!enabled) {
      return;
    }
    assert(chuckHttpCall.request != null, "Http call request can't be null");
    assert(chuckHttpCall.response != null, "Http call response can't be null");
    addCall(chuckHttpCall);
  }

  /// Remove all calls from calls subject
  void removeCalls() {
    callsSubject.add([]);
  }

  /// Delete every call persisted in [cacheBox], keeping the stored cache size.
  Future<void> clearCache() => _withCacheBox((box) => box.deleteAll(box.keys.where(isChuckCacheCallKey).toList()));

  /// Apply and persist a new cache size picked by the user.
  ///
  /// Shrinking drops the oldest calls immediately, and zero empties the cache while keeping the choice itself, so the
  /// next launch stays disabled.
  Future<void> setMaxCacheCount(int value) {
    if (!cacheCountOptions.contains(value)) {
      return Future<void>.value();
    }
    _cacheCountPicked = true;
    maxCacheCountNotifier.value = value;
    return _withCacheBox((box) async {
      // Persisted even when it equals the constructor default, so an explicit pick outlives a change of that default.
      if (await box.get(_cacheCountKey) != value) {
        await box.put(_cacheCountKey, value);
      }
      await _trimCache(box);
    });
  }

  /// Opens the box as the first queued cache operation, so every later operation finds it open (or the cache off).
  void _initCache() {
    final Future<LazyBox<dynamic>?> Function()? open = openCacheBox;
    if (!enabled || open == null) {
      return;
    }
    unawaited(
      _enqueueCacheOperation(() async {
        final LazyBox<dynamic>? box = await open();
        if (box == null) {
          return;
        }
        if (_disposed) {
          await box.close();
          return;
        }
        _cacheBox = box;
        // The watch also covers writes made outside the queue, so the memo never serves a stale entry.
        _cacheSubscription = box.watch().listen((BoxEvent event) {
          _cacheDecoder.invalidate(event.key);
          _scheduleCacheRefresh();
        });
        // Restores the size picked in an earlier session, then applies it to the box, emptying it while the cache
        // is disabled. A pick made while the box was opening is newer than the stored one.
        final dynamic stored = await box.get(_cacheCountKey);
        if (!_cacheCountPicked && stored is int && cacheCountOptions.contains(stored)) {
          maxCacheCountNotifier.value = stored;
        }
        _cacheCountRestored = true;
        await _trimCache(box);
      }),
    );
    _scheduleCacheRefresh();
  }

  /// Persist a finished call in [cacheBox] and keep only the newest [maxCacheCount] entries.
  ///
  /// The key is the creation timestamp in microseconds, zero padded to a fixed width. Hive keeps keys sorted, so the
  /// leading keys are the oldest calls and eviction is a plain FIFO; the fixed width keeps lexicographic order equal
  /// to numeric order (int keys above 0xFFFFFFFF are not allowed). The key is stable per call, so a response and a
  /// later error of the same call overwrite one entry.
  ///
  /// The call is encoded right away, so the persisted entry is a snapshot of the call at this moment.
  void _cacheCall(ChuckHttpCall call) {
    // Until the box is open and the stored size restored the cache may still turn out to be on, so the size is
    // checked again in the queue.
    if (!enabled || openCacheBox == null || (_cacheCountRestored && (maxCacheCount <= 0 || _cacheBox == null))) {
      return;
    }
    final String key = call.createdTime.microsecondsSinceEpoch.toString().padLeft(_cacheKeyWidth, '0');
    final String value;
    try {
      value = jsonEncode(call.toJson(), toEncodable: _toEncodable);
    } catch (e) {
      ChuckUtils.log('Chuck failed to encode call ${call.id} for the cache: $e');
      return;
    }
    unawaited(
      _withCacheBox((box) async {
        if (maxCacheCount <= 0) {
          return;
        }
        _cacheDecoder.invalidate(key);
        await box.put(key, value);
        await _trimCache(box);
      }),
    );
  }

  /// Drop the oldest calls until [box] holds at most [maxCacheCount] of them.
  Future<void> _trimCache(LazyBox<dynamic> box) async {
    final List<dynamic> keys = box.keys.where(isChuckCacheCallKey).toList();
    final int overflow = keys.length - (maxCacheCount < 0 ? 0 : maxCacheCount);
    if (overflow > 0) {
      await box.deleteAll(keys.take(overflow).toList());
    }
  }

  /// Re-decode the box into [cachedCallsSubject]. Coalesced: a refresh already waiting in the queue picks up every
  /// change made before it runs.
  void _scheduleCacheRefresh() {
    if (_cacheRefreshQueued) {
      return;
    }
    _cacheRefreshQueued = true;
    unawaited(
      _withCacheBox((box) async {
        _cacheRefreshQueued = false;
        final List<ChuckHttpCall> calls = await _cacheDecoder.decodeCalls(box);
        if (!cachedCallsSubject.isClosed) {
          cachedCallsSubject.add(List.unmodifiable(calls));
        }
      }),
    );
  }

  /// Queue [operation] on the open cache box; skipped when the cache is off, the box failed to open or was closed.
  Future<void> _withCacheBox(Future<void> Function(LazyBox<dynamic> box) operation) {
    if (!enabled || openCacheBox == null) {
      return Future<void>.value();
    }
    return _enqueueCacheOperation(() async {
      final LazyBox<dynamic>? box = _cacheBox;
      if (box == null || !box.isOpen) {
        _cacheRefreshQueued = false;
        return;
      }
      await operation(box);
    });
  }

  /// Run [operation] after every cache operation queued before it.
  ///
  /// Failures are logged and swallowed: a cache failure (disk, closed box) must never surface as an error in the app
  /// Chuck only inspects.
  Future<void> _enqueueCacheOperation(Future<void> Function() operation) => _cacheQueue = _cacheQueue
      .then((_) => operation())
      .catchError((Object error) => ChuckUtils.log('Chuck cache operation failed: $error'));

  /// Fallback for values `jsonEncode` can't handle (e.g. `FormData`, bytes, custom objects): their string form.
  static Object? _toEncodable(Object? value) => value.toString();

  /// Find a specific call by ID with improved error handling
  ChuckHttpCall? _selectCall(int requestId) {
    try {
      final calls = callsSubject.value;
      for (final call in calls) {
        if (call.id == requestId) {
          return call;
        }
      }
      return null;
    } catch (e) {
      ChuckUtils.log('Error finding call with ID $requestId: $e');
      return null;
    }
  }

  /// Save all calls to file
  Future<void> saveHttpRequests(BuildContext context) async {
    final brightness = Theme.of(context).brightness;
    final packageInfo = await getPackageInfo();
    if (!context.mounted) {
      return;
    }
    await ChuckSaveHelper.saveCalls(
      context,
      callsSubject.value,
      brightness,
      packageInfo: packageInfo,
      onShare: onShare,
    );
  }
}
