import type { BlockAPI } from '@editorjs/editorjs';
import { colorRuleSelection, editRuleText, readRuleAccents, RULE_ACCENTS, type RuleAccent, type RuleTone } from '../../lib/learningRule';
import { protectNativeFields } from './nativeFieldEvents';

/** Rule text stays plain. Accent ranges are saved as data alongside it. */
export class LearningRuleTool {
  static get toolbox() {
    return {
      title: 'Правило',
      icon: '<svg width="20" height="20" viewBox="0 0 20 20"><path d="M3 3h6v14H3zm6 0h8v14H9M5 6h2m5 0h3m-3 3h3" fill="none" stroke="currentColor"/></svg>',
    };
  }
  static get isReadOnlySupported() { return true; }
  static get sanitize() { return { title: true, text: true, accents: true }; }

  constructor({ data, readOnly, block }: { data: Record<string, unknown>; readOnly?: boolean; block: BlockAPI }) {
    this.block = block;
    this.readOnly = !!readOnly;
    this.title = typeof data.title === 'string' ? data.title : '';
    this.text = typeof data.text === 'string' ? data.text : '';
    this.accents = readRuleAccents(this.text, data.accents);
  }

  private readonly readOnly: boolean;
  private readonly block: BlockAPI;
  private title: string;
  private text: string;
  private accents: RuleAccent[];
  private selection = { start: 0, end: 0 };
  private preview = document.createElement('div');

  render() {
    const wrapper = document.createElement('div');
    wrapper.className = 'my-4 rounded-xl border border-lavender-200 bg-lavender-50 p-4';
    protectNativeFields(wrapper);
    if (!this.readOnly) {
      const label = document.createElement('p');
      label.textContent = 'Правило';
      label.className = 'mb-3 text-xs font-bold uppercase tracking-wide text-ink-400';

      const title = document.createElement('input');
      title.value = this.title;
      title.placeholder = 'Назва правила';
      title.setAttribute('aria-label', 'Назва правила');
      title.maxLength = 120;
      title.className = 'w-full rounded-lg border border-lavender-200 bg-white p-3 text-sm font-bold';

      const text = document.createElement('textarea');
      text.value = this.text;
      text.placeholder = 'Пояснення та приклади';
      text.setAttribute('aria-label', 'Текст правила');
      text.maxLength = 6000;
      text.rows = 5;
      text.className = 'mt-3 block w-full rounded-lg border border-lavender-200 bg-white p-3 text-sm';

      const rememberSelection = () => {
        this.selection = { start: text.selectionStart, end: text.selectionEnd };
      };
      for (const event of ['select', 'pointerup', 'keyup', 'blur']) {
        text.addEventListener(event, rememberSelection);
      }
      title.addEventListener('input', () => {
        this.title = title.value;
        this.changed();
      });
      text.addEventListener('input', () => {
        this.accents = editRuleText(this.text, text.value, this.accents);
        this.text = text.value;
        rememberSelection();
        this.changed();
      });

      const toolbar = document.createElement('div');
      toolbar.className = 'mt-2 flex flex-wrap items-center gap-2';
      toolbar.setAttribute('role', 'group');
      toolbar.setAttribute('aria-label', 'Кольорові акценти');
      const tip = document.createElement('span');
      tip.className = 'mr-1 text-xs text-ink-500';
      tip.textContent = 'Виділіть текст і виберіть колір';
      toolbar.append(tip);

      const addColorButton = (name: string, tone?: RuleTone) => {
        const button = document.createElement('button');
        button.type = 'button';
        button.title = name;
        button.setAttribute('aria-label', name);
        button.className = 'h-8 rounded-md border border-lavender-200 bg-white px-2 text-xs font-semibold';
        button.textContent = tone ? 'Aa' : 'Зняти колір';
        if (tone) {
          button.style.color = RULE_ACCENTS[tone].ink;
          button.style.backgroundColor = RULE_ACCENTS[tone].paper;
        }
        button.addEventListener('mousedown', event => event.preventDefault());
        button.addEventListener('click', () => {
          const { start, end } = this.selection;
          text.focus();
          text.setSelectionRange(start, end);
          if (start === end) return;
          const accents = colorRuleSelection(this.text, this.accents, start, end, tone);
          if (accents === this.accents) return;
          this.accents = accents;
          this.changed();
        });
        toolbar.append(button);
      };
      for (const tone of Object.keys(RULE_ACCENTS) as RuleTone[]) {
        addColorButton(RULE_ACCENTS[tone].label, tone);
      }
      addColorButton('Зняти колір');
      wrapper.append(label, title, text, toolbar);
    }
    this.preview.className = this.readOnly ? '' : 'mt-3 rounded-lg bg-white p-3';
    this.preview.setAttribute('aria-label', 'Попередній перегляд правила');
    wrapper.append(this.preview);
    this.updatePreview();
    return wrapper;
  }

  private changed() {
    this.updatePreview();
    this.block.dispatchChange();
  }

  private updatePreview() {
    const heading = document.createElement('p');
    heading.className = 'mb-2 text-sm font-bold text-ink-800';
    heading.textContent = this.title || 'Попередній перегляд';
    const body = document.createElement('div');
    body.className = 'whitespace-pre-wrap break-words text-sm leading-relaxed';
    let position = 0;
    for (const { start, end, tone } of this.accents) {
      body.append(this.text.slice(position, start));
      const mark = document.createElement('mark');
      mark.style.color = RULE_ACCENTS[tone].ink;
      mark.style.backgroundColor = RULE_ACCENTS[tone].paper;
      mark.style.fontWeight = '600';
      mark.textContent = this.text.slice(start, end);
      body.append(mark);
      position = end;
    }
    body.append(this.text.slice(position));
    this.preview.replaceChildren(heading, body);
    this.preview.hidden = !this.readOnly && !this.text.trim();
  }

  save() {
    const text = this.text.trimEnd().trimStart();
    const offset = this.text.length - this.text.trimStart().length;
    return {
      title: this.title.trim(),
      text,
      accents: readRuleAccents(text, this.accents.flatMap(accent => {
        const start = Math.max(0, accent.start - offset);
        const end = Math.min(text.length, accent.end - offset);
        return end > start ? [{ ...accent, start, end }] : [];
      })),
    };
  }

  validate() { return true; }
}
