import 'package:flutter/material.dart';
import 'package:podwozka_api/podwozka_api.dart';

import '../providers/onboarding_controller.dart';

/// What the driver answered: a date, or „Bezterminowe” (date stays null).
typedef ExpiryAnswer = ({DateTime? date, bool indefinite});

enum _LicenceChoice { pickDate, indefinite }

/// Asks for the expiry date of [type]. Null = the driver backed out (nothing may be sent).
/// The date cannot be earlier than [today]; the driving licence also offers „Bezterminowe”.
Future<ExpiryAnswer?> askExpiry(BuildContext context, DocumentType type, DateTime today) async {
  if (expiryRuleFor(type) == ExpiryRule.requiredOrIndefinite) {
    final choice = await showDialog<_LicenceChoice>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Data ważności prawa jazdy'),
        content: const Text('Wybierz datę z dokumentu albo „Bezterminowe”, jeśli jej nie ma.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
          TextButton(
            onPressed: () => Navigator.pop(context, _LicenceChoice.indefinite),
            child: const Text('Bezterminowe'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _LicenceChoice.pickDate),
            child: const Text('Wybierz datę'),
          ),
        ],
      ),
    );
    if (choice == null) return null;
    if (choice == _LicenceChoice.indefinite) return (date: null, indefinite: true);
  }
  if (!context.mounted) return null;
  final first = DateTime(today.year, today.month, today.day);
  final date = await showDatePicker(
    context: context,
    initialDate: first,
    firstDate: first,
    lastDate: DateTime(first.year + 60, first.month, first.day),
    helpText: type == DocumentType.insuranceOc
        ? 'Data ważności polisy OC'
        : 'Data ważności prawa jazdy',
  );
  return date == null ? null : (date: date, indefinite: false);
}
