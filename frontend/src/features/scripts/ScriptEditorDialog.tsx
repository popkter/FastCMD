import { useId, useState } from 'react';
import { call, describeError } from '../../api/tauriClient';
import type { AndroidDeviceMode, ExecutorKind, ToolDefinition, Values } from '../../api/types';
import { Modal } from '../../shared/Modal';
import { ParameterForm } from '../../shared/ParameterForm';
import { executors, newTool, previewParameters } from './scriptModel';

export function ScriptEditorDialog({tool, finish}: {tool?: ToolDefinition; finish: (tool?: ToolDefinition) => void}) {
  const form = useId();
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
  return <Modal title={tool ? '编辑脚本' : '新建脚本'} onClose={() => { if (!saving) finish(); }}>
    <p className="editor-hint">命令和脚本内容将保存在本地配置中</p>
    <form id={form} className="fields script-editor" onSubmit={e => { e.preventDefault(); void submit(); }}>
      <div className="editor-heading"><label>命令名称<input required autoFocus value={draft.title} onChange={e => update({title:e.target.value})}/></label>
      <label>运行方式<select value={draft.executor.kind} onChange={e => update({executor:{...draft.executor,kind:e.target.value as ExecutorKind}})}>
        {executors.map(kind => <option key={kind} value={kind}>{{python:'Python',powershell:'PowerShell',batch:'批处理',process:'可执行文件',bash:'Bash',url:'网址',internal:'内置'}[kind]}</option>)}</select></label></div>
      <label>功能说明<input value={draft.description} onChange={e => update({description: e.target.value})}/></label>
      <label className="editor-device">Android 设备<select value={draft.executor.android_device_mode} onChange={e => update({executor:{...draft.executor,android_device_mode:e.target.value as AndroidDeviceMode}})}>
        <option value="auto">自动检测</option><option value="use">使用</option><option value="none">不使用</option></select></label>
      <label>脚本内容<textarea className="code" required rows={8} value={draft.executor.command}
        onChange={e => update({executor: {...draft.executor, command: e.target.value}})}/></label>
      <label>参数（每行一个）<textarea value={draft.executor.args.join('\n')} onChange={e =>
        update({executor: {...draft.executor, args: e.target.value ? e.target.value.split('\n') : []}})}/></label>
      {error && <p role="alert">{error}</p>}
    </form>
    <section className="preview-fields"><h3>参数预览</h3>
      {fields.length ? <ParameterForm fields={fields} values={values} onChange={setValues}/> : <small>在命令中添加占位符，例如 <code>{'${name}'}</code>。</small>}
    </section>
    <footer className="actions"><button type="button" disabled={saving} onClick={() => finish()}>取消</button><button form={form} type="submit" disabled={saving} className="primary">保存</button></footer>
  </Modal>;
}
