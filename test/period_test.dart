// Analysis's periods: where each one starts and ends, how the arrows move, and which period a change of length lands on.
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/period.dart';

void main() {
  Period of(PeriodKind k, int y, int m, int d) => Period.of(k, DateTime(y, m, d));

  group('a week', () {
    test('starts on the Sunday on or before the day, and runs seven days', () {
      final wed = of(PeriodKind.week, 2026, 12, 9);
      expect(
        (wed.start, wed.end, wed.lastDay),
        (DateTime(2026, 12, 6), DateTime(2026, 12, 13), DateTime(2026, 12, 12)),
      );
      expect((wed.days, wed.label), (7, 'Dec 06 – Dec 12'));
      expect(of(PeriodKind.week, 2026, 12, 6).start, DateTime(2026, 12, 6)); // a Sunday stays
      expect(of(PeriodKind.week, 2026, 12, 12).start, DateTime(2026, 12, 6)); // a Saturday belongs to its week
    });

    test('can cross a month and a year, and the arrows move a week', () {
      final p = of(PeriodKind.week, 2027, 1, 1); // a Friday
      expect((p.start, p.end, p.label), (DateTime(2026, 12, 27), DateTime(2027, 1, 3), 'Dec 27 – Jan 02'));
      expect(p.shift(1).label, 'Jan 03 – Jan 09');
      expect(p.shift(-1).label, 'Dec 20 – Dec 26');
    });
  });

  group('a month', () {
    test('is the calendar month', () {
      final p = of(PeriodKind.month, 2026, 12, 9);
      expect((p.start, p.end, p.days, p.label), (DateTime(2026, 12), DateTime(2027, 1), 31, 'December 2026'));
      expect(p.shift(1).label, 'January 2027');
      expect(p.shift(-12).label, 'December 2025');
      expect(of(PeriodKind.month, 2028, 2, 10).days, 29); // a leap year
    });
  });

  group('3 and 6 months', () {
    test('end with the month you were on, as MyMoney shows them', () {
      final p = of(PeriodKind.threeMonths, 2021, 1, 15);
      expect((p.start, p.end, p.days), (DateTime(2020, 11), DateTime(2021, 2), 92));
      expect(p.label, "Nov '20 – Jan '21");
      expect(p.shift(-1).label, "Aug '20 – Oct '20");
      expect(p.shift(1).label, "Feb '21 – Apr '21");
    });

    test('6 months run half a year back, and the arrows move six', () {
      final p = of(PeriodKind.sixMonths, 2021, 1, 15);
      expect((p.start, p.end, p.days, p.label), (DateTime(2020, 8), DateTime(2021, 2), 184, "Aug '20 – Jan '21"));
      expect(p.shift(-1).label, "Feb '20 – Jul '20");
    });
  });

  group('a year', () {
    test('is the calendar year', () {
      final p = of(PeriodKind.year, 2026, 12, 9);
      expect((p.start, p.end, p.days, p.label), (DateTime(2026), DateTime(2027), 365, '2026'));
      expect(p.shift(1).label, '2027');
      expect(of(PeriodKind.year, 2028, 3, 1).days, 366);
    });
  });

  group('changing the length', () {
    final today = DateTime(2026, 12, 9);

    test('stays on today while the period holds it', () {
      expect(of(PeriodKind.month, 2026, 12, 1).asKind(PeriodKind.week, today: today).label, 'Dec 06 – Dec 12');
      expect(of(PeriodKind.month, 2026, 12, 1).asKind(PeriodKind.threeMonths, today: today).label, "Oct '26 – Dec '26");
      expect(of(PeriodKind.year, 2026, 1, 1).asKind(PeriodKind.month, today: today).label, 'December 2026');
    });

    test('goes to the last day of a past period', () {
      // November 30 is a Monday, so its week starts on the 29th.
      expect(of(PeriodKind.month, 2026, 11, 1).asKind(PeriodKind.week, today: today).label, 'Nov 29 – Dec 05');
      expect(of(PeriodKind.year, 2025, 6, 1).asKind(PeriodKind.month, today: today).label, 'December 2025');
      expect(of(PeriodKind.threeMonths, 2026, 9, 1).asKind(PeriodKind.month, today: today).label, 'September 2026');
    });
  });

  test('previous is the period before, cut to the days begun so far while this one runs', () {
    final now = DateTime(2026, 12, 11, 22); // late on the 11th: the 11th counts
    expect(of(PeriodKind.month, 2026, 12, 1).previous(now), (
      start: DateTime(2026, 11),
      end: DateTime(2026, 11, 12),
      partial: true,
    ));
    expect(of(PeriodKind.month, 2026, 11, 1).previous(now), (
      start: DateTime(2026, 10),
      end: DateTime(2026, 11),
      partial: false,
    )); // over: all of October
    // March 30 is past the end of February, so all of February
    expect(of(PeriodKind.month, 2027, 3, 1).previous(DateTime(2027, 3, 30)), (
      start: DateTime(2027, 2),
      end: DateTime(2027, 3),
      partial: false,
    ));
    // Tuesday the 8th: Sunday to Tuesday of the week before
    expect(of(PeriodKind.week, 2026, 12, 8).previous(DateTime(2026, 12, 8)), (
      start: DateTime(2026, 11, 29),
      end: DateTime(2026, 12, 2),
      partial: true,
    ));
  });

  test('day and offsetOf count dates, whatever the time of day', () {
    final p = of(PeriodKind.month, 2026, 12, 1);
    expect((p.day(0), p.day(30)), (DateTime(2026, 12, 1), DateTime(2026, 12, 31)));
    expect(p.offsetOf(DateTime(2026, 12, 1)), 0);
    expect(p.offsetOf(DateTime(2026, 12, 9, 23, 59)), 8);
    expect(p.offsetOf(DateTime(2027, 1, 1)), p.days); // the first day after it
  });

  test('two periods are equal when they are the same length and start on the same day', () {
    expect(of(PeriodKind.month, 2026, 12, 9), of(PeriodKind.month, 2026, 12, 20));
    expect(of(PeriodKind.month, 2026, 12, 9).hashCode, of(PeriodKind.month, 2026, 12, 20).hashCode);
    expect(of(PeriodKind.month, 2026, 12, 9), isNot(of(PeriodKind.week, 2026, 12, 1)));
    expect({of(PeriodKind.week, 2026, 12, 9): 1}[of(PeriodKind.week, 2026, 12, 7)], 1);
  });

  test('phrase names a month by itself and anything else by its label', () {
    expect(of(PeriodKind.month, 2026, 12, 9).phrase, 'December');
    expect(of(PeriodKind.week, 2026, 12, 9).phrase, 'Dec 06 – Dec 12');
  });
}
