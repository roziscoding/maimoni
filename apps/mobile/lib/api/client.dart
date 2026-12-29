import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../data/repository.dart';
import '../state/session.dart';
import 'models.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.status, this.code, this.data});

  final String message;
  final int? status;

  /// Better Auth's error code (e.g. `INVALID_EMAIL_OR_PASSWORD`); the app's own routes send none.
  final String? code;

  /// The decoded body of the server's answer, when it was JSON.
  final Object? data;

  bool get notFound => status == 404;

  /// The record as the server has it now, when the request was made on an older version of it.
  Json? get current => switch (data) {
        {'current': final Map<dynamic, dynamic> record} when status == 409 => record.cast(),
        _ => null,
      };

  /// Whether the app's own server refused the request, so sending it again changes nothing. A
  /// reverse proxy also answers 404 while the server is down, but without the server's `{ error }`.
  bool get refused => switch ((status, data)) {
        (400 || 403 || 404 || 409, {'error': String _}) => true,
        _ => false,
      };

  @override
  String toString() => message;
}

/// Message to show for any failure; the server's `{ error }` or `{ message }` when there is one.
String errorMessage(Object error) => error is ApiException ? error.message : 'Erro inesperado';

/// HTTP client for the maimoni server. Every path is resolved against [serverUrl].
class Api implements Repository {
  Api._();

  static final instance = Api._();

  http.Client _http = http.Client();

  @visibleForTesting
  set httpClient(http.Client client) => _http = client;

  /// Sends a request and decodes the JSON answer. Adds the session's bearer token, stores the token
  /// a sign in or session refresh hands back, and ends the session when a data route answers 401.
  ///
  /// With [bearer], the request is made as that token instead and leaves the session alone, whatever
  /// the answer: it is how a session that already ended here is ended on the server.
  Future<({dynamic data, http.Response response})> request(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    Map<String, String>? headers,
    String? bearer,
    bool storeToken = true,
  }) async {
    var uri = Uri.parse('$serverUrl/api$path');
    if (query != null) uri = uri.replace(queryParameters: query);
    final session = Session.instance;
    final token = bearer ?? session.token;
    final request = http.Request(method, uri);
    // The server keeps the sign in request's user agent, and the session list names the device from it.
    request.headers['user-agent'] = 'maimoni-app (${defaultTargetPlatform.name})';
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    if (headers != null) request.headers.addAll(headers);
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      // Over the body too: the account's sync waits for one request before starting the next.
      response = await _http.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw ApiException('O servidor demorou demais para responder');
    } catch (error) {
      throw ApiException('Sem conexão com o servidor');
    }
    // Better Auth's bearer plugin sends the token on sign in and when it renews the session. Ignored
    // when the session changed while the request was in flight.
    final issued = response.headers['set-auth-token'];
    if (storeToken && issued != null && issued.isNotEmpty && bearer == null && session.token == token) session.setToken(issued);
    Object? data;
    try {
      // Decoded as UTF-8 explicitly: without a charset in the content type, `body` falls back to Latin-1.
      final text = utf8.decode(response.bodyBytes);
      data = text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      // Not JSON, e.g. a reverse proxy's HTML error page: errors fall back to their status.
      if (response.statusCode < 400) throw ApiException('Resposta inválida do servidor', status: response.statusCode);
    }
    if (response.statusCode >= 400) {
      // Better Auth's own routes answer 401 for wrong credentials, which says nothing about the session.
      // Nor does a 401 for a token the session has already left behind.
      if (response.statusCode == 401 && token != null && bearer == null && session.token == token && !path.startsWith('/auth/')) {
        session.clear(ifToken: token, expired: true);
        // Callers show this next to their own "couldn't save" title, in place of the server's "Unauthorized".
        throw ApiException('Sua sessão expirou. Entre de novo.', status: 401);
      }
      // The app's routes answer `{ error }`, Better Auth's `{ message, code }`.
      final message = data is Map
          ? (data['error'] is String ? data['error'] as String : (data['message'] is String ? data['message'] as String : null))
          : null;
      throw ApiException(
        message ?? 'HTTP ${response.statusCode}',
        status: response.statusCode,
        code: data is Map && data['code'] is String ? data['code'] as String : null,
        data: data,
      );
    }
    return (data: data, response: response);
  }

  Future<dynamic> _send(String method, String path, {Object? body, Map<String, String>? query}) async =>
      (await request(method, path, body: body, query: query)).data;

  String _month(int year, int month) => '/months/$year/$month';

  /* --------------------------------- Months -------------------------------- */

  @override
  Future<List<MonthListEntry>> months() async =>
      [for (final row in await _send('GET', '/months') as List) MonthListEntry.fromJson(row as Json)];

  @override
  Future<MonthDetail> month(int year, int month) async =>
      MonthDetail.fromJson(await _send('GET', _month(year, month)) as Json);

  @override
  Future<void> createMonth(int year, int month, String source, {Currency? mainCurrency}) => _send('POST', '/months', body: {
        'year': year,
        'month': month,
        'source': source,
        if (mainCurrency != null) 'mainCurrency': mainCurrency.code,
      });

  @override
  Future<MonthDetail> updateMonth(int year, int month, Json patch) async =>
      MonthDetail.fromJson(await _send('PATCH', _month(year, month), body: patch) as Json);

  @override
  Future<void> deleteMonth(int year, int month) => _send('DELETE', _month(year, month));

  /* ------------------------------- Month items ----------------------------- */

  @override
  Future<MonthItem> addItem(int year, int month, Json body) async =>
      MonthItem.fromJson(await _send('POST', '${_month(year, month)}/items', body: body) as Json);

  @override
  Future<MonthItem> updateItem(int year, int month, String id, Json patch) async =>
      MonthItem.fromJson(await _send('PATCH', '${_month(year, month)}/items/$id', body: patch) as Json);

  @override
  Future<void> deleteItem(int year, int month, String id) => _send('DELETE', '${_month(year, month)}/items/$id');

  @override
  Future<TemplateItem> promoteItem(int year, int month, String id) async =>
      TemplateItem.fromJson(await _send('POST', '${_month(year, month)}/items/$id/promote') as Json);

  /* ------------------------------- Daily spends ---------------------------- */

  @override
  Future<DailySpend> addSpend(int year, int month, Json body) async =>
      DailySpend.fromJson(await _send('POST', '${_month(year, month)}/spends', body: body) as Json);

  @override
  Future<DailySpend> updateSpend(int year, int month, String id, Json patch) async =>
      DailySpend.fromJson(await _send('PATCH', '${_month(year, month)}/spends/$id', body: patch) as Json);

  @override
  Future<void> deleteSpend(int year, int month, String id) => _send('DELETE', '${_month(year, month)}/spends/$id');

  /* ---------------------------------- Rates -------------------------------- */

  @override
  Future<LiveRates> liveRates({Currency? base}) async =>
      LiveRates.fromJson(await _send('GET', '/rates/live', query: base == null ? null : {'base': base.code}) as Json);

  /* -------------------------------- Currencies ----------------------------- */

  @override
  Future<List<UserCurrency>> currencies() async =>
      [for (final row in await _send('GET', '/settings/currencies') as List) UserCurrency.fromJson(row as Json)];

  @override
  Future<void> addCurrency(Currency currency) => _send('POST', '/settings/currencies', body: {'currency': currency.code});

  @override
  Future<List<UserCurrency>> updateCurrency(Currency currency, Json patch) async => [
        for (final row in await _send('PATCH', '/settings/currencies/${currency.code}', body: patch) as List)
          UserCurrency.fromJson(row as Json),
      ];

  @override
  Future<List<UserCurrency>> replaceCurrencies({
    required List<Currency> enabled,
    List<Currency> disabled = const [],
    required Currency main,
  }) async {
    final body = {
      'currencies': [
        for (final currency in enabled) {'currency': currency.code, 'enabled': true},
        for (final currency in disabled) {'currency': currency.code, 'enabled': false},
      ],
      'main': main.code,
    };
    return [for (final row in await _send('PUT', '/settings/currencies', body: body) as List) UserCurrency.fromJson(row as Json)];
  }

  @override
  Future<void> deleteCurrency(Currency currency) => _send('DELETE', '/settings/currencies/${currency.code}');

  /* ---------------------------------- Flags -------------------------------- */

  Future<Flags> flags() async => Flags.fromJson(await _send('GET', '/flags') as Json);

  /* --------------------------------- Template ------------------------------ */

  @override
  Future<TemplateDetail> template() async => TemplateDetail.fromJson(await _send('GET', '/template') as Json);

  @override
  Future<TemplateItem> addTemplateItem(Json body) async =>
      TemplateItem.fromJson(await _send('POST', '/template/items', body: body) as Json);

  @override
  Future<TemplateItem> updateTemplateItem(String id, Json patch) async =>
      TemplateItem.fromJson(await _send('PATCH', '/template/items/$id', body: patch) as Json);

  @override
  Future<void> deleteTemplateItem(String id) => _send('DELETE', '/template/items/$id');

  @override
  Future<List<TemplateItem>> reorderTemplate(List<String> ids) async => [
        for (final row in await _send('PUT', '/template/items/order', body: {'ids': ids}) as List)
          TemplateItem.fromJson(row as Json),
      ];

  /* ----------------------------------- Data -------------------------------- */

  @override
  Future<void> clearData() => _send('DELETE', '/data');

  /// Everything the account keeps, in the file format the local mode imports (`packages/shared/src/export.ts`).
  Future<Json> exportData() async => await _send('GET', '/data/export') as Json;

  /* --------------------------------- Sessions ------------------------------ */

  /// Where the account is signed in, the current session first.
  Future<List<SessionEntry>> sessions() async =>
      [for (final row in await _send('GET', '/sessions') as List) SessionEntry.fromJson(row as Json)];

  Future<void> endSession(String id) => _send('DELETE', '/sessions/$id');

  /// Ends every session but the current one.
  Future<void> endOtherSessions() => _send('DELETE', '/sessions');

  /* ------------------------------- App updates ----------------------------- */

  /// Newest Android release on [channel] (`stable` or `beta`), or `null` when there's none.
  Future<AppRelease?> latestAndroidRelease(String channel) async {
    try {
      return AppRelease.fromJson(await _send('GET', '/app/android/latest', query: {'channel': channel}) as Json);
    } on ApiException catch (err) {
      if (err.notFound) return null;
      rethrow;
    }
  }

  /// Absolute URL for a path the server returned (e.g. an APK download).
  Uri resolve(String path) => Uri.parse(serverUrl).resolve(path);
}
