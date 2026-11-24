// Корпуса МГЛУ: адрес, вход, этажи, как добраться, точка для маршрута.
// Тексты — со слов команды и из статьи МГЛУ «Как найти МГЛУ» (как в прототипе, INFO и GEO_LL).
// Позже лучше отдавать с сервера (таблица buildings), чтобы править без выпуска приложения.

class HowTo {
  const HowTo(this.icon, this.title, this.text);
  final String icon, title, text;
}

class Building {
  const Building({required this.key, required this.name, required this.zone, required this.addr, required this.entrance,
      this.landmark, required this.floors, required this.how, required this.note, this.ll, this.routeTo});
  final String key, name, zone, addr, entrance, floors, note;
  final String? landmark, routeTo;
  final List<HowTo> how;
  final (double, double)? ll; // широта, долгота (OpenStreetMap); входов пока нет
}

const _park = 'От метро «Парк культуры» (красная линия)';
const _parkWay = 'Последний вагон из центра, выход №2. Направо, перейти дорогу по светофору, дальше прямо около 5 минут.';

const buildings = <String, Building>{
  'o36': Building(key: 'o36', name: 'Остоженка 36', zone: 'ost', addr: 'Остоженка, д. 36', entrance: 'С верхней стороны на плане, левее центра',
      floors: '5 этажей и -1 этаж (подвал). Аудитории 1хх–5хх по этажам, аудитория 5 находится в подвале.',
      how: [HowTo('route', _park, _parkWay)], note: 'Остоженка 36 — жёлтое здание с зелёной крышей.', ll: (55.73914, 37.59536)),
  'o381': Building(key: 'o381', name: 'Остоженка 38с1', zone: 'ost', addr: 'Остоженка, д. 38, стр. 1',
      entrance: 'С лицевой стороны, в левой части здания, слева от памятника',
      landmark: 'Памятник воину-ополченцу Фрунзенской дивизии народного ополчения (стела), напротив центра здания.',
      floors: 'Этажность уточняется. В плане буквой Г. С 38с2 соединён переходом на 2 и 3 этажах.',
      how: [HowTo('route', _park, _parkWay)], note: 'Остоженка 38 — большое здание с колоннами.', ll: (55.73886, 37.59420)),
  'o382': Building(key: 'o382', name: 'Остоженка 38с2', zone: 'ost', addr: 'Остоженка, д. 38, стр. 2',
      entrance: 'Тот же вход, что в стр. 1: слева от памятника',
      landmark: 'Памятник воину-ополченцу Фрунзенской дивизии народного ополчения (стела), напротив центра стр. 1.',
      floors: '7 этажей. С 38с1 соединён переходом на 2 и 3 этажах.',
      how: [HowTo('route', _park, _parkWay)], note: 'Заходите через вход в стр. 1 и переходите на 2 или 3 этаже.', routeTo: 'o381'),
  'kp': Building(key: 'kp', name: 'Комсомольский пр.', zone: 'kp', addr: 'Комсомольский пр-т, д. 6', entrance: 'Через общежитие, на углу здания',
      floors: '7 этажей. Учебный только 7-й (аудитории 7хх), ниже общежитие.',
      how: [HowTo('route', 'От метро «Парк культуры» (кольцевая линия)', 'Выход №1, направо и, не переходя дорогу, прямо около 5 минут.')],
      note: 'Вход через общежитие, на углу здания.', ll: (55.73322, 37.59139)),
  'ros': Building(key: 'ros', name: 'Ростокино', zone: 'ros', addr: 'Ростокинский пр-д, д. 13а, стр. 1', entrance: 'По центру фасада, под козырьком',
      floors: '5 этажей и -1 этаж (цокольный). Аудитории двузначные: первая цифра — этаж (1х на первом, 2х на втором и так далее).',
      how: [
        HowTo('tram', 'От «Сокольников»: трамвай 25, около 10 минут', 'Садитесь на трамвай 25 и выходите у корпуса.'),
        HowTo('tram', 'От «ВДНХ»: трамвай 25 или 11, около 12 минут', 'Любой из двух трамваев довезёт до корпуса.'),
        HowTo('bus', 'От «Преображенской площади»: автобус 311 или трамвай 11, около 15 минут', 'Автобус 311 и трамвай 11 идут к корпусу.'),
      ],
      note: 'Здание единственное жёлтое, за чёрным забором.', ll: (55.81767, 37.67927)),
};

/// «Как найти»: вход и вид сверху. Снимки Яндекс Карт из прототипа — для внутреннего макета,
/// до публикации заменить своими фото входов.
const buildingPhotos = <String, List<(String, String)>>{
  'o36': [('Вход в Остоженку 36', 'o36-1.jpg'), ('Вид сверху: Остоженка 36, 38с1 и 38с2', 'o36-2.jpg')],
  'o381': [('Вход в Остоженку 38с1', 'o381-1.jpg'), ('Вид сверху: Остоженка 36, 38с1 и 38с2', 'o36-2.jpg')],
  'o382': [('Вход в Остоженку 38с1, он же для 38с2', 'o381-1.jpg'), ('Вид сверху: Остоженка 36, 38с1 и 38с2', 'o36-2.jpg')],
  'kp': [('Комсомольский пр-т, 6: вход на углу', 'kp-1.jpg'), ('Вид сверху', 'kp-2.jpg')],
  'ros': [('Ростокино: вход по центру фасада', 'ros-1.jpg'), ('Вид сверху', 'ros-2.jpg')],
};

const zones = {'ost': 'Остоженка', 'kp': 'Комсомольский', 'ros': 'Ростокино'};
const farBuildings = {'kp', 'ros'};

/// Название корпуса из API → ключ.
String? buildingKey(String? name) {
  if (name == null || name.isEmpty) return null;
  for (final b in buildings.values) {
    if (b.name == name) return b.key;
  }
  return null;
}

String buildingName(String? key, [String? fallback]) => buildings[key]?.name ?? fallback ?? '';

/// Этаж по правилам корпуса, если API его не прислал.
String floorText(String? key, String room, int? floor) {
  if (floor != null) return '$floor этаж${key == 'kp' ? ', учебный' : ''}';
  if (room.isEmpty || key == null) return '';
  if (key == 'o36') return room.length < 3 ? 'подвал' : '${room[0]} этаж';
  if (key == 'kp') return '${room[0]} этаж, учебный';
  return '${room[0]} этаж';
}

const navApps = {
  'yandex': ('Яндекс Карты', 'Яндекс Картах'),
  'google': ('Google Карты', 'Google Картах'),
  'apple': ('Apple Карты', 'Apple Картах'),
};

/// Пеший маршрут от текущего места до корпуса. Яндекс строит маршрут только по координатам.
Uri routeUri(String app, String key) {
  final b = buildings[buildings[key]?.routeTo ?? key]!;
  final q = b.ll != null ? '${b.ll!.$1},${b.ll!.$2}' : Uri.encodeComponent('Москва, ${b.addr}');
  return switch (app) {
    'google' => Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$q&travelmode=walking'),
    'apple' => Uri.parse('https://maps.apple.com/?daddr=$q&dirflg=w'),
    _ => Uri.parse('https://yandex.ru/maps/?rtext=~$q&rtt=pd&mode=routes'),
  };
}
