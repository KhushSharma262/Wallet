import 'package:material_ui/material_ui.dart';

class CoupleWalletApp extends StatelessWidget {
  const CoupleWalletApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Couple Wallet',
      theme: ThemeData(colorSchemeSeed: Colors.teal),
      home: const Scaffold(body: Center(child: Text('Couple Wallet'))),
    );
  }
}
