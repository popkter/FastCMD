export function Segments<T extends string>({label, options, value, disabled, change}: {
  label: string; options: readonly (readonly [T,string])[]; value: T; disabled: boolean; change: (value:T) => void;
}) {
  return <div className="setting-row"><span>{label}</span><div role="group" aria-label={label} className="segments">
    {options.map(([id,name]) => <button key={id} disabled={disabled} aria-pressed={id === value} onClick={() => change(id)}>{name}</button>)}</div></div>;
}
