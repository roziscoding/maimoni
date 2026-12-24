import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:maimoni/api/client.dart';
import 'package:maimoni/data/account_repository.dart';
import 'package:maimoni/data/repository.dart';
import 'package:maimoni/screens/month_screen.dart';
import 'package:maimoni/state/currencies_store.dart';
import 'package:maimoni/state/month_controller.dart';
import 'package:maimoni/state/months_store.dart';
import 'package:maimoni/state/session.dart';
import 'package:maimoni/theme.dart';

import 'local_repository_test.dart' show json;

const _currencies = [
  {'currency': 'EUR', 'enabled': true, 'main': true, 'inUse': true},
];

/// What an open month does when a sync changes the data under it.
void main() {
  final account = AccountRepository.instance;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await initializeDateFormatting('pt_BR');
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await account.reset();
    Session.instance.clear();
    MonthsStore.instance.reset();
    CurrenciesStore.instance.reset();
    Session.instance.setToken('t');
  });
  tearDown(account.reset);

  group('a note being edited while another arrives', () {
    late Map<String, dynamic> month;
    late List<Object?> patched;

    setUp(() {
      accountOverride = null;
      patched = [];
      month = {
        'id': 'm1', 'year': 2026, 'month': 10, 'mainCurrency': 'EUR', 'lockedRates': <String, Object>{}, 'activeDay': null, 'note': 'antiga',
        'createdAt': '2026-10-01T00:00:00.000Z', 'version': 1, //
      };
      Api.instance.httpClient = MockClient((request) async {
        if (request.url.path == '/api/sync/snapshot') {
          return json({
            'userId': 'u1',
            'currencies': _currencies,
            'template': <Object>[],
            'months': [
              {...month, 'items': <Object>[], 'spends': <Object>[]},
            ],
          });
        }
        if (request.method == 'PATCH') patched.add((jsonDecode(request.body) as Map)['note']);
        return json({'error': 'Not found'}, status: 404);
      });
    });

    /// Lets the database, which works outside the test's fake clock, finish.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    /// Opens October with the note focused, then syncs a note written elsewhere.
    Future<void> arrive(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(account.sync);
      await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: const MonthScreen(year: 2026, month: 10)));
      await settle(tester);
      await tester.tap(find.widgetWithText(TextField, 'antiga'));
      await tester.pump();
      month
        ..['note'] = 'nova, da web'
        ..['version'] = 2;
      await tester.runAsync(account.sync);
      await settle(tester);
    }

    testWidgets('leaves the new one alone when nothing was typed', (tester) async {
      await arrive(tester);

      FocusManager.instance.primaryFocus?.unfocus();
      await settle(tester);

      expect(find.widgetWithText(TextField, 'nova, da web'), findsOneWidget);
      expect(patched, isEmpty);
      expect(account.conflicts, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('keeps the new one and lists what was typed', (tester) async {
      await arrive(tester);
      await tester.enterText(find.byType(TextField), 'a minha');

      FocusManager.instance.primaryFocus?.unfocus();
      await settle(tester);

      expect(find.widgetWithText(TextField, 'nova, da web'), findsOneWidget);
      expect(patched, isEmpty);
      expect(account.conflicts, 1);
      final entries = await tester.runAsync(account.conflictList);
      expect(jsonDecode(entries!.single.conflict.lost), {'note': 'a minha'});
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('an item that a reload brings before its own write answers is not shown twice', (tester) async {
    const item = {
      'id': 'i1', 'monthId': 'm1', 'templateItemId': null, 'name': 'Luz', 'currency': 'EUR', 'kind': 'expense',
      'amount': 50, 'expression': null, 'paid': false, 'needsReview': false, 'position': 0, //
    };
    final created = Completer<http.Response>();
    final items = <Object>[];
    Api.instance.httpClient = MockClient((request) async {
      if (request.url.path == '/api/settings/currencies') return json(_currencies);
      if (request.method == 'POST') {
        items.add(item);
        return created.future;
      }
      return json({
        'month': {
          'id': 'm1', 'year': 2026, 'month': 10, 'mainCurrency': 'EUR', 'lockedRates': <String, Object>{}, 'activeDay': null, 'note': null,
          'createdAt': '2026-10-01T00:00:00.000Z', //
        },
        'items': items,
        'spends': <Object>[],
        'rates': null,
        'rateError': null,
      });
    });
    final controller = MonthController(2026, 10);
    await tester.pump();

    final adding = controller.addItem({'name': 'Luz', 'currency': 'EUR', 'amount': 50});
    await tester.pump();
    account.changes.value++;
    await tester.pump();
    expect(controller.data!.items, hasLength(1));
    created.complete(json(item, status: 201));
    await adding;

    expect(controller.data!.items, hasLength(1));
    controller.dispose();
  });
}
