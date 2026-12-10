/// Client-side checks mirror the API's rules; the API still validates everything.
class Validators {
  static String? required(String? v, [String label = 'This field']) =>
      (v == null || v.trim().isEmpty) ? '$label is required' : null;

  static String? email(String? v) {
    if (v == null || v.trim().isEmpty) return 'Email is required';
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v.trim()) ? null : 'Enter a valid email';
  }

  static String? phone(String? v) {
    final digits = (v ?? '').replaceAll(RegExp(r'[^\d]'), '');
    final local = digits.length == 12 && digits.startsWith('91') ? digits.substring(2) : digits;
    return RegExp(r'^[6-9]\d{9}$').hasMatch(local) ? null : 'Enter a valid 10-digit mobile number';
  }

  static String? password(String? v) {
    final p = v ?? '';
    if (p.length < 10) return 'Use at least 10 characters';
    if (!RegExp(r'[A-Za-z]').hasMatch(p) || !RegExp(r'\d').hasMatch(p)) return 'Include a letter and a number';
    return null;
  }
}
