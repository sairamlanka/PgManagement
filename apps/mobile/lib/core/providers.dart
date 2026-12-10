import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'backend.dart';

/// Overridden in tests; the real one needs Supabase.initialize() to have run.
final backendProvider = Provider<Backend>((ref) => Backend());
