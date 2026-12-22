export const kinds = {
  xp: 'Досвід',
  sparks: 'Іскри',
  badge: 'Значок',
  cosmetic: 'Оформлення',
  premium: 'Дні Premium',
  discount: 'Знижка на наступний місяць',
};
export type Kind = keyof typeof kinds;
export const shopFrames = {
  'frame:solstice': 'Сонцестояння · набір',
  'frame:aster': 'Зорепад · набір',
  'frame:sakura': 'Цвіт сакури · набір',
};
export const artwork = {
  ...shopFrames,
  'frame:tide': 'Приплив · рамка аватара',
  'card:lagoon': 'Тиха затока · фон візитки',
  'profile:lagoon': 'Тиха затока · фон профілю',
  'row:lagoon': 'Тиха затока · рядок рейтингу',
};
export const limits = { xp: 30, sparks: 1000000, premium: 365, discount: 100 };
export type Badge = { id: string; title: string; is_active: boolean };
export type Reward = {
  id: string;
  title: string;
  kind: Kind;
  revision: number;
  archived: boolean;
  amount: number | null;
  badge_id: string | null;
  asset_key: keyof typeof artwork | null;
  shop_price?: number | null;
};
export function usable(item: Reward, badges: Badge[]) {
  return (
    !item.archived &&
    (item.kind === 'xp' ||
      item.kind === 'sparks' ||
      (item.kind === 'badge' && badges.some((b) => b.id === item.badge_id && b.is_active)))
  );
}
export function details(item: Reward, badges: Badge[]) {
  switch (item.kind) {
    case 'badge':
      return badges.find((b) => b.id === item.badge_id)?.title ?? 'Недоступний значок';
    case 'cosmetic':
      return item.asset_key && artwork[item.asset_key];
    case 'discount':
      return '−' + item.amount + '%';
    case 'premium':
      return item.amount + ' дн. Premium';
    case 'xp':
      return '+' + item.amount + ' XP';
    case 'sparks':
      return '+' + item.amount + ' ✦';
  }
}
export function payload(item: Reward) {
  const { kind, amount, badge_id, asset_key } = item;
  const title = item.title.trim();
  const price =
    kind === 'cosmetic' && asset_key && Object.hasOwn(shopFrames, asset_key)
      ? (item.shop_price ?? null)
      : null;
  if (price != null && (!Number.isInteger(price) || price < 0 || price > 1000000)) return null;
  if (!title || title.length > 80) return null;
  if ((kind === 'badge' && !badge_id) || (kind === 'cosmetic' && !asset_key)) return null;
  if (
    kind !== 'badge' &&
    kind !== 'cosmetic' &&
    (!amount || !Number.isInteger(amount) || amount < 1 || amount > limits[kind])
  )
    return null;
  return {
    title,
    shop_price: price,
    kind,
    amount: kind in limits ? amount : null,
    badge_id: kind === 'badge' ? badge_id : null,
    asset_key: kind === 'cosmetic' ? asset_key : null,
  };
}
export function giftPayload(week: string, xp: number, badge: string, item?: Reward) {
  return {
    week_start: week,
    xp: item?.kind === 'xp' ? item.amount : xp,
    badge_id: item ? item.badge_id : badge || null,
    sparks: 0,
    reward_id: item?.id ?? null,
    reward_revision: item?.revision ?? null,
  };
}
