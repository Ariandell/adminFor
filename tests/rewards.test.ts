import test from 'node:test';
import assert from 'node:assert/strict';
import { payload, giftPayload, usable, type Reward } from '../src/lib/rewards.ts';

const item: Reward = {
  id: 'abc',
  revision: 2,
  kind: 'sparks',
  amount: 25,
  title: '  Серія ',
  archived: false,
  badge_id: null,
  asset_key: null,
};
test('only live templates and active badges in calendar', () => {
  assert.ok(usable(item, []));
  for (const kind of ['premium', 'discount', 'cosmetic'] as const) assert.ok(!usable({ ...item, kind }, []));
  assert.ok(!usable({ ...item, archived: true }, []));
  const badge = { ...item, kind: 'badge' as const, badge_id: 'b' };
  for (const is_active of [false, true])
    assert.equal(usable(badge, [{ id: 'b', title: 'A', is_active }]), is_active);
});
test('changing reward type clears unrelated fields and validates bounds', () => {
  assert.deepEqual(payload({ ...item, badge_id: 'b' }), {
    title: 'Серія',
    shop_price: null,
    kind: 'sparks',
    amount: 25,
    badge_id: null,
    asset_key: null,
  });
  for (const amount of [null, -1, 0, 1.5, 1000001]) assert.equal(payload({ ...item, amount }), null);
  assert.equal(payload({ ...item, kind: 'discount', amount: 101 }), null);
  assert.equal(payload({ ...item, kind: 'xp', amount: 31 }), null);
  assert.equal(payload({ ...item, kind: 'badge' }), null);
  assert.equal(payload({ ...item, kind: 'cosmetic' }), null);
});
test('shop listings distinguish hidden and free and never sell default items', () => {
  const frame = { ...item, kind: 'cosmetic' as const, asset_key: 'frame:aster' as const };
  for (const shop_price of [0, 35, 1000000, null])
    assert.equal(payload({ ...frame, shop_price })?.shop_price, shop_price);
  for (const shop_price of [-1, 3.2, 1000001]) assert.equal(payload({ ...frame, shop_price }), null);
  assert.equal(payload({ ...frame, asset_key: 'frame:tide', shop_price: 35 })?.shop_price, null);
  assert.equal(payload({ ...frame, kind: 'xp', shop_price: 0 })?.shop_price, null);
});
test('calendar sends version and never trusts a client supplied spark amount', () => {
  assert.deepEqual(giftPayload('day', 14, 'old', item), {
    week_start: 'day',
    xp: 14,
    badge_id: null,
    sparks: 0,
    reward_id: 'abc',
    reward_revision: 2,
  });
  assert.equal(giftPayload('day', 14, 'b').badge_id, 'b');
  assert.equal(giftPayload('day', 14, '', { ...item, kind: 'xp' }).xp, 25);
});
