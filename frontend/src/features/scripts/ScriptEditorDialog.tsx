import { useState } from 'react';
import { call, describeError } from '../../api/tauriClient';
import type { ExecutorKind, ToolDefinition, Values } from '../../api/types';
import { Modal } from '../../shared/Modal';
import { ParameterForm } from '../../shared/ParameterForm';
import { executors, newTool, previewParameters } from './scriptModel';

export function ScriptEditorDialog({tool, finish}: {tool?: ToolDefinition; finish: (tool?: ToolDefinition) => void}) {
  const [draft, setDraft] = useState(tool ?? newTool());
  const [values, setValues] = useState<Values>({});
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const fields = previewParameters(draft);
  const update = (patch: Partial<ToolDefinition>) => setDraft({...draft, ...patch});
  async function submit() {
    setSaving(true);
    try { finish(await call(tool ? 'update_custom_tool' : 'create_custom_tool', {tool: draft})); }
    catch (e) { setError(describeError(e)); setSaving(false); }
  }
  return <Modal title={tool ? 'Edit script' : 'New script'} onClose={() => { if (!saving) finish(); }}>
    <form className="fields" onSubmit={e => { e.preventDefault(); void submit(); }}>
      <label>Script name<input required autoFocus value={draft.title} onChange={e => update({title: e.target.value})}/></label>
      <label>Description<input value={draft.description} onChange={e => update({description: e.target.value})}/></label>
      <label>Runtime<select value={draft.executor.kind} onChange={e => update({executor: {...draft.executor, kind: e.target.value as ExecutorKind}})}>
        {executors.map(kind => <option key={kind}>{kind}</option>)}</select></label>
      <label>Command<textarea className="code" required rows={4} value={draft.executor.command}
        onChange={e => update({executor: {...draft.executor, command: e.target.value}})}/></label>
      <label>Arguments · one per line<textarea value={draft.executor.args.join('\n')} onChange={e =>
        update({executor: {...draft.executor, args: e.target.value ? e.target.value.split('\n') : []}})}/></label>
      {error && <p role="alert">{error}</p>}
      <footer className="actions"><button type="button" disabled={saving} onClick={() => finish()}>Cancel</button><button disabled={saving} className="primary">Save script</button></footer>
    </form>
    <section className="preview-fields"><h3>Parameter preview</h3>
      {fields.length ? <ParameterForm fields={fields} values={values} onChange={setValues}/> : <small>Add a placeholder such as <code>{'${name}'}</code> to the command.</small>}
    </section>
  </Modal>;
}
