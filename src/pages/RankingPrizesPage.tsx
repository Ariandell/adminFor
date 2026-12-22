import { useEffect, useState } from 'react';
import { CalendarDays, Copy, Flame } from 'lucide-react';
import { supabase } from '../supabaseClient';
import Button from '../components/ui/Button';
import Card from '../components/ui/Card';
import PageHeader from '../components/ui/PageHeader';
import { useToast } from '../components/Toast';

type Week = { week_start: string; amounts: number[]; revision: number; letters: number | null };
type Schedule = { monday: string; weeks: Week[] };
const labels = ['1 місце', '2 місце', '3 місце', 'Місця 4–10'];
const shortDate = new Intl.DateTimeFormat('uk-UA', {
  day: '2-digit',
  month: '2-digit',
  year: '2-digit',
  timeZone: 'UTC',
});
const day = new Intl.DateTimeFormat('uk-UA', {
  day: 'numeric',
  month: 'short',
  year: 'numeric',
  timeZone: 'UTC',
});
function offset(iso: string, days: number) {
  const date = new Date(iso + 'T00:00:00Z');
  date.setUTCDate(date.getUTCDate() + days);
  return date.toISOString().slice(0, 10);
}
function period(iso: string) {
  return day.formatRange(new Date(iso), new Date(offset(iso, 6)));
}
const fields = (w?: Week) => w?.amounts.map(String) ?? ['0', '0', '0', '0'];

export default function RankingPrizesPage() {
  const { showToast } = useToast();
  const [schedule, setSchedule] = useState<Schedule>();
  const [week, setWeek] = useState('');
  const [values, setValues] = useState<string[]>([]);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  function select(s: Schedule, key: string) {
    setWeek(key);
    setValues(fields(s.weeks.find((w) => w.week_start === key)));
    setError('');
  }
  async function load(key?: string) {
    setBusy(true);
    try {
      const { data, error } = await supabase.rpc('ranking_prize_admin');
      if (error || !data) throw error;
      setSchedule(data);
      select(data, key && key >= data.monday ? key : data.monday);
    } catch {
      setError('Не вдалося завантажити призи тижня.');
    } finally {
      setBusy(false);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  if (!schedule)
    return error ? (
      <Card>
        {error}{' '}
        <Button disabled={busy} onClick={() => void load()}>
          Повторити
        </Button>
      </Card>
    ) : (
      <p>Завантаження…</p>
    );
  const current = schedule.weeks.find((w) => w.week_start === week);
  const previous = schedule.weeks.find((w) => w.week_start === offset(week, -7));
  const changed = fields(current).some((v, i) => v !== values[i]);
  const valid = values.every((v) => /^\d+$/.test(v) && Number(v) <= 1000000);
  const amounts = values.map(Number);
  const total = amounts[0] + amounts[1] + amounts[2] + 7 * amounts[3];
  const next = offset(schedule.monday, 7);
  async function save() {
    if (busy || !valid || !changed) return;
    setBusy(true);
    setError('');
    try {
      const { data, error } = await supabase.rpc('save_ranking_prizes', {
        p_week: week,
        p_amounts: amounts,
        p_revision: current?.revision ?? 0,
      });
      if (error || !data) {
        setError(
          error?.message === 'schedule_changed'
            ? 'Інший адміністратор уже змінив суми. Оновіть дані перед редагуванням.'
            : error?.message === 'week_closed'
              ? 'Тиждень завершився. Оновіть розклад.'
              : 'Не вдалося зберегти суми. Перевірте розклад.',
        );
        return;
      }
      setSchedule(data);
      select(data, week);
      showToast('Призи тижня збережено', 'success');
    } catch {
      setError('Перевірте з’єднання та оновіть розклад.');
    } finally {
      setBusy(false);
    }
  }
  function choose(key: string) {
    if (key === week || !schedule || !key) return;
    if (changed && !window.confirm('Перейти до іншого тижня без збереження змін?')) return;
    select(schedule, key);
  }
  return (
    <>
      <PageHeader
        title="Призи рейтингу"
        description="Іскри за підсумками тижня. Тиждень триває з понеділка до неділі за Києвом."
      />
      <div className="grid items-start gap-5 xl:grid-cols-[minmax(0,1.6fr)_minmax(280px,1fr)]">
        <Card>
          <form
            onSubmit={(e) => {
              e.preventDefault();
              void save();
            }}
          >
            <fieldset disabled={busy}>
              <label className="mb-5 block text-sm font-bold">
                <span className="flex items-center gap-2">
                  <CalendarDays size={17} />
                  {week === schedule.monday
                    ? 'Цей тиждень'
                    : week === next
                      ? 'Наступний тиждень'
                      : 'Рейтинговий тиждень'}
                </span>
                <select
                  className="mt-2 w-full rounded-xl border border-lavender-200 bg-white p-3"
                  value={week}
                  onChange={(e) => choose(e.target.value)}
                >
                  {Array.from({ length: 53 }, (_, i) => offset(schedule.monday, 7 * i)).map((w) => (
                    <option key={w} value={w}>
                      {shortDate.format(new Date(w))} – {shortDate.format(new Date(offset(w, 6)))}
                    </option>
                  ))}
                </select>
              </label>
              <div className="grid grid-cols-2 gap-4 sm:grid-cols-4">
                {labels.map((label, i) => (
                  <label className="min-w-0 text-sm font-bold" key={label}>
                    {label}
                    <span className="mt-2 flex items-center gap-1 rounded-xl border border-lavender-200 px-2 focus-within:border-lavender-500">
                      <Flame size={17} aria-hidden className="shrink-0 text-orange-500" />
                      <input
                        type="text"
                        inputMode="numeric"
                        maxLength={7}
                        required
                        className="min-w-0 w-full py-3 text-lg font-bold outline-none"
                        value={values[i]}
                        onFocus={(e) => e.target.select()}
                        onChange={(e) => {
                          const val = e.target.value;
                          if (/^\d*$/.test(val)) setValues((old) => old.map((s, j) => (i === j ? val : s)));
                        }}
                      />
                    </span>
                  </label>
                ))}
              </div>
              <p className="mt-3 text-sm text-ink-600">
                Кожен учень отримує одну суму за своє місце. Нуль вимикає приз за це місце.
              </p>
              {previous && (
                <Button
                  variant="ghost"
                  type="button"
                  size="sm"
                  className="mt-2"
                  onClick={() => setValues(fields(previous))}
                >
                  <Copy size={15} />
                  Скопіювати суми з попереднього тижня
                </Button>
              )}
              <div className="my-5 rounded-xl bg-lavender-50 p-4">
                <p className="font-extrabold">
                  {!valid
                    ? 'Введіть від 0 до 1 000 000 іскор у кожне поле'
                    : total === 0
                      ? 'Тиждень без призів'
                      : total.toLocaleString('uk-UA') + ' іскор за 10 місць без нічиїх'}
                </p>
                <p className="mt-1 text-sm leading-relaxed">
                  За однакових XP учні ділять місце. Кожен отримує повну суму, тому загальна кількість іскор
                  може зрости.
                </p>
              </div>
              <div className="flex flex-wrap items-center gap-3">
                <Button type="submit" disabled={!changed || !valid || busy}>
                  {week === schedule.monday ? 'Зберегти й опублікувати' : 'Зберегти на тиждень'}
                </Button>
                {changed && (
                  <Button type="button" variant="ghost" onClick={() => select(schedule, week)}>
                    Скасувати
                  </Button>
                )}
              </div>
              <p className="mt-4 text-sm leading-relaxed text-ink-600">
                Змінюйте суми до кінця неділі. У понеділок переможцям надійдуть листи з кнопкою «Забрати». На
                кожен тиждень призи налаштовуються окремо.
              </p>
              {error && (
                <div role="alert" className="mt-4 text-sm text-red-700">
                  {error}{' '}
                  <Button type="button" variant="secondary" size="sm" onClick={() => void load(week)}>
                    Оновити дані
                  </Button>
                </div>
              )}
            </fieldset>
          </form>
        </Card>
        <Card>
          <h2 className="mb-3 font-extrabold">Розклад і підсумки</h2>
          {!schedule.weeks.length && <p className="text-sm text-ink-600">Поки немає збережених тижнів.</p>}
          {schedule.weeks.map((w) => (
            <div key={w.week_start} className="border-t border-lavender-100 py-3">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <span className="text-sm font-bold">{period(w.week_start)}</span>
                {w.week_start >= schedule.monday ? (
                  <Button
                    type="button"
                    variant="ghost"
                    size="sm"
                    disabled={busy || week === w.week_start}
                    onClick={() => choose(w.week_start)}
                  >
                    {week === w.week_start ? 'Обрано' : 'Відкрити'}
                  </Button>
                ) : (
                  <span className="text-xs">
                    {w.letters === null ? 'Підбиваємо підсумки' : 'Надіслано листів · ' + w.letters}
                  </span>
                )}
              </div>
              <p className="text-sm text-ink-600">
                {w.amounts.every((a) => a === 0)
                  ? 'Без призів'
                  : w.amounts.map((a, i) => labels[i] + ' — ' + a).join(' · ')}
              </p>
            </div>
          ))}
        </Card>
      </div>
    </>
  );
}
