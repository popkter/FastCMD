import { MaterialIcon } from '../../theme/MaterialIcon';

export type SegmentOption<T extends string> = readonly [T, string] | readonly [T, string, string];

export function Segments<T extends string>({label, options, value, disabled, change}: {
  label: string;
  options: readonly SegmentOption<T>[];
  value: T;
  disabled: boolean;
  change: (value: T) => void;
}) {
  return <div className="setting-row setting-row-stacked">
    <span className="setting-label">{label}</span>
    <div role="group" aria-label={label} className="segments">
      {options.map(([id, name, icon]) => (
        <button key={id} disabled={disabled} aria-pressed={id === value} onClick={() => change(id)}>
          {icon && <MaterialIcon name={icon} size={17}/>}
          {name}
        </button>
      ))}
    </div>
  </div>;
}
