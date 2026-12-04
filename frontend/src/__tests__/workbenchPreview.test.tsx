import { act, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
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
  const toolbar = within(screen.getByRole('banner',{name:'标题栏'}));
  await screen.findByRole('heading',{name:'工作区文件列表'});
  const run = toolbar.getByRole('button', {name: '运行脚本'});
  expect(screen.getByRole('button',{name:'展开'})).toHaveAttribute('aria-expanded','false');
  await user.click(run);
  await screen.findByText(/预览运行 · 工作区文件列表/);
  await user.click(toolbar.getByRole('button', {name: '停止运行'}));
  await user.click(screen.getByRole('button', {name: '清空'}));
  await screen.findByText('等待脚本输出…');
  const delta: ConsoleDelta = {tool_id: 'custom.inventory', reset: true, trimmed_count: 0,
    appended: Array.from({length: 10000}, (_, i) => ({seq: i + 50, text: String(i), stream: 'stdout'}))};
  act(() => { window.dispatchEvent(new CustomEvent('console://delta', {detail: delta})); });
  expect(screen.getByText('10,000 行')).toBeVisible();
  expect(container.querySelectorAll('.log-line').length).toBeLessThan(30);
  await user.click(screen.getByRole('button',{name:'收起'}));
  expect(screen.getByLabelText('控制台日志')).not.toBeVisible();
  await user.click(screen.getByRole('button',{name:'展开'}));
  expect(screen.getByText('10,000 行')).toBeVisible();
  await user.click(screen.getByRole('button', {name: '设置'}));
  await user.selectOptions(await screen.findByLabelText('主题风格'), 'glass');
  await waitFor(() => expect(document.documentElement).toHaveClass('pt-glass'));
  fireEvent.keyDown(window, {key: 'f', ctrlKey: true});
  expect(screen.getByRole('searchbox')).toHaveFocus();
});

it('restores independent card and launcher entry points', async () => {
  window.history.replaceState({}, '', '?mode=card&toolId=custom.python');
  const card = mount();
  expect(await screen.findByRole('heading', {name: 'Python 版本'})).toBeVisible();
  expect(screen.queryByRole('navigation', {name: '工作台'})).toBeNull();
  card.unmount();
  window.history.replaceState({}, '', '?mode=launcher');
  mount();
  expect(await screen.findByRole('button', {name: 'Python 版本'})).toBeVisible();
});

it('delivers a prompt emitted before the terminal view attaches and routes subsequent input by tab ID', async () => {
  const stream = new TerminalStream();
  const disconnect = await stream.connect();
  try {
    const groupId = await call('terminal_create_group', {title: 'Tests', color: 'teal'});
    const tabId = await call('terminal_create_tab', {groupId, spec: {title: 'Shell', active: true, directory: ''}});
    const output = vi.fn();
    const detach = stream.attach(tabId, output);
    expect(output).toHaveBeenCalledWith('浏览器预览终端\r\n$ ');
    await call('terminal_write_input', {tabId, data:'hello'});
    expect(output).toHaveBeenLastCalledWith('hello');
    await call('terminal_rename_tab', {tabId, title: 'Build'});
    const groups = await call('terminal_list_tabs');
    expect(groups.find(g => g.id === groupId)?.tabs[0].title).toBe('Build');
    detach();
    await call('terminal_close_tab', {tabId});
  } finally { disconnect(); }
});

it('keeps title actions scoped to the active route and switches terminal tab orientation', async () => {
  mount();
  const bar = within(screen.getByRole('banner',{name:'标题栏'}));
  await screen.findByRole('heading',{name:'工作区文件列表'});
  fireEvent.keyDown(window,{altKey:true,key:'1'});
  expect(bar.getByRole('navigation',{name:'终端分组'})).toBeVisible();
  expect(bar.queryByRole('button',{name:'运行脚本'})).toBeNull();
  fireEvent.click(bar.getByRole('button',{name:'切换横/竖标签栏'}));
  await waitFor(() => expect(bar.queryByRole('navigation')).toBeNull());
  expect(within(screen.getByRole('main')).getByRole('navigation',{name:'终端分组'})).toBeVisible();
  fireEvent.keyDown(window,{altKey:true,key:'3'});
  expect(await bar.findByRole('button',{name:'打开视频'})).toBeVisible();
  fireEvent.click(screen.getByRole('button',{name:'屏幕录制'}));
  expect(await bar.findByRole('button',{name:'开始记录'})).toBeDisabled();
  expect(bar.queryByRole('button',{name:'打开视频'})).toBeNull();
  fireEvent.keyDown(window,{altKey:true,key:'2'});
  expect(bar.getByRole('button',{name:'编辑脚本'})).toBeEnabled();
  expect(bar.queryByRole('button',{name:'开始记录'})).toBeNull();
});

it('resolves clipboard conflicts by replacing the selected revision or keeping a copy', async () => {
  const user = userEvent.setup();
  mount();
  await screen.findByRole('heading',{name:'工作区文件列表'});
  const payload = JSON.parse(await call('export_script_clipboard',{toolId:'custom.python'}));
  payload.tool.title = '解释器版本';
  await navigator.clipboard.writeText(JSON.stringify(payload));
  const bar = within(screen.getByRole('banner',{name:'标题栏'}));
  await user.click(bar.getByRole('button',{name:'导入'}));
  await user.click(await screen.findByRole('button',{name:'确认替换'}));
  await screen.findByRole('heading',{name:'解释器版本'});
  expect((await call('get_tool',{toolId:'custom.python'})).revision).toBe(2);
  await user.click(bar.getByRole('button',{name:'导入'}));
  await user.click(await screen.findByRole('button',{name:'导入副本'}));
  await waitFor(async () => expect((await call('list_tools',{})).filter(t => t.title === '解释器版本')).toHaveLength(2));
});
