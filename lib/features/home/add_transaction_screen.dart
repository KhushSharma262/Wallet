import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'money.dart';

class AddTransactionScreen extends StatefulWidget {
  const AddTransactionScreen({super.key, required this.names});

  final Map<String, String> names; // user id -> display name

  @override
  State<AddTransactionScreen> createState() => _AddTransactionScreenState();
}

class _AddTransactionScreenState extends State<AddTransactionScreen> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _description = TextEditingController();
  final _reason = TextEditingController();
  String _type = 'expense';
  String _paidBy = Supabase.instance.client.auth.currentUser!.id;
  bool _emergency = false;
  bool _busy = false;
  String? _error;

  // Retrying the same entry reuses its id, so it is never saved twice.
  String? _requestId;
  String? _lastEntry;

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    final expense = _type == 'expense';
    final emergency = expense && _emergency;
    final entry = <String, dynamic>{
      'p_type': _type,
      'p_amount': _amount.text.trim(),
      'p_description': _description.text.trim(),
      'p_paid_by': expense ? _paidBy : null,
      'p_is_emergency': emergency,
      'p_emergency_reason': emergency ? _reason.text.trim() : null,
    };
    if (_lastEntry != entry.toString()) {
      _lastEntry = entry.toString();
      _requestId = _newId();
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    String error;
    try {
      final result = await Supabase.instance.client.rpc(
        'add_transaction',
        params: {...entry, 'p_request_id': _requestId},
      ) as Map<String, dynamic>;
      if (!mounted) return;
      Navigator.of(context).pop(
        result['status'] == 'pending'
            ? 'Sent to your partner for approval'
            : 'Saved',
      );
      return;
    } on PostgrestException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Could not connect. Check your internet and try again.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  String _newId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // UUID version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex =
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  @override
  Widget build(BuildContext context) {
    final me = Supabase.instance.client.auth.currentUser!.id;
    return Scaffold(
      appBar: AppBar(title: const Text('Add entry')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'expense', label: Text('Expense')),
                    ButtonSegment(value: 'income', label: Text('Income')),
                  ],
                  selected: {_type},
                  onSelectionChanged: (value) =>
                      setState(() => _type = value.first),
                ),
                TextFormField(
                  controller: _amount,
                  decoration: const InputDecoration(labelText: 'Amount (₹)'),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  validator: validateAmount,
                ),
                TextFormField(
                  controller: _description,
                  decoration: const InputDecoration(labelText: 'Description'),
                  maxLength: 200,
                  validator: (value) => (value ?? '').trim().isEmpty
                      ? 'Enter a description'
                      : null,
                ),
                if (_type == 'expense') ...[
                  const Text('Paid by'),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: [
                      for (final user in widget.names.entries)
                        ButtonSegment(
                          value: user.key,
                          label: Text(user.key == me ? 'Me' : user.value),
                        ),
                    ],
                    selected: {_paidBy},
                    onSelectionChanged: (value) =>
                        setState(() => _paidBy = value.first),
                  ),
                  SwitchListTile(
                    title: const Text('Emergency'),
                    subtitle: const Text('Saves without waiting for approval'),
                    value: _emergency,
                    onChanged: (value) => setState(() => _emergency = value),
                  ),
                  if (_emergency)
                    TextFormField(
                      controller: _reason,
                      decoration: const InputDecoration(
                        labelText: 'Emergency reason',
                      ),
                      validator: (value) => (value ?? '').trim().isEmpty
                          ? 'Enter the reason'
                          : null,
                    ),
                ],
                if (_error != null) Text(_error!),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy ? null : _save,
                  child: const Text('Save'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
