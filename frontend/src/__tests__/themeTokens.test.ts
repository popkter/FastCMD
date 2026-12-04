import { createElement } from 'react';
import { act, fireEvent, render, screen } from '@testing-library/react';
import { expect, it, vi } from 'vitest';
import glass from '../../../resources/themes/glass.json';
import material from '../../../resources/themes/material3.json';
import mario from '../../../resources/themes/mario.json';
import winxp from '../../../resources/themes/winxp.json';
import { Tooltip } from '../shared/Tooltip';
import { hasMaterialIcon, MaterialIcon } from '../theme/MaterialIcon';
import { applyTheme } from '../theme/themeTokens';

it.each([['glass', glass], ['mario', mario], ['winxp', winxp]] as const)('applies both %s palettes and all radii', (id, theme) => {
  const root = document.createElement('div');
  for (const dark of [false, true]) {
    applyTheme(root, theme, id, dark);
    for (const [key, color] of Object.entries(dark ? theme.darkColors : theme.colors)) {
      const expected = color.length === 9 ? '#' + color.slice(3) + color.slice(1, 3) : color;
      expect(root.style.getPropertyValue('--pt-' + key.replace(/[A-Z]/g, c => '-' + c.toLowerCase()))).toBe(expected);
    }
    for (const [key, value] of Object.entries(theme.radius)) expect(root.style.getPropertyValue('--pt-radius-' + key)).toBe(value + 'px');
    expect(root.classList.contains('pt-glass')).toBe(id === 'glass');
    expect(root.style.colorScheme).toBe(dark ? 'dark' : 'light');
  }
});

it('removes glass styling and glass-only tokens when switching themes', () => {
  const root = document.documentElement;
  applyTheme(root, glass, 'glass', true);
  expect(root).toHaveClass('pt-glass');
  applyTheme(root, material, 'material3', false);
  expect(root).not.toHaveClass('pt-glass');
  expect(root.style.getPropertyValue('--pt-desktop-tint')).toBe('');
});

it('resolves the stock Material palette to QML defaults and preserves custom colors', () => {
  const root = document.documentElement;
  for (const dark of [false, true]) {
    applyTheme(root, material, 'material3', dark);
    const resolved = getComputedStyle(root);
    for (const [name, light, night] of [
      ['chrome-background', '#F7F8FA', '#2B2D30'], ['workspace-background', '#FBFCFE', '#11161E'],
      ['primary', '#1677FF', '#4090FF'], ['navigation-selected', '#3574F0', '#3574F0'],
      ['console-background', '#10151D', '#10151D'], ['console-header-background', '#202731', '#202731'],
      ['popup-shadow', '#0F172A29', '#00000099'], ['dialog-shadow', '#0F172A38', '#000000B3'],
    ]) expect(resolved.getPropertyValue('--pt-' + name).trim()).toBe(dark ? night : light);
  }
  applyTheme(root, {...material, colors: {...material.colors, primary: '#ABCDEF'}}, 'material3', false);
  expect(getComputedStyle(root).getPropertyValue('--pt-primary')).toBe('#ABCDEF');
});

it('renders inline Material Round SVG glyphs for every workbench, terminal, and preset icon', () => {
  const requiredIcons = [
    // Shell, Scripts, Settings, Launcher
    'terminal', 'code', 'widgets', 'settings', 'system_update', 'file_download', 'file_upload',
    'add', 'edit', 'delete_outline', 'delete_sweep', 'play_arrow', 'stop', 'search', 'sort',
    'chevron_right', 'chevron_left', 'expand_more', 'expand_less', 'close', 'open_in_new',
    'vertical_align_bottom', 'content_copy', 'content_paste', 'save', 'push_pin', 'layers_clear',
    'palette', 'folder', 'folder_open', 'autorenew', 'extension', 'info', 'public', 'bug_report',
    'menu_book', 'light_mode', 'dark_mode', 'computer', 'block', 'style', 'watch',
    // Terminal (#6)
    'refresh', 'more_horiz', 'create_new_folder', 'view_sidebar',
    // Presets (#7)
    'video_library', 'videocam', 'cast', 'cast_connected', 'playlist_play', 'skip_previous',
    'skip_next', 'pause', 'volume_up', 'volume_off', 'fit_screen', 'photo_camera', 'restart_alt',
    'my_location', 'zoom_in', 'zoom_out', 'fiber_manual_record', 'radio_button_checked',
    'hourglass_top', 'smartphone', 'colorize', 'check_circle', 'error', 'video_file',
  ];
  for (const name of requiredIcons) {
    expect(hasMaterialIcon(name), `missing SVG glyph for ${name}`).toBe(true);
  }
  const {container} = render(createElement(MaterialIcon, {name: 'video_file', size: 24}));
  expect(container.querySelector('svg.material-icon-svg path')).not.toBeNull();
});

it('shows the unified portal tooltip after delay and dismisses on click or Escape', () => {
  vi.useFakeTimers();
  try {
    render(createElement(Tooltip, {
      content: '运行脚本',
      shortcut: 'Ctrl+R',
      delay: 200,
      children: createElement('button', null, '运行'),
    }));
    const btn = screen.getByRole('button', {name: '运行'});
    expect(screen.queryByRole('tooltip')).toBeNull();
    fireEvent.mouseEnter(btn);
    act(() => { vi.advanceTimersByTime(220); });
    const tip = screen.getByRole('tooltip');
    expect(tip).toHaveTextContent('运行脚本');
    expect(tip).toHaveTextContent('Ctrl+R');
    fireEvent.keyDown(window, {key: 'Escape'});
    expect(screen.queryByRole('tooltip')).toBeNull();
    fireEvent.mouseEnter(btn);
    act(() => { vi.advanceTimersByTime(220); });
    expect(screen.getByRole('tooltip')).toBeInTheDocument();
    fireEvent.click(btn);
    expect(screen.queryByRole('tooltip')).toBeNull();
  } finally {
    vi.useRealTimers();
  }
});
