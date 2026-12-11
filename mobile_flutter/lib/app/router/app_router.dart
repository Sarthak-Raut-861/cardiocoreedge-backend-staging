import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

// Onboarding screens
import '../../features/onboarding/presentation/splash_screen.dart';
import '../../features/onboarding/presentation/welcome_screen.dart';
import '../../features/onboarding/presentation/personal_info_screen.dart';
import '../../features/onboarding/presentation/medical_history_screen.dart';
import '../../features/onboarding/presentation/lipid_profile_screen.dart';
import '../../features/onboarding/presentation/medications_screen.dart';
import '../../features/onboarding/presentation/family_history_screen.dart';
import '../../features/onboarding/presentation/mode_selection_screen.dart';
import '../../features/onboarding/presentation/wearable_pairing_screen.dart';
import '../../features/onboarding/presentation/baseline_calibration_screen.dart';

// Shell & Home
import '../../features/shell/presentation/main_tab_shell.dart';
import '../../features/home/presentation/home_screen.dart';

// Health screens
import '../../features/health/presentation/health_screen.dart';
import '../../features/health/presentation/ecg_screen.dart';
import '../../features/health/presentation/ppg_screen.dart';
import '../../features/health/presentation/ecg_recording_screen.dart';
import '../../features/health/presentation/hrv_detail_screen.dart';
import '../../features/health/presentation/activity_screen.dart';
import '../../features/health/presentation/trends_screen.dart';

// Digital Twin screens
import '../../features/digital_twin/presentation/digital_twin_screen.dart';
import '../../features/digital_twin/presentation/baseline_screen.dart';
import '../../features/digital_twin/presentation/twin_insights_screen.dart';
import '../../features/digital_twin/presentation/cardiovascular_profile_screen.dart';
import '../../features/digital_twin/presentation/lipid_history_screen.dart';

// Appointments screens
import '../../features/appointments/presentation/appointments_screen.dart';
import '../../features/appointments/presentation/doctor_list_screen.dart';
import '../../features/appointments/presentation/doctor_detail_screen.dart';
import '../../features/appointments/presentation/appointment_confirmation_screen.dart';
import '../../features/appointments/presentation/appointment_detail_screen.dart';

// Profile screens
import '../../features/profile/presentation/profile_screen.dart';
import '../../features/profile/presentation/personal_information_screen.dart';
import '../../features/profile/presentation/connected_device_screen.dart';
import '../../features/profile/presentation/emergency_preferences_screen.dart';
import '../../features/profile/presentation/notifications_screen.dart';
import '../../features/profile/presentation/privacy_security_screen.dart';
import '../../features/profile/presentation/settings_screen.dart';

/// Factory for creating GoRouter instances (enables clean testing isolation).
///
/// Android back navigation fix:
/// - Detail screens that use `context.push()` get `parentNavigatorKey: rootNavigatorKey`
///   so they are pushed onto the ROOT navigator (above the shell).
/// - This means the root navigator's stack has the detail screen on top.
/// - When the user presses Android Back, go_router pops the root navigator,
///   returning to the shell tab — NOT exiting the app.
/// - The StatefulShellRoute branches only contain the tab-root screens.
///   No detail screens live inside branches.
GoRouter createAppRouter({String initialLocation = '/splash'}) {
  final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: initialLocation,
    // Correct Android back handling: go_router respects the navigator stack.
    // When canPop() is true on the root navigator, Back pops — never exits.
    routes: [
      // ── Splash ────────────────────────────────────────────────────────────
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),

      // ── Onboarding Pipeline (8 linear steps) ───────────────────────────
      GoRoute(
        path: '/onboarding',
        redirect: (context, state) => '/onboarding/welcome',
      ),
      GoRoute(
        path: '/onboarding/welcome',
        builder: (context, state) => const WelcomeScreen(),
      ),
      GoRoute(
        path: '/onboarding/personal-info',
        builder: (context, state) => const PersonalInfoScreen(),
      ),
      GoRoute(
        path: '/onboarding/medical-history',
        builder: (context, state) => const MedicalHistoryScreen(),
      ),
      GoRoute(
        path: '/onboarding/lipid-profile',
        builder: (context, state) => const LipidProfileScreen(),
      ),
      GoRoute(
        path: '/onboarding/medications',
        builder: (context, state) => const MedicationsScreen(),
      ),
      GoRoute(
        path: '/onboarding/family-history',
        builder: (context, state) => const FamilyHistoryScreen(),
      ),
      GoRoute(
        path: '/onboarding/mode-selection',
        builder: (context, state) => const ModeSelectionScreen(),
      ),
      GoRoute(
        path: '/onboarding/wearable-pairing',
        builder: (context, state) => const WearablePairingScreen(),
      ),
      GoRoute(
        path: '/onboarding/baseline-calibration',
        builder: (context, state) => const BaselineCalibrationScreen(),
      ),

      // ── Health detail screens (root navigator = back works correctly) ───
      GoRoute(
        path: '/ecg',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const EcgScreen(),
      ),
      GoRoute(
        path: '/ppg',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const PpgScreen(),
      ),
      GoRoute(
        path: '/health/ecg-recording',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const EcgRecordingScreen(),
      ),
      GoRoute(
        path: '/health/hrv-detail',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const HrvDetailScreen(),
      ),
      GoRoute(
        path: '/health/activity',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const ActivityScreen(),
      ),
      GoRoute(
        path: '/health/trends',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const TrendsScreen(),
      ),

      // ── Digital Twin detail screens ────────────────────────────────────
      GoRoute(
        path: '/twin/baseline',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const BaselineScreen(),
      ),
      GoRoute(
        path: '/twin/insights',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const TwinInsightsScreen(),
      ),
      GoRoute(
        path: '/twin/profile',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const CardiovascularProfileScreen(),
      ),
      GoRoute(
        path: '/twin/lipid-history',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const LipidHistoryScreen(),
      ),

      // ── Appointments detail screens ────────────────────────────────────
      GoRoute(
        path: '/appointments/find-doctor',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const DoctorListScreen(),
      ),
      GoRoute(
        path: '/appointments/doctor-detail',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const DoctorDetailScreen(),
      ),
      GoRoute(
        path: '/appointments/confirmation',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final slot = state.uri.queryParameters['slot'] ?? '10:00 AM';
          final consultType = state.uri.queryParameters['type'] ?? 'in-person';
          return AppointmentConfirmationScreen(slot: slot, consultType: consultType);
        },
      ),
      GoRoute(
        path: '/appointments/detail',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final id = state.uri.queryParameters['id'];
          return AppointmentDetailScreen(appointmentId: id);
        },
      ),

      // ── Profile detail screens ─────────────────────────────────────────
      GoRoute(
        path: '/profile/personal-info',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const PersonalInformationScreen(),
      ),
      GoRoute(
        path: '/profile/device',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const ConnectedDeviceScreen(),
      ),
      GoRoute(
        path: '/profile/emergency',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const EmergencyPreferencesScreen(),
      ),
      GoRoute(
        path: '/profile/notifications',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const NotificationsScreen(),
      ),
      GoRoute(
        path: '/profile/privacy',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const PrivacySecurityScreen(),
      ),
      GoRoute(
        path: '/profile/settings',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const SettingsScreen(),
      ),

      // ── Main 5-Tab Persistent Stateful Shell ──────────────────────────
      // Only tab-root screens live here.
      // All detail screens are above the shell on the root navigator.
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return MainTabShell(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/health',
                builder: (context, state) => const HealthScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/twin',
                builder: (context, state) => const DigitalTwinScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/appointments',
                builder: (context, state) => const AppointmentsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                builder: (context, state) => const ProfileScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

/// Global shared router instance
final GoRouter appRouter = createAppRouter();
