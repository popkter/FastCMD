import { expect, it } from 'vitest';
import glass from '../../../resources/themes/glass.json';
import material from '../../../resources/themes/material3.json';
import mario from '../../../resources/themes/mario.json';
import winxp from '../../../resources/themes/winxp.json';
import { applyTheme } from '../theme/themeTokens';

it.each([['glass', glass], ['mario', mario], ['winxp', winxp]] as const)('applies both %s palettes and all radii', (id, theme) => {
  const root = document.createElement('div');
  for (const dark of [false, true]) {
    applyTheme(root, theme, id, dark);
    for (const [key, color] of Object.entries(dark ? theme.darkColors : theme.colors)) {
      const expected = color.length === 9 ? '#' + color.slice(3) + color.slice(1,3) : color;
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
  for (const dark of [false,true]) {
    applyTheme(root,material,'material3',dark);
    const resolved = getComputedStyle(root);
    for (const [name,light,night] of [
      ['chrome-background','#F7F8FA','#2B2D30'], ['workspace-background','#FBFCFE','#11161E'],
      ['primary','#1677FF','#4090FF'], ['navigation-selected','#3574F0','#3574F0'],
      ['console-background','#10151D','#10151D'], ['console-header-background','#202731','#202731'],
    ]) expect(resolved.getPropertyValue('--pt-' + name).trim()).toBe(dark ? night : light);
  }
  applyTheme(root,{...material, colors:{...material.colors,primary:'#ABCDEF'}},'material3',false);
  expect(getComputedStyle(root).getPropertyValue('--pt-primary')).toBe('#ABCDEF');
});
