/// Domain Models for CardioCore Mobile Presentation State
library;

enum WearableLiveStatus {
  live,
  stale,
  disconnected,
}

enum AlertLevel {
  informational,
  attention,
  urgent,
}

class HealthMetricsModel {
  final int? heartRate;
  final int? hrv;
  final int? spo2;
  final String? activityLevel;
  final double? motionIndex;
  final double? ax;
  final double? ay;
  final double? az;
  final double? accelMagnitudeG;
  final int? signalQuality;
  final bool isLeadOff;
  final bool isSaturated;
  final String timestamp;

  const HealthMetricsModel({
    this.heartRate,
    this.hrv,
    this.spo2,
    this.activityLevel,
    this.motionIndex,
    this.ax,
    this.ay,
    this.az,
    this.accelMagnitudeG,
    this.signalQuality,
    this.isLeadOff = false,
    this.isSaturated = false,
    required this.timestamp,
  });

  HealthMetricsModel copyWith({
    int? heartRate,
    bool clearHeartRate = false,
    int? hrv,
    bool clearHrv = false,
    int? spo2,
    bool clearSpo2 = false,
    String? activityLevel,
    double? motionIndex,
    double? ax,
    double? ay,
    double? az,
    double? accelMagnitudeG,
    int? signalQuality,
    bool? isLeadOff,
    bool? isSaturated,
    String? timestamp,
  }) {
    return HealthMetricsModel(
      heartRate: clearHeartRate ? null : (heartRate ?? this.heartRate),
      hrv: clearHrv ? null : (hrv ?? this.hrv),
      spo2: clearSpo2 ? null : (spo2 ?? this.spo2),
      activityLevel: activityLevel ?? this.activityLevel,
      motionIndex: motionIndex ?? this.motionIndex,
      ax: ax ?? this.ax,
      ay: ay ?? this.ay,
      az: az ?? this.az,
      accelMagnitudeG: accelMagnitudeG ?? this.accelMagnitudeG,
      signalQuality: signalQuality ?? this.signalQuality,
      isLeadOff: isLeadOff ?? this.isLeadOff,
      isSaturated: isSaturated ?? this.isSaturated,
      timestamp: timestamp ?? this.timestamp,
    );
  }

  /// Initial unmeasured state for Wearable Mode — never fabricates sensor values.
  factory HealthMetricsModel.empty() {
    return const HealthMetricsModel(
      heartRate: null,
      hrv: null,
      spo2: null,
      activityLevel: null,
      motionIndex: null,
      ax: null,
      ay: null,
      az: null,
      accelMagnitudeG: null,
      signalQuality: null,
      isLeadOff: false,
      isSaturated: false,
      timestamp: 'Awaiting sensor',
    );
  }

  /// Demo Mode mock data (skin temperature permanently removed).
  factory HealthMetricsModel.mock() {
    return const HealthMetricsModel(
      heartRate: 74,
      hrv: 48,
      spo2: 98,
      activityLevel: 'Moderate',
      motionIndex: 0.04,
      ax: 0.01,
      ay: 0.02,
      az: 0.99,
      accelMagnitudeG: 0.99,
      signalQuality: 96,
      isLeadOff: false,
      isSaturated: false,
      timestamp: 'Just now',
    );
  }
}

class BaselineMetricsModel {
  final int restingHr;
  final int hrvRmssd;
  final double? spo2;
  final int systolicBp;
  final int confidenceScore;
  final int calibrationDays;
  final bool isCalibrated;

  const BaselineMetricsModel({
    required this.restingHr,
    required this.hrvRmssd,
    this.spo2,
    this.systolicBp = 120,
    required this.confidenceScore,
    required this.calibrationDays,
    required this.isCalibrated,
  });

  factory BaselineMetricsModel.mock() {
    return const BaselineMetricsModel(
      restingHr: 68,
      hrvRmssd: 52,
      spo2: 98.5,
      systolicBp: 120,
      confidenceScore: 94,
      calibrationDays: 7,
      isCalibrated: true,
    );
  }
}

class CurrentTwinStateModel {
  final int restingHr;
  final int hrvRmssd;
  final double? spo2;
  final int cvStateScore;
  final String cvStateLabel;
  final String dailyTrajectory;

  const CurrentTwinStateModel({
    required this.restingHr,
    required this.hrvRmssd,
    this.spo2,
    required this.cvStateScore,
    required this.cvStateLabel,
    required this.dailyTrajectory,
  });

  factory CurrentTwinStateModel.mock() {
    return const CurrentTwinStateModel(
      restingHr: 74,
      hrvRmssd: 48,
      spo2: 98.0,
      cvStateScore: 82,
      cvStateLabel: 'STABLE',
      dailyTrajectory: 'Stable',
    );
  }
}

class DigitalTwinModel {
  final BaselineMetricsModel personalBaseline;
  final CurrentTwinStateModel currentState;
  final double riskScore;
  final String riskCategory;
  final double thrombosisRisk;
  final String lastUpdated;

  const DigitalTwinModel({
    required this.personalBaseline,
    required this.currentState,
    required this.riskScore,
    required this.riskCategory,
    required this.thrombosisRisk,
    required this.lastUpdated,
  });

  DigitalTwinModel copyWith({
    BaselineMetricsModel? personalBaseline,
    CurrentTwinStateModel? currentState,
    double? riskScore,
    String? riskCategory,
    double? thrombosisRisk,
    String? lastUpdated,
  }) {
    return DigitalTwinModel(
      personalBaseline: personalBaseline ?? this.personalBaseline,
      currentState: currentState ?? this.currentState,
      riskScore: riskScore ?? this.riskScore,
      riskCategory: riskCategory ?? this.riskCategory,
      thrombosisRisk: thrombosisRisk ?? this.thrombosisRisk,
      lastUpdated: lastUpdated ?? this.lastUpdated,
    );
  }

  factory DigitalTwinModel.mock() {
    return DigitalTwinModel(
      personalBaseline: BaselineMetricsModel.mock(),
      currentState: CurrentTwinStateModel.mock(),
      riskScore: 0.18,
      riskCategory: 'OPTIMAL',
      thrombosisRisk: 0.14,
      lastUpdated: 'Just now',
    );
  }
}

class InsightModel {
  final String id;
  final String category;
  final String title;
  final String whatChanged;
  final String whyItMatters;
  final String suggestedAction;
  final String severity; // 'info', 'positive', 'attention'
  final String timestamp;

  const InsightModel({
    required this.id,
    required this.category,
    required this.title,
    String? whatChanged,
    String? whyItMatters,
    String? suggestedAction,
    String? observation,
    String? physiologicalContext,
    String? actionableGuidance,
    required this.severity,
    required this.timestamp,
  })  : whatChanged = whatChanged ?? (observation ?? ''),
        whyItMatters = whyItMatters ?? (physiologicalContext ?? ''),
        suggestedAction = suggestedAction ?? (actionableGuidance ?? '');

  factory InsightModel.mock() {
    return const InsightModel(
      id: 'ins-01',
      category: 'HRV',
      title: 'Autonomic Balance Notice',
      whatChanged: 'Your HRV (48 ms) is 7.7% below your learned 7-day personal baseline (52 ms).',
      whyItMatters: 'Mild parasympathetic withdrawal typically reflects physiological recovery after moderate physical or cognitive exertion.',
      suggestedAction: 'Prioritize adequate hydration and consider 15-20 minutes of mindful breathing or earlier sleep tonight.',
      severity: 'info',
      timestamp: 'Today at 08:30 AM',
    );
  }
}

class AlertModel {
  final String id;
  final AlertLevel level;
  final String title;
  final String message;
  final bool acknowledged;
  final String timestamp;

  const AlertModel({
    required this.id,
    required this.level,
    required this.title,
    required this.message,
    required this.acknowledged,
    required this.timestamp,
  });

  AlertModel copyWith({
    String? id,
    AlertLevel? level,
    String? title,
    String? message,
    bool? acknowledged,
    String? timestamp,
  }) {
    return AlertModel(
      id: id ?? this.id,
      level: level ?? this.level,
      title: title ?? this.title,
      message: message ?? this.message,
      acknowledged: acknowledged ?? this.acknowledged,
      timestamp: timestamp ?? this.timestamp,
    );
  }

  factory AlertModel.mockAttention() {
    return const AlertModel(
      id: 'alt-02',
      level: AlertLevel.attention,
      title: 'Resting Heart Rate Elevation',
      message: 'Resting heart rate was 6 bpm higher during today\'s late afternoon rest interval compared to baseline norm.',
      acknowledged: false,
      timestamp: 'Yesterday, 04:15 PM',
    );
  }
}

class WearableDeviceModel {
  final String id;
  final String name;
  final String model;
  final String macAddress;
  final int? batteryLevel; // null until battery ADC/fuel-gauge hardware exists
  final bool isConnected;
  final String signalQuality;
  final String lastSyncTime;
  final String firmwareVersion;
  final int? negotiatedMtu;
  final bool isLeadOff;
  final bool isSaturated;

  const WearableDeviceModel({
    required this.id,
    required this.name,
    this.model = 'ESP32-C3 SuperMini',
    this.macAddress = '',
    this.batteryLevel,
    required this.isConnected,
    this.signalQuality = 'UNKNOWN',
    required this.lastSyncTime,
    this.firmwareVersion = 'v1.1.0-c3',
    this.negotiatedMtu,
    this.isLeadOff = false,
    this.isSaturated = false,
  });

  WearableDeviceModel copyWith({
    String? id,
    String? name,
    String? model,
    String? macAddress,
    int? batteryLevel,
    bool clearBatteryLevel = false,
    bool? isConnected,
    String? signalQuality,
    String? lastSyncTime,
    String? firmwareVersion,
    int? negotiatedMtu,
    bool? isLeadOff,
    bool? isSaturated,
  }) {
    return WearableDeviceModel(
      id: id ?? this.id,
      name: name ?? this.name,
      model: model ?? this.model,
      macAddress: macAddress ?? this.macAddress,
      batteryLevel: clearBatteryLevel ? null : (batteryLevel ?? this.batteryLevel),
      isConnected: isConnected ?? this.isConnected,
      signalQuality: signalQuality ?? this.signalQuality,
      lastSyncTime: lastSyncTime ?? this.lastSyncTime,
      firmwareVersion: firmwareVersion ?? this.firmwareVersion,
      negotiatedMtu: negotiatedMtu ?? this.negotiatedMtu,
      isLeadOff: isLeadOff ?? this.isLeadOff,
      isSaturated: isSaturated ?? this.isSaturated,
    );
  }

  factory WearableDeviceModel.mock() {
    return const WearableDeviceModel(
      id: 'esp32-c3-demo',
      name: 'CardioCore-C3 Demo',
      model: 'Simulated ESP32-C3',
      macAddress: '00:00:00:00:00:00',
      batteryLevel: 78,
      isConnected: true,
      signalQuality: 'EXCELLENT',
      lastSyncTime: 'Just now',
      firmwareVersion: 'v1.1.0-demo',
    );
  }
}

// ---------------------------------------------------------------------------
// Phase 2 Clinical Domain Models
// ---------------------------------------------------------------------------

class Patient {
  final String id;
  final String fullName;
  final String dateOfBirth; // YYYY-MM-DD
  final int age;
  final String sex; // 'male' | 'female' | 'other'
  final double heightCm;
  final double weightKg;
  final double bmi;
  final double? waistCm;
  final double? hipCm;
  final String ethnicity;
  final String createdAt;

  const Patient({
    required this.id,
    required this.fullName,
    required this.dateOfBirth,
    required this.age,
    required this.sex,
    required this.heightCm,
    required this.weightKg,
    required this.bmi,
    this.waistCm,
    this.hipCm,
    this.ethnicity = 'South Asian',
    required this.createdAt,
  });

  Patient copyWith({
    String? id,
    String? fullName,
    String? dateOfBirth,
    int? age,
    String? sex,
    double? heightCm,
    double? weightKg,
    double? bmi,
    double? waistCm,
    double? hipCm,
    String? ethnicity,
    String? createdAt,
  }) {
    return Patient(
      id: id ?? this.id,
      fullName: fullName ?? this.fullName,
      dateOfBirth: dateOfBirth ?? this.dateOfBirth,
      age: age ?? this.age,
      sex: sex ?? this.sex,
      heightCm: heightCm ?? this.heightCm,
      weightKg: weightKg ?? this.weightKg,
      bmi: bmi ?? this.bmi,
      waistCm: waistCm ?? this.waistCm,
      hipCm: hipCm ?? this.hipCm,
      ethnicity: ethnicity ?? this.ethnicity,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  factory Patient.mock() {
    return const Patient(
      id: 'pt-86102',
      fullName: 'Sarthak Raut',
      dateOfBirth: '1992-06-15',
      age: 34,
      sex: 'male',
      heightCm: 178,
      weightKg: 75.5,
      bmi: 23.8,
      waistCm: 84,
      hipCm: 96,
      ethnicity: 'South Asian',
      createdAt: '2026-09-01T08:00:00Z',
    );
  }
}

class MedicalCondition {
  final String id;
  final String name;
  final String? diagnosedDate;
  final bool doctorDiagnosed;
  final String? notes;

  const MedicalCondition({
    required this.id,
    required this.name,
    this.diagnosedDate,
    required this.doctorDiagnosed,
    this.notes,
  });

  factory MedicalCondition.mock() {
    return const MedicalCondition(
      id: 'cond-01',
      name: 'Mild Essential Hypertension',
      diagnosedDate: '2024-03-12',
      doctorDiagnosed: true,
      notes: 'Well-controlled on low-dose medication. Monitored with home cuff.',
    );
  }

  String get diagnosedYear => diagnosedDate != null ? diagnosedDate!.split('-').first : '2024';
  String get status => doctorDiagnosed ? 'Verified' : 'Reported';
}

class LipidProfile {
  final double totalCholesterol; // mg/dL
  final double ldl;              // mg/dL
  final double hdl;              // mg/dL
  final double triglycerides;    // mg/dL
  final double? vldl;            // mg/dL
  final double nonHdl;           // mg/dL
  final String reportDate;
  final String source;
  final String unit;

  const LipidProfile({
    required this.totalCholesterol,
    required this.ldl,
    required this.hdl,
    required this.triglycerides,
    this.vldl = 26,
    required this.nonHdl,
    required this.reportDate,
    this.source = 'Laboratory Blood Test',
    this.unit = 'mg/dL',
  });

  double get ldlCholesterol => ldl;
  double get hdlCholesterol => hdl;

  LipidProfile copyWith({
    double? totalCholesterol,
    double? ldl,
    double? hdl,
    double? triglycerides,
    double? vldl,
    double? nonHdl,
    String? reportDate,
    String? source,
    String? unit,
  }) {
    return LipidProfile(
      totalCholesterol: totalCholesterol ?? this.totalCholesterol,
      ldl: ldl ?? this.ldl,
      hdl: hdl ?? this.hdl,
      triglycerides: triglycerides ?? this.triglycerides,
      vldl: vldl ?? this.vldl,
      nonHdl: nonHdl ?? this.nonHdl,
      reportDate: reportDate ?? this.reportDate,
      source: source ?? this.source,
      unit: unit ?? this.unit,
    );
  }

  factory LipidProfile.mock() {
    return const LipidProfile(
      totalCholesterol: 188,
      ldl: 110,
      hdl: 52,
      triglycerides: 130,
      vldl: 26,
      nonHdl: 136,
      reportDate: '2026-08-20',
      source: 'Laboratory Blood Test',
      unit: 'mg/dL',
    );
  }
}

class Medication {
  final String id;
  final String name;
  final String dosage;
  final String schedule; // 'Once daily' | 'Twice daily' | 'Thrice daily' | 'As needed' | 'Weekly'
  final List<String> timeOfDay;
  final bool reminderEnabled;
  final String? notes;

  const Medication({
    required this.id,
    required this.name,
    required this.dosage,
    required this.schedule,
    required this.timeOfDay,
    this.reminderEnabled = true,
    this.notes,
  });

  factory Medication.mock() {
    return const Medication(
      id: 'med-01',
      name: 'Telmisartan',
      dosage: '20 mg',
      schedule: 'Once daily',
      timeOfDay: ['08:00 AM'],
      reminderEnabled: true,
      notes: 'Take with morning glass of water.',
    );
  }

  String get frequency => schedule;
}

class FamilyHistoryItem {
  final String id;
  final String condition;
  final String relation; // 'Parent' | 'Sibling' | 'Grandparent' | 'Child' | 'Other'
  final int? ageOfOnset;
  final String? notes;

  const FamilyHistoryItem({
    required this.id,
    required this.condition,
    required this.relation,
    this.ageOfOnset,
    this.notes,
  });

  factory FamilyHistoryItem.mock() {
    return const FamilyHistoryItem(
      id: 'fam-01',
      condition: 'Coronary Artery Disease',
      relation: 'Parent',
      ageOfOnset: 58,
      notes: 'Maternal history.',
    );
  }
}

class EmergencyPreferences {
  final String emergencyContactName;
  final String emergencyContactPhone;
  final String emergencyContactRelation;
  final String preferredHospital;
  final String preferredDoctor;
  final bool autoUrgentBookingEnabled;
  final bool shareDataInEmergency;
  final bool notifyContactOnUrgent;

  const EmergencyPreferences({
    required this.emergencyContactName,
    required this.emergencyContactPhone,
    required this.emergencyContactRelation,
    required this.preferredHospital,
    required this.preferredDoctor,
    this.autoUrgentBookingEnabled = false,
    this.shareDataInEmergency = true,
    this.notifyContactOnUrgent = true,
  });

  EmergencyPreferences copyWith({
    String? emergencyContactName,
    String? emergencyContactPhone,
    String? emergencyContactRelation,
    String? preferredHospital,
    String? preferredDoctor,
    bool? autoUrgentBookingEnabled,
    bool? shareDataInEmergency,
    bool? notifyContactOnUrgent,
  }) {
    return EmergencyPreferences(
      emergencyContactName: emergencyContactName ?? this.emergencyContactName,
      emergencyContactPhone: emergencyContactPhone ?? this.emergencyContactPhone,
      emergencyContactRelation: emergencyContactRelation ?? this.emergencyContactRelation,
      preferredHospital: preferredHospital ?? this.preferredHospital,
      preferredDoctor: preferredDoctor ?? this.preferredDoctor,
      autoUrgentBookingEnabled: autoUrgentBookingEnabled ?? this.autoUrgentBookingEnabled,
      shareDataInEmergency: shareDataInEmergency ?? this.shareDataInEmergency,
      notifyContactOnUrgent: notifyContactOnUrgent ?? this.notifyContactOnUrgent,
    );
  }

  factory EmergencyPreferences.mock() {
    return const EmergencyPreferences(
      emergencyContactName: 'Ananya Raut',
      emergencyContactPhone: '+91 98765 43210',
      emergencyContactRelation: 'Spouse',
      preferredHospital: 'Apollo Cardiac Institute, Bannerghatta',
      preferredDoctor: 'Dr. Vikramaditya Sen, MD, DM (Cardiology)',
      autoUrgentBookingEnabled: false,
      shareDataInEmergency: true,
      notifyContactOnUrgent: true,
    );
  }
}

class Doctor {
  final String id;
  final String name;
  final String specialization;
  final int experienceYears;
  final String hospital;
  final double distanceKm;
  final List<String> availableSlots;
  final String fee;
  final List<String> languages;
  final double rating;
  final List<String> consultationType;

  const Doctor({
    required this.id,
    required this.name,
    required this.specialization,
    required this.experienceYears,
    required this.hospital,
    required this.distanceKm,
    required this.availableSlots,
    required this.fee,
    required this.languages,
    required this.rating,
    required this.consultationType,
  });

  factory Doctor.mock() {
    return const Doctor(
      id: 'doc-01',
      name: 'Dr. Vikramaditya Sen',
      specialization: 'Consultant Cardiologist & Electrophysiologist',
      experienceYears: 18,
      hospital: 'Apollo Cardiac Institute',
      distanceKm: 3.4,
      availableSlots: ['Today 04:30 PM', 'Tomorrow 10:00 AM', 'Tomorrow 02:30 PM'],
      fee: '₹1,500',
      languages: ['English', 'Hindi', 'Bengali'],
      rating: 4.9,
      consultationType: ['in-person', 'video'],
    );
  }
}

class Appointment {
  final String id;
  final String doctorId;
  final String doctorName;
  final String specialization;
  final String hospital;
  final String date;
  final String time;
  final String type; // 'in-person' | 'video'
  final String status; // 'upcoming' | 'completed' | 'cancelled'
  final bool sharedHealthData;

  const Appointment({
    required this.id,
    required this.doctorId,
    required this.doctorName,
    required this.specialization,
    required this.hospital,
    required this.date,
    required this.time,
    required this.type,
    required this.status,
    this.sharedHealthData = true,
  });

  factory Appointment.mock() {
    return const Appointment(
      id: 'apt-01',
      doctorId: 'doc-01',
      doctorName: 'Dr. Vikramaditya Sen',
      specialization: 'Consultant Cardiologist',
      hospital: 'Apollo Cardiac Institute',
      date: '2026-10-05',
      time: '10:00 AM',
      type: 'in-person',
      status: 'upcoming',
      sharedHealthData: true,
    );
  }
}

class ECGRecording {
  final String id;
  final String timestamp;
  final int durationSeconds;
  final int heartRate;
  final int sampleRateHz;
  final String lead;
  final String signalQuality;
  final List<double> samples;
  final String? notes;

  const ECGRecording({
    required this.id,
    required this.timestamp,
    required this.durationSeconds,
    required this.heartRate,
    this.sampleRateHz = 250,
    this.lead = 'Lead I (Bipolar Wrist-to-Chest)',
    this.signalQuality = 'High',
    required this.samples,
    this.notes,
  });

  factory ECGRecording.mock() {
    return const ECGRecording(
      id: 'ecg-01',
      timestamp: '2026-09-28T09:15:00Z',
      durationSeconds: 30,
      heartRate: 72,
      sampleRateHz: 250,
      lead: 'Lead I (Bipolar Wrist-to-Chest)',
      signalQuality: 'High',
      samples: [
        0.0, 0.05, 0.12, 0.08, 0.0, -0.05, -0.15, 0.85, -0.3, 0.0, 0.15, 0.25, 0.2, 0.08, 0.0,
        0.0, 0.04, 0.11, 0.07, 0.0, -0.06, -0.14, 0.88, -0.32, 0.0, 0.16, 0.26, 0.19, 0.07, 0.0,
      ],
      notes: 'Resting baseline calibration recording.',
    );
  }
}

// ---------------------------------------------------------------------------
// Type Aliases
// ---------------------------------------------------------------------------
typedef CurrentMetrics = HealthMetricsModel;
typedef DigitalTwin = DigitalTwinModel;
typedef WearableDevice = WearableDeviceModel;
typedef ClinicalAlert = AlertModel;
typedef ClinicalInsight = InsightModel;

abstract class MockHealthData {
  static const currentMetrics = HealthMetricsModel(
    heartRate: 72,
    hrv: 48,
    spo2: 98,
    activityLevel: 'Normal',
    motionIndex: 0.03,
    signalQuality: 98,
    timestamp: 'Just now',
  );

  static const baseline = BaselineMetricsModel(
    restingHr: 68,
    hrvRmssd: 45,
    spo2: 98.0,
    systolicBp: 120,
    confidenceScore: 94,
    calibrationDays: 7,
    isCalibrated: true,
  );

  static final twin = DigitalTwinModel(
    personalBaseline: baseline,
    currentState: const CurrentTwinStateModel(
      restingHr: 72,
      hrvRmssd: 48,
      spo2: 98.0,
      cvStateScore: 84,
      cvStateLabel: 'OPTIMAL STABLE',
      dailyTrajectory: 'Improving +2.4% vs 7d',
    ),
    riskScore: 0.14,
    riskCategory: 'LOW',
    thrombosisRisk: 0.12,
    lastUpdated: 'Just now',
  );

  static const sampleAlert = AlertModel(
    id: 'alt-01',
    level: AlertLevel.attention,
    title: 'Autonomic Baseline Variance',
    message: 'Resting sympathetic tone has shifted +4.2% over the last 48-hour rolling window.',
    acknowledged: false,
    timestamp: 'Today at 08:30 AM',
  );

  static const sampleInsight = InsightModel(
    id: 'ins-01',
    category: 'HRV',
    title: 'Sympathetic Tone Normalization',
    whatChanged: 'Your HRV has stabilized within 2 ms of your calibrated baseline.',
    whyItMatters: 'Indicates good recovery and healthy parasympathetic modulation.',
    suggestedAction: 'Maintain current sleep and aerobic activity routine.',
    severity: 'positive',
    timestamp: 'Today at 08:30 AM',
  );

  static const wearableDevice = WearableDeviceModel(
    id: 'nordic-52840-01',
    name: 'CardioCore Sensor Node',
    batteryLevel: 78,
    isConnected: true,
    lastSyncTime: 'Just now',
  );
}
