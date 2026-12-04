import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { expect, it, vi } from 'vitest';
import { call } from '../api/tauriClient';
import { rememberVideos } from '../api/browserVideos';
import { presets } from '../api/previewFixtures';
import PresetWorkspace from '../features/presets/PresetWorkspace';
import type { Commands } from '../api/commands';
import { preview } from '../api/preview';

const loaded = vi.hoisted(() => new Set<string>());
vi.mock('../features/presets/VideoPreviewWorkspace', async (original) => {
  loaded.add('VideoPreview');
  return await original();
});
vi.mock('../features/presets/RecordingWorkspace', async (original) => {
  loaded.add('AndroidRecording');
  return await original();
});
vi.mock('../features/presets/ScrcpyWorkspace', async (original) => {
  loaded.add('AndroidScrcpy');
  return await original();
});
vi.mock('../features/presets/ColorPickerWorkspace', async (original) => {
  loaded.add('Colors');
  return await original();
});

it('imports only visited presets, retaining keep-alive views and disposing transient ones', async () => {
  const workspace = (id: string) => <PresetWorkspace presets={presets} selected={id} />;
  const view = render(workspace(''));
  expect(loaded.size).toBe(0);
  view.rerender(workspace('preset.colors'));
  const hex = await screen.findByLabelText('HEX');
  fireEvent.change(hex, { target: { value: '#804080C0' } });
  expect(screen.getByRole('slider', { name: /透明度/ })).toHaveValue('128');
  expect([...loaded]).toEqual(['Colors']);

  view.rerender(workspace('preset.video_preview'));
  const drawer = await screen.findByRole('button', { name: /播放列表/ });
  fireEvent.click(drawer);
  expect(screen.queryByLabelText('HEX')).toBeNull();
  expect(loaded.size).toBe(2);

  view.rerender(workspace('preset.android.recording'));
  await screen.findByRole('heading', { name: '屏幕录制' });
  expect(drawer).not.toBeVisible();
  expect(loaded.has('AndroidScrcpy')).toBe(false);
  view.rerender(workspace('preset.android.scrcpy'));
  await screen.findByRole('heading', { name: '安卓投屏' });
  expect(loaded).toEqual(new Set(['VideoPreview', 'AndroidRecording', 'AndroidScrcpy', 'Colors']));
  expect(presets.map((p) => p.component_key).sort()).toEqual([...loaded].sort());

  view.rerender(workspace('preset.video_preview'));
  expect(drawer).toBeVisible();
  expect(drawer).toHaveAttribute('aria-expanded', 'true');
  view.rerender(workspace('preset.colors'));
  expect(await screen.findByLabelText('HEX')).not.toHaveValue('#804080C0');
});

it('launches mirroring with the selected device and its enumerated display', async () => {
  const android = preview as Pick<
    Commands,
    'android_list_devices' | 'android_list_displays' | 'run_tool'
  >;
  const devices = vi.spyOn(android, 'android_list_devices').mockResolvedValue(
    ['one', 'two'].map((serial) => ({
      serial,
      state: 'device',
      model: null,
      device: null,
      product: null,
      transport_id: null,
    })),
  );
  const displays = vi
    .spyOn(android, 'android_list_displays')
    .mockImplementation(async ({ serial }) => [
      { id: serial === 'one' ? 0 : 9, name: 'External', resolution: null },
    ]);
  const start = vi.spyOn(android, 'run_tool').mockResolvedValue({ decision: 'start_scrcpy' });
  try {
    render(<PresetWorkspace presets={presets} selected="preset.android.scrcpy" />);
    await screen.findByRole('option', { name: 'one' });
    fireEvent.change(screen.getByLabelText('Android 设备'), { target: { value: 'two' } });
    await screen.findByRole('option', { name: /9 · External/ });
    fireEvent.click(screen.getByRole('button', { name: '开始投屏' }));
    await waitFor(() =>
      expect(start).toHaveBeenCalledWith({
        toolId: 'preset.android.scrcpy',
        values: { __android_device__: 'two', displayId: 9 },
      }),
    );
  } finally {
    devices.mockRestore();
    displays.mockRestore();
    start.mockRestore();
  }
});

it('falls back to primary display 0 when display enumeration returns empty', async () => {
  const android = preview as Pick<
    Commands,
    'android_list_devices' | 'android_list_displays' | 'run_tool'
  >;
  const devices = vi.spyOn(android, 'android_list_devices').mockResolvedValue([
    {
      serial: 'pixel-9',
      state: 'device',
      model: 'Pixel_9',
      device: null,
      product: null,
      transport_id: null,
    },
  ]);
  const displays = vi.spyOn(android, 'android_list_displays').mockResolvedValue([]);
  const start = vi.spyOn(android, 'run_tool').mockResolvedValue({ decision: 'start_scrcpy' });
  try {
    render(<PresetWorkspace presets={presets} selected="preset.android.scrcpy" />);
    await screen.findByRole('option', { name: /Pixel_9/ });
    fireEvent.click(screen.getByRole('button', { name: '开始投屏' }));
    await waitFor(() =>
      expect(start).toHaveBeenCalledWith({
        toolId: 'preset.android.scrcpy',
        values: { __android_device__: 'pixel-9', displayId: 0 },
      }),
    );
  } finally {
    devices.mockRestore();
    displays.mockRestore();
    start.mockRestore();
  }
});

it('copies HEX, RGB, and HSV values with feedback in the interactive color picker', async () => {
  const writeText = vi.fn().mockResolvedValue(undefined);
  Object.defineProperty(navigator, 'clipboard', {
    configurable: true,
    value: { writeText },
  });
  render(<PresetWorkspace presets={presets} selected="preset.colors" />);
  const hex = await screen.findByLabelText('HEX');
  fireEvent.change(hex, { target: { value: '#112233' } });
  fireEvent.click(screen.getByRole('button', { name: /复制 HEX/ }));
  await waitFor(() => expect(writeText).toHaveBeenCalledWith('#112233'));
  expect(await screen.findByText(/已复制 HEX：#112233/)).toBeVisible();
  fireEvent.click(screen.getByRole('button', { name: '复制 RGB' }));
  await waitFor(() => expect(writeText).toHaveBeenCalledWith('rgb(17, 34, 51)'));
});

it('resumes the selected playlist entry and sends transport controls to its media element', async () => {
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue(undefined);
  const pause = vi.spyOn(HTMLMediaElement.prototype, 'pause').mockImplementation(() => {});
  const context = vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue(null);
  try {
    await call('video_add_files', { files: ['one.mp4', 'two.mp4'] });
    const view = render(<PresetWorkspace presets={presets} selected="preset.video_preview" />);
    fireEvent.click(await screen.findByRole('button', { name: '播放列表（2）' }));
    function loadMedia() {
      const video = view.container.querySelector('video')!;
      Object.defineProperty(video, 'duration', { configurable: true, value: 10 });
      fireEvent.loadedMetadata(video);
      fireEvent.loadedData(video);
      return video;
    }
    const first = loadMedia();
    fireEvent.change(screen.getByLabelText('拖动时间轴'), { target: { value: '3.75' } });
    fireEvent.seeked(first);
    await waitFor(async () =>
      expect((await call('video_get_state')).playback.position).toBe(3.75),
    );
    fireEvent.click(screen.getByRole('button', { name: /^two.mp4/ }));
    await waitFor(() => expect(first.isConnected).toBe(false));
    const second = loadMedia();
    expect(second.currentTime).toBe(0);
    fireEvent.click(screen.getByRole('button', { name: '播放' }));
    await waitFor(() => expect(play).toHaveBeenCalled());
    fireEvent.change(screen.getByLabelText('音量'), { target: { value: '.4' } });
    await waitFor(() => expect(second.volume).toBe(0.4));
    fireEvent.keyDown(window, { key: 'ArrowRight' });
    await waitFor(() => expect(second.currentTime).toBeCloseTo(1 / 30));
    fireEvent.click(screen.getByRole('button', { name: /^one.mp4/ }));
    await waitFor(() => expect(second.isConnected).toBe(false));
    expect(loadMedia().currentTime).toBe(3.75);
    view.unmount();
  } finally {
    await act(async () => {
      while ((await call('video_get_state')).playlist.playlist.length) {
        await call('video_remove', { index: 0 });
      }
    });
    play.mockRestore();
    pause.mockRestore();
    context.mockRestore();
  }
});

it('remounts the video element without crossOrigin on initial media load error', async () => {
  const context = vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue(null);
  const origCreate = URL.createObjectURL;
  const origRevoke = URL.revokeObjectURL;
  Object.defineProperty(URL, 'createObjectURL', {
    configurable: true,
    value: vi.fn(() => 'blob:cors-test'),
  });
  Object.defineProperty(URL, 'revokeObjectURL', {
    configurable: true,
    value: vi.fn(),
  });
  try {
    const files = rememberVideos([new File(['demo'], 'cors-test.mp4', { type: 'video/mp4' })]);
    await call('video_add_files', { files });
    const view = render(<PresetWorkspace presets={presets} selected="preset.video_preview" />);
    const initial = await waitFor(() => {
      const el = view.container.querySelector('video');
      expect(el).not.toBeNull();
      expect(el?.getAttribute('src')).toBe('blob:cors-test');
      return el!;
    });
    expect(initial.getAttribute('crossorigin')).toBe('anonymous');
    fireEvent.error(initial);
    const retried = await waitFor(() => {
      const el = view.container.querySelector('video');
      expect(el).not.toBeNull();
      expect(el).not.toBe(initial);
      return el!;
    });
    expect(retried.getAttribute('crossorigin')).toBeNull();
    fireEvent.error(retried);
    expect(await screen.findByText(/无法直接解码此视频格式/)).toBeVisible();
    view.unmount();
  } finally {
    await act(async () => {
      while ((await call('video_get_state')).playlist.playlist.length) {
        await call('video_remove', { index: 0 });
      }
    });
    Object.defineProperty(URL, 'createObjectURL', { configurable: true, value: origCreate });
    Object.defineProperty(URL, 'revokeObjectURL', { configurable: true, value: origRevoke });
    context.mockRestore();
  }
});
