import { useEffect, useId, useRef, useState, type ReactNode } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { TitleActions } from '../../shell/TitleActions';
import { Splitter } from '../../shared/Splitter';
import { Tooltip } from '../../shared/Tooltip';
import { call, reportError } from '../../api/tauriClient';
import type { AdbAnalysis, AdbDevice, ToolDefinition } from '../../api/types';
import { ConsolePanel } from '../../shared/ConsolePanel';
import { initialValues, ParameterForm, saveDefaults } from '../../shared/ParameterForm';
import { useLoad } from '../../shared/useLoad';
import { useDialogs } from '../../shell/dialogs';

interface Props {
  tool: ToolDefinition; running?: boolean; status?: string; onChanged: (tool?: ToolDefinition) => void; card?: boolean; active?: boolean; libraryActions?: ReactNode;
}
export function ScriptDetailDrawer({tool, running, status, onChanged, card, active = true, libraryActions}: Props) {
  const {confirm, edit} = useDialogs();
  const [values, setValues] = useState(() => initialValues(tool.parameters, tool.id));
  const [serial, setSerial] = useState('');
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const formId = useId();
  const panel = useRef<HTMLElement>(null);
  const [top, resize] = useState<number>();
  const [collapsed, collapse] = useState(!card && !running);
  useEffect(() => { if (running) collapse(false); }, [running]);
  const args = {toolId: tool.id};
  const [analysis] = useLoad<AdbAnalysis | null>(tool.id, () => call('analyze_tool_adb', args), null);
  const needsDevices = analysis?.uses_adb || tool.parameters.some(p => p.kind === 'android_device');
  const [devices, refreshDevices] = useLoad<AdbDevice[]>(String(needsDevices), () => needsDevices ? call('android_list_devices') : Promise.resolve([]), []);
  async function run() {
    if (!tool.enabled || busy || running) return;
    if (tool.presentation.confirm_before_run && !await confirm('运行“' + tool.title + '”？', '运行前请确认目标设备与输入参数。', '继续运行')) return;
    setBusy(true);
    try {
      const decision = await call('run_tool', {...args, values: serial ? {...values, __android_device__: serial} : values});
      if (decision.decision === 'replace') {
        if (await confirm('替换运行中的脚本？', '停止“' + decision.victim_id + '”并运行“' + tool.title + '”？', '替换并运行')) await call('confirm_replacement');
        else await call('cancel_replacement');
      } else if (decision.decision === 'replacement_pending') setMessage('正在等待确认替换。');
      else if (decision.decision === 'already_running') setMessage('此脚本正在运行。');
    } finally { setBusy(false); }
  }
  async function remove() {
    if (!await confirm('删除脚本？', '“' + tool.title + '”将从本地删除。', '删除')) return;
    await call('delete_custom_tool', args);
    onChanged();
  }
  const editable = tool.editable && tool.origin === 'custom';
  const runLabel = running ? '停止运行' : '运行脚本';
  const runButton = <button type={running ? 'button' : 'submit'} form={formId} className={running ? 'stop-script' : 'run-script'} disabled={busy || (!running && !tool.enabled)}
    onClick={running ? () => call('stop_tool', args).catch(reportError) : undefined}><MaterialIcon name={running ? 'stop' : 'play_arrow'} size={16}/>{runLabel}</button>;
  const kindKey = analysis?.uses_adb || tool.executor.kind === 'batch' ? 'batch' : tool.executor.kind;
  const kind = kindKey === 'batch' ? 'ADB' : ({powershell: 'PowerShell', python: 'Python'} as Record<string, string>)[kindKey] || kindKey;
  const height = panel.current?.clientHeight || 600;
  const max = Math.max(120, height - 164);
  const actions = <>{libraryActions}{libraryActions && <i className="title-divider"/>}
    <button onClick={async () => {
      try { await navigator.clipboard.writeText(await call('export_script_clipboard', args)); setMessage('脚本已复制到剪贴板'); } catch (e) { reportError(e); }
    }}><MaterialIcon name="file_upload" size={18}/>分享</button>
    <button disabled={!editable || running} onClick={() => edit(tool).then(t => { if (t) onChanged(t); }).catch(reportError)}><MaterialIcon name="edit" size={18}/>编辑脚本</button>
    {!card && <button className="danger-hover" disabled={!editable || running} onClick={() => remove().catch(reportError)}><MaterialIcon name="delete_outline" size={18}/>删除脚本</button>}
    {runButton}{needsDevices && <div className="row"><select aria-label="ADB 设备" value={serial} onChange={e => setSerial(e.target.value)}>
      <option value="">默认设备</option>{devices.filter(d => d.state === 'device').map(d => <option key={d.serial} value={d.serial}>{d.model || d.serial}</option>)}</select>
      <Tooltip content="刷新 ADB 设备列表" placement="bottom">
        <button className="icon" aria-label="刷新设备" onClick={refreshDevices}><MaterialIcon name="refresh" size={16}/></button>
      </Tooltip></div>}</>;
  return <article className={'detail' + (collapsed ? ' collapsed' : '')} ref={panel}>
    {card ? <div className="actions wrap">{actions}</div> : <TitleActions active={active}>{actions}</TitleActions>}
    <div data-kind={kindKey} className="detail-body glass-surface" style={top && !collapsed ? {flexBasis: Math.min(top, max)} : undefined}>
      <header className="detail-heading"><span className="runtime-icon"><MaterialIcon name={tool.presentation.icon || (kindKey === 'batch' ? 'smartphone' : 'terminal')} size={24}/></span>
        <div className="detail-title-col"><h2>{tool.title}</h2><p className="muted">{tool.description || '选择脚本以查看参数、运行状态和输出'}</p></div>
        <span className="badge">{kind}</span></header>
      <form id={formId} className="parameter-form" onSubmit={e => { e.preventDefault(); run().catch(reportError); }}>
        {tool.parameters.length ? <ParameterForm fields={tool.parameters} values={values} onChange={setValues} devices={devices} saveDefault={id => {
          try { saveDefaults(tool.id, tool.parameters, {...initialValues(tool.parameters, tool.id), [id]: values[id]}); setMessage('已保存默认值'); } catch (e) { reportError(e); }
        }}/> : <p className="muted">此脚本无需参数</p>}
        {message && <small role="status">{message}</small>}
      </form></div>
    {!collapsed && <Splitter label="调整控制台高度" min={120} max={max} value={Math.min(top ?? Math.round(height * .6), max)} onChange={resize}/>}
    <ConsolePanel toolId={tool.id} status={status || '就绪'} runButton={runButton} collapsed={collapsed} toggle={() => collapse(!collapsed)}/>
  </article>;
}
