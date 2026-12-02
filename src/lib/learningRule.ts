export const RULE_ACCENTS = {
  violet: { label: 'Фіолетовий', ink: '#523a91', paper: '#ece4fb' },
  mint: { label: 'М’ятний', ink: '#145b50', paper: '#d9f1e7' },
  blue: { label: 'Синій', ink: '#254e89', paper: '#deebfa' },
  amber: { label: 'Бурштиновий', ink: '#785015', paper: '#f8ebcc' },
} as const;

export type RuleTone = keyof typeof RULE_ACCENTS;
export type RuleAccent = { start: number; end: number; tone: RuleTone };
export const MAX_RULE_ACCENTS = 200;

function boundary(text: string, offset: number) {
  return offset > 0 && offset < text.length &&
    /[\uD800-\uDBFF]/.test(text[offset - 1]) && /[\uDC00-\uDFFF]/.test(text[offset])
    ? offset - 1 : offset;
}

export function readRuleAccents(text: string, source: unknown): RuleAccent[] {
  if (!Array.isArray(source)) return [];
  const accents: RuleAccent[] = [];
  for (const value of source.slice(0, MAX_RULE_ACCENTS)) {
    const { start, end, tone } = value ?? {};
    if (!Number.isInteger(start) || !Number.isInteger(end) ||
        start < 0 || end <= start || end > text.length ||
        boundary(text, start) !== start || boundary(text, end) !== end ||
        typeof tone !== 'string' || !Object.hasOwn(RULE_ACCENTS, tone)) continue;
    accents.push({ start, end, tone: tone as RuleTone });
  }
  const result: RuleAccent[] = [];
  for (const accent of accents.sort((a, b) => a.start - b.start || a.end - b.end)) {
    const previous = result.at(-1);
    if (previous && previous.end > accent.start) continue;
    if (previous?.end === accent.start && previous.tone === accent.tone) previous.end = accent.end;
    else result.push({ ...accent });
  }
  return result;
}

export function colorRuleSelection(
  text: string, accents: RuleAccent[], start: number, end: number, tone?: RuleTone,
): RuleAccent[] {
  if (start >= end || boundary(text, start) !== start || boundary(text, end) !== end) return accents;
  const next: RuleAccent[] = [];
  for (const accent of accents) {
    if (accent.end <= start || accent.start >= end) next.push(accent);
    else {
      if (accent.start < start) next.push({ ...accent, end: start });
      if (accent.end > end) next.push({ ...accent, start: end });
    }
  }
  if (tone) next.push({ start, end, tone });
  const normalized = readRuleAccents(text, next.sort((a, b) => a.start - b.start));
  return next.length > MAX_RULE_ACCENTS ? accents : normalized;
}

/** Keep accents on existing letters and shift them around an edit. */
export function editRuleText(before: string, after: string, accents: RuleAccent[]): RuleAccent[] {
  if (!accents.length || before === after) return accents;
  let start = 0;
  while (start < before.length && start < after.length && before[start] === after[start]) start++;
  start = Math.min(boundary(before, start), boundary(after, start));
  let oldEnd = before.length;
  let newEnd = after.length;
  while (oldEnd > start && newEnd > start && before[oldEnd - 1] === after[newEnd - 1]) {
    oldEnd--;
    newEnd--;
  }
  if (boundary(before, oldEnd) !== oldEnd || boundary(after, newEnd) !== newEnd) {
    oldEnd++;
    newEnd++;
  }
  const delta = newEnd - oldEnd;
  const next: RuleAccent[] = [];
  for (const accent of accents) {
    if (accent.end <= start) next.push(accent);
    else if (accent.start >= oldEnd) next.push({ ...accent, start: accent.start + delta, end: accent.end + delta });
    else if (accent.start < start && accent.end > oldEnd) next.push({ ...accent, end: accent.end + delta });
    else {
      if (accent.start < start) next.push({ ...accent, end: start });
      if (accent.end > oldEnd) next.push({ ...accent, start: newEnd, end: accent.end + delta });
    }
  }
  return readRuleAccents(after, next);
}
