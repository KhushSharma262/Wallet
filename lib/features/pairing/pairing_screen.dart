import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'wallet_status.dart';

class PairingScreen extends ConsumerStatefulWidget {
  const PairingScreen({super.key, required this.pending});

  /// True once this user has a wallet and is waiting for a partner.
  final bool pending;

  @override
  ConsumerState<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends ConsumerState<PairingScreen> {
  final _codeInput = TextEditingController();
  Timer? _timer;
  String? _code; // only shown once; the database stores just its hash
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Notice when the partner joins.
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (widget.pending && !_busy) ref.invalidate(walletStatusProvider);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _codeInput.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(SupabaseClient client) action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });

    String? message;
    try {
      await action(Supabase.instance.client);
    } on PostgrestException catch (error) {
      message = error.message;
    } catch (_) {
      message = 'Could not connect. Check your internet and try again.';
    }
    if (!mounted) return;

    try {
      ref.invalidate(walletStatusProvider);
      await ref.read(walletStatusProvider.future);
    } catch (_) {
      message ??= 'Could not refresh. Check your internet and try again.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
    });
  }

  Future<void> _create() => _run((client) async {
        _code = await client.rpc('create_wallet') as String;
      });

  Future<void> _newCode() => _run((client) async {
        _code = await client.rpc('new_invitation_code') as String;
      });

  Future<void> _cancel() => _run((client) async {
        await client.rpc('cancel_pending_wallet');
        _code = null;
      });

  Future<void> _join() async {
    final code = _codeInput.text.trim();
    if (code.isEmpty) {
      setState(() => _message = 'Enter the invitation code');
      return;
    }
    await _run((client) async {
      await client.rpc('join_wallet', params: {'invite_code': code});
    });
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _code!));
    if (mounted) setState(() => _message = 'Code copied');
  }

  List<Widget> _startView(TextTheme text) => [
        Text('Connect with your partner', style: text.headlineSmall),
        const Text('One of you creates the wallet. The other joins with a code.'),
        FilledButton(
          onPressed: _busy ? null : _create,
          child: const Text('Create wallet'),
        ),
        const Divider(),
        TextField(
          controller: _codeInput,
          decoration: const InputDecoration(labelText: 'Invitation code'),
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          onSubmitted: (_) => _join(),
        ),
        OutlinedButton(
          onPressed: _busy ? null : _join,
          child: const Text('Join wallet'),
        ),
      ];

  List<Widget> _pendingView(TextTheme text) => [
        Text('Waiting for your partner', style: text.headlineSmall),
        if (_code != null) ...[
          const Text(
            'Send this code to your partner. It works once, for 24 hours.',
          ),
          SelectableText(_code!, style: text.headlineMedium),
          FilledButton(onPressed: _copy, child: const Text('Copy code')),
        ] else
          const Text(
            'Your code cannot be shown again. Get a new one to share.',
          ),
        OutlinedButton(
          onPressed: _busy ? null : _newCode,
          child: const Text('Get new code'),
        ),
        TextButton(
          onPressed: _busy ? null : _cancel,
          child: const Text('Cancel wallet'),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Couple Wallet'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: () => Supabase.instance.client.auth.signOut(),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  ...widget.pending ? _pendingView(text) : _startView(text),
                  if (_busy) const LinearProgressIndicator(),
                  if (_message != null) Text(_message!),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
