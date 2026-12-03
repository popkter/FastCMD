import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { expect, it, vi } from 'vitest';
import { call } from '../api/tauriClient';
import type { Commands } from '../api/commands';
import { preview } from '../api/preview';
import { defaultConfig } from '../api/previewFixtures';
import { checkDue } from '../features/settings/updateSchedule';
import SettingsPage from '../features/settings/SettingsPage';
import { ThemeProvider } from '../theme/ThemeProvider';

it('persists appearance and launcher selections and loads the bundled guide on demand', async () => {
  localStorage.clear();
  vi.stubGlobal('matchMedia', () => ({matches:false,addEventListener() {},removeEventListener() {}}));
  const guide = vi.spyOn(preview as Pick<Commands,'get_user_guide'>,'get_user_guide');
  try {
    render(<ThemeProvider><SettingsPage/></ThemeProvider>);
    await screen.findByRole('option',{name:/glass/i});
    fireEvent.change(screen.getByLabelText('Theme'),{target:{value:'winxp'}});
    await waitFor(() => expect(document.documentElement.dataset.theme).toBe('winxp'));
    fireEvent.click(screen.getByLabelText('LiquidGlass'));
    await waitFor(() => expect(document.documentElement).toHaveClass('pt-glass'));
    fireEvent.click(screen.getByLabelText('LiquidGlass'));
    await waitFor(() => expect(document.documentElement.dataset.theme).toBe('winxp'));
    fireEvent.change(screen.getByLabelText('Color mode'),{target:{value:'dark'}});
    await waitFor(() => expect(document.documentElement.style.colorScheme).toBe('dark'));
    fireEvent.change(screen.getByLabelText('Floating launcher style'),{target:{value:'zio'}});
    await waitFor(async () => expect((await call('get_config')).floating_launcher.style).toBe('zio'));
    expect(guide).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole('button',{name:'About'}));
    fireEvent.click(screen.getByRole('button',{name:'Open user guide'}));
    await screen.findByText('你的脚本工作台');
    fireEvent.change(screen.getByLabelText('Guide section'),{target:{value:'syntax'}});
    expect(screen.getByText('自由输入')).toBeVisible();
    expect(guide).toHaveBeenCalledTimes(1);
    fireEvent.click(screen.getByRole('button',{name:'Close dialog'}));
    expect(screen.queryByRole('dialog')).toBeNull();
  } finally { guide.mockRestore(); }
});

it('applies local calendar boundaries to daily and weekly checks and checks once per startup', () => {
  const monday = new Date(2026, 8, 14, 0, 1);
  const sunday = new Date(2026, 8, 13, 23, 59);
  const settings = {...defaultConfig.update, last_auto_update_check_at:sunday.getTime()/1000};
  expect(checkDue({...settings,update_check_frequency:'daily'}, monday, true)).toBe(true);
  expect(checkDue({...settings,update_check_frequency:'weekly'}, monday, true)).toBe(true);
  expect(checkDue({...settings,update_check_frequency:'weekly'}, sunday, false)).toBe(false);
  expect(checkDue({...settings,update_check_frequency:'startup'}, monday, true)).toBe(false);
  expect(checkDue({...settings,update_check_frequency:'startup'}, monday, false)).toBe(true);
  expect(checkDue({...settings,update_check_frequency:'never'}, monday, false)).toBe(false);
});
