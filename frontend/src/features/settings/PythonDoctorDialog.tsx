import { useState } from 'react';
import { call } from '../../api/tauriClient';
import { pickPath } from '../../api/desktop';
import { Modal } from '../../shared/Modal';
import { useAction } from '../../shared/useAction';

export default function PythonDoctorDialog({onClose}: {onClose: () => void}) {
  const [path, setPath] = useState('');
  const [imports, setImports] = useState<string[]>([]);
  const {busy, run, message} = useAction();
  return <Modal title="Python 依赖体检" onClose={onClose}><div className="fields">
    <label>Python 脚本<input value={path} onChange={e => { setPath(e.target.value); setImports([]); }}/></label>
    <div className="actions wrap"><button disabled={busy} onClick={() => run(async () => { const file = await pickPath(false); if (file) { setPath(file); setImports([]); } })}>浏览…</button>
    <button disabled={!path.trim() || busy} onClick={() => run(async () => {
      setImports([]); const result = await call('inspect_python_script',{path}); setImports(result);
      return result.length ? '已检测到依赖项' : '未检测到依赖项';
    })}>检查依赖</button>
    <button disabled={busy} onClick={() => run(async () => 'Python · ' + await call('probe_runtime',{kind:'python'}))}>检测 Python</button></div>
    <output>{message}</output>{imports.length > 0 && <ul>{imports.map(name => <li key={name}><code>{name}</code></li>)}</ul>}</div></Modal>;
}
