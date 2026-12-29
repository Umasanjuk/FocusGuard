String duration(int seconds) {
  if (seconds == 0) return '0 min';
  if (seconds < 60) return '$seconds s';
  final minutes = seconds ~/ 60;
  return minutes < 60 ? '$minutes min' : '${minutes ~/ 60}h ${minutes % 60}m';
}

String clock(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

String dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

List<String> lastWeek(DateTime day) => [
  for (int i = 6; i >= 0; i--)
    dateKey(DateTime(day.year, day.month, day.day - i)),
];
