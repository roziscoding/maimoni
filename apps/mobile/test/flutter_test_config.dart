import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:maimoni/api/client.dart';
import 'package:maimoni/data/account_repository.dart';
import 'package:maimoni/data/repository.dart';

import 'local_repository_test.dart' show memoryDatabase;

/// Wraps every test file. The screens' tests answer each request the app makes when signed in, so
/// there the app talks to the fake server directly; account_repository_test.dart covers the copy
/// on the device.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // Not outside `setUp`: the first use of `Api` creates its HTTP client, and only inside a test does
  // Flutter replace that with one that reaches no server.
  setUp(() {
    accountOverride = Api.instance;
    AccountRepository.instance.openDatabase = memoryDatabase;
  });
  await testMain();
}
