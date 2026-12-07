@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: podwozkaTheme(Brightness.light),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

OfferCardView _offer({
  int seconds = 14,
  List<String> notes = const [],
  VoidCallback? onDecline,
  VoidCallback? onAccept,
}) => OfferCardView(
  secondsLeft: seconds,
  progress: seconds / 20,
  subtitle: 'Odbiór za ok. 4 min · 2,1 km od Ciebie',
  price: '66,96 zł',
  meta: '12,4 km · 12 min · gotówka',
  pickup: 'ul. Kościelna 4',
  destination: 'Ośrodek Zdrowia',
  notes: notes,
  onDecline: onDecline,
  onAccept: onAccept,
);

Color? _ringColor(WidgetTester tester) =>
    tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator)).color;

BoxDecoration _firstDecoration(WidgetTester tester) =>
    tester.widget<DecoratedBox>(find.byType(DecoratedBox).first).decoration as BoxDecoration;

void main() {
  group('Driver UI components: offers, earnings, documents', () {
    group('OnlineSwitchCard', () {
      testWidgets('shows the texts and reports toggles; null disables it', (tester) async {
        bool? changed;
        await _pump(
          tester,
          OnlineSwitchCard(
            title: 'Jesteś offline',
            subtitle: 'Włącz, aby otrzymywać zlecenia.',
            value: false,
            onChanged: (v) => changed = v,
          ),
        );
        expect(find.text('Jesteś offline'), findsOneWidget);
        await tester.tap(find.byType(Switch));
        expect(changed, isTrue);

        await _pump(
          tester,
          const OnlineSwitchCard(
            title: 'Jesteś online',
            subtitle: 'x',
            value: true,
            onChanged: null,
          ),
        );
        expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
      });
    });

    group('OfferCardView', () {
      testWidgets('renders the offer and fires accept / decline', (tester) async {
        var accepted = 0;
        var declined = 0;
        await _pump(
          tester,
          _offer(
            notes: const ['Uwagi: z balkonikiem'],
            onAccept: () => accepted++,
            onDecline: () => declined++,
          ),
        );
        expect(find.text('Nowe zlecenie'), findsOneWidget);
        expect(find.text('66,96 zł'), findsOneWidget);
        expect(find.text('14'), findsOneWidget);
        expect(find.text('Uwagi: z balkonikiem'), findsOneWidget);
        expect(_ringColor(tester), podwozkaLightScheme.primary);

        await tester.tap(find.text('Przyjmij'));
        await tester.tap(find.text('Odrzuć'));
        expect((accepted, declined), (1, 1));
      });

      testWidgets('the last seconds turn the countdown red; null callbacks disable buttons', (
        tester,
      ) async {
        await _pump(tester, _offer(seconds: OfferCardView.urgentSeconds));
        expect(_ringColor(tester), podwozkaLightScheme.error);
        expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
        expect(find.byType(InlineMessage), findsNothing);
      });
    });

    group('ReservationCard', () {
      testWidgets('board card has a filled action, own card an outlined one', (tester) async {
        var taps = 0;
        ReservationCard card({required bool mine}) => ReservationCard(
          when: 'śr., 18 lis · 08:05',
          price: '66,96 zł',
          pickup: 'ul. Kościelna 4',
          destination: 'Ośrodek Zdrowia',
          meta: '12,4 km · gotówka',
          actionLabel: mine ? 'Oddaj' : 'Przyjmij',
          mine: mine,
          onAction: () => taps++,
        );

        await _pump(tester, card(mine: false));
        expect(find.byType(FilledButton), findsOneWidget);
        await tester.tap(find.text('Przyjmij'));

        await _pump(tester, card(mine: true));
        expect(find.byType(OutlinedButton), findsOneWidget);
        expect(find.byType(FilledButton), findsNothing);
        await tester.tap(find.text('Oddaj'));
        expect(taps, 2);
        expect(_firstDecoration(tester).color, podwozkaLightScheme.secondaryContainer);
      });
    });

    group('DocumentRow', () {
      Future<void> row(WidgetTester tester, DocumentRowStatus status, {Widget? trailing}) => _pump(
        tester,
        DocumentRow(
          title: 'Prawo jazdy',
          hint: 'Zdjęcie przedniej strony.',
          status: status,
          statusLabel: 'Status: ${status.name}',
          trailing: trailing,
          progress: 0.4,
        ),
      );

      testWidgets('status is always icon + text', (tester) async {
        for (final (status, icon) in [
          (DocumentRowStatus.missing, Icons.schedule),
          (DocumentRowStatus.uploading, Icons.cloud_upload),
          (DocumentRowStatus.added, Icons.check),
          (DocumentRowStatus.accepted, Icons.check),
          (DocumentRowStatus.problem, Icons.error),
        ]) {
          await row(tester, status);
          expect(find.text('Prawo jazdy'), findsOneWidget);
          expect(find.text('Status: ${status.name}'), findsOneWidget);
          expect(find.byIcon(icon), findsOneWidget);
        }
      });

      testWidgets('upload shows progress; a problem gets a 2 px error border; trailing is shown', (
        tester,
      ) async {
        await row(tester, DocumentRowStatus.uploading);
        final progress = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );
        expect(progress.value, 0.4);

        await row(tester, DocumentRowStatus.problem, trailing: const Icon(Icons.add_a_photo));
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.byIcon(Icons.add_a_photo), findsOneWidget);
        final border = _firstDecoration(tester).border! as Border;
        expect(border.top.width, 2);
        expect(border.top.color, podwozkaLightScheme.error);
      });
    });

    testWidgets('LabelValueRow shows label and value', (tester) async {
      await _pump(tester, const LabelValueRow(label: 'Pobrana gotówka', value: '412,50 zł'));
      expect(find.text('Pobrana gotówka'), findsOneWidget);
      expect(find.text('412,50 zł'), findsOneWidget);
    });

    group('AmountCard', () {
      testWidgets('earnings card: label, amount, caption below', (tester) async {
        await _pump(
          tester,
          const AmountCard(label: 'Na rękę', amount: '371,25 zł', caption: '6 kursów'),
        );
        expect(find.text('Na rękę'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('6 kursów')).dy,
          greaterThan(tester.getTopLeft(find.text('371,25 zł')).dy),
        );
        expect(_firstDecoration(tester).color, podwozkaLightScheme.primaryContainer);
      });

      testWidgets('cash card: caption above the amount, tertiary colours; caption optional', (
        tester,
      ) async {
        await _pump(
          tester,
          const AmountCard(
            label: 'Pobierz zapłatę',
            amount: '66,96 zł',
            caption: 'Pobierz od pasażera gotówką:',
            cash: true,
          ),
        );
        expect(
          tester.getTopLeft(find.text('Pobierz od pasażera gotówką:')).dy,
          lessThan(tester.getTopLeft(find.text('66,96 zł')).dy),
        );
        expect(_firstDecoration(tester).color, podwozkaLightScheme.tertiaryContainer);

        await _pump(tester, const AmountCard(label: 'Na rękę', amount: '0,00 zł'));
        expect(find.text('0,00 zł'), findsOneWidget);
      });
    });

    group('shared component extensions', () {
      testWidgets('PodwozkaDropdownField shows the label above and reports the choice', (
        tester,
      ) async {
        String? picked;
        await _pump(
          tester,
          PodwozkaDropdownField<String>(
            label: 'Gmina',
            initialValue: 'a',
            items: const [
              DropdownMenuItem(value: 'a', child: Text('Wiśniowa')),
              DropdownMenuItem(value: 'b', child: Text('Lipnik')),
            ],
            onChanged: (v) => picked = v,
          ),
        );
        expect(find.text('Gmina'), findsOneWidget);
        await tester.tap(find.text('Wiśniowa'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lipnik').last);
        await tester.pumpAndSettle();
        expect(picked, 'b');
      });

      testWidgets('PodwozkaTextField can be disabled', (tester) async {
        await _pump(tester, const PodwozkaTextField(label: 'Marka', enabled: false));
        expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      });

      testWidgets('PillSegmentedControl works without icons', (tester) async {
        var selected = 1;
        await _pump(
          tester,
          PillSegmentedControl<int>(
            segments: const [
              PillSegment(value: 1, label: 'Dziś'),
              PillSegment(value: 2, label: '7 dni'),
            ],
            selected: selected,
            onChanged: (v) => selected = v,
          ),
        );
        expect(find.byType(Icon), findsNothing);
        await tester.tap(find.text('7 dni'));
        expect(selected, 2);
      });

      testWidgets('RideStatusChip accepts a custom label', (tester) async {
        await _pump(
          tester,
          const RideStatusChip(RideStatus.cancelledByPassenger, label: 'Anulowany przez pasażera'),
        );
        expect(find.text('Anulowany przez pasażera'), findsOneWidget);
        await _pump(tester, const RideStatusChip(RideStatus.completed));
        expect(find.text('Zakończony'), findsOneWidget);
      });

      testWidgets('navigation bar: selected label is bold, others use the variant colour', (
        tester,
      ) async {
        await _pump(
          tester,
          NavigationBar(
            selectedIndex: 0,
            destinations: const [
              NavigationDestination(icon: Icon(Icons.local_taxi), label: 'Praca'),
              NavigationDestination(icon: Icon(Icons.event), label: 'Giełda'),
            ],
          ),
        );
        final selected = tester.widget<Text>(find.text('Praca')).style;
        final other = tester.widget<Text>(find.text('Giełda')).style;
        expect(selected?.fontWeight, FontWeight.w700);
        expect(other?.color, podwozkaLightScheme.onSurfaceVariant);
      });
    });
  });
}
