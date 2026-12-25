import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef Json = Map<String, dynamic>;

class DashboardData {
  const DashboardData(this.report, this.names, this.recent);

  final Json report; // result of the monthly_report function
  final Map<String, String> names; // user id -> display name
  final List<Json> recent;
}

final dashboardProvider = FutureProvider.autoDispose<DashboardData>(
  (ref) async {
    final client = Supabase.instance.client;

    // The database groups months in India time.
    final now = DateTime.now().toUtc().add(
          const Duration(hours: 5, minutes: 30),
        );
    final month = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';

    final report = await client
        .rpc('monthly_report', params: {'p_month': month}) as Json;

    final ids = [
      for (final member in report['members'] as List)
        (member as Json)['user_id'] as String,
    ];
    final users = await client
        .from('users')
        .select('id, display_name')
        .inFilter('id', ids);

    final recent = await client
        .from('transactions')
        .select('type, amount, description, occurred_at')
        .isFilter('deleted_at', null)
        .order('occurred_at', ascending: false)
        .limit(10);

    return DashboardData(
      report,
      {
        for (final user in users)
          user['id'] as String: user['display_name'] as String,
      },
      recent,
    );
  },
  retry: (_, _) => null,
);
