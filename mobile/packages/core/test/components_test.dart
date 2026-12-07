@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

Future<void> _pump(WidgetTester tester, Widget child, {Brightness brightness = Brightness.light}) =>
    tester.pumpWidget(
      MaterialApp(
        theme: podwozkaTheme(brightness),
        home: Scaffold(body: child),
      ),
    );

void main() {
  group('Shared UI components: states, cards, inputs', () {
    group('InlineMessage', () {
      testWidgets('shows text with a kind-specific icon and colours', (tester) async {
        for (final (kind, icon) in [
          (InlineMessageKind.info, Icons.info_outline),
          (InlineMessageKind.error, Icons.error),
          (InlineMessageKind.success, Icons.check_circle_outline),
        ]) {
          await _pump(tester, InlineMessage('Treść', kind: kind));
          expect(find.text('Treść'), findsOneWidget);
          expect(find.byIcon(icon), findsOneWidget);
        }
        await _pump(tester, const InlineMessage('Błąd', kind: InlineMessageKind.error));
        final box = tester.widget<DecoratedBox>(find.byType(DecoratedBox).first);
        expect((box.decoration as BoxDecoration).color, podwozkaLightScheme.errorContainer);
      });
    });

    group('StateView', () {
      testWidgets('loading shows a spinner and no action', (tester) async {
        await _pump(tester, const StateView.loading());
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.byType(FilledButton), findsNothing);
      });

      testWidgets('error shows the message and a retry button', (tester) async {
        var retries = 0;
        await _pump(
          tester,
          StateView.error(message: 'Serwer nie odpowiada.', onRetry: () => retries++),
        );
        expect(find.text('Serwer nie odpowiada.'), findsOneWidget);
        await tester.tap(find.text('Spróbuj ponownie'));
        expect(retries, 1);
      });

      testWidgets('empty shows the message and an optional action', (tester) async {
        var taps = 0;
        await _pump(
          tester,
          StateView.empty(
            message: 'Pusto.',
            actionLabel: 'Zamów przejazd',
            actionIcon: Icons.local_taxi,
            onAction: () => taps++,
          ),
        );
        expect(find.text('Pusto.'), findsOneWidget);
        await tester.tap(find.text('Zamów przejazd'));
        expect(taps, 1);

        await _pump(tester, const StateView.empty(message: 'Bez akcji.'));
        expect(find.byType(FilledButton), findsNothing);
      });
    });

    group('status chips', () {
      testWidgets('every ride status has a label, an icon and a chip', (tester) async {
        for (final status in RideStatus.values) {
          await _pump(tester, RideStatusChip(status));
          expect(find.text(passengerRideStatusLabel(status)), findsOneWidget, reason: '$status');
          expect(find.byType(Icon), findsOneWidget, reason: '$status');
        }
      });

      testWidgets('tones use container colours of the scheme', (tester) async {
        await _pump(
          tester,
          const StatusChip(label: 'Błąd', icon: Icons.error, tone: StatusTone.error),
        );
        final box = tester.widget<DecoratedBox>(find.byType(DecoratedBox).first);
        expect((box.decoration as BoxDecoration).color, podwozkaLightScheme.errorContainer);
        expect(passengerRideStatusLabel(RideStatus.noDriver), 'Brak kierowcy');
        expect(passengerRideStatusLabel(RideStatus.dispatching), 'Szukamy kierowcy');
      });
    });

    group('RideCard / RouteRows', () {
      testWidgets('renders route, meta, price and reacts to taps', (tester) async {
        var taps = 0;
        await _pump(
          tester,
          RideCard(
            header: '18.11.2026, 08:05',
            status: const RideStatusChip(RideStatus.completed),
            pickup: 'ul. Kościelna 4',
            destination: 'Ośrodek Zdrowia',
            meta: '12,4 km · gotówka',
            price: '66,96 zł',
            onTap: () => taps++,
          ),
        );
        for (final text in [
          '18.11.2026, 08:05',
          'Zakończony',
          'ul. Kościelna 4',
          'Ośrodek Zdrowia',
          '12,4 km · gotówka',
          '66,96 zł',
        ]) {
          expect(find.text(text), findsOneWidget);
        }
        expect(find.byIcon(Icons.trip_origin), findsOneWidget);
        expect(find.byIcon(Icons.place), findsOneWidget);
        await tester.tap(find.byType(RideCard));
        expect(taps, 1);
      });

      testWidgets('works without a status chip and without a tap handler', (tester) async {
        await _pump(
          tester,
          const RideCard(
            header: 'Twój przejazd',
            pickup: 'A',
            destination: 'B',
            meta: 'gotówka · 1 km',
            price: '10,00 zł',
          ),
        );
        expect(find.byType(StatusChip), findsNothing);
        expect(find.text('Twój przejazd'), findsOneWidget);
      });
    });

    group('PersonCard', () {
      testWidgets('shows name, vehicle, rating, plate and calls', (tester) async {
        var calls = 0;
        await _pump(
          tester,
          PersonCard(
            name: 'Jan Kowalski',
            vehicle: 'Szara Skoda Octavia',
            ratingText: '★ 4,8',
            plate: 'KWI 12345',
            callTooltip: 'Zadzwoń do kierowcy',
            onCall: () => calls++,
          ),
        );
        for (final text in ['JK', 'Jan Kowalski', 'Szara Skoda Octavia', '★ 4,8', 'KWI 12345']) {
          expect(find.text(text), findsOneWidget);
        }
        await tester.tap(find.byTooltip('Zadzwoń do kierowcy'));
        expect(calls, 1);
      });

      testWidgets('without a phone there is no call button (and no vehicle / plate)', (
        tester,
      ) async {
        await _pump(tester, const PersonCard(name: 'Anna', ratingText: 'Nowy kierowca'));
        expect(find.byType(IconButton), findsNothing);
        expect(find.text('Nowy kierowca'), findsOneWidget);
      });
    });

    testWidgets('QuoteCard shows the fixed price badge and meta', (tester) async {
      await _pump(tester, const QuoteCard(price: '66,96 zł', meta: '12 min · 12,4 km'));
      expect(find.text('Cena przejazdu'), findsOneWidget);
      expect(find.text('Cena stała'), findsOneWidget);
      expect(find.text('66,96 zł'), findsOneWidget);
      expect(find.text('12 min · 12,4 km'), findsOneWidget);
    });

    testWidgets('RatingStars colours filled stars and reports the tapped value', (tester) async {
      var value = 2;
      late StateSetter update;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return RatingStars(value: value, onChanged: (v) => update(() => value = v));
          },
        ),
      );
      Color colorOf(int star) => tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.star_rounded).at(star - 1))
          .color!;
      const tokens = PodwozkaTokens.light;
      expect(colorOf(2), tokens.star);
      expect(colorOf(3), podwozkaLightScheme.outline);
      await tester.tap(find.byTooltip('4/5'));
      await tester.pump();
      expect(value, 4);
      expect(colorOf(4), tokens.star);
      expect(colorOf(5), podwozkaLightScheme.outline);
    });

    group('PodwozkaTextField', () {
      testWidgets('label above the box, validator error under it, label follows focus', (
        tester,
      ) async {
        final key = GlobalKey<FormState>();
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        await _pump(
          tester,
          Form(
            key: key,
            child: PodwozkaTextField(
              controller: controller,
              label: 'Telefon',
              hint: '600 100 200',
              prefixText: '+48 ',
              helper: 'Np. 600 100 200',
              validator: (v) => (v ?? '').isEmpty ? 'Podaj numer.' : null,
            ),
          ),
        );
        expect(find.text('Telefon'), findsOneWidget);
        expect(find.text('Np. 600 100 200'), findsOneWidget);
        Color? labelColor() => tester.widget<Text>(find.text('Telefon')).style?.color;
        expect(labelColor(), podwozkaLightScheme.onSurfaceVariant);

        await tester.tap(find.byType(TextFormField));
        await tester.pump();
        expect(labelColor(), podwozkaLightScheme.primary);

        expect(key.currentState!.validate(), isFalse);
        await tester.pump();
        expect(find.text('Podaj numer.'), findsOneWidget);
        await tester.enterText(find.byType(TextFormField), '600100200');
        expect(key.currentState!.validate(), isTrue);
      });
    });

    testWidgets('AddressField shows the value or the placeholder and opens the search', (
      tester,
    ) async {
      var taps = 0;
      await _pump(
        tester,
        Column(
          children: [
            AddressField(
              kind: AddressKind.pickup,
              label: 'Skąd',
              value: 'ul. Kościelna 4',
              placeholder: 'Wybierz miejsce odbioru',
              onTap: () => taps++,
            ),
            AddressField(
              kind: AddressKind.destination,
              label: 'Dokąd',
              placeholder: 'Dokąd jedziesz?',
              onTap: () => taps += 10,
            ),
          ],
        ),
      );
      expect(find.text('ul. Kościelna 4'), findsOneWidget);
      expect(find.text('Wybierz miejsce odbioru'), findsNothing);
      expect(find.text('Dokąd jedziesz?'), findsOneWidget);
      expect(find.byIcon(Icons.trip_origin), findsOneWidget);
      expect(find.byIcon(Icons.place), findsOneWidget);
      await tester.tap(find.text('Skąd'));
      await tester.tap(find.text('Dokąd'));
      expect(taps, 11);
    });

    group('PaymentOption', () {
      testWidgets('selected tile shows a checked radio and taps through', (tester) async {
        var taps = 0;
        await _pump(
          tester,
          PaymentOption(
            icon: Icons.credit_card,
            title: 'Karta',
            subtitle: 'Płatność kartą',
            selected: true,
            onTap: () => taps++,
          ),
        );
        expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
        await tester.tap(find.text('Karta'));
        expect(taps, 1);
      });

      testWidgets('disabled tile ignores taps and is dimmed', (tester) async {
        var taps = 0;
        await _pump(
          tester,
          PaymentOption(
            icon: Icons.phone_iphone,
            title: 'BLIK',
            subtitle: 'Wkrótce',
            selected: false,
            enabled: false,
            onTap: () => taps++,
          ),
        );
        expect(find.byIcon(Icons.radio_button_unchecked), findsOneWidget);
        await tester.tap(find.text('BLIK'), warnIfMissed: false);
        expect(taps, 0);
        expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 0.5);
      });
    });

    testWidgets('PillSegmentedControl marks the selected segment and reports changes', (
      tester,
    ) async {
      bool? changed;
      await _pump(
        tester,
        PillSegmentedControl<bool>(
          segments: const [
            PillSegment(value: false, icon: Icons.bolt, label: 'Teraz'),
            PillSegment(value: true, icon: Icons.event, label: 'Na później'),
          ],
          selected: false,
          onChanged: (v) => changed = v,
        ),
      );
      final selectedLabel = tester.widget<Text>(find.text('Teraz'));
      final otherLabel = tester.widget<Text>(find.text('Na później'));
      expect(selectedLabel.style!.color, podwozkaLightScheme.onPrimary);
      expect(otherLabel.style!.color, podwozkaLightScheme.onSurface);
      await tester.tap(find.text('Na później'));
      expect(changed, isTrue);
    });

    group('PodwozkaSheet', () {
      testWidgets('pins the footer while the content scrolls', (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await _pump(
          tester,
          Align(
            alignment: Alignment.bottomCenter,
            child: PodwozkaSheet(
              footer: const Text('STOPKA'),
              child: Column(children: [for (var i = 0; i < 30; i++) Text('Wiersz $i')]),
            ),
          ),
        );
        expect(find.text('STOPKA'), findsOneWidget);
        expect(find.text('Wiersz 0'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Wiersz 29', skipOffstage: false)).dy,
          greaterThan(600),
          reason: 'tall content scrolls inside the sheet',
        );
        final height = tester.getSize(find.byType(PodwozkaSheet)).height;
        expect(height, lessThanOrEqualTo(600 * 0.7 + 0.01));
      });

      testWidgets('without a footer it just wraps the content', (tester) async {
        await _pump(
          tester,
          const Align(
            alignment: Alignment.bottomCenter,
            child: PodwozkaSheet(child: Text('Treść')),
          ),
        );
        expect(find.text('Treść'), findsOneWidget);
      });
    });

    group('MapWithSheet', () {
      Widget tallSheet() => MapWithSheet(
        map: const ColoredBox(color: Colors.green, child: Text('MAPA')),
        footer: const Text('STOPKA'),
        maxHeightFactor: 0.72,
        child: Column(children: [for (var i = 0; i < 40; i++) Text('Wiersz $i')]),
      );

      testWidgets('keeps map and sheet inside a phone screen without overflow', (tester) async {
        await tester.binding.setSurfaceSize(const Size(411, 914));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await _pump(tester, tallSheet());

        expect(tester.takeException(), isNull);
        expect(find.text('MAPA'), findsOneWidget);
        expect(find.text('STOPKA'), findsOneWidget);
        final sheet = tester.getSize(find.byType(PodwozkaSheet)).height;
        expect(sheet, lessThanOrEqualTo(914 * 0.72 + 0.01));
        expect(tester.getSize(find.byType(ColoredBox).first).height, greaterThan(0));
      });

      testWidgets('limits the sheet by the space left when a keyboard shrinks the body', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(360, 690));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        // Body shrunk to 330 dp, like a 360 dp keyboard under the route.
        await _pump(tester, SizedBox(height: 330, child: tallSheet()));

        expect(tester.takeException(), isNull, reason: 'no RenderFlex overflow');
        final sheet = tester.getSize(find.byType(PodwozkaSheet)).height;
        expect(sheet, lessThanOrEqualTo(330 * 0.72 + 0.01));
        expect(find.text('STOPKA'), findsOneWidget);
      });
    });

    testWidgets('PodwozkaListItem shows title, subtitle, accent and handles taps', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        Column(
          children: [
            PodwozkaListItem(
              icon: Icons.place,
              title: 'ul. Kościelna 4',
              subtitle: const Text('Wiśniowa'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => taps++,
            ),
            const PodwozkaListItem(
              icon: Icons.my_location,
              title: 'Moja obecna lokalizacja',
              accent: true,
            ),
          ],
        ),
      );
      expect(find.text('Wiśniowa'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('Moja obecna lokalizacja')).style!.color,
        podwozkaLightScheme.primary,
      );
      await tester.tap(find.text('ul. Kościelna 4'));
      expect(taps, 1);
    });

    testWidgets('components follow the dark scheme', (tester) async {
      await _pump(
        tester,
        const InlineMessage('Ciemno', kind: InlineMessageKind.error),
        brightness: Brightness.dark,
      );
      final box = tester.widget<DecoratedBox>(find.byType(DecoratedBox).first);
      expect((box.decoration as BoxDecoration).color, podwozkaDarkScheme.errorContainer);
    });

    group('Theme tokens', () {
      testWidgets('tokens are reachable via context', (tester) async {
        late PodwozkaTokens tokens;
        await tester.pumpWidget(
          MaterialApp(
            theme: podwozkaTheme(Brightness.dark),
            home: Builder(
              builder: (context) {
                tokens = context.tokens;
                return const Scaffold(body: Text('Cześć'));
              },
            ),
          ),
        );
        expect(tokens.success, const Color(0xFF8BD99A));
        expect(tester.takeException(), isNull);
      });
    });
  });
}
