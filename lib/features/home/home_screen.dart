import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Temporary signed-in screen until wallet pairing is built.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final Future<String> _name = _loadName();

  Future<String> _loadName() async {
    final client = Supabase.instance.client;
    final row = await client
        .from('users')
        .select('display_name')
        .eq('id', client.auth.currentUser!.id)
        .single();
    return row['display_name'] as String;
  }

  @override
  Widget build(BuildContext context) {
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
      body: Center(
        child: FutureBuilder<String>(
          future: _name,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Text('Could not load your profile.');
            }
            if (!snapshot.hasData) return const CircularProgressIndicator();
            return Text('Signed in as ${snapshot.data}');
          },
        ),
      ),
    );
  }
}
