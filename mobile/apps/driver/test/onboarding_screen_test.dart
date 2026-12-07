@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/features/onboarding/data/document_picker.dart';
import 'package:podwozka_driver/features/onboarding/data/onboarding_repository.dart';
import 'package:podwozka_driver/features/onboarding/ui/onboarding_screen.dart';

import 'onboarding_fakes.dart';

void main() {
  group('Driver onboarding: application screen', () {
    testWidgets(
      'enables submitting only for a complete application and keeps a pending one read-only',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1080, 2400)
          ..devicePixelRatio = 2.625;
        addTearDown(tester.view.reset);
        final repo = FakeOnboardingRepository()
          ..current = profile(documents: allUploaded().take(3).toList());
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              onboardingRepositoryProvider.overrideWithValue(repo),
              documentPickerProvider.overrideWithValue(FakePicker()),
            ],
            child: MaterialApp(
              theme: podwozkaTheme(Brightness.light),
              home: const OnboardingScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final submit = find.widgetWithText(FilledButton, 'Wyślij wniosek');
        await tester.scrollUntilVisible(submit, 200, scrollable: find.byType(Scrollable).first);
        expect(tester.widget<FilledButton>(submit).onPressed, isNull);
        expect(find.text('Brakuje: Twoje zdjęcie.'), findsOneWidget);

        await tester.tap(find.byTooltip('Dodaj zdjęcie: Twoje zdjęcie'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Zrób zdjęcie'));
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);

        await tester.tap(submit);
        await tester.pumpAndSettle();

        expect(repo.submits, 1);
        expect(find.text('Wniosek w weryfikacji'), findsOneWidget);
        expect(find.text('Sprawdź status'), findsOneWidget);
        expect(find.byTooltip('Dodaj zdjęcie: Prawo jazdy'), findsNothing);
      },
    );
  });
}
