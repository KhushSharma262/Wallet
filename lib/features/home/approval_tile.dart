import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'money.dart';

/// One expense waiting for approval. Only the partner can decide it.
class ApprovalTile extends StatefulWidget {
  const ApprovalTile({
    super.key,
    required this.id,
    required this.description,
    required this.amount,
    required this.requester,
    required this.mine,
    required this.onDecided,
  });

  final String id;
  final String description;
  final num amount;
  final String requester;
  final bool mine;
  final VoidCallback onDecided;

  @override
  State<ApprovalTile> createState() => _ApprovalTileState();
}

class _ApprovalTileState extends State<ApprovalTile> {
  bool _busy = false;

  Future<void> _decide(bool approve) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    String message;
    try {
      final result = await Supabase.instance.client.rpc(
        'decide_approval',
        params: {'p_approval_id': widget.id, 'p_approve': approve},
      ) as String;
      message = 'Request $result'; // approved, rejected or expired
    } on PostgrestException catch (error) {
      message = error.message;
    } catch (_) {
      message = 'Could not connect. Check your internet and try again.';
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
    if (!mounted) return;
    setState(() => _busy = false);
    widget.onDecided();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ListTile(
          title: Text(widget.description),
          subtitle: Text(
            widget.mine
                ? 'Waiting for your partner'
                : 'Requested by ${widget.requester}',
          ),
          trailing: Text(formatRupees(widget.amount)),
        ),
        if (!widget.mine)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 8,
            children: [
              TextButton(
                onPressed: _busy ? null : () => _decide(false),
                child: const Text('Reject'),
              ),
              FilledButton(
                onPressed: _busy ? null : () => _decide(true),
                child: const Text('Approve'),
              ),
            ],
          ),
      ],
    );
  }
}
