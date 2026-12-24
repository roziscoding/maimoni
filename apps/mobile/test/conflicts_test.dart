import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:maimoni/api/client.dart';
import 'package:maimoni/api/models.dart';
import 'package:maimoni/data/account_repository.dart';
import 'package:maimoni/format.dart';
import 'package:maimoni/state/session.dart';
import 'package:maimoni/theme.dart';
import 'package:maimoni/widgets/sync_bar.dart';

import 'local_repository_test.dart' show json;

const _item = {
  'id': 'i1', 'monthId': 'm1', 'templateItemId': null, 'name': 'Aluguel', 'currency': 'EUR', 'kind': 'expense',
  'amount': 900, 'expression': null, 'paid': false, 'needsReview': false, 'position': 0, 'version': 1, //
};

const _snapshot = {
  'userId': 'u1',
  'currencies': [
    {'currency': 'EUR', 'enabled': true, 'main': true},
  ],
  'template': <Object>[],
  'months': [
    {
      'id': 'm1', 'year': 2026, 'month': 10, 'mainCurrency': 'EUR', 'lockedRates': <String, Object>{}, 'activeDay': null, 'note': null,
      'createdAt': '2026-10-01T00:00:00.000Z', 'version': 1, 'items': [_item], 'spends': <Object>[], //
    },
  ],
};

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
    Session.instance.setToken('t');
  });
  tearDown(account.reset);

  Widget app() => MaterialApp(theme: buildTheme(Brightness.light), home: const Scaffold(bottomNavigationBar: SyncBar()));

  /// Lets the database, which works outside the test's fake clock, finish.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
  }

  testWidgets('an edit that lost shows both values, and the one from here can be put back', (tester) async {
    var amount = 1000;
    var version = 2;
    Api.instance.httpClient = MockClient((request) async {
      if (request.url.path == '/api/sync/snapshot') return json(_snapshot);
      if (request.method == 'PATCH') {
        final current = {..._item, 'amount': amount, 'version': version};
        if (!request.body.contains('"version":$version')) return json({'error': 'conflict', 'current': current}, status: 409);
        amount = 950;
        version++;
        return json({...current, 'amount': amount, 'version': version});
      }
      return json({'error': 'Not found'}, status: 404);
    });
    await tester.runAsync(() => account.updateItem(2026, 10, 'i1', {'amount': 950}));
    await tester.pumpWidget(app());
    await settle(tester);

    await tester.tap(find.text('1 alteração para revisar'));
    await tester.pump();
    await settle(tester);
    expect(find.text('Aluguel'), findsOneWidget);
    expect(find.text(formatMoney(1000, Currency.eur)), findsOneWidget);
    expect(find.text(formatMoney(950, Currency.eur)), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('Usar o meu'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settle(tester);
    expect(find.text('Nada para revisar'), findsOneWidget);
    expect(amount, 950);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('edits waiting for a connection are counted, once sending them failed', (tester) async {
    Api.instance.httpClient = MockClient((request) async {
      if (request.url.path == '/api/sync/snapshot') return json(_snapshot);
      throw http.ClientException('offline');
    });
    await tester.runAsync(() async {
      await account.updateItem(2026, 10, 'i1', {'amount': 950});
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });

    await tester.pumpWidget(app());

    expect(find.text('1 alteração não enviada'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
