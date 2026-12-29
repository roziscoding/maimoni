import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:maimoni/api/auth.dart';
import 'package:maimoni/api/client.dart';
import 'package:maimoni/data/account_repository.dart';
import 'package:maimoni/data/local_rates.dart';
import 'package:maimoni/data/local_repository.dart';
import 'package:maimoni/main.dart';
import 'package:maimoni/routes.dart';
import 'package:maimoni/screens/login_screen.dart';
import 'package:maimoni/screens/onboarding_screen.dart';
import 'package:maimoni/screens/welcome_screen.dart';
import 'package:maimoni/state/currencies_store.dart';
import 'package:maimoni/state/local_mode.dart';
import 'package:maimoni/state/months_store.dart';
import 'package:maimoni/state/session.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_repository_test.dart' show frankfurter, json, memoryDatabase;

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await initializeDateFormatting('pt_BR');
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    Session.instance.clear();
    MonthsStore.instance.reset();
    CurrenciesStore.instance.reset();
    shellTab.value = AppTab.today;
    await AccountRepository.instance.reset();
    AccountRepository.instance.openDatabase = memoryDatabase;
    await LocalMode.instance.reset();
    LocalMode.instance.createRepository = () {
      final db = memoryDatabase();
      return LocalRepository(db, rates: LocalRates(db, client: MockClient((request) async => frankfurter(request.url, 6))));
    };
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('using the app without an account starts the setup, and going back drops it', (tester) async {
    await tester.pumpWidget(const MaimoniApp());
    await settle(tester);
    expect(find.byType(WelcomeScreen), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('Usar sem conta'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settle(tester);
    expect(LocalMode.instance.active, isTrue);
    expect(find.byType(OnboardingScreen), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('Voltar ao início'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settle(tester);
    expect(LocalMode.instance.active, isFalse);
    expect(find.byType(WelcomeScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  test('signing up from local mode opens the returned snapshot without onboarding', () async {
    final fixture = jsonDecode(File('../../packages/shared/src/export.fixture.json').readAsStringSync());
    await LocalMode.instance.start(data: fixture);
    final paths = <String>[];
    Api.instance.httpClient = MockClient((request) async {
      paths.add(request.url.path);
      final data = jsonDecode(request.body);
      if (request.url.path == '/api/auth/sign-up/email') {
        expect(data['name'], 'Ana');
        return json({'token': 'token', 'user': {'id': 'ana', 'onboarded': false}});
      }
      expect(Session.instance.signedIn, isFalse);
      expect(request.headers['authorization'], 'Bearer token');
      expect(data['months'], fixture['months']);
      for (final row in [...data['template'], ...data['months'], ...data['months'][0]['items'], ...data['months'][0]['spends']]) {
        row['version'] = 1;
      }
      return json({...data, 'userId': 'ana'});
    });
    expect(await signInEmail('ana@example.com', 'password', name: 'Ana'), isNull);
    expect(paths, ['/api/auth/sign-up/email', '/api/data/import']);
    expect(LocalMode.instance.active, isFalse);
    expect(Session.instance.onboarded, isTrue);
    expect(Session.instance.userId, 'ana');
    expect((await AccountRepository.instance.template()).items, hasLength(3));
  });

  for (final strategy in ImportStrategy.values) {
    test('a conflict only retries with the chosen strategy (${strategy.name})', () async {
      final fixture = jsonDecode(File('../../packages/shared/src/export.fixture.json').readAsStringSync());
      await LocalMode.instance.start(data: fixture);
      final requests = <String?>[];
      Api.instance.httpClient = MockClient((request) async {
        if (request.url.path == '/api/auth/sign-in/email') return json({'token': 'token', 'user': {'id': 'ana'}});
        final choice = request.url.queryParameters['strategy'];
        requests.add(choice);
        if (choice == null) return json({'error': 'Conflict'}, status: 409);
        return json({'userId': 'ana', 'currencies': fixture['currencies'], 'template': [], 'months': []});
      });
      final failure = await signInEmail('ana@example.com', 'password', choose: (_) async {
        expect(Session.instance.signedIn, isFalse);
        expect(LocalMode.instance.active, isTrue);
        return strategy;
      });
      expect(failure, isNull);
      expect(requests, [null, strategy.name]);
      expect(LocalMode.instance.active, isFalse);
      expect(Session.instance.onboarded, isTrue);
    });
  }

  test('a failed upload never removes the local budget', () async {
    final fixture = jsonDecode(File('../../packages/shared/src/export.fixture.json').readAsStringSync());
    await LocalMode.instance.start(data: fixture);
    Api.instance.httpClient = MockClient((request) async {
      if (request.url.path == '/api/auth/sign-in/email') return json({'token': 'token', 'user': {'id': 'ana'}});
      return json({'error': 'Unavailable'}, status: 503);
    });
    expect(await signInEmail('ana@example.com', 'password'), isNotNull);
    expect(LocalMode.instance.active, isTrue);
    expect(Session.instance.signedIn, isFalse);
    expect((await LocalMode.instance.repository.export())['months'], fixture['months']);
  });

  test('cancelling after exporting the account keeps the local budget and no session', () async {
    final fixture = jsonDecode(File('../../packages/shared/src/export.fixture.json').readAsStringSync());
    await LocalMode.instance.start(data: fixture);
    Api.instance.httpClient = MockClient((request) async {
      if (request.url.path == '/api/auth/sign-in/email') return json({'token': 'token', 'user': {'id': 'ana'}});
      expect(request.headers['authorization'], 'Bearer token');
      if (request.url.path == '/api/data/export') return json({'remote': true});
      if (request.url.path == '/api/sessions/current') return json({});
      return json({'error': 'Conflict'}, status: 409);
    });
    var asked = false;
    await signInEmail('ana@example.com', 'password', choose: (export) async {
      asked = true;
      expect(await export(), {'remote': true});
      return null;
    });
    expect(asked, isTrue);
    expect(LocalMode.instance.active, isTrue);
    expect(Session.instance.signedIn, isFalse);
    expect((await LocalMode.instance.repository.export())['months'], fixture['months']);
  });

  testWidgets('local settings open registration without dropping the budget', (tester) async {
    Api.instance.httpClient = MockClient((request) async => json([]));
    final fixture = jsonDecode(File('../../packages/shared/src/export.fixture.json').readAsStringSync());
    await tester.runAsync(() => LocalMode.instance.start(data: fixture));
    await tester.pumpWidget(const MaimoniApp());
    await settle(tester);
    await tester.tap(find.byTooltip('Ajustes'));
    await settle(tester);

    await tester.tap(find.text('Usar com uma conta'));
    await settle(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('Criar conta'), findsOneWidget);
    expect(LocalMode.instance.active, isTrue);
    expect(await tester.runAsync(() => LocalMode.instance.repository.months()), isNotEmpty);

    await tester.pumpWidget(const SizedBox());
  });
}
