import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/schedule/widgets/swipe_action_card.dart';

const _cardKey = ValueKey('swipe-action-card');

Widget _host({
  required ScrollController scrollController,
  required Future<bool> Function(String action) onAction,
}) {
  return MaterialApp(
    home: Scaffold(
      body: ListView(
        controller: scrollController,
        children: [
          const SizedBox(height: 110),
          SizedBox(
            height: 84,
            child: SwipeActionCard(
              key: _cardKey,
              rightAction: 'archive',
              leftAction: 'delete',
              isArabic: false,
              onAction: onAction,
              child: const ColoredBox(
                color: Colors.white,
                child: Center(child: Text('Swipeable note')),
              ),
            ),
          ),
          const SizedBox(height: 560),
        ],
      ),
    ),
  );
}

void main() {
  group('SwipeActionCard gesture arbitration', () {
    testWidgets('a horizontal swipe triggers the configured action', (tester) async {
      final scrollController = ScrollController();
      final actions = <String>[];
      await tester.pumpWidget(_host(
        scrollController: scrollController,
        onAction: (action) async {
          actions.add(action);
          return false;
        },
      ));

      await tester.drag(find.byKey(_cardKey), const Offset(160, 0));
      await tester.pumpAndSettle();

      expect(actions, ['archive']);
      expect(scrollController.offset, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      scrollController.dispose();
    });

    testWidgets('a vertical swipe scrolls the list without triggering an action', (tester) async {
      final scrollController = ScrollController();
      final actions = <String>[];
      await tester.pumpWidget(_host(
        scrollController: scrollController,
        onAction: (action) async {
          actions.add(action);
          return false;
        },
      ));

      await tester.drag(find.byKey(_cardKey), const Offset(0, -120));
      await tester.pumpAndSettle();

      expect(scrollController.offset, greaterThan(0));
      expect(actions, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      scrollController.dispose();
    });

    testWidgets('a sub-threshold horizontal drag does not trigger an action', (tester) async {
      final scrollController = ScrollController();
      final actions = <String>[];
      await tester.pumpWidget(_host(
        scrollController: scrollController,
        onAction: (action) async {
          actions.add(action);
          return false;
        },
      ));

      await tester.drag(find.byKey(_cardKey), const Offset(32, 0));
      await tester.pumpAndSettle();

      expect(actions, isEmpty);
      expect(scrollController.offset, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      scrollController.dispose();
    });
  });
}
