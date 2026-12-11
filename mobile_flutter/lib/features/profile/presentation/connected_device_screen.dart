import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/ble/ble_constants.dart';
import '../../../core/ble/ble_models.dart';
import '../../../core/state/app_mode_provider.dart';
import '../../../core/state/backend_sync_provider.dart';
import '../../../core/state/ble_provider.dart';
import '../../../core/state/wearable_provider.dart';
import '../../../core/widgets/demo_mode_banner.dart';
import '../../../core/widgets/detail_app_bar.dart';

/// Wearable Connection & Phone-Side BLE Diagnostics Screen.
class ConnectedDeviceScreen extends ConsumerWidget {
  const ConnectedDeviceScreen({super.key});

  String _formatDuration(int totalSeconds) {
    final hours = totalSeconds ~/ 3600;
    final mins = (totalSeconds % 3600) ~/ 60;
    final secs = totalSeconds % 60;
    return '${hours.toString().padLeft(2, '0')}:'
        '${mins.toString().padLeft(2, '0')}:'
        '${secs.toString().padLeft(2, '0')}';
  }

  String _formatTimestamp(DateTime? dt) {
    if (dt == null) return 'None yet';
    return '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}:'
        '${dt.second.toString().padLeft(2, '0')}';
  }

  String _statusLabel(BleConnectionStatus status) {
    switch (status) {
      case BleConnectionStatus.disconnected:
        return 'DISCONNECTED';
      case BleConnectionStatus.scanning:
        return 'SCANNING';
      case BleConnectionStatus.connecting:
        return 'CONNECTING';
      case BleConnectionStatus.connected:
        return 'CONNECTED';
      case BleConnectionStatus.streaming:
        return 'STREAMING';
      case BleConnectionStatus.reconnecting:
        return 'RECONNECTING';
      case BleConnectionStatus.error:
        return 'ERROR';
    }
  }

  String _sqiLabel(BleSignalQuality sqi) {
    switch (sqi) {
      case BleSignalQuality.good:
        return 'GOOD';
      case BleSignalQuality.fair:
        return 'FAIR';
      case BleSignalQuality.poor:
        return 'POOR';
      case BleSignalQuality.unknown:
        return 'UNKNOWN';
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wearable = ref.watch(wearableProvider);
    final isDemo = ref.watch(appModeProvider).isDemo;
    final sync = ref.watch(backendSyncProvider);
    final diag = ref.watch(wearableDiagnosticsProvider).valueOrNull ??
        const WearableDiagnostics();

    final mtu = wearable.negotiatedMtu ?? diag.negotiatedMtu;
    final mtuOk = mtu != null && mtu >= BleConstants.minRequiredEcgMtu;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Wearable & BLE Diagnostics',
        subtitle: 'ESP32-C3 SuperMini • GATT v1.1.0',
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.screenPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isDemo) ...[
                const DemoModeBanner(),
                const SizedBox(height: AppSpacing.md),
              ],

              _buildDeviceCard(context, ref, wearable, diag, mtu, mtuOk, isDemo),
              const SizedBox(height: AppSpacing.lg),

              // Independent Phone-Measured BLE Telemetry Rates
              Text('PHONE-MEASURED BLE DIAGNOSTICS', style: _labelStyle),
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  children: [
                    _diagRow(
                      'ECG Packets / sec (19B10004)',
                      '${diag.ecgPacketsPerSec} pkt/s (total ${diag.totalEcgPackets})',
                    ),
                    _diagRow(
                      'ECG Samples / sec',
                      '${diag.ecgSamplesPerSec} Hz (total ${diag.totalEcgSamples})',
                    ),
                    _diagRow(
                      'Motion Packets / sec (19B10007)',
                      '${diag.motionPacketsPerSec} pkt/s (total ${diag.totalMotionPackets})',
                    ),
                    _diagRow(
                      'Heartbeat Status (19B10001)',
                      diag.totalHeartbeatPackets > 0
                          ? '${diag.heartbeatPacketsPerSec} pkt/s (dev uptime ${diag.deviceUptimeSeconds ?? "--"}s)'
                          : 'No heartbeat yet',
                    ),
                    _diagRow(
                      'Last Packet Timestamp',
                      diag.lastPacketAt != null
                          ? '${_formatTimestamp(diag.lastPacketAt)} (dev ${diag.lastDeviceTimestampMs ?? "--"} ms)'
                          : 'None yet',
                    ),
                    _diagRow(
                      'ECG Sequence & Gaps',
                      diag.lastEcgSequence != null
                          ? 'Seq ${diag.lastEcgSequence} • Gaps ${diag.ecgSequenceGaps} (${diag.ecgMissedPackets} missed)'
                          : 'Seq -- • Gaps ${diag.ecgSequenceGaps}',
                      valueColor: diag.ecgSequenceGaps > 0
                          ? AppColors.attentionAmber
                          : null,
                    ),
                    _diagRow(
                      'Filtered Duplicates / Stale',
                      '${diag.duplicateEcgPacketsIgnored} dup • ${diag.outOfOrderEcgPackets} ooo',
                    ),
                    _diagRow(
                      'Connection Uptime',
                      _formatDuration(diag.connectionUptimeSeconds),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              // Signal Quality & Electrode Diagnostics
              Text('ECG SIGNAL & ELECTRODE STATUS', style: _labelStyle),
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  children: [
                    _diagRow(
                      'Lead-Off Status (GPIO 1 / 3)',
                      diag.isLeadOff || wearable.isLeadOff ? 'ON (DISCONNECTED)' : 'OFF (OK)',
                      valueColor: (diag.isLeadOff || wearable.isLeadOff)
                          ? AppColors.urgentRed
                          : AppColors.successGreen,
                    ),
                    _diagRow(
                      'ADC Saturation (0 or 4095)',
                      diag.isSaturated || wearable.isSaturated ? 'SATURATED' : 'NORMAL',
                      valueColor: (diag.isSaturated || wearable.isSaturated)
                          ? AppColors.attentionAmber
                          : AppColors.successGreen,
                    ),
                    _diagRow('Signal Quality (SQI)', _sqiLabel(diag.signalQuality)),
                    _diagRow(
                      'ECG Waveform Buffer',
                      '${diag.ecgBufferLength} / 250 samples (centered ADC counts)',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              // Backend Cloud / LAN Synchronization Status
              Text('BACKEND TELEMETRY SYNC', style: _labelStyle),
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  children: [
                    _diagRow(
                      'Server Target',
                      sync.baseUrl.isEmpty
                          ? 'Unconfigured'
                          : (sync.isCloudHttps
                              ? 'Cloud HTTPS (${Uri.tryParse(sync.baseUrl)?.host ?? sync.baseUrl})'
                              : sync.baseUrl),
                    ),
                    _diagRow(
                      'Backend Reachable',
                      sync.reachabilityLabel,
                      valueColor: sync.reachabilityStatus == BackendReachabilityStatus.connected ||
                              sync.reachabilityStatus == BackendReachabilityStatus.synchronizing
                          ? AppColors.successGreen
                          : (sync.reachabilityStatus == BackendReachabilityStatus.checking
                              ? AppColors.dataCyanBright
                              : AppColors.attentionAmber),
                    ),
                    _diagRow(
                      sync.isCloudHttps ? 'Active Cloud Queue' : 'Active Queue',
                      '${sync.pendingCount}/360 batches',
                    ),
                    _diagRow(
                      sync.isCloudHttps ? 'Cloud Uploaded' : 'Scope Uploaded',
                      '${sync.uploadedBatches} batches (${sync.uploadedSamples} samples)',
                    ),
                    _diagRow(
                      sync.isCloudHttps ? 'Cloud Dropped' : 'Scope Dropped',
                      '${sync.droppedBatches} batches',
                    ),
                    if (sync.quarantinedCount > 0)
                      _diagRow(
                        'Quarantined Legacy',
                        '${sync.quarantinedCount} batches isolated',
                        valueColor: AppColors.attentionAmber,
                      ),
                    if (sync.otherScopePendingCount > 0)
                      _diagRow(
                        'Other Scope Held',
                        '${sync.otherScopePendingCount} batches',
                      ),
                    if (sync.historicalUploadedBatches > 0)
                      _diagRow(
                        'Historical Local',
                        '${sync.historicalUploadedBatches} batches (${sync.historicalUploadedSamples})',
                      ),
                    _diagRow('Last Sync', sync.lastSyncedAtIso ?? 'Never'),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: sync.isAuthenticated
                                ? () => ref.read(backendSyncProvider.notifier).syncNow()
                                : null,
                            child: Text(sync.isSyncing ? 'Syncing...' : 'Sync Now'),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => context.push('/profile/settings'),
                            child: const Text('Server Settings'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              // Explicit Sensor Availability Matrix
              Text('SENSOR AVAILABILITY MATRIX', style: _labelStyle),
              const SizedBox(height: AppSpacing.sm),
              _sensorRow(
                Icons.show_chart_rounded,
                'AD8232 Single-Lead ECG',
                diag.hasEcg ? 'LIVE — 250 Hz centered ADC counts (GPIO 0/1/3)' : 'Configured — awaiting stream',
                statusColor: diag.hasEcg ? AppColors.successGreen : AppColors.textMuted,
              ),
              _sensorRow(
                Icons.screen_rotation_alt_rounded,
                'MPU6050 Accelerometer',
                diag.hasMotion
                    ? 'LIVE — 5 Hz (±2g mg) | Experimental threshold classification'
                    : 'Configured — awaiting stream (I2C 0x68 @ 50 kHz)',
                statusColor: diag.hasMotion ? AppColors.successGreen : AppColors.textMuted,
              ),
              _sensorRow(
                Icons.favorite_border_rounded,
                'Heart Rate & HRV (RMSSD)',
                isDemo && diag.hasHeartRate
                    ? 'DEMO DATA ONLY'
                    : 'Unavailable — Phase E ECG R-peak & HRV processing not active yet',
                statusColor: AppColors.textMuted,
              ),
              _sensorRow(
                Icons.opacity_rounded,
                'MAX30100 SpO₂ / PPG',
                isDemo && diag.hasSpo2
                    ? 'DEMO DATA ONLY'
                    : 'Disabled — Hardware power issue (19B10005 inactive)',
                statusColor: AppColors.attentionAmber,
              ),
              _sensorRow(
                Icons.battery_unknown_rounded,
                'Battery Telemetry',
                isDemo && diag.hasBattery
                    ? 'DEMO DATA ONLY'
                    : 'Unavailable — No battery measurement hardware (0xFF sentinel)',
                statusColor: AppColors.textMuted,
              ),
              _sensorRow(
                Icons.thermostat_rounded,
                'Skin Temperature (19B10006)',
                'Permanently Removed from CardioCore hardware & protocol',
                statusColor: AppColors.textFaint,
              ),
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDeviceCard(
    BuildContext context,
    WidgetRef ref,
    WearableState wearable,
    WearableDiagnostics diag,
    int? mtu,
    bool mtuOk,
    bool isDemo,
  ) {
    final statusColor = isDemo
        ? const Color(0xFFFFA726)
        : (wearable.isConnected
            ? AppColors.successGreen
            : (wearable.isReconnecting ? AppColors.dataCyanBright : AppColors.textFaint));

    final statusText = isDemo ? 'DEMO MODE' : _statusLabel(wearable.connectionStatus);
    final deviceName = isDemo
        ? 'CardioCore-C3 Demo'
        : (wearable.deviceName ?? BleConstants.defaultDeviceName);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: statusColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                ),
                child: Icon(
                  isDemo ? Icons.science_rounded : Icons.bluetooth_connected_rounded,
                  color: statusColor,
                  size: 22,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      deviceName,
                      style: AppTypography.bodyMedium.copyWith(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      wearable.isReconnecting
                          ? '$statusText (attempt ${diag.reconnectAttempts}/${BleConstants.reconnectMaxAttempts})'
                          : statusText,
                      style: AppTypography.monoXs.copyWith(
                        color: statusColor,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          const Divider(height: 0.5, color: AppColors.borderSubtle),
          const SizedBox(height: AppSpacing.md),
          _diagRow('Operating Mode', isDemo ? 'Demo (Simulated)' : 'Wearable (Physical ESP32-C3 BLE)'),
          _diagRow('Device ID / MAC', wearable.deviceMac ?? 'Not paired'),
          _diagRow('Firmware Version', wearable.firmwareVersion),
          _diagRow(
            'Negotiated ATT MTU',
            mtu != null
                ? '$mtu bytes (${mtuOk ? "OK >= 59" : "INSUFFICIENT < 59"})'
                : 'Not negotiated',
            valueColor: mtu != null
                ? (mtuOk ? AppColors.successGreen : AppColors.urgentRed)
                : null,
          ),
          _diagRow(
            'Battery',
            wearable.batteryLevel != null ? '${wearable.batteryLevel}%' : 'Unavailable (0xFF)',
          ),

          if (wearable.error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              wearable.error!,
              style: AppTypography.tiny.copyWith(color: AppColors.attentionAmber),
            ),
          ],

          const SizedBox(height: AppSpacing.md),
          if (isDemo)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () {
                  ref.read(appModeProvider.notifier).state = AppMode.wearable;
                  context.push('/onboarding/wearable-pairing');
                },
                icon: const Icon(Icons.bluetooth_searching_rounded, size: 16),
                label: const Text('Switch to Wearable Mode & Pair ESP32-C3'),
              ),
            )
          else if (!wearable.isConnected)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => context.push('/onboarding/wearable-pairing'),
                    icon: const Icon(Icons.bluetooth_searching_rounded, size: 16),
                    label: const Text('Scan & Pair'),
                  ),
                ),
                if (wearable.device != null) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => ref.read(wearableProvider.notifier).reconnectDevice(),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Reconnect'),
                    ),
                  ),
                ],
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => context.push('/ecg'),
                    icon: const Icon(Icons.monitor_heart_outlined, size: 16),
                    label: const Text('View ECG'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => ref.read(wearableProvider.notifier).disconnectDevice(),
                    icon: const Icon(Icons.link_off_rounded, size: 16),
                    label: const Text('Disconnect'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _diagRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(label, style: AppTypography.tiny.copyWith(color: AppColors.textMuted)),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: AppTypography.monoXs.copyWith(
              color: valueColor ?? AppColors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sensorRow(
    IconData icon,
    String title,
    String desc, {
    Color statusColor = AppColors.textFaint,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: statusColor),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.bodySmall.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(desc, style: AppTypography.tiny.copyWith(color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  TextStyle get _labelStyle => AppTypography.sectionHeader.copyWith(
        color: AppColors.textFaint,
        fontSize: 10,
        letterSpacing: 1.0,
      );
}
