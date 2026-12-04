import { Modal } from '../shared/Modal';
import { ScriptEditorDialog } from '../features/scripts/ScriptEditorDialog';
import type { DialogRequest } from './dialogs';

export default function DialogHost({request, next}: {request: DialogRequest; next: () => void}) {
  if (request.kind === 'editor') return <ScriptEditorDialog tool={request.tool} finish={tool => { request.finish(tool); next(); }}/>;
  if (request.kind === 'importConflict') {
    const answer = (choice: 'copy' | 'replace' | 'cancel') => { request.finish(choice); next(); };
    return <Modal title="替换现有脚本？" onClose={() => answer('cancel')}>
      <p>导入的“{request.incoming}”与现有脚本“{request.existing}”使用相同 ID。是否替换现有脚本？</p>
      <footer className="actions"><button onClick={() => answer('cancel')}>取消</button><button onClick={() => answer('copy')}>导入副本</button>
        <button className="primary" onClick={() => answer('replace')}>确认替换</button></footer></Modal>;
  }
  const answer = (accepted: boolean) => { request.finish(accepted); next(); };
  return <Modal title={request.title} onClose={() => answer(false)}>
    <p>{request.message}</p>
    <footer className="actions"><button onClick={() => answer(false)}>取消</button><button className="primary" onClick={() => answer(true)}>{request.action}</button></footer>
  </Modal>;
}
