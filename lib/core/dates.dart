import 'package:intl/intl.dart';

DateTime monthStart(DateTime d) => DateTime(d.year, d.month);

DateTime nextMonth(DateTime d) => DateTime(d.year, d.month + 1);

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

bool isSameMonth(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month;

String formatMonth(DateTime d) => DateFormat('MMMM yyyy').format(d);

String formatDayHeading(DateTime d) {
  final today = dayOf(DateTime.now());
  final diff = today.difference(dayOf(d)).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return DateFormat('EEE, d MMM').format(d);
}

String formatDate(DateTime d) => DateFormat('d MMM yyyy').format(d);

String formatTime(DateTime d) => DateFormat('h:mm a').format(d);
