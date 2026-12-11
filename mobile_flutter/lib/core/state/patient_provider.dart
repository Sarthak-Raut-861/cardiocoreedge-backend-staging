import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/health_models.dart';

class PatientState {
  final Patient patient;
  final List<MedicalCondition> conditions;
  final LipidProfile lipids;
  final List<Medication> medications;
  final List<FamilyHistoryItem> familyHistory;
  final EmergencyPreferences emergencyPreferences;
  final bool onboardingCompleted;
  final bool backendConnected;
  final bool isSyncing;
  final String? syncError;

  const PatientState({
    required this.patient,
    required this.conditions,
    required this.lipids,
    required this.medications,
    required this.familyHistory,
    required this.emergencyPreferences,
    this.onboardingCompleted = false,
    this.backendConnected = false,
    this.isSyncing = false,
    this.syncError,
  });

  PatientState copyWith({
    Patient? patient,
    List<MedicalCondition>? conditions,
    LipidProfile? lipids,
    List<Medication>? medications,
    List<FamilyHistoryItem>? familyHistory,
    EmergencyPreferences? emergencyPreferences,
    bool? onboardingCompleted,
    bool? backendConnected,
    bool? isSyncing,
    String? syncError,
  }) {
    return PatientState(
      patient: patient ?? this.patient,
      conditions: conditions ?? this.conditions,
      lipids: lipids ?? this.lipids,
      medications: medications ?? this.medications,
      familyHistory: familyHistory ?? this.familyHistory,
      emergencyPreferences: emergencyPreferences ?? this.emergencyPreferences,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      backendConnected: backendConnected ?? this.backendConnected,
      isSyncing: isSyncing ?? this.isSyncing,
      syncError: syncError,
    );
  }

  factory PatientState.initial() {
    return PatientState(
      patient: Patient.mock(),
      conditions: [MedicalCondition.mock()],
      lipids: LipidProfile.mock(),
      medications: [
        Medication.mock(),
        const Medication(
          id: 'med-02',
          name: 'Omega-3 Marine Oil',
          dosage: '1000 mg',
          schedule: 'Once daily',
          timeOfDay: ['01:00 PM'],
          reminderEnabled: false,
          notes: 'Dietary supplement with lunch.',
        ),
      ],
      familyHistory: [
        FamilyHistoryItem.mock(),
        const FamilyHistoryItem(
          id: 'fam-02',
          condition: 'Type 2 Diabetes',
          relation: 'Grandparent',
          ageOfOnset: 65,
          notes: 'Paternal grandmother.',
        ),
      ],
      emergencyPreferences: EmergencyPreferences.mock(),
      onboardingCompleted: false,
    );
  }
}

class PatientNotifier extends StateNotifier<PatientState> {
  PatientNotifier() : super(PatientState.initial());

  void updatePatient(Patient updated) {
    state = state.copyWith(patient: updated);
  }

  void updateDemographics({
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
  }) {
    final updated = state.patient.copyWith(
      fullName: fullName,
      dateOfBirth: dateOfBirth,
      age: age,
      sex: sex,
      heightCm: heightCm,
      weightKg: weightKg,
      bmi: bmi ?? (heightCm != null && weightKg != null ? (weightKg / ((heightCm / 100) * (heightCm / 100))) : null),
      waistCm: waistCm,
      hipCm: hipCm,
      ethnicity: ethnicity,
    );
    state = state.copyWith(patient: updated);
  }

  void setConditions(List<MedicalCondition> list) {
    state = state.copyWith(conditions: list);
  }

  void addCondition(MedicalCondition condition) {
    state = state.copyWith(conditions: [...state.conditions, condition]);
  }

  void removeCondition(String id) {
    state = state.copyWith(
      conditions: state.conditions.where((c) => c.id != id).toList(),
    );
  }

  void setLipids(LipidProfile lipids) {
    state = state.copyWith(lipids: lipids);
  }

  void addMedication(Medication medication) {
    state = state.copyWith(medications: [...state.medications, medication]);
  }

  void removeMedication(String id) {
    state = state.copyWith(
      medications: state.medications.where((m) => m.id != id).toList(),
    );
  }

  void setFamilyHistory(List<FamilyHistoryItem> list) {
    state = state.copyWith(familyHistory: list);
  }

  void addFamilyHistory(FamilyHistoryItem item) {
    state = state.copyWith(familyHistory: [...state.familyHistory, item]);
  }

  void removeFamilyHistory(String id) {
    state = state.copyWith(
      familyHistory: state.familyHistory.where((f) => f.id != id).toList(),
    );
  }

  void setEmergencyPreferences(EmergencyPreferences prefs) {
    state = state.copyWith(emergencyPreferences: prefs);
  }

  void completeOnboarding() {
    state = state.copyWith(onboardingCompleted: true);
  }

  void resetOnboarding() {
    state = state.copyWith(onboardingCompleted: false);
  }
}

final patientProvider = StateNotifierProvider<PatientNotifier, PatientState>((ref) {
  return PatientNotifier();
});
