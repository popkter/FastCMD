import { useState } from 'react';
import { ClipboardCopy, ExternalLink, Pencil, Play, Save, Square, Smartphone, Trash2, Braces, Terminal } from 'lucide-react';
import { call, reportError } from '../../api/tauriClient';
import type { AdbAnalysis, AdbDevice, ToolDefinition } from '../../api/types';
import { ConsolePanel } from '../../shared/ConsolePanel';
import { initialValues, ParameterForm, saveDefaults } from '../../shared/ParameterForm';
import { useLoad } from '../../shared/useLoad';
import { useDialogs } from '../../shell/dialogs';

interface Props {
  tool: ToolDefinition; running?: boolean; status?: string; onChanged: (tool?: ToolDefinition) => void; card?: boolean;
}
export function ScriptDetailDrawer({tool, running, status, onChanged, card}: Props) {
  const {confirm, edit} = useDialogs();
  const [values, setValues] = useState(() => initialValues(tool.parameters, tool.id));
  const [serial, setSerial] = useState('');
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const args = {toolId: tool.id};
  const [analysis] = useLoad<AdbAnalysis | null>(tool.id, () => call('analyze_tool_adb', args), null);
  const needsDevices = analysis?.uses_adb || tool.parameters.some(p => p.kind === 'android_device');
  const [devices, refreshDevices] = useLoad<AdbDevice[]>(String(needsDevices), () => needsDevices ? call('android_list_devices') : Promise.resolve([]), []);
  async function run() {
    if (tool.presentation.confirm_before_run && !await confirm('Run script?', tool.title, 'Run')) return;
    setBusy(true);
    try {
      const decision = await call('run_tool', {...args, values: serial ? {...values, __android_device__: serial} : values});
      if (decision.decision === 'replace') {
        if (await confirm('Replace running script?', 'Stop ' + decision.victim_id + ' to run ' + tool.title + '?', 'Replace and run')) await call('confirm_replacement');
        else await call('cancel_replacement');
      } else if (decision.decision === 'replacement_pending') setMessage('A replacement is awaiting confirmation.');
      else if (decision.decision === 'already_running') setMessage('This script is already running.');
    } finally { setBusy(false); }
  }
  async function remove() {
    if (!await confirm('Delete script?', 'Delete “' + tool.title + '” from your library?', 'Delete script')) return;
    await call('delete_custom_tool', args);
    onChanged();
  }
  const editable = tool.editable && tool.origin === 'custom';
  return <article className="detail glass-surface">
    <div className="detail-body">
      <div className="row"><span className="badge"><Terminal size={13}/>{tool.executor.kind}</span>
        <div className="row push">
          <button className="icon" aria-label="Copy shareable script" title="Copy shareable script" onClick={async () => {
            try { await navigator.clipboard.writeText(await call('export_script_clipboard', args)); setMessage('Script copied to clipboard.'); } catch (e) { reportError(e); }
          }}><ClipboardCopy/></button>
          {!card && <button className="icon" aria-label="Open independent card" onClick={() => call('open_tool_card_window', args).catch(reportError)}><ExternalLink/></button>}
          {editable && <><button className="icon" aria-label="Edit script" onClick={() => edit(tool).then(t => { if (t) onChanged(t); }).catch(reportError)}><Pencil/></button>
            {!card && <button className="icon" aria-label="Delete script" onClick={() => remove().catch(reportError)}><Trash2/></button>}</>}
        </div></div>
      <h2>{tool.title}</h2>{tool.description && <p className="muted">{tool.description}</p>}
      <section className="command"><header><Terminal size={14}/> Command</header><pre>{[tool.executor.command, ...tool.executor.args].join(' ')}</pre></section>
      <form onSubmit={e => { e.preventDefault(); run().catch(reportError); }}>
        <div className="row"><h3><Braces size={15}/> Parameters</h3>{tool.parameters.length > 0 && <button type="button" className="text-button push" onClick={() => {
          try { saveDefaults(tool.id, tool.parameters, values); setMessage('Defaults saved on this device.'); } catch (e) { reportError(e); }
        }}><Save size={14}/> Save defaults</button>}</div>
        {tool.parameters.length ? <ParameterForm fields={tool.parameters} values={values} onChange={setValues} devices={devices}/> : <p className="muted">This script takes no parameters.</p>}
        {analysis?.uses_adb && <div className="row adb"><Smartphone size={16}/><select aria-label="ADB device" value={serial} onChange={e => setSerial(e.target.value)}>
          <option value="">Configured device</option>{devices.filter(d => d.state === 'device').map(d => <option value={d.serial} key={d.serial}>{d.model || d.serial}</option>)}</select>
          <small>{devices.filter(d => d.state === 'device').length} connected</small><button type="button" onClick={refreshDevices}>Refresh</button></div>}
        <div className="row run-actions"><button className="primary" disabled={!tool.enabled || running || busy}><Play size={15}/> Run script</button>
          <button type="button" disabled={running === false} onClick={() => call('stop_tool', args).then(stopped => setMessage(stopped ? 'Stop requested.' : 'No active execution.')).catch(reportError)}><Square size={13}/> Stop</button>
          <small className="push" role="status">{status || ''}</small></div>
      </form>{message && <small role="status">{message}</small>}
    </div><ConsolePanel toolId={tool.id}/>
  </article>;
}
