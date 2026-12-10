@Tags(['unit'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

void main() {
  setUpAll(initPodwozkaFormatting);

  group('Document expiry', () {
    final today = DateTime(2026, 12, 10, 18, 30);

    test('the expiry day itself is still valid (inclusive), the next day is not', () {
      expect(
        classifyExpiry(DateTime(2026, 12, 10), today),
        const ExpiryInfo(ExpiryState.expiringSoon, 0),
      );
      expect(
        classifyExpiry(DateTime(2026, 12, 9), today),
        const ExpiryInfo(ExpiryState.expired, -1),
      );
    });

    test('warns up to 30 days ahead, not 31', () {
      expect(classifyExpiry(DateTime(2027, 1, 9), today).state, ExpiryState.expiringSoon);
      expect(classifyExpiry(DateTime(2027, 1, 9), today).daysLeft, 30);
      expect(classifyExpiry(DateTime(2027, 1, 10), today), const ExpiryInfo(ExpiryState.valid, 31));
    });

    test('time of day and time zone do not move the boundary', () {
      expect(
        classifyExpiry(DateTime.utc(2026, 12, 10, 23, 59), DateTime(2026, 12, 10, 0, 1)).daysLeft,
        0,
      );
      expect(classifyExpiry(DateTime(2026, 12, 11), DateTime(2026, 12, 10, 23, 59)).daysLeft, 1);
    });

    test('the first invalid day is the day after the expiry date', () {
      expect(firstInvalidDay(DateTime(2026, 12, 31)), DateTime(2027, 1, 1));
      expect(firstInvalidDay(DateTime(2026, 2, 28)), DateTime(2026, 3, 1));
    });

    test('ExpiryInfo has value equality', () {
      expect(
        const ExpiryInfo(ExpiryState.valid, 40).hashCode,
        const ExpiryInfo(ExpiryState.valid, 40).hashCode,
      );
      expect(
        const ExpiryInfo(ExpiryState.valid, 40) == const ExpiryInfo(ExpiryState.valid, 41),
        isFalse,
      );
    });

    test('formatDate prints the calendar date in Polish format', () {
      expect(formatDate(DateTime(2026, 1, 5)), '5.01.2026');
      expect(formatDate(DateTime.utc(2026, 12, 31)), '31.12.2026');
    });
  });
}
