import { artwork, details, shopFrames, usable, type Badge, type Reward } from './rewards.ts';

export type Gift = {
  id: string;
  revision: number;
  deliver_at: string;
  title: string;
  message: string;
  kind: 'sparks' | 'xp' | 'badge' | 'cosmetic';
  amount: number | null;
  badge_id: string | null;
  asset_key: keyof typeof artwork | null;
  reward_id: string | null;
  reward_revision: number | null;
  requires_claim?: boolean;
  recipient_count: number | null;
  delivered_at: string | null;
  cancelled_at: string | null;
  failure: string | null;
};

const clock = new Intl.DateTimeFormat('sv-SE', {
  timeZone: 'Europe/Kyiv',
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
  hour: '2-digit',
  minute: '2-digit',
  hourCycle: 'h23',
});
export function kyivTime(date: Date) {
  const parts = clock.formatToParts(date);
  const value = (k: string) => parts.find((p) => p.type === k)!.value;
  return {
    day: [value('year'), value('month'), value('day')].join('-'),
    time: value('hour') + ':' + value('minute'),
  };
}
export function tomorrowInKyiv(now: Date) {
  const d = new Date(kyivTime(now).day + 'T00:00:00Z');
  d.setUTCDate(d.getUTCDate() + 1);
  return d.toISOString().slice(0, 10);
}
export const dateLabel = new Intl.DateTimeFormat('uk-UA', {
  timeZone: 'Europe/Kyiv',
  day: 'numeric',
  month: 'long',
  year: 'numeric',
  hour: '2-digit',
  minute: '2-digit',
});
export function canSend(r: Reward, badges: Badge[]) {
  return (
    usable(r, badges) ||
    (!r.archived && r.kind === 'cosmetic' && !!r.asset_key && Object.hasOwn(shopFrames, r.asset_key))
  );
}
export function giftLabel(row: Gift, badges: Badge[]) {
  if (row.kind === 'cosmetic') return 'Набір «' + artwork[row.asset_key!].split(' · ')[0] + '»';
  if (row.kind === 'badge')
    return 'Значок «' + (badges.find((b) => b.id === row.badge_id)?.title ?? 'Значок') + '»';
  return '+' + row.amount + (row.kind === 'sparks' ? ' ✦' : ' XP');
}
export function makeDraft(row?: Gift, item?: Reward) {
  const stamp = row ? kyivTime(new Date(row.deliver_at)) : { day: tomorrowInKyiv(new Date()), time: '10:00' };
  return {
    ...stamp,
    id: row?.id ?? crypto.randomUUID(),
    revision: row?.revision ?? 0,
    title: row?.title ?? item?.title ?? 'Подарунок від Anglica',
    message: row?.message ?? '',
    option: row?.reward_id ? 'snapshot' : (row?.kind ?? item?.id ?? 'sparks'),
    amount: String(row?.amount ?? 10),
    badge: row?.badge_id ?? '',
    original: row,
  };
}
export type Draft = ReturnType<typeof makeDraft>;
export function describe(d: Draft, items: Reward[], badges: Badge[]) {
  if (d.option === 'snapshot' && d.original) return giftLabel(d.original, badges);
  const item = items.find((r) => r.id === d.option);
  if (item?.kind === 'cosmetic') return 'Набір «' + artwork[item.asset_key!].split(' · ')[0] + '»';
  if (item?.kind === 'badge') return 'Значок «' + details(item, badges) + '»';
  if (item) return details(item, badges);
  if (d.option === 'badge')
    return d.badge ? 'Значок «' + badges.find((b) => b.id === d.badge)?.title + '»' : 'Оберіть значок';
  return '+' + d.amount + (d.option === 'xp' ? ' XP' : ' ✦');
}
export function planArgs(d: Draft, items: Reward[]) {
  const source = items.find((r) => r.id === d.option);
  const original = d.option === 'snapshot' ? d.original : null;
  return {
    p_id: d.id,
    p_revision: d.revision,
    p_kyiv: d.day + 'T' + d.time + ':00',
    p_title: d.title.trim(),
    p_message: d.message.trim(),
    p_kind: original?.kind ?? source?.kind ?? d.option,
    p_amount: d.option === 'sparks' || d.option === 'xp' ? Number(d.amount) : null,
    p_badge: d.option === 'badge' ? d.badge : null,
    p_reward: original?.reward_id ?? source?.id ?? null,
    p_reward_revision: original?.reward_revision ?? source?.revision ?? null,
  };
}
