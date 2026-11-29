import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/conversation_log_service.dart';
import '../services/sync_service.dart';
import '../services/user_profile_service.dart';

/// Sign in once on each device; the app stays signed in until Sign out.
class SyncSettingsScreen extends StatefulWidget {
  const SyncSettingsScreen({super.key});

  @override
  State<SyncSettingsScreen> createState() => _SyncSettingsScreenState();
}

class _SyncSettingsScreenState extends State<SyncSettingsScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _sync = SyncService();
  final _log = ConversationLogService();
  final _profileService = UserProfileService();
  bool _busy = false;
  String? _status;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<String> _runSync() async {
    final ok = await _sync.sync(_log, _profileService);
    if (!ok) return 'Sync failed: ${_sync.lastError}';
    final count = (await _log.readAll()).length;
    return 'Synced. $count messages on this device.';
  }

  Future<void> _signIn() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (_busy || email.isEmpty || password.isEmpty) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    var status = await _sync.signIn(email, password);
    if (status == null) {
      TextInput.finishAutofillContext();
      _password.clear();
      status = await _runSync();
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = status;
    });
  }

  Future<void> _syncNow() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    final status = await _runSync();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = status;
    });
  }

  List<Widget> _signInForm() => [
        const Text(
          'Sign in to sync your chats and profile across your devices. '
          'You will stay signed in on this device until you sign out.',
        ),
        const SizedBox(height: 16),
        AutofillGroup(
          child: Column(
            children: [
              TextField(
                controller: _email,
                decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder()),
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.username],
                textCapitalization: TextCapitalization.none,
                autocorrect: false,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()),
                obscureText: true,
                autofillHints: const [AutofillHints.password],
                autocorrect: false,
                enableSuggestions: false,
                onSubmitted: (_) => _signIn(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ElevatedButton(onPressed: _busy ? null : _signIn, child: const Text('Sign in & sync')),
      ];

  List<Widget> _signedInView() => [
        Text('Signed in as ${SyncService.email}'),
        const SizedBox(height: 8),
        SelectableText('User UID: ${SyncService.uid}'),
        const SizedBox(height: 16),
        ElevatedButton(onPressed: _busy ? null : _syncNow, child: const Text('Sync now')),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy
              ? null
              : () {
                  SyncService.signOut();
                  setState(() => _status = 'Signed out. Chats on this device were not deleted.');
                },
          child: const Text('Sign out'),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sync across devices')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ...(SyncService.isSignedIn ? _signedInView() : _signInForm()),
          if (_busy) ...[
            const SizedBox(height: 12),
            const Center(child: CircularProgressIndicator()),
          ],
          if (_status != null) ...[
            const SizedBox(height: 12),
            SelectableText(_status!),
          ],
        ],
      ),
    );
  }
}
