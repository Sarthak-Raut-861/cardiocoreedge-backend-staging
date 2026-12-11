import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/widgets/detail_app_bar.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/state/patient_provider.dart';
import '../../../core/state/digital_twin_provider.dart';

class CardiovascularProfileScreen extends ConsumerStatefulWidget {
  const CardiovascularProfileScreen({super.key});

  @override
  ConsumerState<CardiovascularProfileScreen> createState() => _CardiovascularProfileScreenState();
}

class _CardiovascularProfileScreenState extends ConsumerState<CardiovascularProfileScreen> {
  int _activeTabIndex = 0; // 0: LIPID, 1: MEDICAL, 2: RISK

  @override
  Widget build(BuildContext context) {
    final patient = ref.watch(patientProvider);
    final twin = ref.watch(digitalTwinProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const DetailAppBar(
        title: 'Cardiovascular Profile',
        subtitle: 'Multi-Modal Phenotype',
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            // Tab bar
            Container(
              margin: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppColors.surfaceSubtle,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: Row(
                children: [
                  _buildTab('🔬 LIPID PANEL', 0),
                  _buildTab('📋 CLINICAL HISTORY', 1),
                  _buildTab('📊 RISK PATHWAYS', 2),
                ],
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                child: _activeTabIndex == 0
                    ? _buildLipidTab(patient, context)
                    : _activeTabIndex == 1
                        ? _buildMedicalTab(patient)
                        : _buildRiskTab(twin),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTab(String label, int index) {
    final isSelected = _activeTabIndex == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _activeTabIndex = index),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.surfaceElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: AppTypography.caption.copyWith(
              fontSize: 10,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              color: isSelected ? AppColors.brandTealBright : AppColors.textMuted,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLipidTab(PatientState patient, BuildContext context) {
    final lipids = patient.lipids;
    final tc = lipids.totalCholesterol;
    final hdl = lipids.hdlCholesterol;
    final ldl = lipids.ldlCholesterol;
    final tg = lipids.triglycerides;
    final nonHdl = tc - hdl;
    final ratio = hdl > 0 ? (tc / hdl).toStringAsFixed(1) : 'N/A';
    final tgHdlRatio = hdl > 0 ? (tg / hdl).toStringAsFixed(1) : 'N/A';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Laboratory Lipid Panel', style: AppTypography.heading2),
        const SizedBox(height: 4),
        Text(
          'Verified circulating biomarker concentrations integrated into vascular resistance equations.',
          style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
        ),
        const SizedBox(height: AppSpacing.md),

        // Grid of 4 main metrics
        Row(
          children: [
            Expanded(
              child: _buildMetricTile(
                label: 'TOTAL CHOLESTEROL',
                value: '$tc',
                unit: 'mg/dL',
                sub: '< 200 Desirable',
                color: tc <= 200 ? AppColors.brandTealBright : AppColors.attentionAmber,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: _buildMetricTile(
                label: 'LDL-C (ATHEROGENIC)',
                value: '$ldl',
                unit: 'mg/dL',
                sub: '< 100 Optimal',
                color: ldl <= 100 ? AppColors.brandTealBright : AppColors.attentionAmber,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: _buildMetricTile(
                label: 'HDL-C (PROTECTIVE)',
                value: '$hdl',
                unit: 'mg/dL',
                sub: '> 40 Men / > 50 Women',
                color: AppColors.successGreen,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: _buildMetricTile(
                label: 'TRIGLYCERIDES',
                value: '$tg',
                unit: 'mg/dL',
                sub: '< 150 Normal',
                color: tg <= 150 ? AppColors.brandTealBright : AppColors.attentionAmber,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),

        // Atherogenic Ratios Card
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('DERIVED ATHEROGENIC INDICES', style: AppTypography.label.copyWith(fontSize: 10)),
              const SizedBox(height: AppSpacing.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Non-HDL Cholesterol', style: AppTypography.bodySmall.copyWith(color: AppColors.textPrimary)),
                  Text('$nonHdl mg/dL', style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.brandTealBright)),
                ],
              ),
              const Divider(color: AppColors.borderSubtle, height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Total / HDL-C Ratio', style: AppTypography.bodySmall.copyWith(color: AppColors.textPrimary)),
                  Text(ratio, style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                ],
              ),
              const Divider(color: AppColors.borderSubtle, height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Triglyceride / HDL Ratio', style: AppTypography.bodySmall.copyWith(color: AppColors.textPrimary)),
                  Text(tgHdlRatio, style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        AppButton(
          title: 'View Longitudinal History & Trends →',
          onPressed: () => context.push('/twin/lipid-history'),
        ),
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }

  Widget _buildMedicalTab(PatientState patient) {
    final conditions = patient.conditions;
    final meds = patient.medications;
    final family = patient.familyHistory;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Verified Clinical History', style: AppTypography.heading2),
        const SizedBox(height: 4),
        Text(
          'Physician-confirmed diagnoses and pharmacology informing edge hemodynamics.',
          style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
        ),
        const SizedBox(height: AppSpacing.md),

        Text('DIAGNOSED CONDITIONS', style: AppTypography.label.copyWith(fontSize: 10)),
        const SizedBox(height: AppSpacing.xs),
        ...conditions.map((c) => Container(
              margin: const EdgeInsets.only(bottom: AppSpacing.xs),
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  const Text('🩺', style: TextStyle(fontSize: 16)),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.name, style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                        Text('Diagnosed: ${c.diagnosedYear} • Status: ${c.status}', style: AppTypography.caption.copyWith(color: AppColors.textMuted)),
                      ],
                    ),
                  ),
                ],
              ),
            )),
        const SizedBox(height: AppSpacing.md),

        Text('ACTIVE MEDICATIONS', style: AppTypography.label.copyWith(fontSize: 10)),
        const SizedBox(height: AppSpacing.xs),
        ...meds.map((m) => Container(
              margin: const EdgeInsets.only(bottom: AppSpacing.xs),
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  const Text('💊', style: TextStyle(fontSize: 16)),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${m.name} (${m.dosage})', style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                        Text('Frequency: ${m.frequency} • Taken: ${m.timeOfDay}', style: AppTypography.caption.copyWith(color: AppColors.textMuted)),
                      ],
                    ),
                  ),
                ],
              ),
            )),
        const SizedBox(height: AppSpacing.md),

        Text('FAMILY CARDIAC HISTORY', style: AppTypography.label.copyWith(fontSize: 10)),
        const SizedBox(height: AppSpacing.xs),
        ...family.map((f) => Container(
              margin: const EdgeInsets.only(bottom: AppSpacing.xs),
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  const Text('🧬', style: TextStyle(fontSize: 16)),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${f.condition} (${f.relation})', style: AppTypography.bodySmall.copyWith(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                        Text('Onset: ${f.ageOfOnset} years', style: AppTypography.caption.copyWith(color: AppColors.textMuted)),
                      ],
                    ),
                  ),
                ],
              ),
            )),
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }

  Widget _buildRiskTab(DigitalTwinState twin) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Biophysical Risk Pathways', style: AppTypography.heading2),
        const SizedBox(height: 4),
        Text(
          'Continuously synthesized cardiovascular risk and thrombosis trajectory.',
          style: AppTypography.caption.copyWith(color: AppColors.textSecondary, height: 1.4),
        ),
        const SizedBox(height: AppSpacing.md),

        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('COMPOSITE CVD RISK', style: AppTypography.label.copyWith(fontSize: 10)),
                  Text(
                    twin.riskCategory,
                    style: AppTypography.caption.copyWith(
                      color: AppColors.brandTealBright,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${(twin.riskScore * 100).toStringAsFixed(0)}%',
                style: AppTypography.heading1.copyWith(color: AppColors.brandTealBright),
              ),
              const SizedBox(height: 4),
              Text(
                '10-year atherosclerotic risk computed with biomarker weighting and baseline drift.',
                style: AppTypography.caption.copyWith(color: AppColors.textMuted),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),

        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('THROMBOSIS PROBABILITY (CTR)', style: AppTypography.label.copyWith(fontSize: 10)),
              const SizedBox(height: 8),
              Text(
                '${(twin.thrombosisRisk * 100).toStringAsFixed(0)}%',
                style: AppTypography.heading1.copyWith(color: AppColors.textPrimary),
              ),
              const SizedBox(height: 4),
              Text(
                'Platelet shear stress estimation based on endothelial concordance and viscosity model.',
                style: AppTypography.caption.copyWith(color: AppColors.textMuted),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }

  Widget _buildMetricTile({
    required String label,
    required String value,
    required String unit,
    required String sub,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadiusSmall),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppTypography.label.copyWith(fontSize: 9)),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(value, style: AppTypography.heading2.copyWith(color: color)),
              const SizedBox(width: 4),
              Text(unit, style: AppTypography.caption.copyWith(color: AppColors.textMuted, fontSize: 10)),
            ],
          ),
          const SizedBox(height: 4),
          Text(sub, style: AppTypography.caption.copyWith(color: AppColors.textMuted, fontSize: 10)),
        ],
      ),
    );
  }
}
