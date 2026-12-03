import { useState } from 'react';
import { call } from '../../api/tauriClient';
import type { JsonValue } from '../../api/types';
import { Modal } from '../../shared/Modal';
import { useLoad } from '../../shared/useLoad';

const object = (v:JsonValue): v is Record<string,JsonValue> => v !== null && typeof v === 'object' && !Array.isArray(v);
function sections(data: JsonValue) {
  if (!Array.isArray(data)) throw new Error('Invalid guide format');
  return data.filter(object).flatMap(section => {
    if (typeof section.id !== 'string' || typeof section.title !== 'string' || !Array.isArray(section.cards)) return [];
    const cards = section.cards.filter(object).flatMap(card => typeof card.title === 'string'
      ? [{title:card.title, body:typeof card.body === 'string' ? card.body : '', code:typeof card.code === 'string' ? card.code : ''}] : []);
    return [{id:section.id,title:section.title,cards}];
  });
}
export default function UserGuideDialog({onClose}: {onClose: () => void}) {
  const [guide] = useLoad('guide',async () => sections(await call('get_user_guide')),[]);
  const [id,select] = useState('');
  const current = guide.find(section => section.id === id) ?? guide[0];
  return <Modal title="User guide" onClose={onClose}><div className="fields">
    <label>Guide section<select value={current?.id || ''} onChange={e => select(e.target.value)}>
      {guide.map(section => <option key={section.id} value={section.id}>{section.title}</option>)}</select></label>
    {current?.cards.map((card,i) => <details key={current.id+i} open={i===0}><summary>{card.title}</summary><p>{card.body}</p>
      {card.code && <pre className="guide-code">{card.code}</pre>}</details>)}</div></Modal>;
}
