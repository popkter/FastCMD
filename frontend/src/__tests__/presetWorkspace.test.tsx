import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { expect, it, vi } from 'vitest';
import { call } from '../api/tauriClient';
import { presets } from '../api/previewFixtures';
import PresetWorkspace from '../features/presets/PresetWorkspace';
import type { Commands } from '../api/commands';
import { preview } from '../api/preview';

const loaded = vi.hoisted(() => new Set<string>());
vi.mock('../features/presets/VideoPreviewWorkspace', async original => { loaded.add('VideoPreview'); return await original(); });
vi.mock('../features/presets/RecordingWorkspace', async original => { loaded.add('AndroidRecording'); return await original(); });
vi.mock('../features/presets/ScrcpyWorkspace', async original => { loaded.add('AndroidScrcpy'); return await original(); });
vi.mock('../features/presets/ColorPickerWorkspace', async original => { loaded.add('Colors'); return await original(); });

it('imports only visited presets, retaining keep-alive views and disposing transient ones', async () => {
  const workspace = (id: string) => <PresetWorkspace presets={presets} selected={id}/>;
  const view = render(workspace(''));
  expect(loaded.size).toBe(0);
  view.rerender(workspace('preset.colors'));
  const hex = await screen.findByLabelText('HEX');
  fireEvent.change(hex,{target:{value:'#804080C0'}});
  expect(screen.getByRole('slider',{name:/Alpha/})).toHaveValue('128');
  expect([...loaded]).toEqual(['Colors']);

  view.rerender(workspace('preset.video_preview'));
  const drawer = await screen.findByRole('button',{name:/Playlist/});
  fireEvent.click(drawer);
  expect(screen.queryByLabelText('HEX')).toBeNull();
  expect(loaded.size).toBe(2);

  view.rerender(workspace('preset.android.recording'));
  await screen.findByRole('heading',{name:'Android recording'});
  expect(drawer).not.toBeVisible();
  expect(loaded.has('AndroidScrcpy')).toBe(false);
  view.rerender(workspace('preset.android.scrcpy'));
  await screen.findByRole('heading',{name:'Android mirroring'});
  expect(loaded).toEqual(new Set(['VideoPreview','AndroidRecording','AndroidScrcpy','Colors']));
  expect(presets.map(p => p.component_key).sort()).toEqual([...loaded].sort());

  view.rerender(workspace('preset.video_preview'));
  expect(drawer).toBeVisible();
  expect(drawer).toHaveAttribute('aria-expanded','true');
  view.rerender(workspace('preset.colors'));
  expect(await screen.findByLabelText('HEX')).not.toHaveValue('#804080C0');
});

it('launches mirroring with the selected device and its enumerated display', async () => {
  const android = preview as Pick<Commands,'android_list_devices' | 'android_list_displays' | 'run_tool'>;
  const devices = vi.spyOn(android,'android_list_devices').mockResolvedValue(['one','two'].map(serial => ({
    serial,state:'device',model:null,device:null,product:null,transport_id:null,
  })));
  const displays = vi.spyOn(android,'android_list_displays').mockImplementation(async ({serial}) => [{id:serial==='one'?0:9,name:'External',resolution:null}]);
  const start = vi.spyOn(android,'run_tool').mockResolvedValue({decision:'start_scrcpy'});
  try {
    render(<PresetWorkspace presets={presets} selected="preset.android.scrcpy"/>);
    await screen.findByRole('option',{name:'one'});
    fireEvent.change(screen.getByLabelText('Android device'),{target:{value:'two'}});
    await screen.findByRole('option',{name:/9 · External/});
    fireEvent.click(screen.getByRole('button',{name:'Start mirroring'}));
    await waitFor(() => expect(start).toHaveBeenCalledWith({toolId:'preset.android.scrcpy',values:{__android_device__:'two',displayId:9}}));
  } finally { devices.mockRestore(); displays.mockRestore(); start.mockRestore(); }
});

it('resumes the selected playlist entry and sends transport controls to its media element', async () => {
  const play = vi.spyOn(HTMLMediaElement.prototype,'play').mockResolvedValue(undefined);
  const pause = vi.spyOn(HTMLMediaElement.prototype,'pause').mockImplementation(() => {});
  const context = vi.spyOn(HTMLCanvasElement.prototype,'getContext').mockReturnValue(null);
  try {
    await call('video_add_files',{files:['one.mp4','two.mp4']});
    const view = render(<PresetWorkspace presets={presets} selected="preset.video_preview"/>);
    fireEvent.click(await screen.findByRole('button',{name:'Playlist (2)'}));
    function loadMedia() {
      const video = view.container.querySelector('video')!;
      Object.defineProperty(video,'duration',{configurable:true,value:10});
      fireEvent.loadedMetadata(video);
      fireEvent.loadedData(video);
      return video;
    }
    const first = loadMedia();
    fireEvent.change(screen.getByLabelText('Scrub timeline'),{target:{value:'3.75'}});
    fireEvent.seeked(first);
    await waitFor(async () => expect((await call('video_get_state')).playback.position).toBe(3.75));
    fireEvent.click(screen.getByRole('button',{name:/^two.mp4/}));
    await waitFor(() => expect(first.isConnected).toBe(false));
    const second = loadMedia();
    expect(second.currentTime).toBe(0);
    fireEvent.click(screen.getByRole('button',{name:'Play'}));
    await waitFor(() => expect(play).toHaveBeenCalled());
    fireEvent.change(screen.getByLabelText('Volume'),{target:{value:'.4'}});
    await waitFor(() => expect(second.volume).toBe(.4));
    fireEvent.keyDown(window,{key:'ArrowRight'});
    await waitFor(() => expect(second.currentTime).toBeCloseTo(1/30));
    fireEvent.click(screen.getByRole('button',{name:/^one.mp4/}));
    await waitFor(() => expect(second.isConnected).toBe(false));
    expect(loadMedia().currentTime).toBe(3.75);
    view.unmount();
  } finally {
    await act(async () => {
      while ((await call('video_get_state')).playlist.playlist.length) await call('video_remove',{index:0});
    });
    play.mockRestore(); pause.mockRestore(); context.mockRestore();
  }
});
