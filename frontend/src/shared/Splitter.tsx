import { useRef } from 'react';

interface Props {
  label: string; vertical?: boolean; value: number; min: number; max: number;
  onChange: (size: number) => void;
}
export function Splitter({label, vertical, value, min, max, onChange}: Props) {
  const drag = useRef({position: 0, size: 0});
  const clamp = (size: number) => onChange(Math.max(min, Math.min(max, size)));
  return <div className={'splitter ' + (vertical ? 'vertical' : 'horizontal')} tabIndex={0} role="separator"
    aria-label={label} aria-orientation={vertical ? 'vertical' : 'horizontal'} aria-valuemin={min} aria-valuemax={max} aria-valuenow={value}
    onPointerDown={e => { drag.current = {position: vertical ? e.clientX : e.clientY, size: value}; e.currentTarget.setPointerCapture(e.pointerId); }}
    onPointerMove={e => {
      if (e.currentTarget.hasPointerCapture(e.pointerId)) clamp(drag.current.size + (vertical ? e.clientX : e.clientY) - drag.current.position);
    }} onKeyDown={e => {
      const decrease = vertical ? 'ArrowLeft' : 'ArrowUp', increase = vertical ? 'ArrowRight' : 'ArrowDown';
      if (e.key === decrease || e.key === increase) { e.preventDefault(); clamp(value + (e.key === decrease ? -12 : 12)); }
    }}><i/></div>;
}
