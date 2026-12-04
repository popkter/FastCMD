import { useEffect, useRef, useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { PresetTooltip } from './PresetTooltip';

type Triple = [number, number, number];

function toRgb([h, s, v]: Triple): Triple {
  const channel = (n: number) => {
    const k = (n + h / 60) % 6;
    return Math.round(((255 * v) / 100) * (1 - (s / 100) * Math.max(0, Math.min(k, 4 - k, 1))));
  };
  return [channel(5), channel(3), channel(1)];
}

function toHsv([r, g, b]: Triple, lastHue: number): Triple {
  const max = Math.max(r, g, b);
  const delta = max - Math.min(r, g, b);
  let hue = lastHue;
  if (delta) {
    const sector =
      max === r ? (g - b) / delta : max === g ? 2 + (b - r) / delta : 4 + (r - g) / delta;
    hue = (sector * 60 + 360) % 360;
  }
  return [hue, max ? (delta / max) * 100 : 0, (max / 255) * 100];
}

function clamp(n: number, min: number, max: number) {
  return Math.min(max, Math.max(min, Number.isFinite(n) ? n : min));
}

const hexByte = (n: number) => Math.round(clamp(n, 0, 255)).toString(16).padStart(2, '0').toUpperCase();

function ChannelControl({
  label,
  value,
  max,
  suffix = '',
  change,
}: {
  label: string;
  value: number;
  max: number;
  suffix?: string;
  change: (n: number) => void;
}) {
  const rounded = Math.round(value);
  return (
    <div className="color-channel-row">
      <span className="color-channel-label">{label}</span>
      <input
        aria-label={label}
        type="range"
        min={0}
        max={max}
        value={rounded}
        onChange={(e) => change(Number(e.target.value))}
      />
      <input
        aria-label={`${label}数值`}
        className="color-channel-num"
        type="number"
        min={0}
        max={max}
        value={rounded}
        onChange={(e) => change(clamp(Number(e.target.value), 0, max))}
      />
      {suffix && <span className="color-channel-suffix">{suffix}</span>}
    </div>
  );
}

export default function ColorPickerWorkspace() {
  const [hsv, setHsv] = useState<Triple>(() => toHsv([69, 67, 199], 241));
  const [alpha, setAlpha] = useState(255);
  const [draft, setDraft] = useState<string | null>(null);
  const [picking, setPicking] = useState(false);
  const [toast, setToast] = useState<{ text: string; isError?: boolean } | null>(null);
  const toastTimer = useRef<number | null>(null);
  const picker = useRef<HTMLInputElement>(null);

  useEffect(() => {
    return () => {
      if (toastTimer.current !== null) window.clearTimeout(toastTimer.current);
    };
  }, []);

  function notify(text: string, isError = false) {
    setToast({ text, isError });
    if (toastTimer.current !== null) window.clearTimeout(toastTimer.current);
    toastTimer.current = window.setTimeout(() => setToast(null), 2200);
  }

  const rgb = toRgb(hsv);
  const hex = '#' + (alpha === 255 ? '' : hexByte(alpha)) + rgb.map(hexByte).join('');
  const hexArgb = '#' + hexByte(alpha) + rgb.map(hexByte).join('');
  const rgbString =
    alpha < 255
      ? `rgba(${rgb[0]}, ${rgb[1]}, ${rgb[2]}, ${(alpha / 255).toFixed(2)})`
      : `rgb(${rgb[0]}, ${rgb[1]}, ${rgb[2]})`;
  const hsvString = `hsv(${Math.round(hsv[0])}°, ${Math.round(hsv[1])}%, ${Math.round(hsv[2])}%)`;
  const pureHueColor = `hsl(${Math.round(hsv[0])} 100% 50%)`;
  const opaqueRgb = `rgb(${rgb[0]}, ${rgb[1]}, ${rgb[2]})`;
  const previewRgba = `rgba(${rgb[0]}, ${rgb[1]}, ${rgb[2]}, ${alpha / 255})`;

  function parse(value: string) {
    setDraft(value);
    const trimmed = value.trim();
    if (!/^#(?:[0-9a-f]{6}|[0-9a-f]{8})$/i.test(trimmed)) return;
    const bytes = trimmed
      .slice(1)
      .match(/../g)!
      .map((byte) => parseInt(byte, 16));
    setAlpha(bytes.length === 4 ? bytes.shift()! : 255);
    setHsv(toHsv(bytes as Triple, hsv[0]));
  }

  function adjustRgb(index: number, value: number) {
    const next: Triple = [...rgb];
    next[index] = clamp(value, 0, 255);
    setDraft(null);
    setHsv(toHsv(next, hsv[0]));
  }

  function adjustHsv(index: number, value: number) {
    const next: Triple = [...hsv];
    next[index] = clamp(value, 0, index === 0 ? 360 : 100);
    setDraft(null);
    setHsv(next);
  }

  async function sampleColor() {
    const EyeDropper = (
      window as Window & { EyeDropper?: new () => { open(): Promise<{ sRGBHex: string }> } }
    ).EyeDropper;
    if (!EyeDropper) {
      picker.current?.click();
      return;
    }
    setPicking(true);
    try {
      const result = await new EyeDropper().open();
      parse(result.sRGBHex.toUpperCase());
      setDraft(null);
    } catch (error) {
      if (!(error instanceof DOMException && error.name === 'AbortError')) {
        notify('屏幕取色失败', true);
      }
    } finally {
      setPicking(false);
    }
  }

  function pickSv(e: React.PointerEvent<HTMLDivElement>) {
    const rect = e.currentTarget.getBoundingClientRect();
    const s = clamp(((e.clientX - rect.left) / rect.width) * 100, 0, 100);
    const v = clamp(((rect.bottom - e.clientY) / rect.height) * 100, 0, 100);
    setDraft(null);
    setHsv([hsv[0], s, v]);
  }

  function pickHue(e: React.PointerEvent<HTMLDivElement>) {
    const rect = e.currentTarget.getBoundingClientRect();
    const h = clamp(((e.clientX - rect.left) / rect.width) * 360, 0, 360);
    setDraft(null);
    setHsv([h, hsv[1], hsv[2]]);
  }

  async function copyValue(label: string, value: string) {
    try {
      await navigator.clipboard.writeText(value);
      notify(`已复制 ${label}：${value}`);
    } catch {
      notify('复制到剪贴板失败', true);
    }
  }

  const invalid = draft !== null && !/^#(?:[0-9a-f]{6}|[0-9a-f]{8})$/i.test(draft.trim());

  return (
    <div className="color-picker-panel">
      <div className="color-picker-header">
        <h2>颜色值</h2>
        <span className="color-summary-readout timecode">
          RGB {rgb.join(', ')} · A {alpha}
        </span>
      </div>

      <div className="color-entry">
        <div className="color-check" aria-label="颜色预览">
          <div className="color-check-surface">
            <div className="color-check-fill" style={{ backgroundColor: previewRgba }} />
          </div>
        </div>
        <input
          className="color-hex-input"
          aria-label="HEX"
          value={draft ?? hex}
          onChange={(e) => parse(e.target.value)}
          onBlur={() => !invalid && setDraft(null)}
          aria-invalid={invalid}
        />
        <PresetTooltip text="从屏幕任意位置吸取颜色" placement="bottom">
          <button
            className="color-eyedropper-btn"
            onClick={() => void sampleColor()}
            disabled={picking}
          >
            <MaterialIcon name="colorize" size={18} />
            {picking ? '点击屏幕取色' : '系统取色'}
          </button>
        </PresetTooltip>
        <input
          type="color"
          hidden
          ref={picker}
          value={'#' + rgb.map(hexByte).join('')}
          onChange={(e) => {
            parse(e.target.value.toUpperCase());
            setDraft(null);
          }}
        />
      </div>

      {invalid && <small className="color-error-hint">请输入 #RRGGBB 或 #AARRGGBB 格式。</small>}

      <div
        className="color-plane"
        role="application"
        aria-label="饱和度与明度拾色板"
        style={{ backgroundColor: pureHueColor }}
        onPointerDown={(e) => {
          e.currentTarget.setPointerCapture(e.pointerId);
          pickSv(e);
        }}
        onPointerMove={(e) => {
          if (e.currentTarget.hasPointerCapture(e.pointerId)) pickSv(e);
        }}
      >
        <span
          className="color-plane-thumb"
          style={{ left: `${hsv[1]}%`, bottom: `${hsv[2]}%` }}
        />
      </div>

      <div
        className="hue-bar"
        onPointerDown={(e) => {
          e.currentTarget.setPointerCapture(e.pointerId);
          pickHue(e);
        }}
        onPointerMove={(e) => {
          if (e.currentTarget.hasPointerCapture(e.pointerId)) pickHue(e);
        }}
      >
        <span
          className="hue-bar-thumb"
          style={{ left: `${(hsv[0] / 360) * 100}%`, backgroundColor: pureHueColor }}
        />
        <input
          className="hue-track-input"
          aria-label="色相"
          type="range"
          min={0}
          max={360}
          value={Math.round(hsv[0])}
          onChange={(e) => adjustHsv(0, Number(e.target.value))}
        />
      </div>

      <div className="alpha-row">
        <span className="alpha-label">透明度</span>
        <div
          className="alpha-track-wrap"
          style={{
            backgroundImage: `linear-gradient(to right, transparent, ${opaqueRgb}), repeating-conic-gradient(#d7d3dc 0 25%, #ffffff 0 50%)`,
          }}
        >
          <input
            aria-label="透明度"
            className="alpha-slider"
            type="range"
            min={0}
            max={255}
            value={alpha}
            onChange={(e) => {
              setDraft(null);
              setAlpha(Number(e.target.value));
            }}
          />
        </div>
        <output className="alpha-value timecode">{alpha}</output>
      </div>

      <div className="color-groups">
        <fieldset className="color-card">
          <legend>RGB</legend>
          <ChannelControl label="红 (R)" max={255} value={rgb[0]} change={(n) => adjustRgb(0, n)} />
          <ChannelControl label="绿 (G)" max={255} value={rgb[1]} change={(n) => adjustRgb(1, n)} />
          <ChannelControl label="蓝 (B)" max={255} value={rgb[2]} change={(n) => adjustRgb(2, n)} />
        </fieldset>
        <fieldset className="color-card">
          <legend>HSV</legend>
          <ChannelControl label="色相 (H)" max={360} value={hsv[0]} suffix="°" change={(n) => adjustHsv(0, n)} />
          <ChannelControl label="饱和度 (S)" max={100} value={hsv[1]} suffix="%" change={(n) => adjustHsv(1, n)} />
          <ChannelControl label="明度 (V)" max={100} value={hsv[2]} suffix="%" change={(n) => adjustHsv(2, n)} />
        </fieldset>
      </div>

      <div className="color-copy-bar">
        <PresetTooltip text={`复制 ${hex}`} placement="top">
          <button
            className="primary"
            disabled={invalid}
            onClick={() => void copyValue('HEX', hex)}
          >
            <MaterialIcon name="content_copy" size={16} />
            复制 HEX ({hex})
          </button>
        </PresetTooltip>
        {alpha === 255 && (
          <PresetTooltip text={`复制 ${hexArgb}`} placement="top">
            <button disabled={invalid} onClick={() => void copyValue('AARRGGBB', hexArgb)}>
              <MaterialIcon name="content_copy" size={16} />
              复制 #AARRGGBB
            </button>
          </PresetTooltip>
        )}
        <PresetTooltip text={`复制 ${rgbString}`} placement="top">
          <button disabled={invalid} onClick={() => void copyValue('RGB', rgbString)}>
            <MaterialIcon name="content_copy" size={16} />
            复制 RGB
          </button>
        </PresetTooltip>
        <PresetTooltip text={`复制 ${hsvString}`} placement="top">
          <button disabled={invalid} onClick={() => void copyValue('HSV', hsvString)}>
            <MaterialIcon name="content_copy" size={16} />
            复制 HSV
          </button>
        </PresetTooltip>
      </div>

      {toast && (
        <div role="status" className={`preset-floating-toast${toast.isError ? ' is-error' : ''}`}>
          <MaterialIcon name={toast.isError ? 'error' : 'check_circle'} size={18} />
          <span>{toast.text}</span>
        </div>
      )}
    </div>
  );
}
