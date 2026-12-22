import { useEffect, useEffectEvent, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { details, giftPayload, usable, type Badge, type Reward } from '../lib/rewards';
import { CalendarDays, Gift, Pencil, Plus } from 'lucide-react';
import { supabase } from '../supabaseClient';
import { useToast } from '../components/Toast';
import PageHeader from '../components/ui/PageHeader';
import Button from '../components/ui/Button';
import Card from '../components/ui/Card';

type GiftRow = {
  week_start: string;
  xp: number;
  badge_id: string | null;
  sparks: number;
  revision: number;
  reward_id: string | null;
  reward_revision: number | null;
};
const field = 'mt-2 w-full rounded-xl border border-lavender-200 bg-white px-4 py-3 text-sm';

function nextKyivMonday() {
  const parts = new Intl.DateTimeFormat('en', {
    timeZone: 'Europe/Kyiv',
    year: 'numeric',
    month: 'numeric',
    day: 'numeric',
  }).formatToParts(new Date());
  const part = (type: string) => Number(parts.find((p) => p.type === type)?.value);
  const date = new Date(Date.UTC(part('year'), part('month') - 1, part('day')));
  date.setUTCDate(date.getUTCDate() + ((8 - date.getUTCDay()) % 7 || 7));
  return date.toISOString().slice(0, 10);
}

function formatWeek(day: string) {
  const start = new Date(day + 'T00:00:00Z');
  const end = new Date(start);
  end.setUTCDate(end.getUTCDate() + 6);
  return new Intl.DateTimeFormat('uk-UA', { timeZone: 'UTC', dateStyle: 'medium' }).formatRange(start, end);
}

export default function WeeklyGiftsPage() {
  const { showToast } = useToast();
  const [rows, setRows] = useState<GiftRow[]>([]);
  const [badges, setBadges] = useState<Badge[]>([]);
  const [params, setParams] = useSearchParams();
  const [items, setItems] = useState<Reward[]>([]);
  const [draft, setDraft] = useState<{
    week: string;
    xp: string;
    badge: string;
    editing: boolean;
    reward: string;
    revision?: number;
  }>();
  const chosen = items.find((r) => r.id === draft?.reward);
  const [state, setState] = useState<'loading' | 'ready' | 'error'>('loading');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const next = nextKyivMonday();

  async function load() {
    const [schedule, catalog, rewards] = await Promise.all([
      supabase
        .from('login_weekly_gifts')
        .select('week_start,xp,badge_id,sparks,revision,reward_id,reward_revision')
        .order('week_start'),
      supabase.from('achievements').select('id,title,is_active').order('title'),
      supabase.from('reward_library').select('*').eq('archived', false).order('title'),
    ]);
    if (schedule.error || catalog.error || rewards.error) {
      setState('error');
      return;
    }
    setRows(schedule.data);
    setBadges(catalog.data);
    const options = rewards.data.filter((r) => usable(r, catalog.data));
    setItems(options);
    const requested = params.get('reward');
    if (requested) {
      const item = options.find((r) => r.id === requested);
      if (item) setDraft({ week: next, xp: '14', badge: '', editing: false, reward: item.id });
      else showToast('Шаблон уже недоступний');
      setParams({cycle:'1'}, { replace: true });
    }
    setState('ready');
  }

  const initialLoad = useEffectEvent(load);
  useEffect(() => {
    void initialLoad();
  }, []);

  function edit(row?: GiftRow) {
    setError('');
    const item = items.find((r) => r.id === row?.reward_id && r.revision === row?.reward_revision);
    setDraft(
      row
        ? {
            week: row.week_start,
            xp: String(row.xp),
            badge: row.badge_id ?? '',
            editing: true,
            reward: item?.id ?? (row.sparks ? 'unavailable' : ''),
            revision: row.revision,
          }
        : { week: next, xp: '14', badge: '', editing: false, reward: '' },
    );
  }

  async function save() {
    if (!draft || busy) return;
    const monday = new Date(draft.week + 'T00:00:00Z').getUTCDay() === 1;
    if (!monday || draft.week < next) {
      setError('Оберіть понеділок майбутнього тижня.');
      return;
    }
    if (chosen?.kind !== 'xp' && (!/^\d+$/.test(draft.xp) || Number(draft.xp) < 1 || Number(draft.xp) > 30)) {
      setError('Вкажіть від 1 до 30 XP.');
      return;
    }
    if (draft.reward && !chosen) {
      setError('Виберіть актуальний шаблон або власну нагороду.');
      return;
    }
    const payload = giftPayload(draft.week, Number(draft.xp), draft.badge, chosen);
    setBusy(true);
    setError('');
    try {
      const query = draft.editing
        ? supabase
            .from('login_weekly_gifts')
            .update(payload)
            .eq('week_start', draft.week)
            .eq('revision', draft.revision)
        : supabase.from('login_weekly_gifts').insert(payload);
      const { error: failed } = await query.select('week_start').single();
      if (failed) {
        setError(
          failed.code === '23505'
            ? 'На цей тиждень уже є подарунок. Відкрийте його для редагування.'
            : 'Розклад або нагорода змінилися. Оновіть сторінку та перевірте вибір.',
        );
        return;
      }
      setDraft(undefined);
      showToast('Подарунок заплановано');
      await load();
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <PageHeader
        title="За серію входів"
        description="Плануйте винагороди за сьомий день серії входів."
        actions={
          <Button onClick={() => edit()} disabled={busy || !!draft || state !== 'ready'}>
            <Plus size={18} />
            Запланувати
          </Button>
        }
      />
      {state === 'loading' && <p className="py-12 text-center">Завантаження…</p>}
      {state === 'error' && (
        <Card>
          <p>Не вдалося завантажити подарунки.</p>
          <Button onClick={load}>Повторити</Button>
        </Card>
      )}
      {draft && (
        <Card className="mb-6">
          <form
            onSubmit={(event) => {
              event.preventDefault();
              void save();
            }}
            className="grid gap-4 sm:grid-cols-2"
          >
            <label className="text-sm font-bold sm:col-span-2">
              Нагорода з бібліотеки
              <select
                className={field}
                value={draft.reward}
                disabled={busy}
                onChange={(e) => setDraft({ ...draft, reward: e.target.value, badge: '' })}
              >
                <option value="">Власна нагорода</option>
                {draft.reward === 'unavailable' && (
                  <option disabled value="unavailable">
                    Шаблон змінено · оберіть новий
                  </option>
                )}
                {items.map((r) => (
                  <option value={r.id} key={r.id}>
                    {r.title} · {details(r, badges)}
                  </option>
                ))}
              </select>
            </label>
            <label className="text-sm font-bold">
              Тиждень від понеділка
              <input
                type="date"
                className={field}
                required
                min={next}
                disabled={draft.editing || busy}
                value={draft.week}
                onChange={(e) => setDraft({ ...draft, week: e.target.value })}
              />
            </label>
            <label className="text-sm font-bold">
              XP за сьомий день
              <input
                type="number"
                className={field}
                min="1"
                max="30"
                required
                disabled={busy || chosen?.kind === 'xp'}
                value={chosen?.kind === 'xp' ? String(chosen.amount) : draft.xp}
                onChange={(e) => setDraft({ ...draft, xp: e.target.value })}
              />
            </label>
            {!draft.reward && (
              <label className="text-sm font-bold sm:col-span-2">
                Значок із каталогу
                <select
                  className={field}
                  value={draft.badge}
                  onChange={(e) => setDraft({ ...draft, badge: e.target.value })}
                >
                  <option value="">Лише XP</option>
                  {badges
                    .filter((badge) => badge.is_active || badge.id === draft.badge)
                    .map((badge) => (
                      <option key={badge.id} value={badge.id} disabled={!badge.is_active}>
                        {badge.title}
                        {!badge.is_active ? ' · вимкнено' : ''}
                      </option>
                    ))}
                </select>
              </label>
            )}
            {chosen && (
              <p className="sm:col-span-2 font-bold text-lavender-600">
                На сьомий день · {chosen.kind !== 'xp' && '+' + draft.xp + ' XP · '}
                {details(chosen, badges)}
              </p>
            )}
            <p className="text-xs text-ink-600 sm:col-span-2">
              Розклад фіксується в понеділок за Києвом. Подарунок визначається за тижнем, у який випав сьомий
              день серії.
            </p>
            {error && (
              <p role="alert" className="text-sm text-red-700 sm:col-span-2">
                {error}
              </p>
            )}
            <div className="flex gap-3 sm:col-span-2">
              <Button type="submit" disabled={busy}>
                Зберегти
              </Button>
              <Button type="button" variant="ghost" disabled={busy} onClick={() => setDraft(undefined)}>
                Скасувати
              </Button>
            </div>
          </form>
        </Card>
      )}
      {state === 'ready' && (
        <>
          {rows.length === 0 ? (
            <Card className="py-10 text-center">
              <Gift className="mx-auto mb-3 text-lavender-500" size={28} />
              <p>Поки діє стандартний подарунок +14 XP.</p>
            </Card>
          ) : (
            <div className="grid gap-4 md:grid-cols-2">
              {rows.map((row) => (
                <Card key={row.week_start}>
                  <div className="flex items-start justify-between gap-3">
                    <div>
                      <div className="mb-2 flex items-center gap-2 text-sm text-ink-600">
                        <CalendarDays size={16} />
                        {formatWeek(row.week_start)}
                      </div>
                      <h2 className="text-lg font-bold">
                        +{row.xp} XP{row.sparks > 0 && ' · +' + row.sparks + ' ✦'}
                      </h2>
                      {row.badge_id && (
                        <p className="mt-1 text-sm">
                          {badges.find((badge) => badge.id === row.badge_id)?.title ?? 'Значок'}
                        </p>
                      )}
                    </div>
                    {row.week_start >= next ? (
                      <Button variant="ghost" disabled={busy || !!draft} size="sm" onClick={() => edit(row)}>
                        <Pencil size={16} />
                        Змінити
                      </Button>
                    ) : (
                      <span className="text-xs text-ink-600">Зафіксовано</span>
                    )}
                  </div>
                </Card>
              ))}
            </div>
          )}
          <p className="mt-5 text-xs text-ink-600">
            Без запланованого подарунка діє +14 XP. Іскри ✦ нараховуються окремо від рейтингу.
          </p>
        </>
      )}
    </>
  );
}
