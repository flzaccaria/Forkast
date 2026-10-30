import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/week.dart';

void main() {
  group('isoWeekNumber / isoWeekYear', () {
    test('January 1, 2026 (Thursday) is week 1 of 2026', () {
      final d = DateTime(2026, 1, 1);
      expect(isoWeekNumber(d), 1);
      expect(isoWeekYear(d), 2026);
    });

    test('January 1, 2021 (Friday) belongs to week 53 of 2020', () {
      final d = DateTime(2021, 1, 1);
      expect(isoWeekNumber(d), 53);
      expect(isoWeekYear(d), 2020);
    });

    test('January 1, 2023 (Sunday) belongs to week 52 of 2022', () {
      final d = DateTime(2023, 1, 1);
      expect(isoWeekNumber(d), 52);
      expect(isoWeekYear(d), 2022);
    });

    test('December 30, 2024 (Monday) is week 1 of 2025', () {
      final d = DateTime(2024, 12, 30);
      expect(isoWeekNumber(d), 1);
      expect(isoWeekYear(d), 2025);
    });
  });

  group('dateOfIsoWeek', () {
    test('Thursday of week 1 of 2026 is January 1, 2026', () {
      expect(dateOfIsoWeek(2026, 1, DateTime.thursday), DateTime(2026, 1, 1));
    });

    test('Monday of week 1 of 2025 is December 30, 2024', () {
      expect(dateOfIsoWeek(2025, 1, DateTime.monday), DateTime(2024, 12, 30));
    });

    test('roundtrip: reconstructs the date from (year, week, weekday)', () {
      for (final d in [
        DateTime(2026, 6, 19),
        DateTime(2020, 2, 29),
        DateTime(2023, 12, 31),
        DateTime(2024, 1, 1),
      ]) {
        final restored =
            dateOfIsoWeek(isoWeekYear(d), isoWeekNumber(d), d.weekday);
        expect(restored, DateTime(d.year, d.month, d.day),
            reason: 'roundtrip failed for $d');
      }
    });
  });

  group('isPlanDayInHorizon (FR-10 v0.7.1)', () {
    // Reference "today": Wednesday, 15 July 2026 (ISO week 29).
    final today = DateTime(2026, 7, 15, 10, 30); // time part must be ignored
    final y = isoWeekYear(today);
    final w = isoWeekNumber(today);

    test('today itself is in the horizon', () {
      expect(isPlanDayInHorizon(y, w, DateTime.wednesday, today), isTrue);
    });

    test('a later day of the current week is in the horizon', () {
      expect(isPlanDayInHorizon(y, w, DateTime.sunday, today), isTrue);
    });

    test('an earlier day of the current week is excluded', () {
      expect(isPlanDayInHorizon(y, w, DateTime.monday, today), isFalse);
    });

    test('next week (any day) is in the horizon', () {
      final next = today.add(const Duration(days: 7));
      expect(
          isPlanDayInHorizon(
              isoWeekYear(next), isoWeekNumber(next), DateTime.monday, today),
          isTrue);
    });

    test('a fully past week is excluded', () {
      final prev = today.subtract(const Duration(days: 7));
      expect(
          isPlanDayInHorizon(
              isoWeekYear(prev), isoWeekNumber(prev), DateTime.sunday, today),
          isFalse);
    });
  });

  group('orderedWeekdays', () {
    test('start Monday', () {
      expect(orderedWeekdays(DateTime.monday), [1, 2, 3, 4, 5, 6, 7]);
    });

    test('start Sunday', () {
      expect(orderedWeekdays(DateTime.sunday), [7, 1, 2, 3, 4, 5, 6]);
    });

    test('out-of-range value falls back to Monday', () {
      expect(orderedWeekdays(0), [1, 2, 3, 4, 5, 6, 7]);
      expect(orderedWeekdays(9), [1, 2, 3, 4, 5, 6, 7]);
    });
  });

  group('planWindow (FR-20 — finestra spostata)', () {
    // Reference: Tuesday, 4 August 2026 (ISO week 32: Mon 3 – Sun 9 Aug).
    final ref = DateTime(2026, 8, 4, 15, 45); // time part must be ignored

    test('start Monday: the window IS the ISO week of the reference', () {
      final w = planWindow(ref, DateTime.monday);
      expect(w.map((d) => d.date).toList(), [
        for (var day = 3; day <= 9; day++) DateTime(2026, 8, day),
      ]);
      expect(w.map((d) => d.dayOfWeek).toList(), [1, 2, 3, 4, 5, 6, 7]);
      expect(w.every((d) => d.year == 2026 && d.week == 32), isTrue);
    });

    test(
        'start Sunday: window is Sun 2 – Sat 8, straddling two ISO weeks '
        'with per-day coordinates', () {
      final w = planWindow(ref, DateTime.sunday);
      expect(w.map((d) => d.date).toList(), [
        for (var day = 2; day <= 8; day++) DateTime(2026, 8, day),
      ]);
      // Sunday Aug 2 belongs to ISO week 31; Mon–Sat to week 32.
      expect(w.first.dayOfWeek, DateTime.sunday);
      expect(w.first.week, 31);
      expect(w.skip(1).every((d) => d.week == 32), isTrue);
      expect(w.every((d) => d.dayOfWeek == d.date.weekday), isTrue);
    });

    test('dates always ascend, whatever the start day', () {
      for (var start = 1; start <= 7; start++) {
        final w = planWindow(ref, start);
        expect(w.first.dayOfWeek, start);
        for (var i = 1; i < w.length; i++) {
          expect(w[i].date.difference(w[i - 1].date).inDays, 1,
              reason: 'start=$start, index $i');
        }
      }
    });

    test('the window always contains the reference date', () {
      for (var start = 1; start <= 7; start++) {
        final w = planWindow(ref, start);
        expect(
          w.any((d) => d.date == DateTime(2026, 8, 4)),
          isTrue,
          reason: 'start=$start',
        );
      }
    });

    test('reference ON the start day: the window begins today', () {
      final sunday = DateTime(2026, 8, 9);
      final w = planWindow(sunday, DateTime.sunday);
      expect(w.first.date, sunday);
      expect(w.last.date, DateTime(2026, 8, 15));
    });

    test('out-of-range start (schema default 0) falls back to Monday', () {
      expect(planWindow(ref, 0).first.date, DateTime(2026, 8, 3));
      expect(planWindow(ref, 9).first.date, DateTime(2026, 8, 3));
    });

    test('month and ISO-year boundaries carry correct coordinates', () {
      // Thursday, 1 January 2026 — ISO week 1 of 2026 (Mon 29 Dec 2025).
      final w = planWindow(DateTime(2026, 1, 1), DateTime.sunday);
      expect(w.first.date, DateTime(2025, 12, 28)); // Sunday of ISO week 52/2025
      expect(w.first.week, 52);
      expect(w.first.year, 2025);
      expect(w.last.date, DateTime(2026, 1, 3));
      expect(w.last.week, 1);
      expect(w.last.year, 2026);
    });
  });

  group('planDayOf (FR-46 — la card "Stasera")', () {
    test('ignora l\'ora: le 23:59 sono ancora oggi, a mezzanotte', () {
      final d = planDayOf(DateTime(2026, 8, 2, 23, 59, 59));
      expect(d.date, DateTime(2026, 8, 2));
      expect(d.year, 2026);
      expect(d.week, 31);
      expect(d.dayOfWeek, DateTime.sunday);
    });

    test('al confine d\'anno usa l\'anno ISO, non quello di calendario', () {
      // Venerdì 1/1/2027 appartiene alla settimana 53 del 2026.
      final d = planDayOf(DateTime(2027, 1, 1, 8));
      expect((d.year, d.week, d.dayOfWeek), (2026, 53, DateTime.friday));
    });

    test('coincide con il giorno della finestra che lo contiene', () {
      for (var start = 1; start <= 7; start++) {
        for (var offset = 0; offset < 14; offset++) {
          final date = DateTime(2026, 12, 25).add(Duration(days: offset));
          final d = planDayOf(date);
          final inWindow =
              planWindow(date, start).singleWhere((w) => w.date == d.date);
          expect(
            (d.year, d.week, d.dayOfWeek),
            (inWindow.year, inWindow.week, inWindow.dayOfWeek),
            reason: '$date, start $start',
          );
        }
      }
    });
  });
}
