/// How close a document's expiry date is.
enum ExpiryState { expired, expiringSoon, valid }

/// Warn this many days (inclusive) before the last valid day.
const expiryWarningDays = 30;

/// Result of [classifyExpiry].
class ExpiryInfo {
  const ExpiryInfo(this.state, this.daysLeft);

  final ExpiryState state;

  /// Full calendar days from today to the last valid day (negative once expired).
  final int daysLeft;

  @override
  bool operator ==(Object other) =>
      other is ExpiryInfo && other.state == state && other.daysLeft == daysLeft;

  @override
  int get hashCode => Object.hash(state, daysLeft);
}

DateTime _calendarDay(DateTime value) => DateTime.utc(value.year, value.month, value.day);

/// A document is valid through its expiry day (inclusive) — same rule as the backend.
/// Only the calendar days of [expiresOn] and [today] matter, not the time or time zone.
ExpiryInfo classifyExpiry(DateTime expiresOn, DateTime today) {
  final days = _calendarDay(expiresOn).difference(_calendarDay(today)).inDays;
  final state = days < 0
      ? ExpiryState.expired
      : days <= expiryWarningDays
      ? ExpiryState.expiringSoon
      : ExpiryState.valid;
  return ExpiryInfo(state, days);
}

/// The first day on which the document is no longer valid (the day after [expiresOn]).
DateTime firstInvalidDay(DateTime expiresOn) {
  final day = _calendarDay(expiresOn).add(const Duration(days: 1));
  return DateTime(day.year, day.month, day.day);
}
