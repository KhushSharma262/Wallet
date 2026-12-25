import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'add_transaction_screen.dart';
import 'approval_tile.dart';
import 'dashboard_data.dart';
import 'money.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(dashboardProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Couple Wallet'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(dashboardProvider),
          ),
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: () => Supabase.instance.client.auth.signOut(),
          ),
        ],
      ),
      floatingActionButton: data.hasValue
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: const Text('Add entry'),
              onPressed: () => _add(context, ref, data.requireValue.names),
            )
          : null,
      body: data.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Center(
          child: Text('Could not load the dashboard. Tap refresh to retry.'),
        ),
        data: (dashboard) => RefreshIndicator(
          onRefresh: () => ref.refresh(dashboardProvider.future),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
                children: _content(context, ref, dashboard),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _add(
    BuildContext context,
    WidgetRef ref,
    Map<String, String> names,
  ) async {
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => AddTransactionScreen(names: names)),
    );
    if (message == null || !context.mounted) return;
    ref.invalidate(dashboardProvider);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  List<Widget> _content(
    BuildContext context,
    WidgetRef ref,
    DashboardData dashboard,
  ) {
    final text = Theme.of(context).textTheme;
    final report = dashboard.report;

    Widget row(String label, String value) => ListTile(
          title: Text(label),
          trailing: Text(value, style: text.titleMedium),
        );

    final me = Supabase.instance.client.auth.currentUser!.id;

    return [
      if (dashboard.pending.isNotEmpty) ...[
        Text('Waiting for approval', style: text.titleMedium),
        for (final request in dashboard.pending)
          ApprovalTile(
            key: ValueKey(request['id']),
            id: request['id'] as String,
            description: request['description'] as String,
            amount: request['amount'] as num,
            requester: dashboard.names[request['requested_by']] ?? 'Partner',
            mine: request['requested_by'] == me,
            onDecided: () => ref.invalidate(dashboardProvider),
          ),
        const Divider(),
      ],
      Text('Balance this month', style: text.titleMedium),
      Text(formatRupees(report['balance'] as num), style: text.displaySmall),
      row('Income', formatRupees(report['income'] as num)),
      row('Expenses', formatRupees(report['expense'] as num)),
      const Divider(),
      Text('Who paid what', style: text.titleMedium),
      for (final member in (report['members'] as List).cast<Json>())
        ListTile(
          title: Text(dashboard.names[member['user_id']] ?? 'Partner'),
          subtitle: Text('Share: ${formatRupees(member['share'] as num)}'),
          trailing: Text('Paid: ${formatRupees(member['paid'] as num)}'),
        ),
      const Divider(),
      Text('Recent activity', style: text.titleMedium),
      if (dashboard.recent.isEmpty)
        const ListTile(title: Text('No income or expenses yet.')),
      for (final item in dashboard.recent)
        ListTile(
          title: Text(item['description'] as String),
          subtitle: Text(_date(item['occurred_at'] as String)),
          trailing: Text(
            '${item['type'] == 'income' ? '+' : '-'}'
            '${formatRupees(item['amount'] as num)}',
          ),
        ),
    ];
  }

  String _date(String value) {
    final date = DateTime.parse(value).toLocal();
    return '${date.day}/${date.month}/${date.year}';
  }
}
