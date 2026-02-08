// =============================================================================
// F1 25 Telemetry Widget Tests
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:f1_telemetry/live_dashboard.dart';

void main() {
  group('TelemetryNotifier', () {
    test('initializes with default values', () {
      final notifier = TelemetryNotifier();

      expect(notifier.speed.value, 0);
      expect(notifier.rpm.value, 0);
      expect(notifier.gear.value, 0);
      expect(notifier.throttle.value, 0.0);
      expect(notifier.brake.value, 0.0);
      expect(notifier.isConnected.value, false);

      notifier.dispose();
    });

    test('disposes without errors', () {
      final notifier = TelemetryNotifier();
      expect(() => notifier.dispose(), returnsNormally);
    });

    test('speed notifier updates correctly', () {
      final notifier = TelemetryNotifier();

      notifier.speed.value = 300;
      expect(notifier.speed.value, 300);

      notifier.dispose();
    });

    test('gear notifier updates correctly', () {
      final notifier = TelemetryNotifier();

      notifier.gear.value = 7;
      expect(notifier.gear.value, 7);

      notifier.dispose();
    });

    test('rpm notifier updates correctly', () {
      final notifier = TelemetryNotifier();

      notifier.rpm.value = 12000;
      expect(notifier.rpm.value, 12000);

      notifier.dispose();
    });

    test('connection state updates correctly', () {
      final notifier = TelemetryNotifier();

      expect(notifier.isConnected.value, false);
      notifier.isConnected.value = true;
      expect(notifier.isConnected.value, true);

      notifier.dispose();
    });
  });

  group('LiveDashboard', () {
    testWidgets('renders with TelemetryNotifier', (WidgetTester tester) async {
      final notifier = TelemetryNotifier();

      // Set a fixed screen size for consistent testing
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: LiveDashboard(telemetryNotifier: notifier),
        ),
      );

      // Dashboard should render
      expect(find.byType(LiveDashboard), findsOneWidget);

      notifier.dispose();

      // Reset the test view
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    });

    testWidgets('shows speed gauge', (WidgetTester tester) async {
      final notifier = TelemetryNotifier();

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: LiveDashboard(telemetryNotifier: notifier),
        ),
      );

      expect(find.byType(SpeedGauge), findsOneWidget);

      notifier.dispose();
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    });

    testWidgets('shows gear indicator', (WidgetTester tester) async {
      final notifier = TelemetryNotifier();

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: LiveDashboard(telemetryNotifier: notifier),
        ),
      );

      expect(find.byType(GearIndicator), findsOneWidget);

      notifier.dispose();
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    });

    testWidgets('shows RPM bar', (WidgetTester tester) async {
      final notifier = TelemetryNotifier();

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: LiveDashboard(telemetryNotifier: notifier),
        ),
      );

      expect(find.byType(RPMBar), findsOneWidget);

      notifier.dispose();
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    });
  });
}
