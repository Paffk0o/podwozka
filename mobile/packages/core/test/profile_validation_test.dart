@Tags(['unit'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

Me _me({String? fullName, String? phone}) => Me(
  id: 'u1',
  email: 'jan@podwozka.test',
  fullName: fullName,
  phone: phone,
  phoneVerified: false,
  roles: const ['passenger'],
);

void main() {
  setUpAll(initPodwozkaFormatting);

  group('Profile: completeness and name rules', () {
    test('a profile is complete only with both a name and a phone', () {
      expect(isProfileComplete(_me(fullName: 'Jan Kowalski', phone: '+48600100200')), isTrue);
      expect(isProfileComplete(_me(fullName: 'Jan Kowalski')), isFalse);
      expect(isProfileComplete(_me(phone: '+48600100200')), isFalse);
      expect(isProfileComplete(_me(fullName: '  ', phone: '+48600100200')), isFalse);
      expect(isProfileComplete(_me(fullName: 'Jan Kowalski', phone: ' ')), isFalse);
    });

    test('a name needs 3 to 200 characters', () {
      expect(validateFullName(null), 'Podaj imię i nazwisko.');
      expect(validateFullName('Al'), 'Imię i nazwisko jest za krótkie.');
      expect(validateFullName('Ala'), isNull);
      expect(validateFullName('  Ala  '), isNull, reason: 'surrounding spaces do not count');
      expect(validateFullName('a' * 200), isNull);
      expect(validateFullName('a' * 201), 'Imię i nazwisko jest za długie.');
    });

    test('an empty phone and a wrong phone get different messages', () {
      expect(validatePhone(''), 'Podaj numer telefonu.');
      expect(validatePhone('   '), 'Podaj numer telefonu.');
      expect(validatePhone('12345'), 'Podaj poprawny numer, np. 600 100 200.');
      expect(validatePhone('600 100 200'), isNull);
    });
  });

  group('Formatting: short day and time labels', () {
    final wednesday = DateTime(2026, 11, 18, 8, 5);

    test('formats the short day with the Polish weekday and month', () {
      expect(formatDayShort(wednesday), 'śr., 18 lis');
    });

    test('formats the time with a leading zero', () {
      expect(formatTime(wednesday), '08:05');
    });
  });
}
