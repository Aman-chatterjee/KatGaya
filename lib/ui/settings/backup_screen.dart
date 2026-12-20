import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../backup/backup.dart';
import '../../core/phone_files.dart';
import '../../core/vault.dart';
import '../scopes.dart';
import '../widgets/dialogs.dart';
import '../widgets/hiding_scaffold.dart';

/// Encrypted backups to a folder on the phone, weekly when you open the
/// app, and restoring one (on this phone or a new one).
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, this.backup, this.vault = const Vault(), this.files = const PhoneFiles()});

  /// For tests; the app's own otherwise.
  final Backup? backup;
  final Vault vault;
  final PhoneFiles files;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  Backup get _backup => widget.backup ?? Backup.instance;
  bool _busy = false;

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<T?> _working<T>(Future<T> Function() job) async {
    setState(() => _busy = true);
    try {
      return await job();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Asks for a PIN. [check]: it must be this phone's app PIN.
  Future<String?> _askPin({required String title, required String message, required bool check}) =>
      showKatDialog<String>(
        context: context,
        builder: (_) => _PinDialog(title: title, message: message, check: check ? widget.vault : null),
      );

  Future<void> _turnOn() async {
    final repo = RepoScope.read(context);
    final pin = await _askPin(
      title: 'Your app PIN',
      message: 'Backups are locked with your app PIN. You\'ll need it to restore one, on this phone or a new one.',
      check: true,
    );
    if (pin == null || !mounted) return;
    final folder = await _pickFolder();
    if (folder == null || !mounted) return;
    await _working(() async {
      await _backup.setPin(repo, pin);
      _backup.setFolder(repo, folder.$1, folder.$2);
    });
    await _runNow();
  }

  Future<(String, String)?> _pickFolder() async {
    try {
      return await widget.files.pickFolder();
    } catch (e) {
      if (mounted) _say('Couldn\'t use that folder: $e');
      return null;
    }
  }

  Future<void> _changeFolder() async {
    final repo = RepoScope.read(context);
    final folder = await _pickFolder();
    if (folder == null || !mounted) return;
    _backup.setFolder(repo, folder.$1, folder.$2);
    await _runNow();
  }

  Future<void> _runNow() async {
    final repo = RepoScope.read(context);
    try {
      final name = await _working(() => _backup.run(repo));
      if (mounted) _say('Backed up: $name');
    } on BackupError catch (e) {
      if (mounted) _say(e.message);
    }
  }

  Future<void> _turnOff() async {
    final repo = RepoScope.read(context);
    final ok = await showKatDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Turn off backups?'),
        content: const Text('KatGaya stops making weekly backups. Backup files already saved stay where they are.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Turn off')),
        ],
      ),
    );
    if (ok == true) _backup.turnOff(repo);
  }

  Future<void> _restore() async {
    final repo = RepoScope.read(context);
    (String, Uint8List)? picked;
    try {
      picked = await widget.files.pick();
    } catch (e) {
      _say('Couldn\'t open the file: $e');
      return;
    }
    if (picked == null || !mounted) return;
    if (BackupFormat.read(picked.$2) == null) {
      _say('That isn\'t a KatGaya backup file.');
      return;
    }
    final file = picked.$2;
    (BackupContents, RestoreCopy)? opened;
    while (opened == null) {
      final pin = await _askPin(
        title: 'PIN of the backup',
        message: 'The app PIN you had when this backup was made.',
        check: false,
      );
      if (pin == null || !mounted) return;
      try {
        opened = await _working(() => _backup.open(repo, file, pin));
      } on WrongBackupPin {
        if (!mounted) return;
        _say('That PIN doesn\'t open this backup.');
      } on BackupError catch (e) {
        if (mounted) _say(e.message);
        return;
      } catch (e) {
        if (mounted) _say('Couldn\'t read the backup: $e');
        return;
      }
    }
    if (!mounted) {
      opened.$2.discard();
      return;
    }
    final (what, copy) = opened;
    final ok = await showKatDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded),
        title: const Text('Replace everything?'),
        content: Text(
          'The backup from ${DateFormat('d MMM yyyy, h:mm a').format(what.madeAt)} has '
          '${what.transactions} transactions and ${what.accounts} accounts.\n\n'
          'Everything in KatGaya on this phone is replaced with it. Anything added since that backup is lost. '
          'This can\'t be undone.\n\n'
          'Email passwords aren\'t in backups: connect Gmail again afterwards.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) {
      copy.discard();
      return;
    }
    try {
      await _working(() async => _backup.restore(repo, copy));
      if (mounted) _say('Restored the backup from ${DateFormat('d MMM yyyy').format(what.madeAt)}.');
    } catch (e) {
      if (mounted) _say('Couldn\'t restore; nothing was changed. $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final repo = RepoScope.of(context);
    final on = _backup.isOn(repo);
    final last = _backup.last(repo);
    final problem = _backup.problem(repo);
    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Backup')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (_busy) const LinearProgressIndicator(),
          Card(
            color: theme.colorScheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(on ? Icons.cloud_done_outlined : Icons.backup_outlined,
                          color: on ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(on ? 'Weekly backups are on' : 'Backups are off',
                            style: theme.textTheme.titleMedium),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (on) ...[
                    Text('Folder: ${_backup.folderName(repo) ?? ''}', style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 2),
                    Text(
                      last == null
                          ? 'No backup yet.'
                          : 'Last backup ${DateFormat('d MMM yyyy, h:mm a').format(last)}'
                              '${_backup.lastName(repo) == null ? '' : ' · ${_backup.lastName(repo)}'}',
                      style: muted,
                    ),
                    if (problem != null) ...[
                      const SizedBox(height: 8),
                      Text(problem, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
                    ],
                  ] else
                    Text(
                      'A backup is one file with everything in KatGaya, encrypted with your app PIN. '
                      'Once a week, when you open KatGaya, a new one is saved to a folder you pick.',
                      style: muted,
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: on
                        ? [
                            FilledButton.icon(
                                onPressed: _busy ? null : _runNow,
                                icon: const Icon(Icons.backup_outlined),
                                label: const Text('Back up now')),
                            OutlinedButton(onPressed: _busy ? null : _changeFolder, child: const Text('Change folder')),
                            TextButton(onPressed: _busy ? null : _turnOff, child: const Text('Turn off')),
                          ]
                        : [
                            FilledButton.icon(
                                onPressed: _busy ? null : _turnOn,
                                icon: const Icon(Icons.backup_outlined),
                                label: const Text('Turn on backups')),
                          ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: const Icon(Icons.settings_backup_restore),
            title: const Text('Restore from a backup'),
            subtitle: const Text('On a new phone, or to go back to an earlier copy'),
            onTap: _busy ? null : _restore,
          ),
          const SizedBox(height: 12),
          Text(
            '• Pick a folder that goes off the phone too (e.g. one Google Drive or your PC syncs), '
            'or copy the files somewhere now and then. A backup only on this phone won\'t help if the phone is lost.\n'
            '• Restoring needs the app PIN you had when the backup was made. If you change your PIN, '
            'new backups use the new one.\n'
            '• Email passwords aren\'t in backups; they stay in this phone\'s secure storage.',
            style: muted,
          ),
        ],
      ),
    );
  }
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.title, required this.message, this.check});

  final String title;
  final String message;

  /// Checks the PIN is this phone's app PIN.
  final Vault? check;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _pin = TextEditingController();
  String? _error;
  bool _checking = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    final pin = _pin.text;
    if (pin.length < 4) return setState(() => _error = 'Enter the whole PIN.');
    final vault = widget.check;
    if (vault != null) {
      setState(() => _checking = true);
      final r = await vault.unlockWithPin(pin);
      if (!mounted) return;
      setState(() => _checking = false);
      if (!r.ok) {
        _pin.clear();
        return setState(() => _error = r.failure == UnlockFailure.lockedOut
            ? 'Too many wrong PINs. Try again in ${r.lockout.inSeconds} s.'
            : 'That isn\'t your app PIN.');
      }
    }
    if (mounted) Navigator.pop(context, pin);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.message),
            const SizedBox(height: 16),
            TextField(
              controller: _pin,
              autofocus: true,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(12)],
              decoration: InputDecoration(labelText: 'PIN', errorText: _error, border: const OutlineInputBorder()),
              onSubmitted: (_) => _done(),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _checking ? null : _done, child: const Text('OK')),
        ],
      );
}
