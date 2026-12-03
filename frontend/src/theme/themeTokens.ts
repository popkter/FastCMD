export interface ThemeDocument {
  colors: Record<string, string>;
  darkColors: Record<string, string>;
  radius: Record<string, number>;
}
const kebab = (key: string) => key.replace(/[A-Z]/g, c => '-' + c.toLowerCase());
const applied = new WeakMap<HTMLElement, string[]>();

// Bundled themes originate in Qt, whose eight-digit hex notation is AARRGGBB.
function cssColor(color: string) {
  return /^#[a-f\d]{8}$/i.test(color) ? '#' + color.slice(3) + color.slice(1, 3) : color;
}
export function applyTheme(root: HTMLElement, theme: ThemeDocument, style: string, dark: boolean) {
  for (const key of applied.get(root) ?? []) root.style.removeProperty(key);
  const properties: string[] = [];
  function token(key: string, value: string) {
    root.style.setProperty(key, value);
    properties.push(key);
  }
  for (const [key, color] of Object.entries(dark ? theme.darkColors : theme.colors)) token('--pt-' + kebab(key), cssColor(color));
  for (const [key, radius] of Object.entries(theme.radius)) token('--pt-radius-' + kebab(key), radius + 'px');
  root.classList.toggle('pt-glass', style === 'glass');
  root.dataset.theme = style;
  root.style.colorScheme = dark ? 'dark' : 'light';
  applied.set(root, properties);
}
