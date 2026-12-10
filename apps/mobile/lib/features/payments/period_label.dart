import 'package:intl/intl.dart';

String periodLabel(String period) => DateFormat('MMM yyyy').format(DateTime.parse('$period-01'));
