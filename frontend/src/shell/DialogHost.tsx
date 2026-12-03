import { Modal } from '../shared/Modal';
import { ScriptEditorDialog } from '../features/scripts/ScriptEditorDialog';
import type { DialogRequest } from './dialogs';

export default function DialogHost({request, next}: {request: DialogRequest; next: () => void}) {
  if (request.kind === 'editor') return <ScriptEditorDialog tool={request.tool} finish={tool => { request.finish(tool); next(); }}/>;
  const answer = (accepted: boolean) => { request.finish(accepted); next(); };
  return <Modal title={request.title} onClose={() => answer(false)}>
    <p>{request.message}</p>
    <footer className="actions"><button onClick={() => answer(false)}>Cancel</button><button className="primary" onClick={() => answer(true)}>{request.action}</button></footer>
  </Modal>;
}
