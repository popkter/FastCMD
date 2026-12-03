import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';
import { call, reportError } from '../api/tauriClient';
import type { ThemeMode, ThemeSummary } from '../api/types';
import material from '../../../resources/themes/material3.json';
import { applyTheme, type ThemeDocument } from './themeTokens';

interface Selection { theme_mode: ThemeMode; theme_style: string }
interface ThemeContextValue extends Selection {
  themes: ThemeSummary[];
  change: (selection: Selection) => Promise<void>;
}
const ThemeContext = createContext<ThemeContextValue | null>(null);
export const useTheme = () => useContext(ThemeContext)!;
export function ThemeProvider({children}: {children: ReactNode}) {
  const [selection, setSelection] = useState<Selection>({theme_mode: 'system', theme_style: 'material3'});
  const [themes, setThemes] = useState<ThemeSummary[]>([]);
  useEffect(() => {
    let alive = true;
    Promise.all([call('get_config'), call('list_themes')]).then(([config, catalog]) => {
      if (alive) { setThemes(catalog); setSelection(config.appearance); }
    }).catch(reportError);
    return () => { alive = false; };
  }, []);
  useEffect(() => {
    let alive = true;
    let documentTheme: ThemeDocument = material;
    let style = 'material3';
    const media = window.matchMedia('(prefers-color-scheme: dark)');
    const paint = () => applyTheme(document.documentElement, documentTheme, style,
      selection.theme_mode === 'dark' || (selection.theme_mode === 'system' && media.matches));
    paint();
    call('get_theme_config', {themeId: selection.theme_style}).then(result => {
      if (!alive || !result || typeof result !== 'object' || !('darkColors' in result)) return;
      documentTheme = result as unknown as ThemeDocument; style = selection.theme_style; paint();
    }).catch(reportError);
    media.addEventListener('change', paint);
    return () => { alive = false; media.removeEventListener('change', paint); };
  }, [selection.theme_mode, selection.theme_style]);
  async function change(next: Selection) {
    const config = await call('get_config');
    await call('save_config', {config: {...config, appearance: {...config.appearance, ...next}}});
    setSelection(next);
  }
  return <ThemeContext.Provider value={{...selection, themes, change}}>{children}</ThemeContext.Provider>;
}
