import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import TerminalPage from './TerminalPage';
import { buildTerminalTheme, GROUP_COLORS, groupAccent } from './terminalTheme';

beforeEach(() => {
  localStorage.clear();
  document.documentElement.dataset.mode = 'light';
  document.documentElement.classList.remove('pt-glass');
  vi.stubGlobal('matchMedia', () => ({
    matches: false,
    addEventListener() {},
    removeEventListener() {},
  }));
  vi.stubGlobal(
    'ResizeObserver',
    class {
      observe() {}
      disconnect() {}
    },
  );
});

describe('TerminalPage', () => {
  it('auto-opens an initial shell tab, manages tabs and groups, and toggles layout', async () => {
    const user = userEvent.setup();
    render(<TerminalPage visible />);

    // Auto-creates the default group and first tab on first visit.
    await screen.findByRole('button', { name: '终端 1' });
    await screen.findByLabelText('终端会话');

    // Create a second tab from the toolbar.
    await user.click(screen.getByRole('button', { name: '新建标签' }));
    await screen.findByRole('button', { name: '终端 2' });

    // Rename the second tab via the tab action menu.
    await user.click(screen.getByRole('button', { name: '标签操作 终端 2' }));
    await user.click(await screen.findByRole('menuitem', { name: '重命名' }));
    const renameInput = screen.getByLabelText('标签名称');
    await user.clear(renameInput);
    await user.type(renameInput, '构建日志{enter}');
    await screen.findByRole('button', { name: '构建日志' });

    // Create a new group using the 8-swatch color picker dialog.
    await user.click(screen.getByRole('button', { name: '新建分组' }));
    const nameInput = await screen.findByPlaceholderText('分组名称（可选）');
    await user.type(nameInput, '调试组');
    await user.click(screen.getByRole('button', { name: '绿色' }));
    await user.click(screen.getByRole('button', { name: '保存' }));
    await screen.findByText('调试组');

    // Switch to vertical tab layout and verify sidebar + divider appear.
    await user.click(screen.getByRole('button', { name: '切换横/竖标签栏' }));
    await screen.findByRole('separator', { name: '调整终端侧栏宽度' });
    expect(screen.getByRole('button', { name: '新建终端' })).toBeVisible();

    // Close all tabs via keyboard and button -> legacy empty state appears.
    fireEvent.keyDown(window, { key: 'W', ctrlKey: true, shiftKey: true });
    await waitFor(() => {
      expect(screen.queryByRole('button', { name: '构建日志' })).toBeNull();
    });
    await user.click(screen.getByRole('button', { name: '关闭 终端 1' }));
    await screen.findByRole('heading', { name: '没有打开的终端' });
  });
});

describe('terminalTheme', () => {
  it('builds distinct light, dark, and transparent glass xterm themes', () => {
    document.documentElement.dataset.mode = 'light';
    document.documentElement.classList.remove('pt-glass');
    const light = buildTerminalTheme(document.documentElement);
    expect(light.background).toBe('#FFFFFF');
    expect(light.foreground).toBe('#0B0F17');

    document.documentElement.dataset.mode = 'dark';
    const dark = buildTerminalTheme(document.documentElement);
    expect(dark.background).toBe('#171C24');
    expect(dark.foreground).toBe('#E5E7EB');

    document.documentElement.classList.add('pt-glass');
    const glass = buildTerminalTheme(document.documentElement);
    expect(glass.background).toBe('#00000000');

    expect(GROUP_COLORS).toHaveLength(8);
    expect(groupAccent('blue', false)).toBe('#276dc4');
    expect(groupAccent('blue', true)).toBe('#8bbcff');
  });
});
