import 'package:couple_wallet/app.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows the app name', (tester) async {
    await tester.pumpWidget(const CoupleWalletApp());
    expect(find.text('Couple Wallet'), findsOneWidget);
  });
}
