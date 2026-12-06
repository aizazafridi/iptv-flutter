import 'dart:async';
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
  late final http.Client client;
  late final GoogleTvAuth auth;
  late final DriveSyncStore drive;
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
  String device = syncId();
  String? pendingId;
  SyncCrypto? crypto;
  bool ready = false, automatic = false, busy = false, initialized = false;
  bool get connected => auth.connected;
  bool reauthorizationRequired = false;
  bool _disposed = false;
  String status = 'Not Connected';
  String? error, lastSync, lastBackup;
  int conflicts = 0;
  int get pendingChanges => pending.records.length;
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
      await local.recover();
      await auth.load();
      final raw = await storage.read(key: stateKey);
      if (connected && raw != null) {
        final state = jsonDecode(raw);
        document = SyncDocument.fromJson(state['document']);
        remote = SyncDocument.fromJson(state['remote']);
        pending = SyncDocument.fromJson(state['pending']);
        baseline = Map<String, Object?>.from(state['baseline']);
        seen.addAll(Map<String, String>.from(state['seen']));
        device = state['device'];
        pendingId = state['pendingId'];
        automatic = state['automatic'] == true;
        ready = state['ready'] == true;
        lastSync = state['lastSync'];
        lastBackup = state['lastBackup'];
        final password = await storage.read(key: passphraseKey);
        if (password != null) {
          crypto = SyncCrypto(password, salt: state['salt']);
        }
        ready = ready && crypto != null;
      }
      status = connected
          ? (ready ? 'Connected' : 'Finish connection')
          : 'Not Connected';
      WidgetsBinding.instance.addObserver(this);
      _timer = Timer.periodic(const Duration(seconds: 30), (_) => _tick());
      initialized = true;
      LocalStorageGate.onWrite = (key) {
        if (!connected || !ready || !LocalSyncAdapter.allowed(key)) return;
        _debounce?.cancel();
        _debounce = Timer(const Duration(seconds: 3), () async {
          if (busy) return;
          busy = true;
          try {
            await _capture();
            if (pendingChanges > 0 && !reauthorizationRequired) {
              status = 'Changes Pending';
            }
          } catch (e) {
            _failed(e);
          } finally {
            busy = false;
          }
          notifyListeners();
        });
      };
    } catch (_) {
      error =
          'Cloud Sync could not load local recovery or connection data. Retry before restoring.';
      status = 'Sync Failed';
      _initializing = null;
    }
    notifyListeners();
  }

  Future<void> _persist() => storage.write(
    key: stateKey,
    value: jsonEncode({
      'document': document.toJson(),
      'remote': remote.toJson(),
      'pending': pending.toJson(),
      'baseline': baseline,
      'seen': seen,
      'device': device,
      'pendingId': pendingId,
      'automatic': automatic,
      'ready': ready,
      'lastSync': lastSync,
      'lastBackup': lastBackup,
      'salt': crypto?.salt,
    }),
  );
  void _tick() {
    if (!_disposed &&
        connected &&
        ready &&
        automatic &&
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
    if (state == AppLifecycleState.resumed) {
      _failures = 0;
      _nextAttempt =
          _serverRetryUntil ?? DateTime.fromMillisecondsSinceEpoch(0);
      _tick();
    }
  }

  void _failed(Object exception) {
    final e = exception is SyncException
        ? exception
        : const SyncException(
            'Cloud Sync failed. Your local settings are still saved. Retry.',
          );
    error = e.message;
    reauthorizationRequired = e.reconnect;
    status = e.reconnect
        ? 'Reauthorization Required'
        : e.retryable
        ? 'Offline / Retry pending'
        : 'Sync Failed';
    _failures++;
    // Five automatic retries, then wait for a manual retry or resume.
    _nextAttempt = DateTime.now().add(
      e.retryable && _failures <= 5
          ? Duration(seconds: 30 * (1 << _failures))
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
    automatic = enabled;
    await _persist();
    notifyListeners();
    if (enabled) {
      _failures = 0;
      _nextAttempt = DateTime.fromMillisecondsSinceEpoch(0);
      _tick();
    }
  }

  Future<void> newConnection() async {
    // Deliberately start a new namespace on every sign-in. A cancelled setup or
    // an account switch cannot upload the previous account's queue/cache.
    document = SyncDocument();
    remote = SyncDocument();
    pending = SyncDocument();
    baseline = {};
    seen.clear();
    device = syncId();
    pendingId = null;
    ready = automatic = false;
    crypto = null;
    lastSync = lastBackup = null;
    error = null;
    reauthorizationRequired = false;
    status = 'Finish connection';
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
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<SyncDocument> fetchRemote() async {
    final cipher = crypto;
    if (cipher == null) {
      throw const SyncException('Enter your sync passphrase first.');
    }
    final files = await drive.list();
    var downloaded = 0;
    final candidate = SyncDocument.copy(remote);
    final nextSeen = Map<String, String>.of(seen);
    for (final file in files) {
      if (!RegExp(r'^streamora_sync_[a-f0-9]{32}\.json$').hasMatch(file.name)) {
        throw const SyncException(
          'Unrecognized cloud format. Update Streamora before syncing.',
        );
      }
      if (seen[file.id] == file.version) continue;
      downloaded += file.size;
      if (downloaded > 32 * 1024 * 1024) {
        throw const SyncException(
          'Cloud history is too large for one safe restore. No data was replaced.',
        );
      }
      final decoded = await cipher.decrypt(await drive.download(file));
      if ('streamora_sync_${decoded['batchId']}.json' != file.name) {
        throw const SyncException('Cloud batch identity is invalid.');
      }
      final changes = SyncDocument.fromJson(decoded);
      // Validate paths before merging, including tombstones.
      for (final key in changes.records.keys) {
        if (!LocalSyncAdapter.allowed(
          (jsonDecode(key) as List).first as String,
        )) {
          throw const SyncException(
            'Cloud data contains an unsupported section.',
          );
        }
      }
      conflicts += candidate.merge(changes);
      nextSeen[file.id] = file.version;
    }
    LocalSyncAdapter.validate(SyncProjection.expand(candidate));
    remote = candidate;
    seen
      ..clear()
      ..addAll(nextSeen);
    return candidate;
  }

  Map<String, int> preview() {
    final data = SyncProjection.expand(remote);
    return {
      'Profiles / playlists': (data['iptv_profiles'] as List? ?? []).length,
      'Saved data sections': data.length,
      'Cloud change records': remote.records.length,
    };
  }

  Future<void> _capture() async {
    final data = await local.read();
    final current = SyncProjection.flatten(data);
    final delta = document.capture(baseline, current, device);
    if (delta.records.isNotEmpty) {
      pending.merge(delta);
      // Once captured, the durable queue survives process death and offline use.
      pendingId = syncId();
      baseline = current;
      await _persist();
    }
  }

  Future<void> choose(RestoreChoice choice) async {
    if (busy) return;
    busy = true;
    error = null;
    status = 'Syncing';
    notifyListeners();
    try {
      await fetchRemote();
      final before = await local.read();
      final localProjection = SyncProjection.flatten(before);
      if (choice == RestoreChoice.replace) {
        document = SyncDocument.copy(remote);
        pending = SyncDocument();
        pendingId = null;
      } else if (choice == RestoreChoice.keepLocal) {
        document = SyncDocument.copy(remote);
        pending = document.capture(
          SyncProjection.flatten(SyncProjection.expand(remote)),
          localProjection,
          device,
          usePlaybackTimestamp: false,
        );
        pendingId = pending.records.isEmpty ? null : syncId();
      } else {
        if (!ready) {
          baseline = {};
          document = SyncDocument();
          pending = SyncDocument();
        }
        await _capture();
        conflicts += document.merge(remote);
      }
      final next = SyncProjection.expand(document);
      LocalSyncAdapter.validate(next);
      if (await local.apply(next, before)) await onApplied?.call();
      baseline = SyncProjection.flatten(next);
      ready = true;
      automatic = true;
      await _persist();
      await _upload();
      lastSync = DateTime.now().toUtc().toIso8601String();
      status = conflicts > 0 ? 'Synced — conflicts resolved' : 'Up to Date';
      await _persist();
    } catch (e) {
      _failed(e);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _upload({bool checkpoint = false}) async {
    if (pending.records.isEmpty) return;
    if (!checkpoint &&
        pending.records.entries.every(
          (e) =>
              remote.records[e.key] != null &&
              canonical(remote.records[e.key]!.toJson()) ==
                  canonical(e.value.toJson()),
        )) {
      pending = SyncDocument();
      pendingId = null;
      await _persist();
      return;
    }
    final id = pendingId ??= syncId();
    // Retry after an ambiguous network result is idempotent: all matching file
    // IDs are downloaded by fetchRemote, and operation identities merge once.
    final payload = {...pending.toJson(), 'batchId': id};
    await drive.upload(id, await crypto!.encrypt(payload));
    remote.merge(pending);
    pending = SyncDocument();
    pendingId = null;
    await _persist();
  }

  Future<void> sync({bool backup = false}) async {
    if (busy || !connected || !ready) return;
    if (_serverRetryUntil?.isAfter(DateTime.now()) == true) {
      status = 'Waiting for Google retry interval';
      notifyListeners();
      return;
    }
    busy = true;
    error = null;
    status = 'Syncing';
    notifyListeners();
    try {
      await _capture();
      await fetchRemote();
      // Capture again after network I/O so local edits made while downloading
      // have a revision newer than the remote records just observed.
      conflicts += document.merge(remote);
      await _capture();
      final before = await local.read();
      if (canonical(SyncProjection.flatten(before)) != canonical(baseline)) {
        throw const SyncException(
          'Local data changed during sync. Retry to include it.',
          retryable: true,
        );
      }
      final next = SyncProjection.expand(document);
      LocalSyncAdapter.validate(next);
      if (await local.apply(next, before)) await onApplied?.call();
      baseline = SyncProjection.flatten(next);
      await _persist();
      await _upload();
      if (backup) {
        // Manual backup is an independently restorable encrypted checkpoint.
        pending = SyncDocument.copy(document);
        pendingId = syncId();
        await _persist();
        await _upload(checkpoint: true);
      }
      lastSync = DateTime.now().toUtc().toIso8601String();
      if (backup) lastBackup = lastSync;
      _failures = 0;
      _serverRetryUntil = null;
      _nextAttempt = DateTime.now().add(const Duration(minutes: 2));
      status = conflicts > 0 ? 'Synced — conflicts resolved' : 'Up to Date';
      await _persist();
    } catch (e) {
      _failed(e);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> disconnect({bool revoke = false}) async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      await auth.disconnect(revoke: revoke);
      await storage.delete(key: stateKey);
      await storage.delete(key: passphraseKey);
      ready = automatic = false;
      crypto = null;
      document = SyncDocument();
      remote = SyncDocument();
      pending = SyncDocument();
      baseline = {};
      seen.clear();
      pendingId = null;
      lastSync = lastBackup = null;
      error = null;
      reauthorizationRequired = false;
      status = 'Not Connected';
    } catch (e) {
      _failed(e);
    } finally {
      busy = false;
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
