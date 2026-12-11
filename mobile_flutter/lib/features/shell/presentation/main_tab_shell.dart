import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';

/// Persistent 5-tab bottom navigation shell for CardioCore.
/// Material icons replace emoji for consistency and professional appearance.
class MainTabShell extends StatelessWidget {
  const MainTabShell({
    super.key,
    required this.navigationShell,
  });

  final StatefulNavigationShell navigationShell;

  void _onItemTapped(int index) {
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final safeBottom = bottomPadding > 0 ? bottomPadding : 10.0;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: navigationShell,
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF090D18),
          border: Border(
            top: BorderSide(color: AppColors.borderSubtle, width: 0.5),
          ),
        ),
        padding: EdgeInsets.only(top: 6, bottom: safeBottom),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _buildTabItem(
              index: 0,
              label: 'Home',
              icon: Icons.home_outlined,
              activeIcon: Icons.home_rounded,
              isSelected: navigationShell.currentIndex == 0,
            ),
            _buildTabItem(
              index: 1,
              label: 'Health',
              icon: Icons.monitor_heart_outlined,
              activeIcon: Icons.monitor_heart_rounded,
              isSelected: navigationShell.currentIndex == 1,
            ),
            _buildTabItem(
              index: 2,
              label: 'Twin',
              icon: Icons.account_tree_outlined,
              activeIcon: Icons.account_tree_rounded,
              isSelected: navigationShell.currentIndex == 2,
            ),
            _buildTabItem(
              index: 3,
              label: 'Clinical',
              icon: Icons.calendar_today_outlined,
              activeIcon: Icons.calendar_today_rounded,
              isSelected: navigationShell.currentIndex == 3,
            ),
            _buildTabItem(
              index: 4,
              label: 'Profile',
              icon: Icons.person_outline_rounded,
              activeIcon: Icons.person_rounded,
              isSelected: navigationShell.currentIndex == 4,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabItem({
    required int index,
    required String label,
    required IconData icon,
    required IconData activeIcon,
    required bool isSelected,
  }) {
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _onItemTapped(index),
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 36,
                  height: 26,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    color: isSelected
                        ? AppColors.brandTeal.withValues(alpha: 0.18)
                        : Colors.transparent,
                  ),
                  child: Center(
                    child: Icon(
                      isSelected ? activeIcon : icon,
                      size: 20,
                      color: isSelected
                          ? AppColors.brandTealBright
                          : AppColors.textFaint,
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  style: AppTypography.tiny.copyWith(
                    fontSize: 10,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                    color: isSelected
                        ? AppColors.brandTealBright
                        : AppColors.textFaint,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
