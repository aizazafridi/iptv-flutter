import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:qr_flutter/qr_flutter.dart';
import '../cloud/cloud_sync.dart';
import '../cloud/google_tv_auth.dart';
import '../cloud/sync_config.dart';
import '../cloud/sync_categories.dart';
import 'settings_controls.dart';

class DriveMark extends StatelessWidget {
  final double size;
  const DriveMark({super.key, this.size = 36});
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _DrivePainter()),
  );
}

class _DrivePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    void band(Color color, List<Offset> points) => canvas.drawPath(
      Path()..addPolygon(points, true),
      Paint()..color = color,
    );
    band(const Color(0xff34a853), const [
      Offset(33, 6),
      Offset(50, 35),
      Offset(17, 93),
      Offset(0, 64),
    ]);
    band(const Color(0xfffbbc04), const [
      Offset(33, 6),
      Offset(67, 6),
      Offset(100, 64),
      Offset(66, 64),
    ]);
    band(const Color(0xff4285f4), const [
      Offset(34, 64),
      Offset(100, 64),
      Offset(83, 93),
      Offset(17, 93),
    ]);
  }

  @override
  bool shouldRepaint(_DrivePainter oldDelegate) => false;
}

class GoogleDeviceAuthScreen extends StatefulWidget {
  final GoogleTvAuth auth;
  const GoogleDeviceAuthScreen(this.auth, {super.key});
  @override
  State<GoogleDeviceAuthScreen> createState() => _GoogleDeviceAuthScreenState();
}

class _GoogleDeviceAuthScreenState extends State<GoogleDeviceAuthScreen> {
  DeviceAuthorization? request;
  Timer? timer;
  String? error;
  @override
  void initState() {
    super.initState();
    connect();
  }

  Future<void> connect() async {
    request?.cancel();
    timer?.cancel();
    setState(() {
      request = null;
      error = null;
    });
    try {
      final code = await widget.auth.begin();
      if (!mounted) return;
      setState(() => request = code);
      timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
      if (await widget.auth.authorize(code) && mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      timer?.cancel();
      if (mounted) {
        setState(
          () => error = e is SyncException
              ? e.message
              : 'Could not connect. Try again.',
        );
      }
    }
  }

  @override
  void dispose() {
    request?.cancel();
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final code = request;
    final seconds =
        code?.expires.difference(DateTime.now()).inSeconds.clamp(0, 3600) ?? 0;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const DriveMark(),
                const Text(
                  'Connect to Google Drive',
                  style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
                ),
                const Text(
                  'Sync privately across devices. Scan or open the link on a phone or computer.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 18),
                if (error != null)
                  Text(error!, textAlign: TextAlign.center)
                else if (code == null)
                  const CircularProgressIndicator()
                else
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 32,
                    runSpacing: 12,
                    children: [
                      QrImageView(
                        data: code.completeUrl ?? code.verificationUrl,
                        size: 210,
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.all(16),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            code.verificationUrl,
                            style: const TextStyle(fontSize: 20),
                          ),
                          Text(
                            code.userCode,
                            style: const TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 3,
                            ),
                          ),
                          Text(
                            'Expires in ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                          ),
                          const Text('Waiting for authorization…'),
                        ],
                      ),
                    ],
                  ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 20,
                  children: [
                    OutlinedButton(
                      autofocus: true,
                      onPressed: () {
                        request?.cancel();
                        Navigator.pop(context, false);
                      },
                      child: const Text('Cancel'),
                    ),
                    if (error != null)
                      FilledButton(
                        onPressed: connect,
                        child: const Text('Retry'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class CloudSyncSettings extends StatefulWidget {
  const CloudSyncSettings({super.key});
  @override
  State<CloudSyncSettings> createState() => _CloudSyncSettingsState();
}

class _CloudSyncSettingsState extends State<CloudSyncSettings> {
  final sync = CloudSync.instance;
  String? message;
  bool working = false;
  Completer<void>? desktopCancel;
  Uri? browserLink;
  Future<void> copySignInLink() async {
    final link = browserLink;
    if (link == null) return;
    await Clipboard.setData(ClipboardData(text: link.toString()));
    if (!mounted || browserLink != link) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Link copied. Paste it into a private browser window on this PC. Keep Stremora open and do not share the link.',
        ),
      ),
    );
  }

  void cancelSignIn() {
    final cancel = desktopCancel;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
  }

  @override
  void dispose() {
    cancelSignIn();
    super.dispose();
  }

  Future<void> run(Future<void> Function() fn) async {
    if (working) return;
    setState(() {
      working = true;
      message = null;
    });
    try {
      await fn();
    } catch (e) {
      message = e is SyncException
          ? e.message
          : 'Could not complete this step. Check your connection and retry.';
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<bool> confirm(String title, String detail) async =>
      mounted &&
      await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: Text(title),
              content: Text(detail),
              actions: [
                TextButton(
                  autofocus: true,
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: const Text('Confirm'),
                ),
              ],
            ),
          ) ==
          true;

  Future<void> connect() async {
    await sync.initialize();
    if (!sync.initialized) {
      throw const SyncException('Cannot read secure storage. Retry.');
    }
    if (sync.connected) return;
    if (!mounted) return;
    final desktop = Theme.of(context).platform == TargetPlatform.windows;
    await sync.newConnection(preserveSelection: true);
    if (!mounted) return;
    if (desktop) {
      final cancellation = Completer<void>();
      setState(() => desktopCancel = cancellation);
      try {
        await sync.auth.authorizeDesktop(
          cancellation.future,
          onBrowserLink: (link) {
            if (mounted) setState(() => browserLink = link);
          },
        );
      } finally {
        desktopCancel = null;
      }
    } else if (await sync.auth.isTV()) {
      if (!mounted) return;
      if (await Navigator.push<bool>(
            context,
            MaterialPageRoute(
              builder: (_) => GoogleDeviceAuthScreen(sync.auth),
            ),
          ) !=
          true) {
        return;
      }
    } else {
      await sync.auth.authorizeMobile();
    }
    if (!mounted) return;
    setState(() {});
    await setup();
  }

  Future<void> setup() async {
    final exists = (await sync.drive.list()).any(
      (f) => !f.name.startsWith('streamora_sync_part_'),
    );
    if (!mounted) return;
    final password = await showDialog<(String, bool)>(
      context: context,
      builder: (_) => _Passphrase(
        exists,
        sync.selection.enabled.contains(SyncCategory.credentials),
      ),
    );
    if (password == null || !mounted) return;
    await sync.toggle(SyncCategory.credentials, password.$2);
    await sync.unlock(password.$1);
    if (!mounted) return;
    final local = await sync.local.read();
    if (!mounted) return;
    if (!sync.hasCloud) {
      if (await confirm(
        'Start syncing with ${sync.auth.account ?? 'Google Drive'}?',
        'Upload selected data from this device, including data retained after any previous account disconnect. Automatic sync will start.',
      )) {
        await sync.choose(RestoreChoice.merge);
      }
      return;
    }
    if (local.isEmpty ||
        (local.length == 1 &&
            (local['iptv_profiles'] as List?)?.isEmpty == true)) {
      await sync.choose(RestoreChoice.replace);
      return;
    }
    final choice = await showDialog<RestoreChoice>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('Google Drive · ${sync.profileCount} profiles'),
        children: [
          for (final entry in const {
            RestoreChoice.merge: 'Merge local and cloud data (Recommended)',
            RestoreChoice.replace: 'Restore from Google Drive',
            RestoreChoice.keepLocal: 'Replace cloud data with this device',
          }.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, entry.key),
              child: Text(entry.value),
            ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == RestoreChoice.merge || await replacement(choice)) {
      await sync.choose(choice);
    }
  }

  Future<bool> replacement(RestoreChoice choice) =>
      choice == RestoreChoice.replace
      ? confirm(
          'Restore from Google Drive?',
          'Replace selected local data with the Drive copy (${sync.profileCount} profiles). Recordings are added without deleting local videos. The recovery snapshot excludes videos. Reopen your profile to refresh its catalog.',
        )
      : confirm(
          'Replace cloud data?',
          'Selected categories on this device will replace the synced versions for all devices. This can remove synced profiles and history.',
        );
  Future<void> restore() async {
    await sync.preparePreview();
    if (!sync.hasCloud) throw const SyncException('No cloud data found.');
    if (await replacement(RestoreChoice.replace)) {
      await sync.choose(RestoreChoice.replace);
    }
  }

  Future<void> manage() async {
    await sync.initialize();
    if (!sync.initialized) {
      throw const SyncException('Cannot load sync settings.');
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (c) => Scaffold(
          appBar: AppBar(title: const Text('What to sync')),
          body: SafeArea(
            child: ListenableBuilder(
              listenable: sync,
              builder: (_, _) => ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  const Text(
                    'Turning a category off keeps existing copies on this device and in Drive. Profiles identify the playlist and its saved items.',
                  ),
                  for (final category in SyncCategory.values)
                    SwitchListTile(
                      autofocus: category == SyncCategory.profiles,
                      title: Text(category.label),
                      subtitle: category == SyncCategory.recordings
                          ? const Text(
                              'Completed Live TV, movie and series videos for matching profiles. Uses Drive space, device storage and data. Deleting a local copy does not delete the Drive copy.',
                            )
                          : category == SyncCategory.credentials
                          ? const Text(
                              'Includes private URLs, IPTV usernames and passwords. When off, enter them on each new device.',
                            )
                          : null,
                      value: sync.selection.enabled.contains(category),
                      onChanged: sync.busy
                          ? null
                          : (value) async {
                              if (category == SyncCategory.recordings &&
                                  value) {
                                if (!await confirm(
                                  'Sync recordings?',
                                  'Upload completed videos encrypted with your sync passphrase and download videos for matching profiles. Large recordings may use significant bandwidth and storage. Only sync recordings you have permission to copy.',
                                )) {
                                  return;
                                }
                              }
                              if (!c.mounted) return;
                              if (category == SyncCategory.credentials &&
                                  value) {
                                final ok = await showDialog<bool>(
                                  context: c,
                                  builder: (d) => AlertDialog(
                                    title: const Text(
                                      'Sync encrypted credentials?',
                                    ),
                                    content: const Text(
                                      'Your passphrase will protect private URLs and IPTV login details on Drive. Turning this off later leaves past encrypted copies in Drive.',
                                    ),
                                    actions: [
                                      TextButton(
                                        autofocus: true,
                                        onPressed: () =>
                                            Navigator.pop(d, false),
                                        child: const Text('Cancel'),
                                      ),
                                      FilledButton(
                                        onPressed: () => Navigator.pop(d, true),
                                        child: const Text('Enable'),
                                      ),
                                    ],
                                  ),
                                );
                                if (ok != true) return;
                              }
                              await sync.toggle(category, value);
                            },
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> disconnect() async {
    final revoke = await showDialog<bool>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Disconnect Google Account?'),
        children: [
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              'Local and cloud data are kept. Revoking Google access can affect other devices.',
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Disconnect this device'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Disconnect and revoke Google access'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (revoke != null) await sync.disconnect(revoke: revoke);
  }

  Widget action(
    String label,
    IconData icon,
    Future<void> Function() fn, {
    bool first = false,
    bool interrupt = false,
  }) => SettingsRow(
    label,
    icon: icon,
    autofocus: first,
    destructive: interrupt,
    onTap: () {
      if (interrupt && sync.busy && sync.ready) {
        disconnect();
      } else if (!sync.busy && !working) {
        run(fn);
      }
    },
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sync,
    builder: (_, _) {
      final last = DateTime.tryParse(sync.lastSync ?? '')?.toLocal();
      final date = MaterialLocalizations.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsGroup('Google Drive', [
            SettingsRow(
              sync.auth.account ?? 'Google Drive',
              leading: const DriveMark(),
              detail: working && !sync.ready
                  ? 'Connecting'
                  : sync.connected
                  ? sync.status
                  : 'Not connected',
            ),
            if (browserLink != null) ...[
              SettingsRow(
                'Copy sign-in link',
                detail:
                    'If Google shows error 400, paste this link into an InPrivate or Incognito window on this PC within five minutes.',
                icon: Icons.copy,
                onTap: copySignInLink,
              ),
              SettingsRow(
                'Cancel browser sign-in',
                icon: Icons.close,
                onTap: cancelSignIn,
              ),
            ],
            if (!sync.connected && desktopCancel != null)
              const SettingsRow('Waiting for Google sign-in')
            else if (!sync.connected)
              SettingsRow(
                'Connect to Google Drive',
                autofocus: true,
                icon: Icons.cloud_outlined,
                detail:
                    'Choose what to sync below. Recordings and IPTV credentials are off by default.',
                onTap: () => run(connect),
              )
            else if (!sync.ready)
              action(
                'Finish connection',
                Icons.lock_outline,
                setup,
                first: true,
              )
            else ...[
              SettingsRow(
                'Automatic synchronization',
                autofocus: true,
                toggle: sync.automatic,
                onTap: () {
                  if (!working && !sync.busy) {
                    run(() => sync.setAutomatic(!sync.automatic));
                  }
                },
              ),
              SettingsRow(
                'Last successful sync',
                value: last == null
                    ? 'Never'
                    : '${date.formatMediumDate(last)} ${date.formatTimeOfDay(TimeOfDay.fromDateTime(last))}',
              ),
              SettingsRow(
                'Pending changes',
                value: sync.pendingChanges.toString(),
              ),
            ],
          ]),
          if (sync.busy || working) const LinearProgressIndicator(),
          if (message != null || sync.error != null)
            Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                (message ?? sync.error)!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          SettingsGroup('Data and recovery', [
            action('What to sync', Icons.tune, manage),
            if (sync.connected) ...[
              if (sync.ready) action('Sync Now', Icons.sync, sync.sync),

              if (sync.ready)
                action(
                  'Restore from Google Drive',
                  Icons.cloud_download_outlined,
                  restore,
                ),
              action(
                'Disconnect Google Account',
                Icons.link_off,
                disconnect,
                interrupt: true,
              ),
            ],
            if (sync.hasSnapshot)
              action('Recover local snapshot', Icons.restore, () async {
                if (await confirm(
                  'Recover local snapshot?',
                  'Replace local data with the pre-restore copy and pause automatic sync.',
                )) {
                  await sync.undo();
                }
              }),
          ]),
        ],
      );
    },
  );
}

class _Passphrase extends StatefulWidget {
  final bool exists;
  final bool includeCredentials;
  const _Passphrase(this.exists, this.includeCredentials);
  @override
  State<_Passphrase> createState() => _PassphraseState();
}

class _PassphraseState extends State<_Passphrase> {
  late bool credentials = widget.includeCredentials;
  final first = TextEditingController(), second = TextEditingController();
  String? error;
  @override
  void dispose() {
    first.dispose();
    second.dispose();
    super.dispose();
  }

  void submit() {
    if (first.text.length < 12 || !widget.exists && first.text != second.text) {
      setState(
        () => error = 'Use at least 12 characters and check the entries.',
      );
      return;
    }
    Navigator.pop(context, (first.text, credentials));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      widget.exists ? 'Unlock cloud data' : 'Create a sync passphrase',
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'All synced data is encrypted. Use the same passphrase on every device. It cannot be recovered from Google Drive.',
        ),
        TextField(
          autofocus: true,
          controller: first,
          obscureText: true,
          decoration: InputDecoration(
            labelText: 'Passphrase (12+ characters)',
            errorText: error,
          ),
        ),
        if (!widget.exists)
          TextField(
            controller: second,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Confirm passphrase'),
          ),
        CheckboxListTile(
          value: credentials,
          onChanged: (v) => setState(() => credentials = v == true),
          title: const Text('Sync encrypted IPTV credentials'),
          subtitle: const Text(
            'Includes private playlist URLs and passwords. Leave off to enter them on each device.',
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: submit, child: const Text('Continue')),
    ],
  );
}
