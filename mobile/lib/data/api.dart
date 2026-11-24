// Клиент API. Вход и продление — как в docs/architecture.md, раздел 1:
// access-токен (8 ч) только в памяти, refresh (30 дней, ротация) — в Keychain/Keystore.
// Пароль не хранится нигде.
import 'dart:convert';
import 'dart:typed_data';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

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
        _store = KeyStore(storage),
        base = base ?? apiBase();

  final http.Client _http;
  final KeyStore _store;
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

  Future<Map<String, dynamic>> _call(String method, String path, {Object? body}) => _authed(() => _send(method, path, body: body));

  /// Аватар: байты JPEG или null, если не загружен.
  Future<Uint8List?> avatar() async {
    try {
      return await _authed(() async => (await _raw('GET', '/api/v1/me/avatar')).bodyBytes);
    } on ApiError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// Загрузить фото (сервер сам обрежет до квадрата 256×256 и уберёт метаданные).
  Future<void> putAvatar(Uint8List jpeg) => _authed(() => _raw('PUT', '/api/v1/me/avatar', bytes: jpeg));
  Future<void> dropAvatar() => _authed(() => _raw('DELETE', '/api/v1/me/avatar'));

  /// Запрос с токеном: истёк — одно продление и повтор; отозван — сессия закончена.
  Future<T> _authed<T>(Future<T> Function() run) async {
    if (_access == null && _refresh != null) await _renew();
    try {
      return await run();
    } on ApiError catch (e) {
      if (e.status == 401 && e.code == 'TOKEN_EXPIRED' && _refresh != null) {
        _access = null;
        await _renew();
        return run();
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

  Future<http.Response> _raw(String method, String path, {Uint8List? bytes}) async {
    final req = http.Request(method, Uri.parse('$base$path'));
    if (_access != null) req.headers['Authorization'] = 'Bearer $_access';
    if (bytes != null) { req.headers['Content-Type'] = 'image/jpeg'; req.bodyBytes = bytes; }
    http.Response r;
    try {
      r = await http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 30)));
    } catch (_) {
      throw ApiError(0, 'NETWORK', 'Нет связи с сервером');
    }
    if (r.statusCode >= 400) {
      Map err = const {};
      try { err = ((jsonDecode(utf8.decode(r.bodyBytes)) as Map)['error'] as Map?) ?? const {}; } catch (_) {}
      throw ApiError(r.statusCode, err['code'], err['message'] ?? 'Ошибка ${r.statusCode}', retryAfter: int.tryParse(r.headers['retry-after'] ?? ''));
    }
    return r;
  }

  String _deviceName() => kIsWeb ? 'Браузер' : defaultTargetPlatform.name;
}

/// Где лежат refresh-токен и id устройства.
/// Телефон — Keychain (iOS) / Keystore (Android) через flutter_secure_storage.
/// Веб — хранилище браузера: flutter_secure_storage шифрует там через WebCrypto, а браузер даёт его
/// только на https и localhost. Со стенда по http://<адрес>:8000 запись падала, и вход висел
/// на «Входим…» (2026-11-24). Защищённого хранилища в браузере всё равно нет.
class KeyStore {
  KeyStore([FlutterSecureStorage? secure]) : _secure = kIsWeb ? null : (secure ?? const FlutterSecureStorage());
  final FlutterSecureStorage? _secure;

  Future<String?> read({required String key}) async {
    try {
      if (_secure != null) return await _secure.read(key: key);
      return (await SharedPreferences.getInstance()).getString(key);
    } catch (_) {
      return null; // повреждённая запись — как будто её нет: человек просто войдёт заново
    }
  }

  Future<void> write({required String key, required String? value}) async {
    if (value == null) return delete(key: key);
    if (_secure != null) return _secure.write(key: key, value: value);
    await (await SharedPreferences.getInstance()).setString(key, value);
  }

  Future<void> delete({required String key}) async {
    try {
      if (_secure != null) return await _secure.delete(key: key);
      await (await SharedPreferences.getInstance()).remove(key);
    } catch (_) {}
  }
}
