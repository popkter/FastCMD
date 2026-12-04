import { useEffect, useRef, useState, type ReactNode } from 'react';
import { openUrl, revealItemInDir } from '@tauri-apps/plugin-opener';
import { call, isDesktop, release, subscribe } from '../../api/tauriClient';
import { pickPath } from '../../api/desktop';
import type { LauncherStyle, ThemeMode } from '../../api/types';
import { useTheme } from '../../theme/ThemeProvider';
import { MaterialIcon } from '../../theme/MaterialIcon';
import appIcon from '../../../../resources/icons/app-icon-ui.png';
import { Tooltip } from '../../shared/Tooltip';
import { useAction } from '../../shared/useAction';
import { useLoad } from '../../shared/useLoad';
import { useDialogs } from '../../shell/dialogs';
import PluginManagerPanel from './PluginManagerPanel';
import UpdatePanel from './UpdatePanel';
import UserGuideDialog from './UserGuideDialog';
import { Segments } from './Segments';
import './settings.css';

function Appearance() {
  const theme = useTheme();
  const previous = useRef('material3');
  const [launcher, refresh] = useLoad('launcher-settings', () => call('launcher_get_state'), null);
  const {busy, run, message} = useAction();
  useEffect(() => release(subscribe('launcher://state', refresh)), [refresh]);
  function change(style: string, mode: ThemeMode) {
    if (theme.theme_style !== 'glass') previous.current = theme.theme_style;
    run(() => theme.change({theme_mode: mode, theme_style: style}));
  }
  async function chooseLauncher(style: LauncherStyle | 'off') {
    if (style !== 'off') await call('launcher_set_style', {style});
    await call('launcher_set_visible', {visible: style !== 'off'}); refresh();
  }
  const names: Record<string, string> = {material3: 'Material 3', winxp: 'WinXP', mario: 'Super Mario', glass: 'Glass'};
  return <><Segments label="主题模式" options={[['light', '浅色', 'light_mode'], ['dark', '深色', 'dark_mode'], ['system', '系统', 'computer']]}
    disabled={busy} value={theme.theme_mode} change={mode => change(theme.theme_style, mode)}/>
    <label className="setting-row">
      <span className="setting-copy"><span className="setting-label">Glass 液态玻璃</span><small className="setting-desc">启用毛玻璃折射与镜面高光质感</small></span>
      <input type="checkbox" role="switch" aria-label="Glass 液态玻璃" disabled={busy} checked={theme.theme_style === 'glass'}
        onChange={e => change(e.target.checked ? 'glass' : previous.current, theme.theme_mode)}/>
    </label>
    <label className="setting-row"><span className="setting-label">主题风格</span>
      <select disabled={busy} value={theme.theme_style} onChange={e => change(e.target.value, theme.theme_mode)}>
        {theme.themes.map(t => <option key={t.id} value={t.id}>{names[t.id] || t.name}</option>)}</select></label>
    {launcher && <Segments label="悬浮窗样式" options={[['off', '关闭', 'block'], ['default', '默认', 'widgets'], ['decade', 'Decade', 'style'], ['zio', 'ZIO', 'watch']]}
      disabled={busy} value={launcher.visible ? launcher.style : 'off'} change={s => run(() => chooseLauncher(s))}/>}
    <output>{message}</output></>;
}

function WorkspaceData() {
  const {busy, run, message} = useAction();
  const {confirm} = useDialogs();
  const [info] = useLoad('storage', () => call('get_app_info'), null);
  return <><div className="setting-row setting-row-stacked"><span className="setting-label">存储目录</span>
    <Tooltip content={info?.data_dir} maxWidth={440} placement="top">
      <button className="path-button" disabled={!info} onClick={() => run(async () => {
        if (info && isDesktop()) await revealItemInDir(info.data_dir);
        else if (info) return info.data_dir;
      })}><MaterialIcon name="folder_open" size={18}/><span>{info?.data_dir}</span></button>
    </Tooltip></div><div className="settings-buttons">
    <button disabled={busy} onClick={() => run(async () => {
      const source = await pickPath(true);
      if (!source || !await confirm('导入脚本', '从“' + source + '”导入脚本？同名文件将被替换。', '导入')) return;
      const backup = await call('import_workspace_backup', {source});
      window.dispatchEvent(new Event('workbench-library-changed'));
      return '导入完成，原工作区已备份到 ' + backup;
    })}><MaterialIcon name="file_download" size={18}/>导入脚本</button>
    <button disabled={busy} onClick={() => run(async () => {
      const target = await pickPath(true);
      if (target) { await call('export_workspace_backup', {target}); return '已导出到 ' + target; }
    })}><MaterialIcon name="file_upload" size={18}/>导出脚本</button></div><output>{message}</output></>;
}

function About() {
  const [info] = useLoad('app-info', () => call('get_app_info'), null);
  const [guide, setGuide] = useState(false);
  const {run, message} = useAction();
  const website = 'https://github.com/popkter/PopToolProject';
  function visit(url: string) {
    if (isDesktop()) run(() => openUrl(url));
    else window.open(url, '_blank', 'noopener,noreferrer');
  }
  return <><div className="row about-brand"><img width="40" height="40" src={appIcon} alt=""/>
    <div><strong>泡泡的工作台 · Pop’s Workbench</strong><p className="muted">脚本、设备与日常工具 · v{info?.version}</p></div></div>
    <div className="settings-buttons">{[['访问官网', 'public', website], ['GitHub', 'code', website], ['反馈问题', 'bug_report', website + '/issues']].map(([label, icon, url]) =>
      <button key={label} onClick={() => visit(url)}><MaterialIcon name={icon} size={18}/>{label}</button>)}
      <button onClick={() => setGuide(true)}><MaterialIcon name="menu_book" size={18}/>用户手册</button></div><output>{message}</output>
    {guide && <UserGuideDialog onClose={() => setGuide(false)}/>}</>;
}

function Card({title, description, icon, children}: {title: string; description: string; icon: string; children: ReactNode}) {
  return <section className="glass-surface settings-body"><header><span className="settings-icon"><MaterialIcon name={icon} size={24}/></span>
    <div><h2>{title}</h2><small>{description}</small></div></header>{children}</section>;
}

export default function SettingsPage() {
  return <div className="page settings-page"><div className="settings-grid">
    <div><Card title="外观与交互" description="选择主题，设置日常使用方式" icon="palette"><Appearance/></Card>
      <Card title="脚本与数据" description="查看本地目录，迁移和备份自定义脚本" icon="folder"><WorkspaceData/></Card>
      <Card title="应用更新" description="管理检查频率与版本渠道" icon="autorenew"><UpdatePanel/></Card></div>
    <div><Card title="运行环境" description="为 Python、Android 工具与 PowerShell 选择应用管理或本地环境" icon="extension"><PluginManagerPanel/></Card>
      <Card title="关于与帮助" description="应用信息、使用说明与问题反馈" icon="info"><About/></Card></div>
  </div></div>;
}
