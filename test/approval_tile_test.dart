import 'package:couple_wallet/features/home/approval_tile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget tile({required bool mine}) => MaterialApp(
        home: Scaffold(
          body: ApprovalTile(
            id: 'id',
            description: 'Groceries',
            amount: 200,
            requester: 'Partner',
            mine: mine,
            onDecided: () {},
          ),
        ),
      );

  testWidgets('only the partner gets approve and reject', (tester) async {
    await tester.pumpWidget(tile(mine: true));
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Reject'), findsNothing);

    await tester.pumpWidget(tile(mine: false));
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Reject'), findsOneWidget);
  });
}
