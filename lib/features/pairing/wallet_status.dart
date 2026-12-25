import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// none: no wallet. pending: waiting for a partner. active: paired.
enum WalletStatus { none, pending, active }

final walletStatusProvider = FutureProvider.autoDispose<WalletStatus>(
  (ref) async {
    final client = Supabase.instance.client;
    final row = await client
        .from('wallet_members')
        .select('couple_wallets(status)')
        .eq('user_id', client.auth.currentUser!.id)
        .isFilter('left_at', null)
        .maybeSingle();
    if (row == null) return WalletStatus.none;

    final wallet = row['couple_wallets'] as Map<String, dynamic>;
    return wallet['status'] == 'active'
        ? WalletStatus.active
        : WalletStatus.pending;
  },
  retry: (_, _) => null, // we show our own "Try again" button
);
