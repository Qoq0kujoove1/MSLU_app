// Клиент API. Вход и продление — как в docs/architecture.md, раздел 1:
// access-токен (8 ч) только в памяти, refresh (30 дней, ротация) — в Keychain/Keystore.
// Пароль не хранится нигде.
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Адрес сервера задаётся при сборке: --dart-define=MSLU_API=https://<адрес сервера>
/// Веб-сборка, открытая со стенда, ходит на тот же адрес, с которого открыта.
const _apiDefine = String.fromEnvironment('MSLU_API');
String apiBase() => _apiDefine.isNotEmpty ? _apiDefine : kIsWeb ? Uri.base.origin : 'https://example.invalid';

class ApiError implements Exception {
  ApiError(this.status, this.code, this.message, {this.ended = false, this.retryAfter});
  final int status;
  final String? code;
  final String message;
  /// Сессия закрыта (refresh отклонён): нужен вход заново.
  final bool ended;
  final int? retryAfter;
  bool get network => status == 0;
  @override
  String toString() => message;
}

class Api {
  Api({http.Client? client, FlutterSecureStorage? storage, String? base})
      : _http = client ?? http.Client(),
        _store = storage ?? const FlutterSecureStorage(),
        base = base ?? apiBase();

  final http.Client _http;
  final FlutterSecureStorage _store;
  final String base;
  String? _access;
  String? _refresh;
  Future<void>? _refreshing;

  static const _kRefresh = 'mslu-refresh', _kDevice = 'mslu-device';

  Future<bool> restore() async {
    _refresh = await _store.read(key: _kRefresh);
    return _refresh != null;
  }

  bool get signedIn => _refresh != null;

  /// Постоянный id установки: повторный вход с него заменяет прежнюю сессию.
  Future<String> deviceId() async {
    var id = await _store.read(key: _kDevice);
    if (id == null) {
      final r = Random.secure();
      id = 'app:${List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
      await _store.write(key: _kDevice, value: id);
    }
    return id;
  }

  Future<Map<String, dynamic>> login(String login, String password) async {
    final j = await _send('POST', '/api/v1/auth/login',
        body: {'login': login, 'password': password, 'device_id': await deviceId(), 'device_name': _deviceName()}, auth: false);
    _access = j['access_token'];
    _refresh = j['refresh_token'];
    await _store.write(key: _kRefresh, value: _refresh);
    return j;
  }

  Future<void> logout() async {
    try {
      if (_refresh != null) await _send('POST', '/api/v1/auth/logout', body: {'refresh_token': _refresh});
    } catch (_) {}
    await forget();
  }

  Future<void> forget() async {
    _access = _refresh = null;
    await _store.delete(key: _kRefresh);
  }

  Future<Map<String, dynamic>> get(String path) => _call('GET', path);
  Future<Map<String, dynamic>> post(String path, [Map<String, dynamic>? body]) => _call('POST', path, body: body ?? {});

  Future<Map<String, dynamic>> _call(String method, String path, {Object? body}) async {
    if (_access == null && _refresh != null) await _renew();
    try {
      return await _send(method, path, body: body);
    } on ApiError catch (e) {
      if (e.status == 401 && e.code == 'TOKEN_EXPIRED' && _refresh != null) {
        _access = null;
        await _renew();
        return _send(method, path, body: body);
      }
      if (e.status == 401 && _refresh != null) {
        await forget();
        throw ApiError(e.status, e.code, e.message, ended: true);
      }
      rethrow;
    }
  }

  /// Одно продление на все ждущие запросы: второй запрос с тем же refresh сервер счёл бы кражей.
  Future<void> _renew() => _refreshing ??= () async {
        try {
          final j = await _send('POST', '/api/v1/auth/refresh', body: {'refresh_token': _refresh}, auth: false);
          _access = j['access_token'];
          _refresh = j['refresh_token'];
          await _store.write(key: _kRefresh, value: _refresh);
        } on ApiError catch (e) {
          if (e.network || e.status >= 500) rethrow; // сбой сети, AD или сервера: токены целы, повторим позже
          await forget(); // пароль сменили, учётку отключили, refresh истёк
          throw ApiError(e.status, e.code, e.message, ended: true);
        } finally {
          _refreshing = null;
        }
      }();

  Future<Map<String, dynamic>> _send(String method, String path, {Object? body, bool auth = true}) async {
    final h = <String, String>{'Accept': 'application/json'};
    if (body != null) h['Content-Type'] = 'application/json';
    if (auth && _access != null) h['Authorization'] = 'Bearer $_access';
    final uri = Uri.parse('$base$path');
    http.Response r;
    try {
      final req = http.Request(method, uri)..headers.addAll(h);
      if (body != null) req.body = jsonEncode(body);
      r = await http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 15)));
    } catch (_) {
      throw ApiError(0, 'NETWORK', 'Нет связи с сервером');
    }
    Map<String, dynamic> j = {};
    try {
      if (r.body.isNotEmpty) j = (jsonDecode(utf8.decode(r.bodyBytes)) as Map).cast<String, dynamic>();
    } catch (_) {}
    if (r.statusCode >= 400) {
      final err = (j['error'] as Map?) ?? const {};
      throw ApiError(r.statusCode, err['code'], err['message'] ?? 'Ошибка ${r.statusCode}',
          retryAfter: int.tryParse(r.headers['retry-after'] ?? ''));
    }
    return j;
  }

  String _deviceName() => kIsWeb ? 'Браузер' : defaultTargetPlatform.name;
}
