import { DialogProvider } from '../shell/dialogs';
import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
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
    render(<ThemeProvider><DialogProvider><SettingsPage/></DialogProvider></ThemeProvider>);
    await screen.findByRole('option',{name:/glass/i});
    fireEvent.change(screen.getByLabelText('主题风格'),{target:{value:'winxp'}});
    await waitFor(() => expect(document.documentElement.dataset.theme).toBe('winxp'));
    fireEvent.click(screen.getByLabelText('Glass 液态玻璃'));
    await waitFor(() => expect(document.documentElement).toHaveClass('pt-glass'));
    fireEvent.click(screen.getByLabelText('Glass 液态玻璃'));
    await waitFor(() => expect(document.documentElement.dataset.theme).toBe('winxp'));
    fireEvent.click(screen.getByRole('button',{name:'深色'}));
    await waitFor(() => expect(document.documentElement.style.colorScheme).toBe('dark'));
    fireEvent.click(screen.getByRole('button',{name:'ZIO'}));
    await waitFor(async () => expect((await call('get_config')).floating_launcher.style).toBe('zio'));
    const launcher = screen.getByRole('group',{name:'悬浮窗样式'});
    fireEvent.click(within(launcher).getByRole('button',{name:'关闭'}));
    await waitFor(async () => expect((await call('launcher_get_state')).visible).toBe(false));
    fireEvent.click(screen.getByRole('switch',{name:'自动检查更新'}));
    await waitFor(async () => expect((await call('get_config')).update.update_check_frequency).toBe('never'));
    fireEvent.click(screen.getByRole('button',{name:'每次启动'}));
    await waitFor(async () => expect((await call('get_config')).update.update_check_frequency).toBe('startup'));
    expect(guide).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole('button',{name:'用户手册'}));
    await screen.findByText('你的脚本工作台');
    fireEvent.change(screen.getByLabelText('手册章节'),{target:{value:'syntax'}});
    expect(screen.getByText('自由输入')).toBeVisible();
    expect(guide).toHaveBeenCalledTimes(1);
    fireEvent.click(screen.getByRole('button',{name:'关闭对话框'}));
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
