import { useRef, useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { useAction } from '../../shared/useAction';

type Triple = [number, number, number];
function toRgb([h,s,v]: Triple): Triple {
  const channel = (n: number) => {
    const k = (n + h / 60) % 6;
    return Math.round(255 * v / 100 * (1 - s / 100 * Math.max(0, Math.min(k, 4 - k, 1))));
  };
  return [channel(5), channel(3), channel(1)];
}
function toHsv([r,g,b]: Triple, lastHue: number): Triple {
  const max = Math.max(r,g,b), delta = max - Math.min(r,g,b);
  let hue = lastHue;
  if (delta) {
    const sector = max === r ? (g-b)/delta : max === g ? 2 + (b-r)/delta : 4 + (r-g)/delta;
    hue = (sector * 60 + 360) % 360;
  }
  return [hue, max ? delta/max*100 : 0, max/255*100];
}
function Slider({label, value, max, change}: {label: string; value: number; max: number; change: (n: number) => void}) {
  return <label className="channel">{label}<input type="range" min="0" max={max} value={Math.round(value)}
    onChange={e => change(Number(e.target.value))}/><output>{Math.round(value)}</output></label>;
}
const hexByte = (n: number) => n.toString(16).padStart(2, '0').toUpperCase();
export default function ColorPickerWorkspace() {
  const [hsv, setHsv] = useState<Triple>(() => toHsv([69,67,199],0));
  const [alpha, setAlpha] = useState(255);
  const [draft, setDraft] = useState<string | null>(null);
  const rgb = toRgb(hsv);
  const hex = '#' + (alpha === 255 ? '' : hexByte(alpha)) + rgb.map(hexByte).join('');
  const {run, message} = useAction();
  function parse(value: string) {
    setDraft(value);
    if (!/^#(?:[0-9a-f]{6}|[0-9a-f]{8})$/i.test(value)) return;
    const bytes = value.slice(1).match(/../g)!.map(byte => parseInt(byte,16));
    setAlpha(bytes.length === 4 ? bytes.shift()! : 255);
    setHsv(toHsv(bytes as Triple, hsv[0]));
  }
  function adjust(channels: Triple, index: number, value: number, rgbMode: boolean) {
    const next: Triple = [...channels]; next[index] = value;
    setDraft(null); setHsv(rgbMode ? toHsv(next, hsv[0]) : next);
  }
  const picker = useRef<HTMLInputElement>(null);
  function sampleColor() {
    const EyeDropper = (window as Window & {EyeDropper?: new () => {open(): Promise<{sRGBHex:string}>}}).EyeDropper;
    if (!EyeDropper) { picker.current?.click(); return; }
    run(async () => {
      try { parse((await new EyeDropper().open()).sRGBHex); }
      catch (error) { if (!(error instanceof DOMException && error.name === 'AbortError')) throw error; }
    });
  }
  function pickPoint(e: React.PointerEvent<HTMLDivElement>) {
    const rect = e.currentTarget.getBoundingClientRect();
    const percent = (n: number) => Math.min(100,Math.max(0,n * 100));
    setDraft(null); setHsv([hsv[0],percent((e.clientX-rect.left)/rect.width),percent((rect.bottom-e.clientY)/rect.height)]);
  }
  const invalid = draft !== null && !/^#(?:[0-9a-f]{6}|[0-9a-f]{8})$/i.test(draft);
  return <><h2>颜色值</h2><div className="color-entry"><div className="color-check"><div style={{backgroundColor:'rgba(' + [...rgb,alpha/255].join(',') + ')'}}/></div>
    <input aria-label="HEX" value={draft ?? hex} onChange={e => parse(e.target.value)} onBlur={() => !invalid && setDraft(null)} aria-invalid={invalid}/>
    <button onClick={sampleColor}><MaterialIcon name="colorize"/>系统取色</button>
    <input type="color" hidden ref={picker} value={'#'+rgb.map(hexByte).join('')} onChange={e => parse(e.target.value)}/></div>
    <div className="color-plane" style={{backgroundColor:'hsl('+hsv[0]+' 100% 50%)'}}
      onPointerDown={e => { e.currentTarget.setPointerCapture(e.pointerId); pickPoint(e); }}
      onPointerMove={e => { if (e.currentTarget.hasPointerCapture(e.pointerId)) pickPoint(e); }}>
      <i style={{left:hsv[1]+'%',bottom:hsv[2]+'%'}}/></div>
    <input className="hue-track" aria-label="色相" type="range" max={360} value={hsv[0]} onChange={e => adjust(hsv,0,Number(e.target.value),false)}/>
    {invalid && <small>请输入 #RRGGBB 或 #AARRGGBB。</small>}
    <Slider label="透明度" max={255} value={alpha} change={n => { setDraft(null); setAlpha(n); }}/>
    <details className="color-details"><summary>RGB {rgb.join(', ')}</summary><div className="color-groups"><fieldset><legend>RGB</legend>{['红','绿','蓝'].map((label,i) =>
      <Slider key={label} label={label} max={255} value={rgb[i]} change={n => adjust(rgb,i,n,true)}/>)}</fieldset>
    <fieldset><legend>HSV</legend>{['色相','饱和度','明度'].map((label,i) =>
      <Slider key={label} label={label} max={i === 0 ? 360 : 100} value={hsv[i]} change={n => adjust(hsv,i,n,false)}/>)}</fieldset></div></details>
    <div className="row"><button disabled={invalid} onClick={() => run(async () => { await navigator.clipboard.writeText(hex); return '已复制 ' + hex; })}><MaterialIcon name="content_copy"/>复制 HEX</button>
    <output>{message}</output></div></>;
}
