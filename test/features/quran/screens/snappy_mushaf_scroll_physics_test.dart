import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';

import 'package:observant/features/quran/screens/mushaf_page_screen.dart';

const double _viewportWidth = 400;
const int _anchorPage = 5;

FixedScrollMetrics _metricsAtPage(double page) {
  return FixedScrollMetrics(
    minScrollExtent: 0,
    maxScrollExtent: 20 * _viewportWidth,
    pixels: page * _viewportWidth,
    viewportDimension: _viewportWidth,
    axisDirection: AxisDirection.right,
    devicePixelRatio: 1,
  );
}

void _expectSettlesAtPage({
  required double currentPage,
  required double velocity,
  required double expectedPage,
}) {
  final simulation = SnappyMushafScrollPhysics(
    anchorIndex: _anchorPage,
  ).createBallisticSimulation(
    _metricsAtPage(currentPage),
    velocity,
  );

  expect(simulation, isNotNull);
  expect(
    simulation!.x(30),
    closeTo(expectedPage * _viewportWidth, 0.5),
  );
}

void main() {
  group('SnappyMushafScrollPhysics', () {
    test('keeps a slow drag below the 10% threshold on the anchor page', () {
      _expectSettlesAtPage(
        currentPage: 5.09,
        velocity: 0,
        expectedPage: 5,
      );
    });

    test('advances after crossing the 10% forward threshold', () {
      _expectSettlesAtPage(
        currentPage: 5.11,
        velocity: 0,
        expectedPage: 6,
      );
    });

    test('moves backward after crossing the 10% reverse threshold', () {
      _expectSettlesAtPage(
        currentPage: 4.89,
        velocity: 0,
        expectedPage: 4,
      );
    });

    test('snaps a positive flick to the next page', () {
      _expectSettlesAtPage(
        currentPage: 5.20,
        velocity: 120,
        expectedPage: 6,
      );
    });

    test('snaps a negative flick to the previous page', () {
      _expectSettlesAtPage(
        currentPage: 5.80,
        velocity: -120,
        expectedPage: 5,
      );
    });

    test('keeps the drag-start anchor after PageView changes its centred page', () {
      var settledAnchor = _anchorPage;
      final physics = SnappyMushafScrollPhysics(
        anchorIndexProvider: () => settledAnchor,
      );

      // PageView reports page 6 as soon as page 5.8 becomes centred. That
      // selected-page update must not retarget the still-active drag.
      const currentDragPage = 5.8;
      expect(currentDragPage.round(), 6);

      final forwardSimulation = physics.createBallisticSimulation(
        _metricsAtPage(currentDragPage),
        0,
      );
      expect(forwardSimulation, isNotNull);
      expect(
        forwardSimulation!.x(30),
        closeTo(6 * _viewportWidth, 0.5),
      );

      // Once the scroll settles, the next drag can use the new page as anchor.
      settledAnchor = 6;
      final reverseSimulation = physics.createBallisticSimulation(
        _metricsAtPage(5.89),
        0,
      );
      expect(reverseSimulation, isNotNull);
      expect(
        reverseSimulation!.x(30),
        closeTo(5 * _viewportWidth, 0.5),
      );
    });

    test('does not create a ballistic simulation when already settled', () {
      final simulation = SnappyMushafScrollPhysics(
        anchorIndex: _anchorPage,
      ).createBallisticSimulation(
        _metricsAtPage(_anchorPage.toDouble()),
        0,
      );

      expect(simulation, isNull);
    });
  });
}
