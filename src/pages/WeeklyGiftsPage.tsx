import { useEffect, useState } from 'react';
import { CalendarDays, Gift, Pencil, Plus } from 'lucide-react';
import { supabase } from '../supabaseClient';
import { useToast } from '../components/Toast';
import PageHeader from '../components/ui/PageHeader';
import Button from '../components/ui/Button';
import Card from '../components/ui/Card';

type GiftRow = { week_start: string; xp: number; badge_id: string | null };
type Badge = { id: string; title: string; is_active: boolean };
const field = 'mt-2 w-full rounded-xl border border-lavender-200 bg-white px-4 py-3 text-sm';

function nextKyivMonday() {
  const parts = new Intl.DateTimeFormat('en', {
    timeZone: 'Europe/Kyiv', year: 'numeric', month: 'numeric', day: 'numeric',
  }).formatToParts(new Date());
  const part = (type: string) => Number(parts.find(p => p.type === type)?.value);
  const date = new Date(Date.UTC(part('year'), part('month') - 1, part('day')));
  date.setUTCDate(date.getUTCDate() + ((8 - date.getUTCDay()) % 7 || 7));
  return date.toISOString().slice(0, 10);
}

function formatWeek(day: string) {
  const start = new Date(day + 'T00:00:00Z');
  const end = new Date(start);
  end.setUTCDate(end.getUTCDate() + 6);
  return new Intl.DateTimeFormat('uk-UA', {timeZone: 'UTC', dateStyle: 'medium'}).formatRange(start, end);
}

export default function WeeklyGiftsPage() {
  const { showToast } = useToast();
  const [rows, setRows] = useState<GiftRow[]>([]);
  const [badges, setBadges] = useState<Badge[]>([]);
  const [draft, setDraft] = useState<{week: string; xp: string; badge: string; editing: boolean}>();
  const [state, setState] = useState<'loading' | 'ready' | 'error'>('loading');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const next = nextKyivMonday();

  async function load() {
    const [schedule, catalog] = await Promise.all([
      supabase.from('login_weekly_gifts').select('week_start,xp,badge_id').order('week_start'),
      supabase.from('achievements').select('id,title,is_active').order('title'),
    ]);
    if (schedule.error || catalog.error) { setState('error'); return; }
    setRows(schedule.data);
    setBadges(catalog.data);
    setState('ready');
  }

  useEffect(() => { void load(); }, []);

  function edit(row?: GiftRow) {
    setError('');
    setDraft(row ? { week: row.week_start, xp: String(row.xp), badge: row.badge_id ?? '', editing: true }
      : { week: next, xp: '14', badge: '', editing: false });
  }

  async function save() {
    if (!draft || busy) return;
    const monday = new Date(draft.week + 'T00:00:00Z').getUTCDay() === 1;
    if (!monday || draft.week < next) {
      setError('Оберіть понеділок майбутнього тижня.'); return;
    }
    if (!/^\d+$/.test(draft.xp) || Number(draft.xp) < 1 || Number(draft.xp) > 30) {
      setError('Вкажіть від 1 до 30 XP.'); return;
    }
    const payload = { week_start: draft.week, xp: Number(draft.xp), badge_id: draft.badge || null };
    setBusy(true); setError('');
    try {
      const query = draft.editing
        ? supabase.from('login_weekly_gifts').update(payload).eq('week_start', draft.week)
        : supabase.from('login_weekly_gifts').insert(payload);
      const { error: failed } = await query.select('week_start').single();
      if (failed) {
        setError(failed.code === '23505' ? 'На цей тиждень уже є подарунок. Відкрийте його для редагування.' : 'Не вдалося зберегти. Перевірте дату й доступність значка.');
        return;
      }
      setDraft(undefined);
      showToast('Подарунок заплановано');
      await load();
    } finally { setBusy(false); }
  }

  return <>
    <PageHeader title="Подарунки тижня" description="Плануйте винагороди за сьомий день серії входів."
      actions={<Button onClick={() => edit()} disabled={busy || state !== 'ready'}><Plus size={18} />Запланувати</Button>} />
    {state === 'loading' && <p className="py-12 text-center">Завантаження…</p>}
    {state === 'error' && <Card><p>Не вдалося завантажити подарунки.</p><Button onClick={load}>Повторити</Button></Card>}
    {draft && <Card className="mb-6">
      <form onSubmit={event => { event.preventDefault(); void save(); }} className="grid gap-4 sm:grid-cols-2">
        <label className="text-sm font-bold">Тиждень від понеділка
          <input type="date" className={field} required min={next} disabled={draft.editing || busy} value={draft.week}
            onChange={e => setDraft({ ...draft, week: e.target.value })} />
        </label>
        <label className="text-sm font-bold">XP за сьомий день
          <input type="number" className={field} min="1" max="30" required value={draft.xp}
            onChange={e => setDraft({ ...draft, xp: e.target.value })} />
        </label>
        <label className="text-sm font-bold sm:col-span-2">Значок із каталогу
          <select className={field} value={draft.badge} onChange={e => setDraft({ ...draft, badge: e.target.value })}>
            <option value="">Лише XP</option>
            {badges.filter(badge => badge.is_active || badge.id === draft.badge).map(badge =>
              <option key={badge.id} value={badge.id} disabled={!badge.is_active}>{badge.title}{!badge.is_active ? ' · вимкнено' : ''}</option>)}
          </select>
        </label>
        <p className="text-xs text-ink-600 sm:col-span-2">Розклад фіксується в понеділок за Києвом. Подарунок визначається за тижнем, у який випав сьомий день серії.</p>
        {error && <p role="alert" className="text-sm text-red-700 sm:col-span-2">{error}</p>}
        <div className="flex gap-3 sm:col-span-2"><Button type="submit" disabled={busy}>Зберегти</Button><Button type="button" variant="ghost" disabled={busy} onClick={() => setDraft(undefined)}>Скасувати</Button></div>
      </form>
    </Card>}
    {state === 'ready' && <>
      {rows.length === 0 ? <Card className="py-10 text-center"><Gift className="mx-auto mb-3 text-lavender-500" size={28} /><p>Поки діє стандартний подарунок +14 XP.</p></Card>
        : <div className="grid gap-4 md:grid-cols-2">
          {rows.map(row => <Card key={row.week_start}>
            <div className="flex items-start justify-between gap-3">
              <div><div className="mb-2 flex items-center gap-2 text-sm text-ink-600"><CalendarDays size={16} />{formatWeek(row.week_start)}</div>
              <h2 className="text-lg font-bold">+{row.xp} XP</h2>
              {row.badge_id && <p className="mt-1 text-sm">{badges.find(badge => badge.id === row.badge_id)?.title ?? 'Значок'}</p>}</div>
              {row.week_start >= next ? <Button variant="ghost" size="sm" onClick={() => edit(row)}><Pencil size={16} />Змінити</Button> : <span className="text-xs text-ink-600">Зафіксовано</span>}
            </div>
          </Card>)}
        </div>}
      <p className="mt-5 text-xs text-ink-600">Фони, рамки, вітрини, ігрова валюта й знижки з’являться тут після підключення їх видачі та використання в додатку.</p>
    </>}
  </>;
}
