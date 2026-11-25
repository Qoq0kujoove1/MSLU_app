"""Собирает приложение студента для стенда из прототипа дизайна.

    py tools/build_app.py            (из папки mslu_stand)

Берёт design/index.html без изменений вёрстки и добавляет backend/web/live.js:
он подменяет выдуманные данные прототипа данными API стенда. Правки дизайна
делаются в design/index.html, правки логики — в live.js; после тех и других
сборку нужно запустить заново (результат: backend/web/app.html).
Если в прототипе поменялись места, которые правит сборка, она остановится с
ошибкой и подскажет, какое место не найдено.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT.parent / "design" / "index.html"
OUT = ROOT / "backend" / "web" / "app.html"

# Что меняем в прототипе: (было, стало). Каждое «было» должно встречаться ровно один раз.
REPLACE = [
    ("<title>MSLU App</title>", "<title>MSLU App — стенд</title>"),
    # Карта Остоженки: пары и «вы здесь / дальше» берём из сегодняшнего расписания.
    ("const les=DAYS[3].les, cnt=b=>les.filter(l=>l.b===b).length;",
     "const les=todayLessons(), cnt=b=>les.filter(l=>l.b===b&&!l.off).length;"),
    # плашку «Вы здесь / Дальше» рисуем только у здания, для которого на плане есть место (g.pill)
    ("const here=dayState==='now'?'o36':'', next=dayState==='empty'?'':'o381';",
     "const here=GEO_OST[hereBuilding()]?.pill?hereBuilding():'', next=GEO_OST[nextBuilding()]?.pill?nextBuilding():'';"),
    ("</style>", """/* ---- стенд: живые данные ---- */
.real-phone .status{display:none}
.real-phone .view{padding-top:env(safe-area-inset-top)}
.real-phone .detail{top:0}
/* экран продолжается под строку состояния и вырез в цвет фона: ни полосы «стола», ни просвечивания */
.real-phone,.real-phone body,:root.real-phone[data-theme] body{background:var(--paper)}   /* и в тёмной теме: у стола стенда там свой почти чёрный фон */
/* На весь дисплей фиксированно, а не height:100dvh: у приложения с экрана «Домой» на iPhone (прозрачная
   строка состояния) 100dvh меньше экрана на высоту этой строки — внизу оставалась пустая полоса, и всё
   прижатое к низу, включая меню, висело над ней. */
.real-phone .phone{position:fixed;inset:0;height:auto;width:auto}
.real-phone .phone::before{content:"";position:absolute;left:0;right:0;top:0;height:env(safe-area-inset-top);background:var(--paper);z-index:12;pointer-events:none}
.real-phone .dh{padding-top:calc(8px + env(safe-area-inset-top))}
.real-phone .sheet{padding-top:calc(12px + env(safe-area-inset-top))}/* переходы: подложка активного раздела, сдвиг экрана под панелью и шторкой */
.nav .navpill{position:absolute;left:0;top:5px;width:0;height:54px;border-radius:27px;z-index:0;pointer-events:none;
 background:color-mix(in srgb,var(--blue-soft) 75%,transparent);
 box-shadow:inset 0 1px 0 rgba(255,255,255,.45),inset 0 0 0 1px rgba(255,255,255,.18),0 2px 8px -4px rgba(11,27,58,.25);
 transition:width .3s cubic-bezier(.3,1.25,.4,1),background-color .2s,box-shadow .2s}
/* «линза»: пока палец ведёт по меню, капля вырастает, светлеет и видна поверх стекла */
.nav.lens .navpill{background:color-mix(in srgb,var(--blue-soft) 45%,transparent);
 box-shadow:inset 0 1px 0 rgba(255,255,255,.6),inset 0 0 0 1px rgba(255,255,255,.35),0 10px 24px -8px rgba(11,27,58,.4)}
:root[data-theme="dark"] .nav .navpill{box-shadow:inset 0 1px 0 rgba(255,255,255,.14),inset 0 0 0 1px rgba(255,255,255,.07),0 2px 8px -4px rgba(0,0,0,.5)}
:root[data-theme="dark"] .nav.lens .navpill{box-shadow:inset 0 1px 0 rgba(255,255,255,.22),inset 0 0 0 1px rgba(255,255,255,.14),0 10px 24px -8px rgba(0,0,0,.6)}
.nav.lens button[data-hover]{color:var(--blue-ink)}
.nav.has-pill button{position:relative;z-index:1}
.nav.has-pill button[aria-current="page"]{background:transparent}
.view-ghost{position:absolute;overflow:hidden;pointer-events:none;z-index:2}
#view{transition:transform .34s cubic-bezier(.2,.8,.2,1),filter .34s ease;transform-origin:50% 0}
.phone.panel-on #view{transform:translateX(-16%);filter:brightness(.9)}
.phone.open #view{transform:scale(.96);filter:brightness(.94)}
@media (prefers-reduced-motion:reduce){.nav .navpill,#view{transition:none}.phone.panel-on #view,.phone.open #view{transform:none}}
.real-phone .push{top:calc(8px + env(safe-area-inset-top))}
.push{position:absolute;left:10px;right:10px;top:52px;z-index:20;background:var(--card);border:1px solid var(--line);border-radius:22px;padding:12px 14px;display:grid;grid-template-columns:38px 1fr;gap:11px;box-shadow:0 18px 40px -14px rgba(11,27,58,.5);transform:translateY(-140%);transition:transform .45s cubic-bezier(.2,.9,.2,1);text-align:left;color:var(--ink)}
.push.on{transform:none}
.push .lg{width:38px;height:38px;border-radius:10px;background:#1F4FD8;display:grid;place-items:center;position:relative}
.push .lg svg{stroke:#fff;stroke-width:6;width:24px;height:24px;fill:none}
.push .lg::after{content:"";position:absolute;right:-3px;top:-3px;width:11px;height:11px;border-radius:50%;background:var(--now);border:2px solid var(--card)}
.push .a{display:flex;justify-content:space-between;font-size:12px;color:var(--ink-3);font-weight:500}
.push .n{font-weight:700;font-size:14.5px;margin-top:1px}
.push .d{font-size:13.5px;color:var(--ink-2);line-height:1.35;margin-top:1px}
.offline.bad{background:var(--bad-soft);color:var(--bad)}
.now .flag{display:flex;align-items:center;gap:6px;font-size:12.5px;font-weight:700;color:var(--warn);margin-top:10px}
.now.changed{border-color:var(--warn)!important}
.flash{animation:flashL 1.6s ease-out}
@keyframes flashL{0%{box-shadow:0 0 0 0 rgba(255,185,56,.9)}40%{box-shadow:0 0 0 10px rgba(255,185,56,.35)}100%{box-shadow:0 0 0 0 rgba(255,185,56,0)}}
.ex-empty{color:var(--ink-3);font-size:14px;padding:6px 2px}
</style>"""),
]
LIVE = ROOT / "backend" / "web" / "live.js"


def build():
    html = SRC.read_text(encoding="utf-8")
    # live.js вставляется в страницу, а не подключается файлом: так он выполняется сразу
    # после скрипта прототипа, и выдуманные данные прототипа не успевают показаться.
    live = LIVE.read_text(encoding="utf-8")
    assert "</script" not in live, "live.js не должен содержать </script"
    for old, new in REPLACE + [("</body>", f"<script>\n{live}</script>\n</body>")]:
        n = html.count(old)
        if n != 1:
            raise SystemExit(f"В {SRC.name} строка встречается {n} раз(а), ожидалась 1: {old[:70]}")
        html = html.replace(old, new)
    OUT.write_text(html, encoding="utf-8", newline="\n")
    print(f"{OUT.relative_to(ROOT)}: {len(html) // 1024} КБ")


if __name__ == "__main__":
    build()
