import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mslu_app/screens/map_plans.dart';
import 'package:mslu_app/theme/tokens.dart';

Widget host(Widget child, {bool dark = false}) => Directionality(
      textDirection: TextDirection.ltr,
      child: AppColorsScope(colors: AppColors.of(dark, 'classic'), child: Align(alignment: Alignment.topLeft, child: SizedBox(width: 360, child: child))),
    );

void main() {
  test('план собирается для всех зон и обеих тем, плашки и счётчики из данных', () {
    for (final dark in [false, true]) {
      final c = AppColors.of(dark, 'classic');
      for (final z in ['ost', 'kp', 'ros']) {
        final svg = buildPlanSvg(z, const PlanState(selected: 'o36', counts: {'o36': 2, 'kp': 1, 'ros': 3}, here: 'o36', next: 'o381'), c);
        expect(svg, startsWith('<svg'));
        expect(svg, isNot(contains('var(')), reason: 'CSS-переменные flutter_svg не понимает');
        expect(svg, isNot(contains('class=')));
      }
    }
    final ost = buildPlanSvg('ost', const PlanState(selected: 'o36', counts: {'o36': 2}, here: 'o36', next: 'o381'), AppColors.of(false, 'classic'));
    expect(ost, contains('>Вы здесь<'));
    expect(ost, contains('>Дальше<'));
    expect(ost, contains('>2<'));
    final none = buildPlanSvg('ost', const PlanState(selected: 'o36', counts: {}), AppColors.of(false, 'classic'));
    expect(none, isNot(contains('Вы здесь')));
  });

  testWidgets('нажатие по зданию на плане выбирает корпус', (t) async {
    String? got;
    await t.pumpWidget(host(ZonePlan(zone: 'ost', state: const PlanState(selected: 'o36', counts: {}), onSelect: (k) => got = k)));
    expect(find.byType(SvgPicture), findsNWidgets(2), reason: 'фон и здания — волна выбранного между ними');
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is PlanPulse), findsOneWidget);
    // план 284×226 в ширину 360: масштаб 360/284; viewBox начинается с x=20, y=4
    Offset at(double x, double y) => Offset((x - 20) * 360 / 284, (y - 4) * 360 / 284);
    await t.tapAt(at(154, 30)); // 38с2
    expect(got, 'o382');
    await t.tapAt(at(124, 110)); // 38с1
    expect(got, 'o381');
    await t.tapAt(at(254, 140)); // 36
    expect(got, 'o36');
    got = null;
    await t.tapAt(at(40, 210)); // улица
    expect(got, isNull);
  });

  testWidgets('Комсомольский и Ростокино: нажатие по зданию', (t) async {
    String? got;
    await t.pumpWidget(host(ZonePlan(zone: 'kp', state: const PlanState(selected: 'o36', counts: {}), onSelect: (k) => got = k)));
    await t.tapAt(const Offset(90 * 360 / 284, 140 * 360 / 284));
    expect(got, 'kp');
    got = null;
    await t.pumpWidget(host(ZonePlan(zone: 'ros', state: const PlanState(selected: 'o36', counts: {}), onSelect: (k) => got = k), dark: true));
    await t.tapAt(const Offset(126 * 360 / 284, 100 * 360 / 284));
    expect(got, 'ros');
  });

  testWidgets('обозначения под планом', (t) async {
    await t.pumpWidget(host(const Legend(zone: 'ost')));
    expect(find.text('Обозначения'), findsOneWidget);
    expect(find.text('Переход 2–3 этажи'), findsOneWidget);
    expect(find.text('Памятник'), findsOneWidget);
  });
}
