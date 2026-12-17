import { useEffect, useState } from 'react';
import { Send } from 'lucide-react';
import { supabase } from '../supabaseClient';
import { useToast } from '../components/Toast';
import Button from '../components/ui/Button';
import Card from '../components/ui/Card';
import PageHeader from '../components/ui/PageHeader';

const kinds = { news: 'Новина', announcement: 'Оголошення', request: 'Особисте прохання' };
type Kind = keyof typeof kinds;
type MailData = {
  people: { id: string; alias: string }[];
  history: { sent: string; title: string; body: string; kind: Kind; target: string }[];
};
const input = 'mt-2 block w-full rounded-xl border border-lavender-200 bg-white px-4 py-3 text-sm font-normal';

export default function InboxPage() {
  const { showToast } = useToast();
  const [data, setData] = useState<MailData>();
  const [kind, setKind] = useState<Kind>('announcement');
  const [recipient, setRecipient] = useState('');
  const [title, setTitle] = useState('');
  const [body, setBody] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  async function load() {
    setError('');
    const result = await supabase.rpc('inbox_admin');
    if (result.error || !result.data) setError('Не вдалося завантажити пошту.');
    else setData(result.data as MailData);
  }
  useEffect(() => { void load(); }, []);

  const who = data?.people.find(person => person.id === recipient);
  const everyone = recipient === 'all' && kind !== 'request';
  const canSend = (everyone || !!who) && !!title.trim() && !!body.trim() && !busy;
  async function publish() {
    if (!canSend) return;
    const target = everyone ? 'усім учням' : who?.alias;
    if (!window.confirm('Надіслати «' + title.trim() + '» отримувачу ' + target + '?')) return;
    setBusy(true);
    setError('');
    try {
      const result = await supabase.rpc('inbox_publish', {
        p_kind: kind, p_title: title.trim(), p_body: body.trim(),
        p_recipient: everyone ? null : recipient,
      });
      if (result.error || !result.data) throw Error();
      setTitle(''); setBody(''); setRecipient('');
      showToast('Лист надіслано');
      await load();
    } catch {
      setError('Не вдалося підтвердити відправлення. Перевір історію перед повторною спробою.');
    } finally {
      setBusy(false);
    }
  }
  return <>
    <PageHeader title="Пошта" description="Листи з’являються під іконкою конверта на головній сторінці Anglica." />
    {error && <div role="alert" className="mb-5 rounded-xl bg-blush-50 p-4 text-sm">{error} <Button size="sm" variant="ghost" onClick={load}>Оновити</Button></div>}
    {data && <>
      <Card className="mb-7">
        <form onSubmit={e => { e.preventDefault(); void publish(); }}>
          <fieldset disabled={busy} className="grid gap-5 sm:grid-cols-2">
            <label className="text-sm font-bold">Тип листа
              <select className={input} value={kind} onChange={e => {
                setKind(e.target.value as Kind);
                if (e.target.value === 'request' && recipient === 'all') setRecipient('');
              }}>
                {Object.entries(kinds).map(([key, label]) => <option key={key} value={key}>{label}</option>)}
              </select>
            </label>
            <label className="text-sm font-bold">Кому
              <select required className={input} value={recipient} onChange={e => setRecipient(e.target.value)}>
                <option value="">Обери отримувача</option>
                {kind !== 'request' && <option value="all">Усім учням</option>}
                {data.people.map(person => <option key={person.id} value={person.id}>{person.alias} · {person.id.slice(0, 6)}</option>)}
              </select>
            </label>
            <label className="sm:col-span-2 text-sm font-bold">Тема
              <input className={input} required value={title} maxLength={100} onChange={e => setTitle(e.target.value)} />
            </label>
            <label className="sm:col-span-2 text-sm font-bold">Текст листа
              <textarea className={input} required value={body} rows={5} maxLength={3000} onChange={e => setBody(e.target.value)} />
            </label>
            <div className="sm:col-span-2 flex items-center justify-between text-sm text-ink-400">
              <span>{body.length} / 3000</span>
              <Button type="submit" disabled={!canSend}><Send size={16} />{everyone ? 'Надіслати всім' : 'Надіслати'}</Button>
            </div>
          </fieldset>
        </form>
      </Card>
      <h2 className="mb-4 text-xl font-extrabold">Останні надіслані</h2>
      {!data.history.length && <p className="text-ink-400">Надісланих листів ще немає.</p>}
      {data.history.map((letter, index) => <details key={letter.sent + index} className="mb-3 rounded-2xl bg-white p-5">
        <summary className="cursor-pointer break-words font-bold">{letter.title}
          <span className="mt-1 block text-sm font-normal text-ink-400">{kinds[letter.kind]} · {letter.target} · {new Date(letter.sent).toLocaleString('uk-UA')}</span>
        </summary>
        <p className="mt-3 whitespace-pre-wrap break-words">{letter.body}</p>
      </details>)}
    </>}
  </>;
}
