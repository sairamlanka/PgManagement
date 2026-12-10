import 'package:material_ui/material_ui.dart';

/// One brand colour and the same status colours everywhere in the app.
class AppColors {
  static const brand = Color(0xFF1F6FEB);
  static const available = Color(0xFF2E7D32); // green: Available, Paid
  static const occupied = Color(0xFF1565C0); // blue: Occupied
  static const pending = Color(0xFFF9A825); // amber: Reserved, Pending
  static const maintenance = Color(0xFF757575); // grey: Maintenance
  static const overdue = Color(0xFFC62828); // red: Overdue, Failed
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: AppColors.brand);
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), textStyle: const TextStyle(fontSize: 16)),
    ),
    cardTheme: const CardThemeData(margin: EdgeInsets.zero),
  );
}
