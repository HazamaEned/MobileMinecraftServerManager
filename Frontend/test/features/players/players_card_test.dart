import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mc_server_manager/core/network/models.dart';
import 'package:mc_server_manager/features/players/presentation/players_card.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    PlayerList players, {
    VoidCallback? onOpen,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PlayersCard(players: players, onOpen: onOpen ?? () {}),
        ),
      ),
    ),
  );

  testWidgets('shows the count with and without a limit', (tester) async {
    await pump(tester, const PlayerList(online: ['A', 'B', 'C'], max: 20));
    expect(find.text('3 of 20 online'), findsOneWidget);
    expect(find.text('A, B, C'), findsOneWidget);
    await pump(tester, const PlayerList(online: ['A', 'B', 'C']));
    expect(find.text('3 online'), findsOneWidget);
    await pump(tester, const PlayerList(max: 20));
    expect(find.text('Nobody online'), findsOneWidget);
  });

  testWidgets('shortens a long list and opens the screen', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var opened = 0;
    await pump(
      tester,
      PlayerList(online: [for (var i = 0; i < 8; i++) '$i' * 32]),
      onOpen: () => opened++,
    );
    expect(find.text('+3 more'), findsOneWidget);
    await tester.tap(find.text('Manage players'));
    expect(opened, 1);
  });
}
