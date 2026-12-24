import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:maimoni/api/client.dart';
import 'package:maimoni/api/models.dart';
import 'package:maimoni/state/currencies_store.dart';
import 'package:maimoni/state/months_store.dart';
import 'package:maimoni/theme.dart';
import 'package:maimoni/widgets/month_create.dart';

http.Response json(Object? body, {int status = 200}) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

UserCurrency currency(String code, {bool main = false}) =>
    UserCurrency(currency: Currency.parse(code), enabled: true, main: main, inUse: false);

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await initializeDateFormatting('pt_BR');
  });

  setUp(() {
    MonthsStore.instance.reset();
    CurrenciesStore.instance.reset();
  });

  /// Opens the new month sheet and answers what it sends to `POST /months`.
  Future<List<Map<String, dynamic>>> openSheet(WidgetTester tester) async {
    final created = <Map<String, dynamic>>[];
    Api.instance.httpClient = MockClient((request) async {
      if (request.url.path == '/api/months' && request.method == 'POST') {
        created.add(jsonDecode(request.body) as Map<String, dynamic>);
        return json({}, status: 201);
      }
      if (request.url.path == '/api/months') return json([]);
      return json({'error': 'Not found'}, status: 404);
    });
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Builder(
        builder: (context) => Scaffold(body: TextButton(onPressed: () => showNewMonthSheet(context), child: const Text('Abrir'))),
      ),
    ));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    return created;
  }

  testWidgets('the new month goes in the main currency until another is picked by name', (tester) async {
    CurrenciesStore.instance.replace([currency('EUR', main: true), currency('BRL')]);
    final created = await openSheet(tester);

    expect(find.text('Moeda do mês'), findsOneWidget);
    expect(find.text('Sua moeda principal'), findsOneWidget);
    await tester.tap(find.text('Real brasileiro'));
    await tester.pump();
    await tester.tap(find.text('Criar do template'));
    await tester.pump(const Duration(seconds: 1));

    expect(created.single, containsPair('mainCurrency', 'BRL'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without the user\'s list the server picks the currency', (tester) async {
    // The store offers every known currency then, none of them known to be the user's.
    final created = await openSheet(tester);

    expect(find.text('Moeda do mês'), findsNothing);
    await tester.tap(find.text('Criar do template'));
    await tester.pump(const Duration(seconds: 1));

    expect(created.single.containsKey('mainCurrency'), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a month that could not be created closes the sheet, which would cover the message', (tester) async {
    await openSheet(tester);
    Api.instance.httpClient = MockClient((request) async => json({'error': 'boom'}, status: 500));

    await tester.tap(find.text('Criar do template'));
    await tester.pumpAndSettle();

    expect(find.text('Novo mês'), findsNothing);
    expect(find.text('Abrir'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a session that ends while the month is created keeps the screen that took over', (tester) async {
    await openSheet(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    Api.instance.httpClient = MockClient((request) async {
      // What the app does with a 401: the whole stack goes for the welcome screen.
      unawaited(navigator.pushAndRemoveUntil(MaterialPageRoute<void>(builder: (_) => const Text('Bem-vindo')), (_) => false));
      return json({'error': 'Unauthorized'}, status: 401);
    });

    await tester.tap(find.text('Criar do template'));
    await tester.pumpAndSettle();

    expect(find.text('Bem-vindo'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with a single currency there is nothing to choose', (tester) async {
    CurrenciesStore.instance.replace([currency('BRL', main: true)]);
    final created = await openSheet(tester);

    expect(find.text('Moeda do mês'), findsNothing);
    await tester.tap(find.text('Criar do template'));
    await tester.pump(const Duration(seconds: 1));

    expect(created.single, containsPair('mainCurrency', 'BRL'));
    await tester.pumpWidget(const SizedBox());
  });
}
