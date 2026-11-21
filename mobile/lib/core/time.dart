// Даты и время — всегда по Москве (UTC+3, без перехода на летнее время с 2014 г.),
// а не по поясу телефона. «Сейчас» = часы телефона + поправка от server_time.
// День храним ключом 'YYYY-MM-DD' (как на стенде): его удобно сравнивать и класть в Map.

const moscowOffset = Duration(hours: 3);

class Clock {
  static Duration skew = Duration.zero;
  static DateTime now() => DateTime.now().toUtc().add(skew);
  static void syncWith(DateTime serverTime) => skew = serverTime.toUtc().difference(DateTime.now().toUtc());
}

/// Московские «стенные часы» для момента времени (поля year/month/day/hour/minute — по Москве).
DateTime msk(DateTime t) => t.toUtc().add(moscowOffset);

String dayKey(DateTime t) {
  final m = msk(t);
  return '${m.year.toString().padLeft(4, '0')}-${_2(m.month)}-${_2(m.day)}';
}

String todayKey() => dayKey(Clock.now());
String hm(DateTime t) { final m = msk(t); return '${_2(m.hour)}:${_2(m.minute)}'; }
String _2(int n) => n.toString().padLeft(2, '0');

DateTime keyDate(String k) => DateTime.utc(int.parse(k.substring(0, 4)), int.parse(k.substring(5, 7)), int.parse(k.substring(8, 10)), 12);
String addDays(String k, int n) { final d = keyDate(k).add(Duration(days: n)); return '${d.year}-${_2(d.month)}-${_2(d.day)}'; }
int weekdayIdx(String k) => keyDate(k).weekday - 1; // Пн = 0
String mondayOf(String k) => addDays(k, -weekdayIdx(k));
int dayNum(String k) => int.parse(k.substring(8, 10));
int monthIdx(String k) => int.parse(k.substring(5, 7)) - 1;
int daysBetween(String a, String b) => keyDate(b).difference(keyDate(a)).inHours ~/ 24;
String firstOfMonth(String k) => '${k.substring(0, 8)}01';
String lastOfMonth(String k) { final d = keyDate(k); final l = DateTime.utc(d.year, d.month + 1, 0, 12); return '${l.year}-${_2(l.month)}-${_2(l.day)}'; }
String addMonths(String k, int n) { final d = keyDate(k); final x = DateTime.utc(d.year, d.month + n, 1, 12); return '${x.year}-${_2(x.month)}-01'; }

const wd = ['Понедельник', 'Вторник', 'Среда', 'Четверг', 'Пятница', 'Суббота', 'Воскресенье'];
const ws = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
const months = ['января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря'];
const monthsN = ['Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь', 'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь'];
const monthsS = ['янв', 'фев', 'мар', 'апр', 'мая', 'июн', 'июл', 'авг', 'сен', 'окт', 'ноя', 'дек'];

String dayLabel(String k) => '${wd[weekdayIdx(k)]}, ${dayNum(k)} ${months[monthIdx(k)]}';
String shortDate(String k) => '${ws[weekdayIdx(k)]}, ${dayNum(k)} ${months[monthIdx(k)]}';
String ddmm(DateTime t) { final k = dayKey(t); return '${k.substring(8, 10)}.${k.substring(5, 7)}'; }
String rangeLabel(String a, String b) => monthIdx(a) == monthIdx(b)
    ? '${dayNum(a)}–${dayNum(b)} ${months[monthIdx(b)]}'
    : '${dayNum(a)} ${months[monthIdx(a)]} – ${dayNum(b)} ${months[monthIdx(b)]}';

/// Номер учебной недели. Осенний семестр с 1 сентября, весенний примерно с 9 февраля —
/// допущение стенда, уточнить по графику МГЛУ.
int academicWeek(String k) {
  final y = int.parse(k.substring(0, 4)), m = monthIdx(k) + 1;
  final start = m >= 9 ? '$y-09-01' : m == 1 ? '${y - 1}-09-01' : '$y-02-09';
  return daysBetween(mondayOf(start), mondayOf(k)) ~/ 7 + 1;
}

/// 1 пара / 2 пары / 5 пар.
String plural(int n, List<String> f) {
  final a = n % 10, b = n % 100;
  return '$n ${a == 1 && b != 11 ? f[0] : a >= 2 && a <= 4 && (b < 12 || b > 14) ? f[1] : f[2]}';
}

const pPairs = ['пара', 'пары', 'пар'];
const pDays = ['день', 'дня', 'дней'];
const pTasks = ['задание', 'задания', 'заданий'];

/// 45 мин · 1 ч 20 мин · 2 ч
String duration(int min) => min >= 60 ? '${min ~/ 60} ч${min % 60 > 0 ? ' ${min % 60} мин' : ''}' : '$min мин';

String ago(double? s) => s == null ? '—' : s < 60 ? '${s.round()} с назад' : '${duration((s / 60).round())} назад';
