// Вход по биометрии (отпечаток, Face ID). Пароль МГЛУ на телефоне по-прежнему не хранится:
// биометрия только открывает уже сохранённую сессию (refresh-токен в Keychain/Keystore).
// Выход из приложения удаляет сессию — после него снова нужен пароль.
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

class Biometric {
  const Biometric();

  /// Чем входить: 'face' (Face ID и распознавание лица), 'finger' или 'any' (лицо или отпечаток — что настроено);
  /// null — на устройстве нет биометрии
  /// (или она не настроена) — тогда и пункта в профиле нет.
  Future<String?> kind() async {
    if (kIsWeb) return null; // в браузере нет системной биометрии
    try {
      final a = LocalAuthentication();
      if (!await a.isDeviceSupported()) return null;
      final list = await a.getAvailableBiometrics();
      if (list.isEmpty) return null;
      // iPhone называет способ точно (Face ID / Touch ID); Android обычно говорит только «сильная / слабая»
      // биометрия — там системное окно само предложит то, что настроено: лицо или отпечаток
      if (list.contains(BiometricType.face) && !list.contains(BiometricType.fingerprint)) return 'face';
      if (list.contains(BiometricType.fingerprint) && !list.contains(BiometricType.face)) return 'finger';
      return 'any';
    } catch (_) {
      return null;
    }
  }

  /// Системное окно биометрии. true — подтверждено; false — отмена, неудача или блокировка.
  Future<bool> confirm(String reason) async {
    try {
      return await LocalAuthentication().authenticate(localizedReason: reason, biometricOnly: true, persistAcrossBackgrounding: true);
    } catch (e) {
      debugPrint('biometric: $e');
      return false;
    }
  }
}

/// Название для текста: «Face ID» / «Touch ID» на iPhone, на Android — «по лицу», «по отпечатку» или «по лицу или отпечатку».
String bioName(String? kind) => switch (kind) {
      'face' => defaultTargetPlatform == TargetPlatform.iOS ? 'Face ID' : 'по лицу',
      'finger' => defaultTargetPlatform == TargetPlatform.iOS ? 'Touch ID' : 'по отпечатку',
      _ => 'по лицу или отпечатку',
    };

/// Иконка способа входа.
String bioIcon(String? kind) => kind == 'finger' ? 'finger' : 'face';
