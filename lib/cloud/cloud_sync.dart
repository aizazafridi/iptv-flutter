import 'dart:async';
import 'dart:math';
import 'dart:isolate';
import 'drive_journal.dart';
import 'recording_sync.dart';
import '../data/video_recordings.dart';
import 'sync_categories.dart';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'google_tv_auth.dart';
import 'drive_sync_store.dart';
import 'local_sync_adapter.dart';
import 'sync_config.dart';
import 'sync_crypto.dart';
import 'sync_document.dart';
import '../data/app_storage.dart';

enum RestoreChoice { merge, replace, keepLocal }

class CloudSync extends ChangeNotifier with WidgetsBindingObserver {
  static final instance = CloudSync();
  final FlutterSecureStorage storage;
  late http.Client client;
  late final GoogleTvAuth auth;
  late DriveSyncStore drive;
  late final LocalSyncAdapter local;
  CloudSync({
    this.storage = const FlutterSecureStorage(),
    http.Client? client,
  }) {
    this.client = client ?? http.Client();
    auth = GoogleTvAuth(this.client, storage);
    drive = DriveSyncStore(this.client, auth);
    local = LocalSyncAdapter(storage);
  }
  static const stateKey = 'cloud_sync_state_v1';
  static const passphraseKey = 'cloud_sync_passphrase_v1';
  SyncDocument document = SyncDocument(),
      remote = SyncDocument(),
      pending = SyncDocument();
  Map<String, Object?> baseline = {};
  final Map<String, String> seen = {};
  final _recordingsSeen = <String>{};
  final deferred = <String>{};
  String? _cursor;
  String device = syncId();
  String? pendingId;
  SyncCrypto? crypto;
  bool ready = false, automatic = false, busy = false, initialized = false;
  bool get connected => auth.connected;
  bool reauthorizationRequired = false;
  bool _disposed = false;
  String status = 'Not connected';
  String? error, lastSync;

  int get pendingChanges =>
      pending.records.keys.where(selection.includes).length + (_dirty ? 1 : 0);
  Future<void> Function()? onApplied;
  Timer? _timer;
  Timer? _debounce;
  StreamSubscription<bool>? _network;
  DateTime? _serverRetryUntil;
  int _failures = 0;
  DateTime _nextAttempt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<void>? _initializing;
  Future<void> initialize() => _initializing ??= _initialize();
  Future<void> _initialize() async {
    try {
      await LocalStorageGate.exclusive(local.recover);
      hasSnapshot = await storage.containsKey(
        key: LocalSyncAdapter.recoveryKey,
      );
      await auth.load();
      final raw = await storage.read(key: stateKey);
      if (!connected && raw != null) {
        final state = await decodeState(raw);
        if (state['account'] == null && state['ready'] == false) {
          selection = SyncSelection(
            (state['categories'] as List)
                .map((s) => SyncCategory.values.byName(s))
                .toSet(),
          );
        }
      }
      if (connected && raw != null) {
        final state = await decodeState(raw);
        if (state['ready'] == true &&
            (state['account'] != auth.account || state['format'] != 2)) {
          throw const SyncException(
            'Reconnect Google Drive to initialize the upgraded storage.',
          );
        }
        selection = SyncSelection(
          (state['categories'] as List)
              .map((v) => SyncCategory.values.byName(v))
              .toSet(),
        );
        _recordingsSeen.addAll(
          (state['recordingsSeen'] as List? ?? []).cast<String>(),
        );
        document = SyncDocument.fromJson(state['document']);
        remote = SyncDocument.fromJson(state['remote']);
        pending = SyncDocument.fromJson(state['pending']);
        baseline = Map<String, Object?>.from(state['baseline']);
        seen.addAll(Map<String, String>.from(state['seen']));
        deferred.addAll((state['deferred'] as List? ?? []).cast<String>());
        _cursor = state['cursor'];
        _refreshSelection = true;
        device = state['device'];
        pendingId = state['pendingId'];
        automatic = state['automatic'] == true;
        ready = state['ready'] == true;
        lastSync = state['lastSync'];

        final password = await storage.read(key: passphraseKey);
        if (password != null) {
          crypto = SyncCrypto(password, salt: state['salt']);
        }
        ready = ready && crypto != null;
      }
      status = connected
          ? (ready ? 'Connected' : 'Finish connection')
          : 'Not connected';
      WidgetsBinding.instance.addObserver(this);
      _timer = Timer.periodic(const Duration(seconds: 30), (_) => _tick());
      initialized = true;
      LocalStorageGate.onWrite = _changed;
      _tick();
    } catch (_) {
      error =
          'Cloud Sync could not load local recovery or connection data. Retry before restoring.';
      status = 'Synchronization failed';
      _initializing = null;
    }
    notifyListeners();
  }

  static Future<dynamic> decodeState(String raw) =>
      Isolate.run(() => jsonDecode(raw));
  static Future<String> encodeState(Map<String, dynamic> state) =>
      Isolate.run(() => jsonEncode(state));
  String? _transaction;
  Future<void> _persist() async => storage.write(
    key: stateKey,
    value: await encodeState({
      'transaction': _transaction,
      'format': 2,
      'account': auth.account,
      'categories': selection.enabled.map((v) => v.name).toList(),
      'document': document.toJson(),
      'remote': remote.toJson(),
      'pending': pending.toJson(),
      'baseline': baseline,
      'seen': seen,
      'deferred': deferred.toList(),
      'recordingsSeen': _recordingsSeen.toList(),
      'cursor': _cursor,
      'device': device,
      'pendingId': pendingId,
      'automatic': automatic,
      'ready': ready,
      'lastSync': lastSync,

      'salt': crypto?.salt,
    }),
  );
  bool _background = false;
  bool _jobs = false;
  void enableJobs() {
    _jobs = true;
    GoogleTvAuth.channel.setMethodCallHandler((call) async {
      if (call.method == 'backgroundSync' &&
          _background &&
          ready &&
          automatic &&
          connected &&
          !reauthorizationRequired &&
          DateTime.now().isAfter(_nextAttempt)) {
        await sync();
      }
    });
  }

  Future<void> _schedule() async {
    if (!_jobs) return;
    try {
      await GoogleTvAuth.channel.invokeMethod<void>(
        'schedule',
        _background && ready && automatic && !_closing,
      );
    } catch (_) {
      /* Some Fire OS versions restrict jobs. Resume will reconcile. */
    }
  }

  void _tick() {
    if (!_disposed &&
        !_background &&
        connected &&
        ready &&
        automatic &&
        selection.enabled.isNotEmpty &&
        !_closing &&
        !reauthorizationRequired &&
        !busy &&
        DateTime.now().isAfter(_nextAttempt)) {
      unawaited(sync());
    }
  }

  /// Connectivity is only a retry trigger, never proof of internet access.
  /// HTTP timeouts and bounded backoff still handle captive portals/outages.
  void observeNetwork(Stream<bool> changes) {
    _network?.cancel();
    _network = changes.distinct().listen(
      (available) {
        if (!available || reauthorizationRequired) return;
        _failures = 0;
        _nextAttempt =
            _serverRetryUntil ?? DateTime.fromMillisecondsSinceEpoch(0);
        _tick();
      },
      onError: (Object _) {
        /* Resume/manual retry still work. */
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.resumed) {
      _background = state == AppLifecycleState.paused;
      unawaited(_schedule());
    }
    if (state == AppLifecycleState.paused &&
        automatic &&
        (_dirty || pendingChanges > 0) &&
        error == null) {
      unawaited(sync());
    }
    if (state == AppLifecycleState.resumed) {
      _failures = 0;
      _nextAttempt =
          _serverRetryUntil ?? DateTime.fromMillisecondsSinceEpoch(0);
      _tick();
    }
  }

  void _failed(Object exception) {
    final e = exception is FormatException
        ? const SyncException(
            'Invalid sync file. Check the backup before retrying.',
          )
        : exception is SyncException
        ? exception
        : const SyncException(
            'Cloud Sync failed. Your local settings are still saved. Retry.',
          );
    error = e.message;
    reauthorizationRequired = e.reconnect;
    status = e.reconnect
        ? 'Authentication expired'
        : e.retryable
        ? 'Offline \u2014 changes pending'
        : 'Synchronization failed';
    _failures++;
    // Five automatic retries, then wait for a manual retry or resume.
    _nextAttempt = DateTime.now().add(
      e.retryable && _failures <= 5
          ? Duration(seconds: 15 * (1 << _failures) + Random().nextInt(15))
          : const Duration(days: 365),
    );
    if (e.retryAfterSeconds != null && e.retryAfterSeconds! > 0) {
      final retryAt = DateTime.now().add(
        Duration(seconds: e.retryAfterSeconds!),
      );
      if (retryAt.isAfter(_nextAttempt)) _nextAttempt = retryAt;
      _serverRetryUntil = retryAt;
    }
  }

  Future<void> setAutomatic(bool enabled) async {
    if (busy || _closing) return;
    automatic = enabled;
    unawaited(_schedule());
    await _persist();
    notifyListeners();
    if (enabled) {
      _failures = 0;
      _nextAttempt = DateTime.fromMillisecondsSinceEpoch(0);
      _tick();
    }
  }

  Future<void> newConnection({bool preserveSelection = false}) async {
    // Deliberately start a new namespace on every sign-in. A cancelled setup or
    // an account switch cannot upload the previous account's queue/cache.
    document = SyncDocument();
    remote = SyncDocument();
    pending = SyncDocument();
    baseline = {};
    seen.clear();
    deferred.clear();
    _cursor = null;
    device = syncId();
    _recordingsSeen.clear();
    if (!preserveSelection) selection = SyncSelection();
    _dirty = false;
    _serverRetryUntil = null;
    _failures = 0;
    _nextAttempt = DateTime.fromMillisecondsSinceEpoch(0);
    pendingId = null;
    ready = automatic = false;
    crypto = null;
    lastSync = null;
    error = null;
    reauthorizationRequired = false;
    status = connected ? 'Finish connection' : 'Not connected';
    _captured = null;
    await storage.delete(key: passphraseKey);
    await _persist();
    notifyListeners();
  }

  Future<void> unlock(String passphrase) async {
    if (busy) {
      throw const SyncException('A sync is already running. Please wait.');
    }
    busy = true;
    notifyListeners();
    try {
      if (passphrase.length < 12) {
        throw const SyncException(
          'Use a sync passphrase of at least 12 characters.',
        );
      }
      // Entering a passphrase must authenticate actual ciphertext even when an
      // earlier preview cached every Drive file. Otherwise a second, incorrect
      // passphrase could silently create an incompatible batch in this account.
      final previousCrypto = crypto;
      final previousRemote = remote;
      final oldCursor = _cursor;
      _cursor = null;
      final oldDeferred = Set.of(deferred);
      deferred.clear();
      final previousSeen = Map<String, String>.of(seen);
      crypto = SyncCrypto(passphrase);
      remote = SyncDocument();
      seen.clear();
      try {
        await fetchRemote();
        await storage.write(key: passphraseKey, value: passphrase);
        await _persist();
      } catch (_) {
        crypto = previousCrypto;
        remote = previousRemote;
        _cursor = oldCursor;
        deferred
          ..clear()
          ..addAll(oldDeferred);
        seen
          ..clear()
          ..addAll(previousSeen);
        rethrow;
      }
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> preparePreview() async {
    if (busy) {
      throw const SyncException('A sync is already running. Please wait.');
    }
    busy = true;
    notifyListeners();
    try {
      await fetchRemote();
      _refreshSelection = true;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> fetchRemote() async {
    if (crypto == null) throw const SyncException('Enter the sync passphrase.');
    if (_cursor != null) {
      final next = await drive.unchanged(_cursor!, seen);
      if (next != null) {
        _cursor = next;
        return;
      }
    }
    final cursor = await drive.cursor();
    final count = seen.length;
    remote = await DriveJournal(
      drive,
      crypto!,
    ).read(remote, seen, selection, deferred);
    if (seen.length != count) _refreshSelection = true;
    _cursor = cursor;
  }

  bool get hasCloud => seen.isNotEmpty;
  int get profileCount =>
      (SyncProjection.expand(remote)['iptv_profiles'] as List? ?? []).length;
  bool hasSnapshot = false;
  bool _closing = false;
  bool _dirty = false;
  bool _refreshSelection = false;
  DateTime? _lastUpload;
  SyncSelection selection = SyncSelection();
  void _check() {
    if (_closing || _disposed) throw const SyncException('Disconnected.');
  }

  Future<void> toggle(SyncCategory category, bool enabled) async {
    if (busy || _closing) return;
    if (enabled) {
      selection.enabled.add(category);
      _cursor = null;
      _refreshSelection = true;
    } else {
      selection.enabled.remove(category);
    }
    status = !connected
        ? 'Not connected'
        : ready
        ? 'Connected'
        : 'Finish connection';
    await _persist();
    notifyListeners();
    if (ready && selection.enabled.isNotEmpty) {
      _nextAttempt = DateTime.fromMillisecondsSinceEpoch(0);
      _tick();
    }
  }

  void playbackStopped() {
    if (!ready ||
        !automatic ||
        error != null ||
        !selection.enabled.contains(SyncCategory.history)) {
      return;
    }
    _lastUpload = null;
    _changed('iptv_profiles', force: true);
  }

  void _changed(String key, {bool force = false}) {
    if (!ready || !connected || _closing || !LocalSyncAdapter.allowed(key)) {
      return;
    }
    if (!force &&
        key != 'iptv_profiles' &&
        !selection.enabled.contains(SyncCategory.forSection(key))) {
      return;
    }
    if (selection.enabled.isEmpty) return;
    _dirty = true;
    if (!busy && error == null) status = 'Connected';
    notifyListeners();
    _debounce ??= Timer(const Duration(seconds: 4), () async {
      _debounce = null;
      if (busy || !ready || _closing) return;
      busy = true;
      try {
        await _capture();
        if (error == null) {
          final progressOnly = pending.records.keys.every(
            (k) => SyncCategory.forRecord(k) == SyncCategory.history,
          );
          _nextAttempt = progressOnly && _lastUpload != null
              ? _lastUpload!.add(const Duration(minutes: 2))
              : DateTime.fromMillisecondsSinceEpoch(0);
        }
      } catch (e) {
        _failed(e);
      } finally {
        busy = false;
        notifyListeners();
      }
      if (pendingChanges > 0 || force) _tick();
    });
  }

  Map<String, Object?> _projection(Map<String, Object?> data) =>
      SyncProjection.flatten(selection.export(data));
  Map<String, Object?> _selected(Map<String, Object?> values) => {
    for (final e in values.entries)
      if (selection.includes(e.key)) e.key: e.value,
  };
  void _baseline(Map<String, Object?> current) {
    baseline.removeWhere((k, _) => selection.includes(k));
    baseline.addAll(current);
  }

  // Playback can update a large history. Do the projection, canonical
  // comparisons and revision calculation outside the frame isolate.
  static Future<(Map<String, Object?>, SyncDocument)> _diff(
    SyncSelection selected,
    Map<String, Object?> data,
    Map<String, Object?> prior,
    SyncDocument source,
    String deviceId,
  ) => Isolate.run(() {
    final projection = SyncProjection.flatten(selected.export(data));
    final delta = source.capture(
      {
        for (final e in prior.entries)
          if (selected.includes(e.key)) e.key: e.value,
      },
      projection,
      deviceId,
    );
    return (projection, delta);
  });

  Map<String, Object?>? _captured;
  Future<void> _capture({bool fresh = true}) async {
    _dirty = false;
    final data = await local.read(fresh: fresh);
    if (!fresh && identical(_captured, data)) return;
    final (current, delta) = await _diff(
      selection,
      data,
      baseline,
      document,
      device,
    );
    _captured = data;
    if (delta.records.isNotEmpty) {
      document.merge(delta);
      pending.merge(delta);
      pendingId = syncId();
      _baseline(current);
      await _persist();
    }
  }

  Future<void> choose(RestoreChoice choice) => _run(choice);
  Future<void> sync() => _run(null);
  Future<void> _run(RestoreChoice? choice) async {
    if (busy || _closing || !connected || (!ready && choice == null)) return;
    if (_serverRetryUntil?.isAfter(DateTime.now()) == true) {
      status = 'Waiting for Google retry interval';
      notifyListeners();
      return;
    }
    busy = true;
    error = null;
    status = 'Synchronizing';
    notifyListeners();
    try {
      if (selection.enabled.isEmpty) {
        throw const SyncException('Enable at least one category.');
      }
      if (choice == null) await _capture();
      final count = seen.length;
      await fetchRemote();
      _check();
      if (choice != null && seen.length != count) {
        throw const SyncException(
          'Drive changed during setup. Review the latest data and try again.',
        );
      }
      if (choice == RestoreChoice.replace && !hasCloud) {
        throw const SyncException('There is no cloud backup to restore.');
      }
      if (choice == null &&
          seen.length == count &&
          !_refreshSelection &&
          pendingChanges == 0 &&
          hasCloud) {
        await _syncRecordings(choice);
        await _success();
        return;
      }
      if (choice == null) await _capture(fresh: false);
      final before = await local.read(fresh: choice != null);
      final current = choice == null
          ? _selected(baseline)
          : _projection(before);
      if (choice == null && !identical(before, _captured)) {
        throw const SyncException(
          'Local changes are still being saved. Retrying.',
          retryable: true,
        );
      }
      final selectedRemote = selection.filter(remote);
      final work = SyncDocument.copy(document);
      final queue = SyncDocument.copy(pending);
      if (choice == RestoreChoice.keepLocal ||
          choice == RestoreChoice.replace) {
        work.records.removeWhere((k, _) => selection.includes(k));
        queue.records.removeWhere((k, _) => selection.includes(k));
        work.merge(selectedRemote);
        if (choice == RestoreChoice.keepLocal) {
          queue.merge(
            work.capture(
              SyncProjection.flatten(SyncProjection.expand(selectedRemote)),
              current,
              device,
              usePlaybackTimestamp: false,
            ),
          );
        }
      } else {
        if (choice == RestoreChoice.merge) {
          queue.merge(work.capture(_selected(baseline), current, device));
        }
        work.merge(selectedRemote);
      }
      final next = choice == RestoreChoice.keepLocal
          ? before
          : selection.materialize(work, before);
      // Only winning, enabled operations can leave this device.
      queue.records.removeWhere(
        (k, v) =>
            selection.includes(k) &&
            (canonical(work.records[k]?.toJson()) != canonical(v.toJson()) ||
                canonical(remote.records[k]?.toJson()) ==
                    canonical(v.toJson())),
      );
      final oldDocument = document,
          oldQueue = pending,
          oldBaseline = Map.of(baseline);
      final wasReady = ready, wasAuto = automatic;
      _transaction = syncId();
      final changed = await local.apply(
        next,
        before,
        transaction: _transaction,
        snapshot: choice != null,
        commit: () async {
          _check();
          document = work;
          pending = queue;
          _baseline(_projection(next));
          if (!ready) automatic = true;
          ready = true;
          try {
            await _persist();
          } catch (_) {
            document = oldDocument;
            pending = oldQueue;
            baseline = oldBaseline;
            ready = wasReady;
            automatic = wasAuto;
            rethrow;
          }
        },
      );
      if (changed) {
        if (choice != null) hasSnapshot = true;
        await onApplied?.call();
      }
      _check();
      final outgoing = selection.filter(pending);
      if (outgoing.records.isNotEmpty || !hasCloud) {
        final id = pendingId ??= syncId();
        await DriveJournal(drive, crypto!).publish(id, outgoing, seen);
        _check();
        remote.merge(outgoing);
        pending.records.removeWhere((k, _) => selection.includes(k));
        pendingId = null;
        _lastUpload = DateTime.now();
      }
      _refreshSelection = false;
      if (selection.enabled.contains(SyncCategory.recordings)) {
        // Commit settings before starting a potentially long media transfer.
        await _persist();
        await _syncRecordings(choice);
      }
      await _success();
    } catch (e) {
      _failed(e);
    } finally {
      busy = false;
      notifyListeners();
      if (_dirty) _changed('iptv_profiles', force: true);
    }
  }

  Future<void> _syncRecordings(RestoreChoice? choice) async {
    if (!selection.enabled.contains(SyncCategory.recordings)) return;
    final snapshot = await local.read(fresh: false);
    final transfer = RecordingSync(drive, crypto!, _recordingsSeen, _check, (
      label,
    ) {
      if (status == label) return;
      status = label;
      notifyListeners();
    });
    for (final profile in snapshot['iptv_profiles'] as List? ?? []) {
      await transfer.run(
        VideoRecordings.forScope(profile['id']),
        restore: choice == RestoreChoice.replace,
        keepLocal: choice == RestoreChoice.keepLocal,
      );
    }
    _check();
  }

  Future<void> _success() async {
    final time = DateTime.now();
    lastSync = time.toUtc().toIso8601String();
    _failures = 0;
    reauthorizationRequired = false;
    _serverRetryUntil = null;
    _nextAttempt = time.add(const Duration(minutes: 2));
    await _persist();
    status = _dirty ? 'Connected' : 'Up to date';
  }

  Future<void> undo() async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      final raw = await storage.read(key: LocalSyncAdapter.recoveryKey);
      if (raw == null) {
        throw const SyncException('No local snapshot available.');
      }
      automatic = false;
      if (connected) await _persist();
      final data = Map<String, Object?>.from(jsonDecode(raw));
      await local.apply(data, await local.read());
      await onApplied?.call();
      if (ready) await _capture();
      status = connected ? 'Connected' : 'Not connected';
      error = null;
    } catch (e) {
      _failed(e);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> disconnect({bool revoke = false}) async {
    if (_closing) return;
    _closing = true;
    unawaited(_schedule());
    automatic = false;
    _debounce?.cancel();
    _debounce = null;
    if (busy) {
      client.close();
      while (busy) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      client = http.Client();
      auth.client = client;
      drive = DriveSyncStore(client, auth);
    }
    busy = true;
    notifyListeners();
    try {
      try {
        await auth.disconnect(revoke: revoke);
      } finally {
        await newConnection();
        await storage.delete(key: stateKey);
        status = 'Not connected';
      }
    } catch (_) {
      error =
          'Could not confirm disconnection with Google. Check account permissions.';
    } finally {
      busy = false;
      _closing = false;
      notifyListeners();
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _debounce?.cancel();
    _network?.cancel();
    LocalStorageGate.onWrite = null;
    WidgetsBinding.instance.removeObserver(this);
    client.close();
    super.dispose();
  }
}
