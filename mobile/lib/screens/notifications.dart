// Шторка уведомлений (docs/app-spec.md, раздел 13): на весь экран, вниз — закрыть.
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/time.dart';
import '../theme/tokens.dart';
import '../ui/panels.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';

/// Где обновлять приложение. Ссылки — заглушки до публикации: заменить на страницы приложения в магазинах.
const appStoreUrl = 'https://apps.apple.com/ru/app/mslu-app/id0000000000';
const ruStoreUrl = 'https://www.rustore.ru/catalog/app/ru.linguanet.mslu_app';

/// «Вышла версия»: кнопка ведёт в магазин своей платформы (в вебе обновляться не нужно — кнопки нет).
String? updateUrl() => kIsWeb ? null : defaultTargetPlatform == TargetPlatform.iOS ? appStoreUrl : ruStoreUrl;

void openNotifications(BuildContext context) {
  context.panels.openSheet((context) => const _Sheet());
  context.appRead.markRead();
}

class _Sheet extends StatelessWidget {
  const _Sheet();
  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, tk = todayKey();
    Color tone(String t) => switch (t) { 'bad' => c.bad, 'ok' => c.ok, 'sem' => c.sem, 'warn' => c.warn, _ => c.blue };
    final items = <Widget>[];
    var g = '';
    for (final n in app.notes) {
      final k = dayKey(n.at), grp = k == tk ? 'Сегодня' : k == addDays(tk, -1) ? 'Вчера' : shortDate(k);
      if (grp != g) { g = grp; items.add(Padding(padding: const EdgeInsets.fromLTRB(2, 14, 2, 8), child: Text(g, style: Fonts.sans(13, w: 600, color: c.ink2)))); }
      final (icon, t) = n.look;
      final col = tone(t);
      items.add(Container(
        margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(T.rMd), border: Border.all(color: n.read ? c.line : c.blue)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          IconTile(icon, bg: col.withValues(alpha: .14), fg: col), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(n.title, style: Fonts.sans(14.5, w: 600, color: c.ink)),
            const SizedBox(height: 2),
            Text(n.body, style: Fonts.sans(13.5, color: c.ink2, height: 1.4)),
            if (n.type == 'app_update' && updateUrl() != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Btn(defaultTargetPlatform == TargetPlatform.iOS ? 'Обновить в App Store' : 'Обновить в RuStore', small: true, icon: 'up',
                    onTap: () => launchUrl(Uri.parse(updateUrl()!), mode: LaunchMode.externalApplication)),
              ),
          ])),
          const SizedBox(width: 12),
          Text(hm(n.at), style: Fonts.sans(12.5, color: c.ink3)),
        ]),
      ));
    }
    return ListView(
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Center(child: Container(width: 40, height: 5, margin: const EdgeInsets.only(bottom: 14), decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(3)))),
        Row(children: [
          Expanded(child: Text('Уведомления', style: Fonts.serif(24, color: c.ink))),
          RoundBtn(icon: 'chev', turns: 1, label: 'Закрыть уведомления', onTap: () => context.panels.back()),
        ]),
        const SizedBox(height: 6),
        if (app.notes.isEmpty) Hint('Пока пусто. Уведомления приходят, когда в расписании что-то меняется.', pad: const EdgeInsets.symmetric(horizontal: 2, vertical: 8)),
        ...items,
      ],
    );
  }
}
