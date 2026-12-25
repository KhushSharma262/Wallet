import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/auth_screen.dart';
import '../features/pairing/wallet_gate.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final auth = Supabase.instance.client.auth;

  // Re-run the redirect whenever the user signs in or out.
  final refresh = ValueNotifier(0);
  final subscription = auth.onAuthStateChange.listen(
    (_) => refresh.value++,
    onError: (Object _) {}, // e.g. a token refresh while offline
  );

  final router = GoRouter(
    refreshListenable: refresh,
    redirect: (context, state) {
      final signedIn = auth.currentSession != null;
      final onLogin = state.matchedLocation == '/login';
      if (!signedIn) return onLogin ? null : '/login';
      return onLogin ? '/' : null;
    },
    routes: [
      GoRoute(path: '/', builder: (context, state) => const WalletGate()),
      GoRoute(path: '/login', builder: (context, state) => const AuthScreen()),
    ],
  );

  ref.onDispose(() {
    subscription.cancel();
    router.dispose();
    refresh.dispose();
  });
  return router;
});
