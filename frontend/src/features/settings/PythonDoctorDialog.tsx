import { useState } from 'react';
import { call } from '../../api/tauriClient';
import { pickPath } from '../../api/desktop';
import { Modal } from '../../shared/Modal';
import { useAction } from '../../shared/useAction';

export default function PythonDoctorDialog({onClose}: {onClose: () => void}) {
  const [path, setPath] = useState('');
  const [imports, setImports] = useState<string[]>([]);
  const {busy, run, message} = useAction();
  return <Modal title="Python Doctor" onClose={onClose}><div className="fields">
    <label>Python script<input value={path} onChange={e => { setPath(e.target.value); setImports([]); }}/></label>
    <div className="actions wrap"><button disabled={busy} onClick={() => run(async () => { const file = await pickPath(false); if (file) { setPath(file); setImports([]); } })}>Browse…</button>
    <button disabled={!path.trim() || busy} onClick={() => run(async () => {
      setImports([]); const result = await call('inspect_python_script',{path}); setImports(result);
      return result.length ? 'Detected imports' : 'No imports detected';
    })}>Inspect dependencies</button>
    <button disabled={busy} onClick={() => run(async () => 'Python · ' + await call('probe_runtime',{kind:'python'}))}>Probe Python</button></div>
    <output>{message}</output>{imports.length > 0 && <ul>{imports.map(name => <li key={name}><code>{name}</code></li>)}</ul>}</div></Modal>;
}
