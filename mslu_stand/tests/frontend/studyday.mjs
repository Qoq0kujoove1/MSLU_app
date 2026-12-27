// Учебный день для тестов: среда посреди осеннего семестра. Без этого тесты расписания зависят от даты
// запуска — в воскресенье в полосе Пн–Сб нет выбранного дня, в каникулы нет пар.
const post = (base, body) => fetch(base + '/stand/clock', {
  method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
});

export async function setStudyDay(base) {
  const r = await post(base, { date: '2026-10-14', time: '10:00' });
  if (!r.ok) throw new Error(`часы стенда не переведены: ${r.status}`);
}

export const realTime = (base) => post(base, { real: true });
