import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../home/home_screen.dart';
import 'pairing_screen.dart';
import 'wallet_status.dart';

/// Shows the dashboard only to paired users.
class WalletGate extends ConsumerWidget {
  const WalletGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(walletStatusProvider);

    // Keep the last known screen if a background check fails.
    if (status.hasValue) {
      return status.requireValue == WalletStatus.active
          ? const HomeScreen()
          : PairingScreen(pending: status.requireValue == WalletStatus.pending);
    }

    return Scaffold(
      body: Center(
        child: status.isLoading
            ? const CircularProgressIndicator()
            : Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 16,
                children: [
                  const Text('Could not load your wallet.'),
                  FilledButton(
                    onPressed: () => ref.invalidate(walletStatusProvider),
                    child: const Text('Try again'),
                  ),
                ],
              ),
      ),
    );
  }
}
