import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { expect, it, vi } from 'vitest';
import { call } from '../api/tauriClient';
import FloatingLauncherHost from '../features/launcher/FloatingLauncherHost';

it('switches event-driven strategies, draws independent cards, and recalls them from the dock', async () => {
  localStorage.clear();
  const windows: {closed:boolean; close: () => void}[] = [];
  const open = vi.spyOn(window,'open').mockImplementation(() => {
    const win = {closed:false,close() { this.closed=true; }};
    windows.push(win); return win as Window;
  });
  try {
    render(<FloatingLauncherHost/>);
    expect(await screen.findByRole('region',{name:'默认悬浮窗'})).toBeVisible();
    fireEvent.click(screen.getByRole('button',{name:'置顶'}));
    await waitFor(() => expect(screen.getByRole('button',{name:'置顶'})).toHaveAttribute('aria-pressed','true'));
    await act(() => call('launcher_set_style',{style:'decade'}));
    await screen.findByRole('region',{name:'Decade 卡盒'});
    expect(screen.queryByRole('region',{name:'默认悬浮窗'})).toBeNull();
    fireEvent.click(screen.getByRole('button',{name:'Python 版本'}));
    fireEvent.click(screen.getByRole('button',{name:'抽取卡片'}));
    await waitFor(() => expect(open).toHaveBeenCalledWith(expect.stringContaining('toolId=custom.python'),'_blank'));
    await act(() => call('launcher_set_style',{style:'zio'}));
    await screen.findByRole('region',{name:'ZIO 脚本腰带'});
    expect(screen.queryByRole('region',{name:'Decade 卡盒'})).toBeNull();
    fireEvent.change(screen.getByRole('searchbox'),{target:{value:'文件列表'}});
    await waitFor(() => expect(screen.queryByRole('button',{name:/仓库状态/})).toBeNull());
    fireEvent.click(screen.getByRole('button',{name:/工作区文件列表/}));
    fireEvent.click(await screen.findByRole('button',{name:'回收（2）'}));
    await waitFor(() => expect(windows.map(win => win.closed)).toEqual([true,true]));
    fireEvent.click(screen.getByRole('button',{name:'收起腰带'}));
    expect(await screen.findByRole('button',{name:'展开腰带'})).toBeVisible();
    expect(screen.queryByRole('searchbox')).toBeNull();
  } finally { open.mockRestore(); }
});
