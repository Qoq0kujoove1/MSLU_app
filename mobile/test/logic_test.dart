import 'package:flutter_test/flutter_test.dart';
import 'package:mslu_app/core/time.dart';
import 'package:mslu_app/data/buildings.dart';
import 'package:mslu_app/data/models.dart';
import 'package:mslu_app/screens/homework.dart';

Map<String, dynamic> lesson({String id = 'a', String start = '2026-11-20T14:30:00+03:00', String end = '2026-11-20T15:50:00+03:00',
        String building = 'Остоженка 36', String room = '403', String status = 'scheduled', Map<String, dynamic>? change}) =>
    {'id': id, 'starts_at': start, 'ends_at': end, 'subject': 'Философия', 'kind': 'seminar', 'teacher': 'Данилов', 'building': building,
     'room': room, 'floor': null, 'online_url': null, 'subgroup': null, 'status': status, 'change': change};

void main() {
  test('склонения', () {
    expect(plural(1, pPairs), '1 пара');
    expect(plural(3, pPairs), '3 пары');
    expect(plural(5, pPairs), '5 пар');
    expect(plural(11, pPairs), '11 пар');
    expect(plural(21, pDays), '21 день');
    expect(plural(14, pDays), '14 дней');
  });

  test('длительность', () {
    expect(duration(45), '45 мин');
    expect(duration(80), '1 ч 20 мин');
    expect(duration(120), '2 ч');
  });

  test('время по Москве, а не по поясу телефона', () {
    final t = DateTime.parse('2026-11-20T22:30:00Z'); // 01:30 по Москве следующего дня
    expect(dayKey(t), '2026-11-21');
    expect(hm(t), '01:30');
  });

  test('даты и недели', () {
    expect(weekdayIdx('2026-11-21'), 5); // суббота
    expect(mondayOf('2026-11-21'), '2026-11-16');
    expect(lastOfMonth('2026-02-10'), '2026-02-28');
    expect(addMonths('2026-12-15', 1), '2027-01-01');
    expect(academicWeek('2026-09-01'), 1);
    expect(academicWeek('2026-09-08'), 2);
  });

  test('этаж по правилам корпуса', () {
    expect(floorText('o36', '5', null), 'подвал');
    expect(floorText('o36', '403', null), '4 этаж');
    expect(floorText('kp', '705', null), '7 этаж, учебный');
    expect(floorText('o381', '202', 2), '2 этаж');
  });

  test('маршрут: Яндекс по координатам, 38с2 ведём к 38с1', () {
    expect(routeUri('yandex', 'o36').toString(), contains('rtext=~55.73914,37.59536'));
    expect(routeUri('google', 'o382').toString(), contains('destination=55.73886,37.5942'));
  });

  test('изменения пары', () {
    final moved = Lesson(lesson(change: {
      'type': 'moved', 'old': {'starts_at': '2026-11-20T15:00:00+03:00'}, 'new': {'starts_at': '2026-11-20T14:30:00+03:00'},
    }));
    expect(moved.changes.single.text, 'Время: теперь 14:30, было 15:00');
    final room = Lesson(lesson(building: 'Остоженка 38с2', room: '415', change: {
      'type': 'replaced', 'old': {'room': '5', 'building': 'Остоженка 36', 'teacher': 'Данилов'}, 'new': {'room': '415', 'building': 'Остоженка 38с2', 'teacher': 'Данилов'},
    }));
    expect(room.changes.single.flag, 'Замена аудитории и корпуса');
    expect(room.changes.single.text, 'Теперь Остоженка 38с2, ауд. 415. Была Остоженка 36, ауд. 5');
    final off = Lesson(lesson(status: 'cancelled'));
    expect(off.off, isTrue);
    expect(off.changes.single.flag, 'Пара отменена');
  });

  test('цвет срока ДЗ', () {
    expect(dueLevel(0), 'red');
    expect(dueLevel(1), 'red');
    expect(dueLevel(2), 'yel');
    expect(dueLevel(3), 'yel');
    expect(dueLevel(4), 'grn');
  });
}
