import 'dart:collection';
import 'ble_models.dart';

/// Outcome of evaluating an incoming ECG BLE packet against [EcgSequenceTracker].
class EcgSequenceEvaluation {
  final bool accepted;
  final bool isDuplicate;
  final bool isOutOfOrder;
  final bool isRollover;
  final int gapCountAdded;
  final int missedPacketsAdded;

  const EcgSequenceEvaluation({
    required this.accepted,
    this.isDuplicate = false,
    this.isOutOfOrder = false,
    this.isRollover = false,
    this.gapCountAdded = 0,
    this.missedPacketsAdded = 0,
  });
}

class _SeenPacketIdentity {
  final String deviceId;
  final String characteristicId;
  final int epoch;
  final int sequence;
  final int? deviceTimestampMs;
  final int payloadDigest;

  const _SeenPacketIdentity({
    required this.deviceId,
    required this.characteristicId,
    required this.epoch,
    required this.sequence,
    required this.deviceTimestampMs,
    required this.payloadDigest,
  });
}

/// Deterministic BLE ECG packet deduplication and 8-bit sequence tracker.
///
/// Handles:
/// - Normal `seq -> seq + 1` progression (zero gaps, even when samples match).
/// - Duplicate packets (`seq == lastSeq` or matching `(epoch, device, char, seq, deviceTs)` / digest):
///   dropped before buffers/counters without adding 255 missed packets.
/// - Valid 8-bit sequence rollover `255 -> 0` (zero gaps, never dropped).
/// - Genuine forward packet loss `1 <= delta < 128` (`10 -> 13` = 2 missed, `254 -> 1` = 2 missed).
/// - Late / out-of-order packets `delta >= 128` (`10 -> 11 -> 10`): rejected without advancing
///   accepted sequence state or fabricating `254` missed packets.
/// - Clean reset on reboot, BLE reconnection, or recording session change.
class EcgSequenceTracker {
  static const int _maxRecentWindow = 32;

  int? _lastAcceptedSeq;
  int? _lastAcceptedDeviceTsMs;
  final Queue<_SeenPacketIdentity> _recent = Queue<_SeenPacketIdentity>();

  int? get lastAcceptedSequence => _lastAcceptedSeq;
  int? get lastAcceptedDeviceTimestampMs => _lastAcceptedDeviceTsMs;

  void resetForRebootOrSession() {
    _lastAcceptedSeq = null;
    _lastAcceptedDeviceTsMs = null;
    _recent.clear();
  }

  /// Compute a compact 64-bit FNV-1a digest of samples + packet flags.
  /// Used only alongside sequence, epoch, characteristic, and device timestamp —
  /// never alone — so sequential packets with identical steady-state ADC values
  /// (e.g. lead-off rails) remain distinct when their sequence advances.
  static int computePayloadDigest(BleEcgBatch batch) {
    int hash = 0x811c9dc5;
    for (final s in batch.samples) {
      final bits = (s * 100.0).round();
      hash ^= (bits & 0xFFFFFFFF);
      hash = (hash * 0x01000193) & 0x7FFFFFFF;
    }
    hash ^= (batch.isLeadOff ? 1 : 0) | ((batch.isSaturated ? 1 : 0) << 1);
    hash = (hash * 0x01000193) & 0x7FFFFFFF;
    hash ^= batch.signalQuality.index;
    return (hash * 0x01000193) & 0x7FFFFFFF;
  }

  EcgSequenceEvaluation evaluate(
    BleEcgBatch batch, {
    String deviceId = 'unknown',
    String characteristicId = '19b10004',
    int epoch = 0,
  }) {
    final seq = batch.sequenceNumber & 0xFF;
    final devTs = batch.deviceTimestampMs;
    final digest = computePayloadDigest(batch);

    // 1. Check recent seen packet cache for duplicates in the same connection epoch.
    for (final seen in _recent) {
      if (seen.epoch == epoch &&
          seen.deviceId == deviceId &&
          seen.characteristicId == characteristicId &&
          seen.sequence == seq) {
        final tsMatches =
            devTs != null && seen.deviceTimestampMs != null && seen.deviceTimestampMs == devTs;
        final fallbackDigestMatches =
            (devTs == null || seen.deviceTimestampMs == null) && seen.payloadDigest == digest;
        if (tsMatches || fallbackDigestMatches) {
          return const EcgSequenceEvaluation(accepted: false, isDuplicate: true);
        }
      }
    }

    // Immediate same-sequence repeat without timestamp (e.g. synthetic or legacy packet).
    if (_lastAcceptedSeq != null && seq == _lastAcceptedSeq && devTs == null) {
      return const EcgSequenceEvaluation(accepted: false, isDuplicate: true);
    }

    // 2. First packet after connect, reconnect, session change, or reboot.
    if (_lastAcceptedSeq == null) {
      _recordAccepted(
        deviceId: deviceId,
        characteristicId: characteristicId,
        epoch: epoch,
        sequence: seq,
        deviceTimestampMs: devTs,
        payloadDigest: digest,
      );
      return const EcgSequenceEvaluation(accepted: true);
    }

    final prev = _lastAcceptedSeq!;
    final expected = (prev + 1) & 0xFF;
    final delta = (seq - expected) & 0xFF;
    final isRollover = prev > 200 && seq < 55 && delta < 128;

    // 3. Expected sequential or clean rollover (255 -> 0 => delta == 0).
    if (delta == 0) {
      _recordAccepted(
        deviceId: deviceId,
        characteristicId: characteristicId,
        epoch: epoch,
        sequence: seq,
        deviceTimestampMs: devTs,
        payloadDigest: digest,
      );
      return EcgSequenceEvaluation(accepted: true, isRollover: prev == 255 && seq == 0);
    }

    // 4. Genuine forward gap (`1 <= delta < 128`, e.g. 10 -> 13 or 254 -> 1).
    if (delta < 128) {
      _recordAccepted(
        deviceId: deviceId,
        characteristicId: characteristicId,
        epoch: epoch,
        sequence: seq,
        deviceTimestampMs: devTs,
        payloadDigest: digest,
      );
      return EcgSequenceEvaluation(
        accepted: true,
        isRollover: isRollover,
        gapCountAdded: 1,
        missedPacketsAdded: delta,
      );
    }

    // 5. Large forward jump crossing >=128 packets corroborated by >12.8s device clock jump.
    if (devTs != null &&
        _lastAcceptedDeviceTsMs != null &&
        devTs - _lastAcceptedDeviceTsMs! > 12800) {
      final estimatedMissed = ((devTs - _lastAcceptedDeviceTsMs!) ~/ 100 - 1).clamp(1, 100000);
      _recordAccepted(
        deviceId: deviceId,
        characteristicId: characteristicId,
        epoch: epoch,
        sequence: seq,
        deviceTimestampMs: devTs,
        payloadDigest: digest,
      );
      return EcgSequenceEvaluation(
        accepted: true,
        isRollover: isRollover,
        gapCountAdded: 1,
        missedPacketsAdded: estimatedMissed,
      );
    }

    // 6. Backward sequence transition (`delta >= 128`, e.g. 10 -> 11 -> 10):
    // Delayed/out-of-order stale packet (do NOT count as 254 missing packets and
    // do NOT advance _lastAcceptedSeq).
    return const EcgSequenceEvaluation(
      accepted: false,
      isOutOfOrder: true,
    );
  }

  void _recordAccepted({
    required String deviceId,
    required String characteristicId,
    required int epoch,
    required int sequence,
    required int? deviceTimestampMs,
    required int payloadDigest,
  }) {
    _lastAcceptedSeq = sequence;
    if (deviceTimestampMs != null) {
      _lastAcceptedDeviceTsMs = deviceTimestampMs;
    }
    _recent.addLast(
      _SeenPacketIdentity(
        deviceId: deviceId,
        characteristicId: characteristicId,
        epoch: epoch,
        sequence: sequence,
        deviceTimestampMs: deviceTimestampMs,
        payloadDigest: payloadDigest,
      ),
    );
    while (_recent.length > _maxRecentWindow) {
      _recent.removeFirst();
    }
  }
}
