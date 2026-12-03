import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, expect, it, vi } from 'vitest';
import { MainWindow } from '../shell/MainWindow';
import { ThemeProvider } from '../theme/ThemeProvider';
import { call } from '../api/tauriClient';
import { TerminalStream } from '../features/terminal/terminalStream';
import type { ConsoleDelta } from '../api/types';

beforeEach(() => {
  window.history.replaceState({}, '', '/');
  localStorage.clear();
  vi.stubGlobal('matchMedia', () => ({matches: false, addEventListener() {}, removeEventListener() {}}));
  vi.stubGlobal('ResizeObserver', class { observe() {} disconnect() {} });
});
const mount = () => render(<ThemeProvider><MainWindow/></ThemeProvider>);

it('runs and stops a preview script, windows a large delta, and navigates to glass settings', async () => {
  const user = userEvent.setup();
  const {container} = mount();
  const run = await screen.findByRole('button', {name: 'Run script'});
  await user.click(run);
  await screen.findByText(/Preview run · Workspace inventory/);
  await user.click(screen.getByRole('button', {name: 'Stop'}));
  await user.click(screen.getByRole('button', {name: 'Clear console'}));
  await screen.findByText('Waiting for output…');
  const delta: ConsoleDelta = {tool_id: 'custom.inventory', reset: true, trimmed_count: 0,
    appended: Array.from({length: 10000}, (_, i) => ({seq: i + 50, text: String(i), stream: 'stdout'}))};
  act(() => { window.dispatchEvent(new CustomEvent('console://delta', {detail: delta})); });
  expect(screen.getByText('10,000 lines')).toBeVisible();
  expect(container.querySelectorAll('.log-line').length).toBeLessThan(30);
  await user.click(screen.getByRole('button', {name: 'Settings'}));
  await user.selectOptions(await screen.findByLabelText('Theme'), 'glass');
  await waitFor(() => expect(document.documentElement).toHaveClass('pt-glass'));
  fireEvent.keyDown(window, {key: 'f', ctrlKey: true});
  expect(screen.getByRole('searchbox')).toHaveFocus();
});

it('restores independent card and launcher entry points', async () => {
  window.history.replaceState({}, '', '?mode=card&toolId=custom.python');
  const card = mount();
  expect(await screen.findByRole('heading', {name: 'Python version'})).toBeVisible();
  expect(screen.queryByRole('navigation', {name: 'Workbench'})).toBeNull();
  card.unmount();
  window.history.replaceState({}, '', '?mode=launcher');
  mount();
  expect(await screen.findByRole('button', {name: 'Python version'})).toBeVisible();
});

it('delivers a prompt emitted before the terminal view attaches and routes subsequent input by tab ID', async () => {
  const stream = new TerminalStream();
  const disconnect = await stream.connect();
  try {
    const groupId = await call('terminal_create_group', {title: 'Tests', color: 'teal'});
    const tabId = await call('terminal_create_tab', {groupId, spec: {title: 'Shell', active: true, directory: ''}});
    const output = vi.fn();
    const detach = stream.attach(tabId, output);
    expect(output).toHaveBeenCalledWith('Browser preview terminal\r\n$ ');
    await call('terminal_write_input', {tabId, data:'hello'});
    expect(output).toHaveBeenLastCalledWith('hello');
    await call('terminal_rename_tab', {tabId, title: 'Build'});
    const groups = await call('terminal_list_tabs');
    expect(groups.find(g => g.id === groupId)?.tabs[0].title).toBe('Build');
    detach();
    await call('terminal_close_tab', {tabId});
  } finally { disconnect(); }
});
