import 'package:intl/intl.dart';

/// How long a stretch Analysis looks at: MyMoney's week, month, 3 and 6 months, and year.
enum PeriodKind {
  week('Week'),
  month('Month'),
  threeMonths('3 months'),
  sixMonths('6 months'),
  year('Year');

  const PeriodKind(this.label);
  final String label;
}

/// A run of whole days, from [start] up to but not including [end]. A week starts on a Sunday, as MyMoney's does; a
/// month, 3 months, 6 months and a year start on the 1st. The 3 and 6 months END with the month you were on, so
/// January shows "Nov '20 – Jan '21", and the arrows move by the same length.
class Period {
  const Period._(this.kind, this.start);

  /// The period of [kind] that holds [day].
  factory Period.of(PeriodKind kind, DateTime day) => Period._(kind, switch (kind) {
    PeriodKind.week => DateTime(day.year, day.month, day.day - day.weekday % 7), // Sunday is weekday 7
    PeriodKind.month => DateTime(day.year, day.month),
    PeriodKind.threeMonths => DateTime(day.year, day.month - 2),
    PeriodKind.sixMonths => DateTime(day.year, day.month - 5),
    PeriodKind.year => DateTime(day.year),
  });

  final PeriodKind kind;
  final DateTime start; // midnight on the first day

  DateTime get end => switch (kind) {
    PeriodKind.week => DateTime(start.year, start.month, start.day + 7),
    PeriodKind.month => DateTime(start.year, start.month + 1),
    PeriodKind.threeMonths => DateTime(start.year, start.month + 3),
    PeriodKind.sixMonths => DateTime(start.year, start.month + 6),
    PeriodKind.year => DateTime(start.year + 1),
  };

  DateTime get lastDay => DateTime(end.year, end.month, end.day - 1);

  /// The period [n] places on from this one (before it, if [n] is negative), of the same length.
  Period shift(int n) => Period._(kind, switch (kind) {
    PeriodKind.week => DateTime(start.year, start.month, start.day + 7 * n),
    PeriodKind.month => DateTime(start.year, start.month + n),
    PeriodKind.threeMonths => DateTime(start.year, start.month + 3 * n),
    PeriodKind.sixMonths => DateTime(start.year, start.month + 6 * n),
    PeriodKind.year => DateTime(start.year + n),
  });

  /// The same time, looked at as a period of [other] length. It stays on today while this period holds today (a month
  /// becomes the week you are in, not one in the future) and otherwise goes to this period's last day.
  Period asKind(PeriodKind other, {DateTime? today}) {
    final now = today ?? DateTime.now();
    return Period.of(other, !now.isBefore(start) && now.isBefore(end) ? now : lastDay);
  }

  // Counted on dates alone, so a daylight-saving change can't make a day 23 or 25 hours long.
  static int _between(DateTime a, DateTime b) =>
      DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

  int get days => _between(start, end);

  /// The day [offset] days after the first (0 is the first).
  DateTime day(int offset) => DateTime(start.year, start.month, start.day + offset);

  /// How many days after the first [moment] falls.
  int offsetOf(DateTime moment) => _between(start, moment);

  /// What Analysis compares this period with: the one before it, cut, while this one is still running on [now], to as
  /// many days as this one has begun, so a month's first week isn't set against the whole of the last month.
  ({DateTime start, DateTime end, bool partial}) previous(DateTime now) {
    final before = shift(-1);
    final cut = before.day(offsetOf(now) + 1); // past its end when this period is over or the earlier one is shorter
    final running = !now.isBefore(start) && now.isBefore(end);
    return running && cut.isBefore(before.end)
        ? (start: before.start, end: cut, partial: true)
        : (start: before.start, end: before.end, partial: false);
  }

  /// What the period bar says: "Jan 03 – Jan 09", "December 2026", "Nov '20 – Jan '21", "2026".
  String get label => switch (kind) {
    PeriodKind.week => '${DateFormat('MMM dd').format(start)} – ${DateFormat('MMM dd').format(lastDay)}',
    PeriodKind.month => DateFormat('MMMM yyyy').format(start),
    PeriodKind.threeMonths ||
    PeriodKind.sixMonths => "${DateFormat("MMM ''yy").format(start)} – ${DateFormat("MMM ''yy").format(lastDay)}",
    PeriodKind.year => '${start.year}',
  };

  /// For a sentence: "No spending in December." / "No spending in Jan 03 – Jan 09."
  String get phrase => kind == PeriodKind.month ? DateFormat.MMMM().format(start) : label;

  @override
  bool operator ==(Object other) => other is Period && other.kind == kind && other.start == start;

  @override
  int get hashCode => Object.hash(kind, start);
}
