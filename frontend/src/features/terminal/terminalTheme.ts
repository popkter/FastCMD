import type { ITheme } from '@xterm/xterm';

export interface GroupColorEntry {
  id: string;
  name: string;
  light: string;
  dark: string;
}

export const GROUP_COLORS: readonly GroupColorEntry[] = [
  { id: 'slate', name: '灰色', light: '#63748b', dark: '#a5b4c8' },
  { id: 'blue', name: '蓝色', light: '#276dc4', dark: '#8bbcff' },
  { id: 'red', name: '红色', light: '#ba4342', dark: '#ff9c99' },
  { id: 'amber', name: '琥珀色', light: '#926100', dark: '#ffd47a' },
  { id: 'green', name: '绿色', light: '#347543', dark: '#91d29a' },
  { id: 'pink', name: '粉色', light: '#a73f76', dark: '#ffa6d2' },
  { id: 'purple', name: '紫色', light: '#7850ad', dark: '#d4b0ff' },
  { id: 'teal', name: '青色', light: '#007876', dark: '#71d9d0' },
];

export const groupColors: Record<string, string> = Object.fromEntries(
  GROUP_COLORS.map(entry => [entry.id, entry.light]),
);

export function groupAccent(colorId: string, dark: boolean): string {
  const entry = GROUP_COLORS.find(item => item.id === colorId) ?? GROUP_COLORS[0];
  return dark ? entry.dark : entry.light;
}

function readToken(style: CSSStyleDeclaration, name: string, fallback: string): string {
  const value = style.getPropertyValue(name).trim();
  return value || fallback;
}

export function isDarkMode(root: HTMLElement = document.documentElement): boolean {
  return root.dataset.mode === 'dark' || getComputedStyle(root).colorScheme === 'dark';
}

export function buildTerminalTheme(root: HTMLElement = document.documentElement): ITheme {
  const style = getComputedStyle(root);
  const dark = isDarkMode(root);
  const glass = root.classList.contains('pt-glass');
  const background = glass
    ? '#00000000'
    : readToken(style, '--pt-terminal-background', dark ? '#171C24' : '#FFFFFF');
  const foreground = readToken(
    style,
    dark ? '--pt-console-text' : '--pt-text-primary',
    dark ? '#E5E7EB' : '#0B0F17',
  );
  const cursor = readToken(style, '--pt-primary', dark ? '#4090FF' : '#1677FF');

  if (dark) {
    return {
      background,
      foreground,
      cursor,
      cursorAccent: '#171C24',
      selectionBackground: '#66C88060',
      black: '#1D2530',
      red: '#FF8585',
      green: '#5FD49A',
      yellow: '#FFD166',
      blue: '#66AFFF',
      magenta: '#D7B5FF',
      cyan: '#63D7D2',
      white: '#E5E7EB',
      brightBlack: '#728298',
      brightRed: '#FFA8A3',
      brightGreen: '#9BE3B1',
      brightYellow: '#FFE08A',
      brightBlue: '#8CC8FF',
      brightMagenta: '#E6CCFF',
      brightCyan: '#80DED9',
      brightWhite: '#F8FAFC',
    };
  }

  return {
    background,
    foreground,
    cursor,
    cursorAccent: '#FFFFFF',
    selectionBackground: '#1677FF38',
    black: '#1E293B',
    red: '#BA2828',
    green: '#16723B',
    yellow: '#8A5900',
    blue: '#075FAF',
    magenta: '#7145A5',
    cyan: '#087773',
    white: '#64748B',
    brightBlack: '#475569',
    brightRed: '#DC2626',
    brightGreen: '#15803D',
    brightYellow: '#A16207',
    brightBlue: '#1677FF',
    brightMagenta: '#7E22CE',
    brightCyan: '#0E7490',
    brightWhite: '#0F172A',
  };
}
