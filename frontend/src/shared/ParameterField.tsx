import { useId } from 'react';
import { FolderOpen } from 'lucide-react';
import { pickPath } from '../api/desktop';
import { reportError } from '../api/tauriClient';
import type { AdbDevice, JsonValue, ParameterDefinition } from '../api/types';

interface Props { field: ParameterDefinition; value: JsonValue; onChange: (value: JsonValue) => void; devices: AdbDevice[] }
export function ParameterField({field, value, onChange, devices}: Props) {
  const id = useId();
  const common = {id, required: field.required, placeholder: field.placeholder};
  const text = String(value ?? '');
  const choices = field.kind === 'android_device'
    ? devices.filter(d => d.state === 'device').map(d => ({label: [d.model, d.serial].filter(Boolean).join(' · '), value: d.serial}))
    : field.options.map(o => typeof o === 'string' ? {label: o, value: o} : o);
  if (field.kind === 'radio') return <fieldset className="field"><legend>{field.label}</legend>
    {choices.map(option => <label className="inline" key={option.value}><input type="radio" name={id} required={field.required}
      value={option.value} checked={text === option.value} onChange={() => onChange(option.value)}/>{option.label}</label>)}</fieldset>;
  if (field.kind === 'boolean') return <label className="inline"><input id={id} type="checkbox"
    checked={value === true || text.toLowerCase() === 'true'} onChange={e => onChange(e.target.checked)}/>{field.label}</label>;
  const path = field.kind === 'file' || field.kind === 'directory';
  const type = field.kind === 'secret' ? 'password' : ['number', 'integer'].includes(field.kind) ? 'number' : 'text';
  return <div className="field"><label htmlFor={id}>{field.label}{field.required && <span aria-hidden="true"> *</span>}</label>
    {field.kind === 'multiline' ? <textarea {...common} value={text} onChange={e => onChange(e.target.value)}/>
      : field.kind === 'choice' || field.kind === 'android_device'
        ? <select id={id} required={field.required} value={text} onChange={e => onChange(e.target.value)}>
          <option value="">{field.kind === 'android_device' && !choices.length ? 'No connected devices' : 'Select an option'}</option>
          {choices.map(o => <option key={o.value} value={o.value}>{o.label}</option>)}</select>
        : <div className="row"><input {...common} type={type} value={text} step={field.kind === 'integer' ? '1' : 'any'}
          autoComplete={type === 'password' ? 'new-password' : 'off'} onChange={e => onChange(e.target.value)}/>
          {path && <button type="button" aria-label={'Browse for ' + field.label} onClick={() =>
            pickPath(field.kind === 'directory').then(v => { if (v !== null) onChange(v); }).catch(reportError)}><FolderOpen size={16}/></button>}</div>}
  </div>;
}
