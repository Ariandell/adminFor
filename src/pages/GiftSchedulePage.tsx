import { useEffect, useState, useEffectEvent } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import {
  Trophy,
  CalendarClock,
  CalendarDays,
  Clock3,
  Gift as GiftIcon,
  Pencil,
  Plus,
  Send,
  Users,
  X,
} from 'lucide-react';
import { supabase } from '../supabaseClient';
import { useToast } from '../components/Toast';
import Button from '../components/ui/Button';
import Card from '../components/ui/Card';
import PageHeader from '../components/ui/PageHeader';
import RankingPrizesPage from './RankingPrizesPage';
import WeeklyGiftsPage from './WeeklyGiftsPage';
import { details, type Reward, type Badge } from '../lib/rewards';
import {
  canSend,
  makeDraft,
  kyivTime,
  planArgs,
  describe,
  giftLabel,
  dateLabel,
  tomorrowInKyiv,
  type Gift,
  type Draft,
} from '../lib/giftSchedule';

const field =
  'mt-2 block w-full min-w-0 rounded-xl border border-lavender-200 bg-white px-3 py-3 text-sm font-normal focus:border-lavender-500';
const errorText: Record<string, string> = {
  past_gift: 'Оберіть майбутню дату й час за Києвом.',
  invalid_kyiv_time: 'Ця година пропускається або повторюється під час зміни часу. Оберіть іншу.',
  schedule_changed: 'Розклад уже змінився або настав час видачі. Оновіть сторінку.',
  reward_unavailable: 'Нагороду змінили або вимкнули. Оновіть сторінку та перевірте вибір.',
};

export default function GiftSchedulePage() {
  const [params] = useSearchParams();
  const selected = params.get('cycle') ?? '';
  const reward = params.get('reward');
  const suffix = reward ? 'reward=' + encodeURIComponent(reward) : '';
  return (
    <>
      <nav
        aria-label="Тип подарунка"
        className="mb-6 flex flex-wrap gap-1 rounded-2xl bg-white p-1 text-sm font-bold shadow-cozy sm:w-fit"
      >
        {(
          [
            ['', 'На дату й час', CalendarClock],
            ['1', 'За серію входів', CalendarDays],
            ['ranking', 'За рейтинг', Trophy],
          ] as const
        ).map(([mode, label, Icon]) => (
          <Link
            key={label}
            to={'/weekly-gifts?' + [mode ? 'cycle=' + mode : '', mode === 'ranking' ? '' : suffix].filter(Boolean).join('&')}
            aria-current={selected === mode ? 'page' : undefined}
            className={
              'flex items-center gap-2 rounded-xl px-4 py-2.5 ' +
              (selected === mode ? 'bg-lavender-100 text-lavender-700' : 'text-ink-600 hover:bg-paper-100')
            }
          >
            <Icon size={17} />
            {label}
          </Link>
        ))}
      </nav>
      {selected === 'ranking' ? <RankingPrizesPage /> : selected === '1' ? <WeeklyGiftsPage /> : <ScheduledGifts />}
    </>
  );
}

function ScheduledGifts() {
  const { showToast } = useToast();
  const [params, setParams] = useSearchParams();
  const [rows, setRows] = useState<Gift[]>([]);
  const [badges, setBadges] = useState<Badge[]>([]);
  const [items, setItems] = useState<Reward[]>([]);
  const [draft, setDraft] = useState<Draft>();
  const [status, setStatus] = useState<'loading' | 'error' | 'ready'>('loading');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [cancel, setCancel] = useState('');
  const [now, setNow] = useState(() => new Date());
  async function load() {
    const [schedule, catalog, library] = await Promise.all([
      supabase.from('scheduled_gifts').select('*').is('ranking_week', null).order('deliver_at', { ascending: false }),
      supabase.from('achievements').select('id,title,is_active').order('title'),
      supabase.from('reward_library').select('*').eq('archived', false).order('title'),
    ]);
    if (schedule.error || catalog.error || library.error) {
      setStatus('error');
      return;
    }
    setRows(schedule.data);
    setBadges(catalog.data);
    const options = library.data.filter((r: Reward) => canSend(r, catalog.data));
    setItems(options);
    const requested = params.get('reward');
    if (requested) {
      const item = options.find((r: Reward) => r.id === requested);
      if (item) setDraft(makeDraft(undefined, item));
      else showToast('Шаблон недоступний', 'error');
      setParams({}, { replace: true });
    }
    setStatus('ready');
  }
  const initial = useEffectEvent(load);
  useEffect(() => {
    void initial();
    const timer = setInterval(() => setNow(new Date()), 15000);
    return () => clearInterval(timer);
  }, []);
  const pending = rows.filter((r) => !r.delivered_at && !r.cancelled_at).reverse();
  const past = rows.filter((r) => r.delivered_at || r.cancelled_at);
  const due = pending.some((r) => !r.failure && Date.parse(r.deliver_at) <= now.getTime());
  const refresh = useEffectEvent(async () => {
    if (document.hidden || busy || draft) return;
    const { data } = await supabase
      .from('scheduled_gifts')
      .select('*')
      .is('ranking_week', null)
      .order('deliver_at', { ascending: false });
    if (data) setRows(data);
  });
  useEffect(() => {
    if (due) void refresh();
  }, [due, now]);
  function open(row?: Gift) {
    setDraft(makeDraft(row));
    setCancel('');
    setError('');
    window.scrollTo({ top: 0, behavior: 'smooth' });
  }
  function update(values: Partial<Draft>) {
    setError('');
    setDraft((d) => d && { ...d, ...values });
  }
  async function submit(remove?: Gift) {
    if (busy || (!draft && !remove)) return;
    if (!remove && !draft?.title.trim()) {
      setError('Введіть заголовок листа.');
      return;
    }
    setBusy(true);
    setError('');
    try {
      const { error: failed } = remove
        ? await supabase.rpc('cancel_gift', { p_id: remove.id, p_revision: remove.revision })
        : await supabase.rpc('plan_gift', planArgs(draft!, items));
      if (failed) {
        setError(
          errorText[failed.message] ??
            (failed.code === '23505'
              ? 'Цей подарунок уже збережено. Оновіть сторінку.'
              : 'Не вдалося зберегти зміни. Перевірте розклад і з’єднання.'),
        );
        return;
      }
      setDraft(undefined);
      setCancel('');
      setNow(new Date());
      showToast(remove ? 'Видачу скасовано' : 'Розклад збережено', 'success');
      await load();
    } catch {
      setError('Не вдалося перевірити результат. Оновіть розклад перед повторною спробою.');
    } finally {
      setBusy(false);
    }
  }
  const today = kyivTime(now).day;
  return (
    <>
      <PageHeader
        title="Разові подарунки"
        description="Усім підтвердженим користувачам, незалежно від серії входів."
        actions={
          !draft && (
            <Button onClick={() => open()} disabled={busy || status !== 'ready'}>
              <Plus size={18} />
              Запланувати
            </Button>
          )
        }
      />
      {status === 'loading' && <p>Завантаження…</p>}
      {status === 'error' && (
        <Card>
          Не вдалося завантажити розклад. <Button onClick={load}>Повторити</Button>
        </Card>
      )}
      {draft && (
        <Card className="mb-7">
          <form
            onSubmit={(e) => {
              e.preventDefault();
              void submit();
            }}
          >
            <fieldset
              disabled={busy}
              className="grid min-w-0 gap-6 lg:grid-cols-[minmax(0,1.4fr)_minmax(240px,1fr)]"
            >
              <div className="grid min-w-0 gap-4 text-sm font-bold">
                <label className="min-w-0">
                  Що даруємо
                  <select
                    required
                    className={field}
                    value={draft.option}
                    onChange={(e) => update({ option: e.target.value })}
                  >
                    {draft.original?.reward_id && (
                      <option value="snapshot">За розкладом · {giftLabel(draft.original, badges)}</option>
                    )}
                    <option value="sparks">Іскри</option>
                    <option value="xp">Досвід (XP)</option>
                    <option value="badge">Значок</option>
                    <optgroup label="З бібліотеки">
                      {items.map((item) => (
                        <option key={item.id} value={item.id}>
                          {item.title} · {details(item, badges)}
                        </option>
                      ))}
                    </optgroup>
                  </select>
                </label>
                {(draft.option === 'xp' || draft.option === 'sparks') && (
                  <label>
                    Кількість {draft.option === 'xp' ? 'XP' : 'іскор'}
                    <input
                      type="number"
                      required
                      min={1}
                      max={draft.option === 'xp' ? 30 : 1000000}
                      step={1}
                      className={field}
                      value={draft.amount}
                      onChange={(e) => update({ amount: e.target.value })}
                    />
                  </label>
                )}
                {draft.option === 'badge' && (
                  <label>
                    Значок із каталогу
                    <select
                      required
                      className={field}
                      value={draft.badge}
                      onChange={(e) => update({ badge: e.target.value })}
                    >
                      <option value="">Оберіть значок</option>
                      {badges
                        .filter((b) => b.is_active)
                        .map((b) => (
                          <option key={b.id} value={b.id}>
                            {b.title}
                          </option>
                        ))}
                    </select>
                  </label>
                )}
                <div className="grid min-w-0 gap-3 sm:grid-cols-2">
                  <label className="min-w-0">
                    Дата
                    <input
                      required
                      type="date"
                      className={field}
                      value={draft.day}
                      min={today}
                      onChange={(e) => update({ day: e.target.value })}
                    />
                  </label>
                  <label className="min-w-0">
                    Час за Києвом
                    <input
                      required
                      type="time"
                      step={60}
                      className={field}
                      value={draft.time}
                      onChange={(e) => update({ time: e.target.value })}
                    />
                  </label>
                </div>
                <div className="flex flex-wrap gap-2">
                  {[
                    ['Сьогодні', today],
                    ['Завтра', tomorrowInKyiv(now)],
                  ].map(([text, day]) => (
                    <button
                      key={day}
                      type="button"
                      onClick={() => update({ day })}
                      className={
                        'rounded-full px-3 py-1.5 text-xs ' +
                        (draft.day === day
                          ? 'bg-lavender-100 text-lavender-700'
                          : 'bg-paper-100 text-ink-600')
                      }
                    >
                      {text}
                    </button>
                  ))}
                </div>
                <label>
                  Заголовок листа
                  <input
                    className={field}
                    required
                    maxLength={100}
                    value={draft.title}
                    onChange={(e) => update({ title: e.target.value })}
                  />
                </label>
                <label>
                  Побажання <span className="font-normal text-ink-600">· необов’язково</span>
                  <textarea
                    rows={2}
                    maxLength={600}
                    className={field}
                    value={draft.message}
                    onChange={(e) => update({ message: e.target.value })}
                    placeholder="Дякуємо, що навчаєшся з нами!"
                  />
                </label>
              </div>
              <div className="min-w-0">
                <div className="rounded-2xl bg-lavender-50 p-5">
                  <div className="mb-4 flex items-center gap-2 text-sm font-bold text-lavender-700">
                    <GiftIcon size={18} />
                    Лист у застосунку
                  </div>
                  <div className="break-words rounded-xl bg-white p-4">
                    <h2 className="font-extrabold">{draft.title}</h2>
                    {draft.message && <p className="mt-2 whitespace-pre-line text-sm">{draft.message}</p>}
                    <p className="mt-3 text-sm font-bold">
                      Твій подарунок — {describe(draft, items, badges)}.
                    </p>
                  </div>
                  <p className="mt-5 flex items-center gap-2 text-sm">
                    <Clock3 size={16} />
                    {draft.day && draft.time
                      ? draft.day.split('-').reverse().join('.') + ' · ' + draft.time + ' за Києвом'
                      : 'Оберіть дату й час'}
                  </p>
                  <p className="mt-2 flex items-center gap-2 text-sm">
                    <Users size={16} />
                    Усі підтверджені акаунти
                  </p>
                </div>
                <p className="mt-4 text-sm leading-relaxed text-ink-600">
                  {planArgs(draft, items).p_kind === 'sparks'
                    ? 'У вказаний час учні отримають лист у застосунку. Іскри нарахуються після натискання «Забрати». Потрібна Anglica №161 або новіша.'
                    : 'Подарунок нарахується автоматично, навіть якщо учень офлайн. Власники такого ж значка або набору повторно його не отримають.'}
                </p>
              </div>
            </fieldset>
            {error && (
              <p role="alert" className="mt-4 text-sm text-red-700">
                {error}
              </p>
            )}
            <div className="mt-5 flex flex-wrap gap-2">
              <Button type="submit" disabled={busy}>
                <CalendarClock size={17} />
                {draft.revision ? 'Зберегти зміни' : 'Запланувати'}
              </Button>
              <Button
                type="button"
                variant="ghost"
                disabled={busy}
                onClick={() => {
                  setDraft(undefined);
                  setError('');
                }}
              >
                Закрити
              </Button>
            </div>
          </form>
        </Card>
      )}
      {status === 'ready' && (
        <>
          {(!draft || pending.length > 0) && (
            <h2 className="mb-3 text-lg font-extrabold">Найближчі подарунки</h2>
          )}
          {error && !draft && (
            <p role="alert" className="mb-3 text-red-700">
              {error}
            </p>
          )}
          {!pending.length && !draft && (
            <Card className="py-10 text-center">
              <GiftIcon size={28} className="mx-auto mb-2 text-lavender-600" />
              Ще немає запланованих подарунків
            </Card>
          )}
          {pending.map((r) => {
            const locked = !r.failure && Date.parse(r.deliver_at) <= now.getTime();
            return (
              <Card className="mb-3" key={r.id}>
                <div className="flex flex-wrap items-center justify-between gap-3">
                  <div className="min-w-0 break-words">
                    <p className="text-sm text-ink-600">{dateLabel.format(new Date(r.deliver_at))} · Київ</p>
                    <h3 className="mt-1 font-extrabold">
                      {r.title} · {giftLabel(r, badges)}
                    </h3>
                    {r.failure && (
                      <p className="text-sm text-red-700">
                        {r.failure === 'inactive_badge'
                          ? 'Значок вимкнено. Оберіть інший.'
                          : 'Не нараховано. Заплануйте видачу повторно.'}
                      </p>
                    )}
                  </div>
                  {locked ? (
                    <span>В очікуванні видачі</span>
                  ) : cancel === r.id ? (
                    <div className="flex flex-wrap items-center gap-2">
                      <Button size="sm" variant="danger" disabled={busy} onClick={() => submit(r)}>
                        Підтвердити скасування
                      </Button>
                      <Button size="sm" variant="ghost" disabled={busy} onClick={() => setCancel('')}>
                        Назад
                      </Button>
                    </div>
                  ) : (
                    <div className="flex flex-wrap gap-2">
                      <Button
                        size="sm"
                        variant="secondary"
                        disabled={busy || !!draft}
                        onClick={() => open(r)}
                      >
                        <Pencil size={15} />
                        Змінити
                      </Button>
                      <Button
                        size="sm"
                        variant="ghost"
                        disabled={busy || !!draft}
                        onClick={() => {
                          setError('');
                          setCancel(r.id);
                        }}
                      >
                        <X size={16} />
                        Скасувати
                      </Button>
                    </div>
                  )}
                </div>
              </Card>
            );
          })}
          {past.length > 0 && (
            <details className="mt-6">
              <summary className="cursor-pointer font-bold">Історія · {past.length}</summary>
              {past.map((r) => (
                <div
                  key={r.id}
                  className="mt-3 flex flex-wrap items-center justify-between gap-2 rounded-xl bg-white p-4 text-sm"
                >
                  <div className="min-w-0 break-words">
                    {r.title} · {giftLabel(r, badges)}
                    <p className="text-ink-600">{dateLabel.format(new Date(r.deliver_at))} · Київ</p>
                  </div>
                  <span className="flex items-center gap-2 font-bold">
                    {r.cancelled_at ? (
                      'Скасовано'
                    ) : (
                      <>
                        <Send size={15} />
                        {r.requires_claim ? 'Надіслано листів' : 'Отримали'} {r.recipient_count}
                      </>
                    )}
                  </span>
                </div>
              ))}
            </details>
          )}
        </>
      )}
    </>
  );
}
