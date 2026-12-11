import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_flutter/app/app.dart';
import 'package:mobile_flutter/app/router/app_router.dart';
import 'package:mobile_flutter/app/theme/app_colors.dart';
import 'package:mobile_flutter/core/widgets/cardio_header.dart';
import 'package:mobile_flutter/core/widgets/ecg_chart.dart';
import 'package:mobile_flutter/core/widgets/metric_card.dart';

void main() {
  group('CardioCore Phase 2 Test Suite', () {
    testWidgets('App starts and renders Splash screen', (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(child: CardioCoreApp(router: createAppRouter())),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('CardioCore'), findsWidgets);
      expect(find.text('Cardiovascular Command Center'), findsOneWidget);
      expect(find.text('Try Demo Mode'), findsOneWidget);
    });

    testWidgets('Router reaches Home dashboard on button tap', (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(child: CardioCoreApp(router: createAppRouter())),
      );
      await tester.pump(const Duration(milliseconds: 300));

      final launchButton = find.text('Open Dashboard →');
      expect(launchButton, findsOneWidget);
      await tester.tap(launchButton);
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text("TODAY'S VITALS"), findsOneWidget);
      expect(find.text('Heart Rate'), findsWidgets);
    });

    testWidgets('Bottom navigation switches between all 5 primary tabs',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(child: CardioCoreApp(router: createAppRouter())),
      );
      await tester.pump(const Duration(milliseconds: 300));

      // Navigate to main shell
      await tester.tap(find.text('Open Dashboard →'));
      await tester.pump(const Duration(milliseconds: 500));

      // Verify all 5 tab labels exist in the persistent bar
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Health'), findsOneWidget);
      expect(find.text('Twin'), findsOneWidget);
      expect(find.text('Clinical'), findsOneWidget);
      expect(find.text('Profile'), findsOneWidget);

      // Switch to Tab 1: Health
      await tester.tap(find.text('Health'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('CardioCore Health'), findsOneWidget);

      // Switch to Tab 2: Twin
      await tester.tap(find.text('Twin'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Digital Twin'), findsWidgets);
      expect(find.text('Cardiovascular Adaptation Score'), findsOneWidget);

      // Switch to Tab 3: Clinical
      await tester.tap(find.text('Clinical'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('CardioCore Clinical'), findsOneWidget);
      expect(find.text('+ Book New Consultation'), findsOneWidget);

      // Switch to Tab 4: Profile
      await tester.tap(find.text('Profile'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('MY HEALTH'), findsOneWidget);
      expect(find.text('Personal Information'), findsOneWidget);

      // Switch back to Tab 0: Home
      await tester.tap(find.text('Home'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text("TODAY'S VITALS"), findsOneWidget);
    });

    testWidgets('MetricCard renders title, value, unit, and baseline accurately',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MetricCard(
              title: 'Heart Rate',
              value: 74,
              unit: 'bpm',
              baselineValue: 68,
              statusColor: AppColors.dataCyanBright,
              trendText: 'Normal Rhythm',
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Heart Rate'), findsOneWidget);
      expect(find.text('74'), findsOneWidget);
      expect(find.text('bpm'), findsOneWidget);
      expect(find.text('Base: 68 bpm'), findsOneWidget);
      expect(find.text('Normal Rhythm'), findsOneWidget);
    });

    testWidgets('CardioHeader renders title, battery, and unread alert badge',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CardioHeader(
              title: 'Command Center',
              wearableConnected: true,
              batteryLevel: 94,
              unreadAlertsCount: 3,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Command Center'), findsOneWidget);
      expect(find.text('94%'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
    });

    testWidgets('ECGChart renders with sample waveform and CustomPaint',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ECGChart(
              samples: const [0.1, 0.2, -0.1, 0.8, -0.4, 0.2, 0.0],
              height: 120,
              showGrid: true,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('Onboarding pipeline starts from welcome and proceeds',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: CardioCoreApp(
            router: createAppRouter(initialLocation: '/onboarding/welcome'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Know Your Normal'), findsOneWidget);
      expect(find.text('Get Started →'), findsOneWidget);
    });
  });
}
