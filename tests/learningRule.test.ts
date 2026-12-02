import assert from 'node:assert/strict';
import { test } from 'node:test';

import { colorRuleSelection, editRuleText, readRuleAccents } from '../src/lib/learningRule.ts';

test('colors one letter, recolors part of a selection and removes one accent', () => {
  const text = 'He works.';
  const mint = colorRuleSelection(text, [], 7, 8, 'mint');
  assert.deepEqual(mint, [{ start: 7, end: 8, tone: 'mint' }]);
  const violet = colorRuleSelection(text, mint, 3, 7, 'violet');
  assert.deepEqual(colorRuleSelection(text, violet, 5, 7), [
    { start: 3, end: 5, tone: 'violet' },
    { start: 7, end: 8, tone: 'mint' },
  ]);
});

test('typing before the rule or replacing the marked letters updates the ranges', () => {
  const accents = colorRuleSelection('He works.', [], 7, 8, 'mint');
  const moved = editRuleText('He works.', '🙂 He works.', accents);
  assert.deepEqual(moved, [{ start: 10, end: 11, tone: 'mint' }]);
  assert.deepEqual(editRuleText('🙂 He works.', '🙂 He worked.', moved), []);
});

test('legacy rules and malformed saved ranges stay readable', () => {
  assert.deepEqual(readRuleAccents('He works.', undefined), []);
  assert.deepEqual(readRuleAccents('🙂 He works.', [
    { start: 0, end: 1, tone: 'mint' },
    { start: 3, end: 5, tone: '__proto__' },
    { start: 10, end: 11, tone: 'mint' },
  ]), [{ start: 10, end: 11, tone: 'mint' }]);
});
