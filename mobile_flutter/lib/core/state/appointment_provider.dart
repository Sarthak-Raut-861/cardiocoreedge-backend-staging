import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/health_models.dart';

class AppointmentState {
  final List<Doctor> doctors;
  final List<Appointment> appointments;
  final Doctor? selectedDoctor;

  const AppointmentState({
    required this.doctors,
    required this.appointments,
    this.selectedDoctor,
  });

  AppointmentState copyWith({
    List<Doctor>? doctors,
    List<Appointment>? appointments,
    Doctor? selectedDoctor,
    bool clearSelectedDoctor = false,
  }) {
    return AppointmentState(
      doctors: doctors ?? this.doctors,
      appointments: appointments ?? this.appointments,
      selectedDoctor: clearSelectedDoctor ? null : (selectedDoctor ?? this.selectedDoctor),
    );
  }

  factory AppointmentState.initial() {
    return AppointmentState(
      doctors: [
        Doctor.mock(),
        const Doctor(
          id: 'doc-02',
          name: 'Dr. Priyadarshini Mehta',
          specialization: 'Preventive Cardiologist & Lipidologist',
          experienceYears: 14,
          hospital: 'Manipal Heart Foundation',
          distanceKm: 5.8,
          availableSlots: ['Tomorrow 11:30 AM', 'Day after tomorrow 03:00 PM'],
          fee: '₹1,200',
          languages: ['English', 'Hindi', 'Gujarati'],
          rating: 4.8,
          consultationType: ['in-person', 'video'],
        ),
        const Doctor(
          id: 'doc-03',
          name: 'Dr. Rahul Mukherjee',
          specialization: 'Interventional Cardiologist',
          experienceYears: 22,
          hospital: 'Fortis Memorial Research Institute',
          distanceKm: 8.2,
          availableSlots: ['Today 06:00 PM', 'Thursday 10:00 AM'],
          fee: '₹2,000',
          languages: ['English', 'Hindi'],
          rating: 4.95,
          consultationType: ['in-person'],
        ),
      ],
      appointments: [
        Appointment.mock(),
      ],
      selectedDoctor: null,
    );
  }
}

class AppointmentNotifier extends StateNotifier<AppointmentState> {
  AppointmentNotifier() : super(AppointmentState.initial());

  void selectDoctor(Doctor doctor) {
    state = state.copyWith(selectedDoctor: doctor);
  }

  void bookAppointment({
    required Doctor doctor,
    required String date,
    required String time,
    required String type,
  }) {
    final newApt = Appointment(
      id: 'apt-${DateTime.now().millisecondsSinceEpoch}',
      doctorId: doctor.id,
      doctorName: doctor.name,
      specialization: doctor.specialization,
      hospital: doctor.hospital,
      date: date,
      time: time,
      type: type,
      status: 'upcoming',
      sharedHealthData: true,
    );

    state = state.copyWith(
      appointments: [newApt, ...state.appointments],
    );
  }

  void cancelAppointment(String id) {
    final updated = state.appointments.map((a) {
      if (a.id == id) {
        return Appointment(
          id: a.id,
          doctorId: a.doctorId,
          doctorName: a.doctorName,
          specialization: a.specialization,
          hospital: a.hospital,
          date: a.date,
          time: a.time,
          type: a.type,
          status: 'cancelled',
          sharedHealthData: a.sharedHealthData,
        );
      }
      return a;
    }).toList();

    state = state.copyWith(appointments: updated);
  }
}

final appointmentProvider = StateNotifierProvider<AppointmentNotifier, AppointmentState>((ref) {
  return AppointmentNotifier();
});
