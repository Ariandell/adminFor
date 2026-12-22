import { useEffect, useState } from 'react';
import { Link, useLocation } from 'react-router-dom';
import {
  Archive,
  Award,
  CalendarDays,
  Gift,
  Image,
  Plus,
  RotateCcw,
  Search,
  Sparkles,
  Star,
  Ticket,
  Zap,
} from 'lucide-react';
import { supabase } from '../supabaseClient';
import { useToast } from '../components/Toast';
import PageHeader from '../components/ui/PageHeader';
import Button from '../components/ui/Button';
import Card from '../components/ui/Card';
import { canSend } from '../lib/giftSchedule';
import GiftSchedulePage from './GiftSchedulePage';
import { CosmeticsPage } from './ResourcePages';
import {
  artwork,
  details,
  shopFrames,
  kinds,
  limits,
  payload,
  type Badge,
  type Kind,
  type Reward,
} from '../lib/rewards';

const icons = { xp: Zap, sparks: Sparkles, badge: Award, cosmetic: Image, premium: Star, discount: Ticket };
const blank: Reward = {
  id: '',
  title: '',
  kind: 'sparks',
  amount: null,
  badge_id: null,
  asset_key: null,
  revision: 0,
  archived: false,
};
const tabs = [
  ['/rewards', 'Бібліотека'],
  ['/weekly-gifts', 'Розклад'],
  ['/cosmetics', 'Аватари й рамки'],
];
const field = 'mt-2 w-full rounded-xl border border-lavender-200 bg-white px-4 py-3 text-sm font-normal';

export default function RewardsPage() {
  const { pathname: path } = useLocation();
  const pathname = path.replace(/\/$/, '');
  return (
    <>
      <nav aria-label="Нагороди" className="mb-6 flex flex-wrap gap-1 text-sm font-bold">
        {tabs.map(([path, label]) => (
          <Link
            key={path}
            to={path}
            aria-current={pathname === path ? 'page' : undefined}
            className={
              'rounded-full px-4 py-2 ' +
              (pathname === path ? 'bg-lavender-500 text-white' : 'hover:bg-white text-ink-600')
            }
          >
            {label}
          </Link>
        ))}
      </nav>
      {pathname === '/weekly-gifts' ? (
        <GiftSchedulePage />
      ) : pathname === '/cosmetics' ? (
        <CosmeticsPage />
      ) : (
        <Library />
      )}
    </>
  );
}

function Library() {
  const { showToast } = useToast();
  const [items, setItems] = useState<Reward[]>([]);
  const [badges, setBadges] = useState<Badge[]>([]);
  const [draft, setDraft] = useState<Reward>();
  const [query, setQuery] = useState('');
  const [view, setView] = useState('active');
  const [state, setState] = useState('loading');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  async function load() {
    setState('loading');
    const [catalog, achievements] = await Promise.all([
      supabase.from('reward_library').select('*').order('title'),
      supabase.from('achievements').select('id,title,is_active').order('title'),
    ]);
    if (catalog.error || achievements.error) {
      setState('error');
      return;
    }
    setItems(catalog.data);
    setBadges(achievements.data);
    setState('ready');
  }
  useEffect(() => {
    void load();
  }, []);

  async function save(item: Reward, archive = false) {
    if (busy) return;
    const body: Partial<Reward> | null = archive ? { archived: !item.archived } : payload(item);
    if (!body) {
      setError('Перевірте назву та значення нагороди.');
      return;
    }
    setBusy(true);
    setError('');
    try {
      const request = item.id
        ? supabase.from('reward_library').update(body).eq('id', item.id).eq('revision', item.revision)
        : supabase.from('reward_library').insert(body);
      const { error: failed } = await request.select('id').single();
      if (failed) {
        setError(
          failed.code === '23505'
            ? 'Перевірте, чи назва унікальна і чи предмет уже не продається.'
            : failed.code === 'PGRST116'
              ? 'Нагороду вже змінили. Оновіть список і відкрийте її знову.'
              : 'Зберегти не вдалося. Перевірте доступність значка й з’єднання.',
        );
        return;
      }
      setDraft(undefined);
      showToast(
        archive ? (item.archived ? 'Нагороду відновлено' : 'Перенесено в архів') : 'Нагороду збережено',
      );
      await load();
    } finally {
      setBusy(false);
    }
  }
  const visible = items.filter(
    (r) =>
      r.archived === (view === 'archive') &&
      (view === 'archive' || view === 'active' || r.kind === view) &&
      [r.title, kinds[r.kind], details(r, badges)]
        .join(' ')
        .toLowerCase()
        .includes(query.trim().toLowerCase()),
  );
  const ready = state === 'ready';
  const alert = error && (
    <p className="text-sm text-red-700" role="alert">
      {error}
    </p>
  );
  return (
    <>
      <PageHeader
        title="Бібліотека нагород"
        description="Збережіть нагороду для разових подарунків або серії входів."
        actions={
          <Button
            disabled={!ready || busy || !!draft}
            onClick={() => {
              setError('');
              setDraft(blank);
            }}
          >
            <Plus size={18} />
            Створити
          </Button>
        }
      />
      {state === 'error' && (
        <Card>
          Не вдалося відкрити бібліотеку. <Button onClick={load}>Повторити</Button>
        </Card>
      )}
      {state === 'loading' && <p role="status">Завантаження…</p>}
      {draft && (
        <Card className="mb-6">
          <form
            onSubmit={(e) => {
              e.preventDefault();
              void save(draft);
            }}
          >
            <fieldset disabled={busy} className="grid gap-4 sm:grid-cols-2">
              <legend className="mb-4 text-lg font-bold">
                {draft.id ? 'Змінити нагороду' : 'Нова нагорода'}
              </legend>
              <label className="text-sm font-bold sm:col-span-2">
                Назва в бібліотеці
                <input
                  className={field}
                  required
                  maxLength={80}
                  autoFocus
                  placeholder="Наприклад, Бонус за серію"
                  value={draft.title}
                  onChange={(e) => setDraft({ ...draft, title: e.target.value })}
                />
              </label>
              <label className="text-sm font-bold">
                Тип
                <select
                  className={field}
                  value={draft.kind}
                  onChange={(e) =>
                    setDraft({
                      ...draft,
                      kind: e.target.value as Kind,
                      shop_price: null,
                      amount: null,
                      badge_id: null,
                      asset_key: null,
                    })
                  }
                >
                  {Object.entries(kinds).map(([id, label]) => (
                    <option key={id} value={id}>
                      {label}
                    </option>
                  ))}
                </select>
              </label>
              {draft.kind === 'badge' ? (
                <label className="text-sm font-bold">
                  Досягнення
                  <select
                    className={field}
                    required
                    value={draft.badge_id ?? ''}
                    onChange={(e) => setDraft({ ...draft, badge_id: e.target.value })}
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
              ) : draft.kind === 'cosmetic' ? (
                <label className="text-sm font-bold">
                  Предмет
                  <select
                    className={field}
                    required
                    value={draft.asset_key ?? ''}
                    onChange={(e) =>
                      setDraft({
                        ...draft,
                        asset_key: e.target.value as keyof typeof artwork,
                        shop_price: null,
                      })
                    }
                  >
                    <option value="">Оберіть оформлення</option>
                    {Object.entries(artwork).map(([id, label]) => (
                      <option key={id} value={id}>
                        {label}
                      </option>
                    ))}
                  </select>
                </label>
              ) : (
                <label className="text-sm font-bold">
                  {draft.kind === 'discount'
                    ? 'Відсоток знижки'
                    : draft.kind === 'premium'
                      ? 'Кількість днів'
                      : draft.kind === 'xp'
                        ? 'Кількість XP'
                        : 'Кількість Іскор'}
                  <input
                    className={field}
                    type="number"
                    min={1}
                    max={limits[draft.kind]}
                    required
                    value={draft.amount ?? ''}
                    onChange={(e) =>
                      setDraft({ ...draft, amount: e.target.value === '' ? null : Number(e.target.value) })
                    }
                  />
                </label>
              )}
              {draft.kind === 'cosmetic' && draft.asset_key && Object.hasOwn(shopFrames, draft.asset_key) ? (
                <div className="sm:col-span-2 rounded-xl bg-lavender-50 p-4 text-sm">
                  <label className="font-bold flex gap-3 items-center">
                    <input
                      type="checkbox"
                      checked={draft.shop_price != null}
                      onChange={(e) => setDraft({ ...draft, shop_price: e.target.checked ? 0 : null })}
                    />
                    Показувати в магазині
                  </label>
                  {draft.shop_price != null && (
                    <label className="block mt-3">
                      Ціна в Іскрах
                      <input
                        type="number"
                        min={0}
                        max={1000000}
                        required
                        step={1}
                        className={field}
                        value={Number.isNaN(draft.shop_price) ? '' : draft.shop_price}
                        onChange={(e) => setDraft({ ...draft, shop_price: e.target.valueAsNumber })}
                      />
                    </label>
                  )}
                  <p className="mt-2 text-ink-600">
                    Ціна за фон профілю, банер і рамку разом. 0 означає безкоштовно. Якщо приховати набір, він
                    залишиться в інвентарі власників.
                  </p>
                </div>
              ) : (
                <p className="sm:col-span-2 text-sm text-ink-600">
                  {['cosmetic', 'premium', 'discount'].includes(draft.kind)
                    ? 'Лише чернетка. Автоматична видача цього типу ще не підключена.'
                    : 'Зміни шаблону не впливають на вже заплановані подарунки.'}
                </p>
              )}
              {alert}
              <div className="sm:col-span-2 flex gap-2">
                <Button type="submit">Зберегти</Button>
                <Button
                  type="button"
                  variant="ghost"
                  onClick={() => {
                    setDraft(undefined);
                    setError('');
                    void load();
                  }}
                >
                  Скасувати
                </Button>
              </div>
            </fieldset>
          </form>
        </Card>
      )}
      {ready && !draft && (
        <>
          <div className="mb-4 flex flex-wrap gap-3">
            <label className="flex flex-1 items-center gap-2 rounded-xl border border-lavender-100 bg-white px-4 py-3">
              <Search size={17} />
              <input
                type="search"
                aria-label="Пошук нагород"
                placeholder="Знайти нагороду"
                className="w-full min-w-0 text-sm"
                value={query}
                onChange={(e) => setQuery(e.target.value)}
              />
            </label>
            <select
              aria-label="Тип нагороди"
              className="max-w-full rounded-xl border border-lavender-100 bg-white px-4 py-3 text-sm"
              value={view}
              onChange={(e) => setView(e.target.value)}
            >
              <option value="active">Усі типи</option>
              {Object.entries(kinds).map(([id, label]) => (
                <option key={id} value={id}>
                  {label}
                </option>
              ))}
              <option value="archive">Архів</option>
            </select>
          </div>
          {alert}
          <Card className="divide-y divide-lavender-100 !py-1">
            {!visible.length && <p className="py-10 text-center text-ink-600">Тут поки немає нагород.</p>}
            {visible.map((item) => {
              const Icon = icons[item.kind] ?? Gift;
              const live = canSend(item, badges);
              return (
                <div key={item.id} className="flex flex-wrap items-center gap-3 py-4">
                  <div className="flex h-11 w-11 items-center justify-center rounded-2xl bg-lavender-50 text-lavender-600">
                    <Icon size={22} />
                  </div>
                  <div className="min-w-0 flex-1 basis-40 break-words">
                    <p className="font-bold">{item.title}</p>
                    <p className="text-sm text-ink-600">
                      {kinds[item.kind]}
                      {details(item, badges) !== item.title && ' · ' + details(item, badges)}
                      {live &&
                        item.shop_price != null &&
                        (item.shop_price === 0
                          ? ' · У магазині безкоштовно'
                          : ' · У магазині за ' + item.shop_price + ' ✦')}
                    </p>
                  </div>
                  <div className="flex flex-wrap items-center gap-1">
                    {live ? (
                      <Link
                        className="inline-flex items-center gap-2 rounded-xl px-3 py-2 text-sm font-bold text-lavender-600 hover:bg-lavender-50"
                        to={'/weekly-gifts?reward=' + item.id}
                      >
                        <CalendarDays size={16} />
                        Запланувати
                      </Link>
                    ) : (
                      <span className="text-xs text-ink-600">
                        {item.archived
                          ? 'В архіві'
                          : item.shop_price != null
                            ? 'У магазині · ' +
                              (item.shop_price === 0 ? 'Безкоштовно' : item.shop_price + ' ✦')
                            : item.kind === 'badge'
                              ? 'Значок вимкнено'
                              : 'Чернетка'}
                      </span>
                    )}
                    {!item.archived && (
                      <Button
                        variant="ghost"
                        size="sm"
                        disabled={busy}
                        onClick={() => {
                          setError('');
                          setDraft(item);
                        }}
                      >
                        Змінити
                      </Button>
                    )}
                    <Button
                      variant="ghost"
                      size="sm"
                      disabled={busy}
                      title={item.archived ? 'Відновити' : 'В архів'}
                      aria-label={(item.archived ? 'Відновити ' : 'В архів ') + item.title}
                      onClick={() => void save(item, true)}
                    >
                      {item.archived ? <RotateCcw size={17} /> : <Archive size={17} />}
                    </Button>
                  </div>
                </div>
              );
            })}
          </Card>
          <p className="mt-4 text-sm text-ink-600">
            Планувати можна XP, Іскри та активні значки. Чернетки зберігаються до підключення видачі.
          </p>
        </>
      )}
    </>
  );
}
