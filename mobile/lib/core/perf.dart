// Экономная графика для слабых телефонов: без размытия под меню, без постоянных анимаций (пульс, перелив).
// Включается сама — по устройству (Android: мало памяти) или если кадры не успевают рисоваться;
// в «Профиль → Оформление» можно включить или выключить вручную.
import 'dart:ui' show FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

class Perf {
  Perf._();

  /// Итог: рисовать ли облегчённо.
  static final lite = ValueNotifier(false);

  /// Ручной выбор: '' — сами решаем, 'lite' — всегда экономно, 'full' — всегда полностью.
  static String _choice = '';
  static bool _weakDevice = false, _janky = false, _listening = false;

  static void _apply() => lite.value = _choice == 'lite' || (_choice != 'full' && (_weakDevice || _janky));

  static void choose(String v) { _choice = v; _apply(); }

  /// Слабое устройство или подтормаживания — то, что видно в настройке («включилось само»).
  static bool get auto => _weakDevice || _janky;

  static Future<void> init(String choice) async {
    _choice = choice;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final m = await const MethodChannel('mslu/device').invokeMapMethod<String, dynamic>('info');
        if (m != null) {
          // isLowRamDevice — так помечают «Go»-телефоны; меньше 3 ГБ памяти или до 4 ядер — тоже экономим
          _weakDevice = m['lowRam'] == true || (m['memMb'] as int? ?? 4096) < 3000 || (m['cores'] as int? ?? 8) <= 4;
        }
      } catch (_) {}
    }
    _apply();
    if (!_listening) { _listening = true; SchedulerBinding.instance.addTimingsCallback(_timings); }
  }

  // Замер: окно из 120 кадров с движением; если больше четверти кадров дольше 25 мс (меньше 40 к/с) —
  // включаем экономный режим до конца запуска. Обратно сами не выключаем, чтобы вид не «прыгал».
  // Первые 4 с не считаем: при запуске кадры долгие у всех (загрузка шрифтов, первая отрисовка);
  // в отладочной сборке тоже — она всегда медленная.
  static int _frames = 0, _slow = 0;
  static final _started = DateTime.now();
  static void _timings(List<FrameTiming> list) {
    if (_janky || kDebugMode || DateTime.now().difference(_started).inSeconds < 4) return;
    for (final t in list) {
      _frames++;
      final ms = (t.buildDuration > t.rasterDuration ? t.buildDuration : t.rasterDuration).inMicroseconds / 1000;
      if (ms > 25) _slow++;
    }
    if (_frames >= 120) {
      if (_slow * 4 > _frames) { _janky = true; _apply(); }
      _frames = _slow = 0;
    }
  }
}
