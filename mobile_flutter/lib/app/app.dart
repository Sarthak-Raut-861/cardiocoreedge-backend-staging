import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'router/app_router.dart';
import 'theme/app_theme.dart';

/// Root Application Widget for CardioCore.
class CardioCoreApp extends StatelessWidget {
  final GoRouter? router;

  const CardioCoreApp({
    super.key,
    this.router,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'CardioCore',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      routerConfig: router ?? appRouter,
    );
  }
}
