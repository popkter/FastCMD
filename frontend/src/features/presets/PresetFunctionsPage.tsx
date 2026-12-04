import { useRef, useState } from 'react';
import { call } from '../../api/tauriClient';
import { useLoad } from '../../shared/useLoad';
import { Splitter } from '../../shared/Splitter';
import { MaterialIcon } from '../../theme/MaterialIcon';
import PresetWorkspace from './PresetWorkspace';
import './presets.css';

const entries = {
  VideoPreview: ['视频预览','播放本地视频，放大时间轴查看连续逐帧画面，支持拖放导入与播放列表','video_library'],
  AndroidRecording: ['屏幕录制','同时录制 Android 设备画面、系统声音、麦克风并截取 logcat 日志','videocam'],
  AndroidScrcpy: ['安卓投屏','查看并控制 Android 设备','cast'],
  Colors: ['调色盘','预览并转换常用颜色值','palette'],
} as const;
export default function PresetFunctionsPage({selected, select, visible}: {
  selected: string; select: (id: string) => void; visible: boolean;
}) {
  const [presets] = useLoad('presets', () => call('list_presets'), []);
  const [width, resize] = useState(288);
  const [query,search] = useState('');
  const page = useRef<HTMLElement>(null);
  const current = presets.find(p => p.tool_id === selected) ?? presets[0];
  return <section ref={page} className="page preset-page" hidden={!visible}>
    <aside className="preset-list glass-surface" style={{width}} aria-label="预设功能">
      <label className="search"><MaterialIcon name="search" size={18}/><input aria-label="搜索预设" type="search" placeholder="搜索预设名称或描述..." value={query} onChange={e => search(e.target.value)}/></label>
      <h3>其他预设</h3>{presets.map(p => {
      const entry = entries[p.component_key as keyof typeof entries];
      if (!entry || !(entry.join(' ') + p.command).toLowerCase().includes(query.trim().toLowerCase())) return null;
      const [name,description,icon] = entry;
      return <button key={p.tool_id} aria-label={name} aria-pressed={p === current} title={name} onClick={() => select(p.tool_id)}>
        <span className="runtime-icon"><MaterialIcon name={icon}/></span><span><strong>{name}</strong><small>{description}</small></span>
        <MaterialIcon name="chevron_right" size={16}/></button>;
    })}</aside>
    <Splitter vertical label="调整预设列表宽度" value={width} min={78} max={Math.max(288,(page.current?.clientWidth || 1000)*.46)} onChange={resize}/>
    <PresetWorkspace presets={presets} selected={visible ? current?.tool_id ?? '' : ''}/>
  </section>;
}
