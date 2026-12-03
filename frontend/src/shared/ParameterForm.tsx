import type { AdbDevice, ParameterDefinition, Values } from '../api/types';
import { ParameterField } from './ParameterField';

export function initialValues(fields: ParameterDefinition[], toolId?: string): Values {
  let saved: Values = {};
  if (toolId) {
    try { saved = JSON.parse(localStorage.getItem('pt.defaults.' + toolId) || '{}') ?? {}; } catch { /* Fall back to the script's declared defaults. */ }
  }
  return Object.fromEntries(fields.map(f => [f.id, f.kind !== 'secret' && Object.hasOwn(saved, f.id) ? saved[f.id] : f.default]));
}
export function saveDefaults(toolId: string, fields: ParameterDefinition[], values: Values) {
  localStorage.setItem('pt.defaults.' + toolId, JSON.stringify(Object.fromEntries(fields.filter(f => f.kind !== 'secret').map(f => [f.id, values[f.id] ?? f.default]))));
}
export function ParameterForm({fields, values, onChange, devices = []}: {
  fields: ParameterDefinition[]; values: Values; onChange: (values: Values) => void; devices?: AdbDevice[];
}) {
  return <div className="fields">{fields.map(field => <ParameterField key={field.id} field={field}
    value={values[field.id] ?? field.default} devices={devices} onChange={v => onChange({...values, [field.id]: v})}/>)}</div>;
}
