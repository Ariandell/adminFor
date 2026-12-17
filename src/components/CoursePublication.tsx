import { useEffect, useRef, useState } from 'react';
import { ListChecks, X } from 'lucide-react';
import { supabase } from '../supabaseClient';
import { useToast } from './Toast';
import Button from './ui/Button';

type Lesson = {
  id: string; title: string; ready: boolean; published: boolean; unlocked: boolean; tier: string;
};
type Publication = {
  id: string; title: string; published: boolean; hidden: boolean; tier: string;
  revision: string; lessons: Lesson[];
};
type Props = { courseId: string; onSaved: () => Promise<void> };

export default function CoursePublication({ courseId, onSaved }: Props) {
  const [open, setOpen] = useState(false);
  return <>
    <Button type="button" size="sm" variant="secondary" onClick={() => setOpen(true)}>
      <ListChecks size={17} /> Публікація
    </Button>
    {open && <PublicationDialog courseId={courseId} onSaved={onSaved} close={() => setOpen(false)} />}
  </>;
}

function PublicationDialog({ courseId, onSaved, close }: Props & { close: () => void }) {
  const { showToast } = useToast();
  const dialog = useRef<HTMLDialogElement>(null);
  const [data, setData] = useState<Publication>();
  const [chosen, setChosen] = useState<Set<string>>(new Set());
  const [reload, setReload] = useState(0);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    const el = dialog.current!;
    el.showModal();
    return () => el.close();
  }, []);

  useEffect(() => {
    let active = true;
    async function load() {
      setData(undefined);
      setError('');
      const result = await supabase.rpc('admin_course_publication', { p_course: courseId });
      if (!active) return;
      if (result.error || !result.data) {
        setError('Не вдалося завантажити уроки.');
        return;
      }
      const snapshot = result.data as Publication;
      setData(snapshot);
      setChosen(new Set(snapshot.lessons.filter(l => l.ready && l.published && l.unlocked).map(l => l.id)));
    }
    void load();
    return () => { active = false; };
  }, [courseId, reload]);

  const ready = data?.lessons.filter(l => l.ready) ?? [];
  const all = ready.length > 0 && chosen.size === ready.length;
  const removed = data?.lessons.filter(l => l.published && !chosen.has(l.id)).length ?? 0;
  async function save(publish: boolean) {
    if (!data || busy || error || (publish && !chosen.size)) return;
    if (!publish && !window.confirm('Зняти з публікації курс і всі його уроки? Прогрес учнів збережеться.')) return;
    if (publish && removed && !window.confirm('Зняти з публікації уроки (' + removed + ')? Прогрес учнів збережеться.')) return;
    setBusy(true);
    try {
      const result = await supabase.rpc('admin_set_course_publication', {
        p_course: courseId, p_revision: data.revision, p_publish: publish,
        p_lessons: publish ? Array.from(chosen) : [],
      });
      if (result.error) {
        setError(result.error.message === 'publication_changed'
          ? 'Інший редактор змінив курс. Онови список і повтори вибір.'
          : 'Не вдалося зберегти публікацію. Перевір список уроків.');
        return;
      }
      showToast(!publish ? 'Курс і уроки повернуто в чернетки' : data.hidden
        ? 'Вибір збережено. Курс досі прихований.' : 'Опубліковано уроків — ' + chosen.size, 'success');
      close();
      await onSaved();
    } finally {
      setBusy(false);
    }
  }

  return <dialog ref={dialog} aria-label="Публікація курсу"
    onCancel={e => { e.preventDefault(); if (!busy) close(); }}
    className="m-auto w-[calc(100%-2rem)] max-w-xl rounded-3xl bg-white p-0 text-ink shadow-xl backdrop:bg-black/40">
    <div className="flex max-h-[88dvh] flex-col">
      <header className="flex items-center justify-between gap-3 px-5 pt-5">
        <div className="min-w-0">
          <p className="text-sm font-semibold text-lavender-600">Публікація курсу</p>
          <h2 className="truncate text-xl font-extrabold">{data?.title ?? 'Уроки'}</h2>
        </div>
        <button type="button" className="rounded-xl p-2 hover:bg-paper-100" aria-label="Закрити" disabled={busy} onClick={close}><X size={20} /></button>
      </header>
      {error && <div role="alert" className="m-5 rounded-xl bg-blush-50 p-3 text-sm">{error}
        <Button size="sm" variant="ghost" onClick={() => setReload(r => r + 1)}>Оновити</Button>
      </div>}
      {!data && !error && <p role="status" className="p-5 text-sm">Завантажую уроки…</p>}
      {data && <>
        <div className="px-5 pt-3 text-sm">
          {data.hidden && <p className="mb-2 rounded-xl bg-butter-100 p-3">Курс приховано навіть від тестувальників. Щоб відкрити його після публікації, увімкни видимість у списку курсів.</p>}
          <p className="text-ink-600">Вибери готові уроки. Решта залишаться чернетками для тестувальників із доступом. Умови тарифу та черговість проходження збережуться.</p>
          <div className="mt-3 flex items-center justify-between gap-2 pb-2">
            <span aria-live="polite" className="font-bold">Обрано {chosen.size} з {data.lessons.length}</span>
            <button type="button" className="p-1 font-bold text-lavender-600 disabled:opacity-50" disabled={busy || !ready.length}
              onClick={() => setChosen(new Set(all ? [] : ready.map(l => l.id)))}>
              {all ? 'Зняти вибір' : 'Вибрати всі'}
            </button>
          </div>
        </div>
        <div className="min-h-0 overflow-y-auto overscroll-contain border-y border-lavender-100">
          {!data.lessons.length && <p className="p-5 text-sm">Спочатку додай уроки до курсу.</p>}
          {data.lessons.map((lesson, i) => <label key={lesson.id}
            className="flex cursor-pointer items-start gap-3 border-b border-paper-100 px-5 py-3 text-sm hover:bg-lavender-50">
            <input type="checkbox" className="mt-0.5 h-4 w-4 shrink-0 accent-lavender-500"
              checked={chosen.has(lesson.id)} disabled={busy || !lesson.ready}
              onChange={e => {
                const next = new Set(chosen);
                if (e.target.checked) next.add(lesson.id); else next.delete(lesson.id);
                setChosen(next);
              }} />
            <span className="min-w-0 break-words">
              <span className="mr-2 text-ink-400">{i + 1}.</span>{lesson.title || 'Без назви'}
              {!lesson.ready && <span className="block text-xs text-ink-400">Додай назву й матеріал уроку</span>}
              {lesson.tier !== 'free' && <span className="ml-2 text-xs text-ink-400">{lesson.tier}</span>}
            </span>
          </label>)}
        </div>
        <footer className="flex flex-wrap items-center justify-end gap-2 p-4">
          {data.published && <Button size="sm" variant="ghost" disabled={busy || !!error} onClick={() => save(false)}>У чернетки</Button>}
          <Button size="sm" disabled={busy || !!error || !chosen.size} onClick={() => save(true)}>
            {busy ? 'Зберігаю…' : data.published ? 'Зберегти вибір' : 'Опублікувати курс'}
          </Button>
        </footer>
      </>}
    </div>
  </dialog>;
}
