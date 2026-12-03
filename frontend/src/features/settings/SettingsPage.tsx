import { useState } from 'react';
import { Palette } from 'lucide-react';
import { useTheme } from '../../theme/ThemeProvider';
import { reportError } from '../../api/tauriClient';
import type { ThemeMode } from '../../api/types';
import { GlassSurface } from '../../shared/GlassSurface';

export default function SettingsPage() {
  const theme = useTheme();
  const [busy, setBusy] = useState(false);
  async function update(style: string, mode: ThemeMode) {
    setBusy(true);
    try { await theme.change({theme_style: style, theme_mode: mode}); }
    catch (e) { reportError(e); } finally { setBusy(false); }
  }
  return <section className="page"><header className="page-heading"><h1>Settings</h1></header>
    <GlassSurface className="settings-panel"><h2><Palette size={20}/> Appearance</h2><div className="fields">
      <label>Theme<select disabled={busy} value={theme.theme_style} onChange={e => update(e.target.value, theme.theme_mode)}>
        {theme.themes.map(t => <option key={t.id} value={t.id}>{t.name}</option>)}</select></label>
      <label>Color mode<select disabled={busy} value={theme.theme_mode} onChange={e => update(theme.theme_style, e.target.value as ThemeMode)}>
        <option value="system">System</option><option value="light">Light</option><option value="dark">Dark</option></select></label>
    </div></GlassSurface></section>;
}
