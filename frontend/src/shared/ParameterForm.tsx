import { MaterialIcon } from '../theme/MaterialIcon';
import type { AdbDevice, ParameterDefinition, Values } from '../api/types';
import { ParameterField } from './ParameterField';
import { Tooltip } from './Tooltip';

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
export function ParameterForm({fields, values, onChange, saveDefault, devices = []}: {
  fields: ParameterDefinition[]; values: Values; onChange: (values: Values) => void; devices?: AdbDevice[]; saveDefault?: (id: string) => void;
}) {
  return <div className="fields">{fields.map(field => <div className="parameter-row" key={field.id}><ParameterField field={field}
    value={values[field.id] ?? field.default} devices={devices} onChange={v => onChange({...values, [field.id]: v})}/>
    {saveDefault && field.kind !== 'secret' && <Tooltip content="保存当前值为默认值" placement="left">
      <button type="button" className="save-default" aria-label={'保存默认值 ' + field.label} onClick={() => saveDefault(field.id)}><MaterialIcon name="save" size={16}/></button>
    </Tooltip>}
  </div>)}</div>;
}
