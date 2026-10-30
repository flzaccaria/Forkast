// ISO-8601 week calculation, pure and testable module.

/// ISO-8601 week number (1..53) of the date.
int isoWeekNumber(DateTime date) {
  final d = DateTime.utc(date.year, date.month, date.day);
  final thursday = d.add(Duration(days: 4 - d.weekday));
  final firstDayOfYear = DateTime.utc(thursday.year, 1, 1);
  final diff = thursday.difference(firstDayOfYear).inDays;
  return (diff / 7).floor() + 1;
}

/// ISO-8601 year of the date (may differ from the calendar year around the
/// December/January boundary).
int isoWeekYear(DateTime date) {
  final d = DateTime.utc(date.year, date.month, date.day);
  final thursday = d.add(Duration(days: 4 - d.weekday));
  return thursday.year;
}

/// Date of the day `weekday` (1=Mon..7=Sun) in the ISO week (year, week).
DateTime dateOfIsoWeek(int year, int week, int weekday) {
  // January 4 always falls in ISO week 1.
  final jan4 = DateTime.utc(year, 1, 4);
  final mondayOfWeek1 = jan4.subtract(Duration(days: jan4.weekday - 1));
  final result = mondayOfWeek1.add(Duration(days: (week - 1) * 7 + (weekday - 1)));
  // UTC arithmetic to avoid daylight-saving offsets, but returns a local
  // date (midnight) consistent with usage in the UI.
  return DateTime(result.year, result.month, result.day);
}

/// Whether a plan day belongs to the shopping horizon (FR-10 v0.7.1): its
/// calendar date (from the ISO `year`/`week` + `weekday`, 1=Mon..7=Sun) is
/// today or later. A dinner drops out of the global shopping list the day
/// after it was cooked. [now] is compared at day granularity (its time part
/// is ignored).
bool isPlanDayInHorizon(int year, int week, int weekday, DateTime now) {
  final date = dateOfIsoWeek(year, week, weekday);
  final today = DateTime(now.year, now.month, now.day);
  return !date.isBefore(today);
}

/// The 7 days of the week (`weekday` values 1..7) ordered according to the
/// week start day. `weekStartDay` follows the `DateTime.weekday` convention:
/// 1 = Monday (default), 7 = Sunday. Out-of-range values fall back to Monday.
List<int> orderedWeekdays(int weekStartDay) {
  final start = (weekStartDay >= 1 && weekStartDay <= 7) ? weekStartDay : 1;
  return List.generate(7, (i) => ((start - 1 + i) % 7) + 1);
}

/// A day of the plan-view window (FR-20): its calendar date plus the ISO
/// coordinates (year, week, weekday 1..7) it is keyed by in the data model.
/// With week start ≠ Monday the window spans two ISO weeks, so every day
/// carries its own coordinates — never assume the window is one `week_plan`.
class PlanWindowDay {
  const PlanWindowDay({
    required this.date,
    required this.year,
    required this.week,
    required this.dayOfWeek,
  });

  /// Local calendar date (midnight).
  final DateTime date;

  /// ISO week-year of [date].
  final int year;

  /// ISO week number of [date].
  final int week;

  /// `DateTime.weekday` of [date] (1 = Monday … 7 = Sunday).
  final int dayOfWeek;
}

/// The plan coordinates of the calendar date of [date] (its time part is
/// ignored): the day the "Stasera" card is pinned to (FR-46), whatever week
/// the grid is showing.
PlanWindowDay planDayOf(DateTime date) {
  final d = DateTime.utc(date.year, date.month, date.day);
  return PlanWindowDay(
    date: DateTime(date.year, date.month, date.day),
    year: isoWeekYear(d),
    week: isoWeekNumber(d),
    dayOfWeek: d.weekday,
  );
}

/// The 7 consecutive dates of the plan-view window containing [reference],
/// starting on [weekStartDay] (1 = Monday … 7 = Sunday; out-of-range values —
/// including the schema default 0 — fall back to Monday).
///
/// With start = Monday the window IS the ISO week of [reference]. With any
/// other start it is the true calendar week (e.g. Sunday start: the Sunday on
/// or before [reference] through the following Saturday), which straddles two
/// ISO weeks. Dates always ascend, so the view stays chronological — the bug
/// this replaces reordered the ISO week's 7 days instead, showing the CLOSING
/// Sunday first ("Sun 9" above "Mon 3").
List<PlanWindowDay> planWindow(DateTime reference, int weekStartDay) {
  final start =
      (weekStartDay >= 1 && weekStartDay <= 7) ? weekStartDay : DateTime.monday;
  // UTC arithmetic to avoid daylight-saving offsets (same as dateOfIsoWeek).
  final ref = DateTime.utc(reference.year, reference.month, reference.day);
  final first = ref.subtract(Duration(days: (ref.weekday - start) % 7));
  return List.generate(7, (i) {
    final d = first.add(Duration(days: i));
    return PlanWindowDay(
      date: DateTime(d.year, d.month, d.day),
      year: isoWeekYear(d),
      week: isoWeekNumber(d),
      dayOfWeek: d.weekday,
    );
  });
}
