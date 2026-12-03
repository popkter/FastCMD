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
    expect(await screen.findByRole('region',{name:'Edge drawer'})).toBeVisible();
    fireEvent.click(screen.getByRole('button',{name:'Pin launcher'}));
    await waitFor(() => expect(screen.getByRole('button',{name:'Pin launcher'})).toHaveAttribute('aria-pressed','true'));
    await act(() => call('launcher_set_style',{style:'decade'}));
    await screen.findByRole('region',{name:'Decade pack'});
    expect(screen.queryByRole('region',{name:'Edge drawer'})).toBeNull();
    fireEvent.click(screen.getByRole('button',{name:'Python version'}));
    fireEvent.click(screen.getByRole('button',{name:'Draw card'}));
    await waitFor(() => expect(open).toHaveBeenCalledWith(expect.stringContaining('toolId=custom.python'),'_blank'));
    await act(() => call('launcher_set_style',{style:'zio'}));
    await screen.findByRole('region',{name:'Zio dock'});
    expect(screen.queryByRole('region',{name:'Decade pack'})).toBeNull();
    fireEvent.change(screen.getByRole('searchbox'),{target:{value:'inventory'}});
    await waitFor(() => expect(screen.queryByRole('button',{name:/Repository status/})).toBeNull());
    fireEvent.click(screen.getByRole('button',{name:/Workspace inventory/}));
    fireEvent.click(await screen.findByRole('button',{name:'Recall all (2)'}));
    await waitFor(() => expect(windows.map(win => win.closed)).toEqual([true,true]));
    fireEvent.click(screen.getByRole('button',{name:'Close watch dock'}));
    expect(await screen.findByRole('button',{name:'Open watch dock'})).toBeVisible();
    expect(screen.queryByRole('searchbox')).toBeNull();
  } finally { open.mockRestore(); }
});
