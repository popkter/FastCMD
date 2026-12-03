import { invoke } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import type { Commands } from './commands';
import type { AppEvent, ConsoleDelta, PresetDescriptor } from './types';

export const isDesktop = () => '__TAURI_INTERNALS__' in window;
export async function call<K extends keyof Commands>(name: K, ...args: Parameters<Commands[K]>): Promise<Awaited<ReturnType<Commands[K]>>> {
  if (isDesktop()) return invoke<Awaited<ReturnType<Commands[K]>>>(name, args[0]);
  const { preview } = await import('./preview');
  const handler = preview[name] as ((...params: Parameters<Commands[K]>) => ReturnType<Commands[K]>) | undefined;
  if (!handler) throw new Error('This operation requires the desktop runtime.');
  return await handler(...args);
}

interface Channels {
  'poptools://event': AppEvent;
  'poptools://lagged': number;
  'console://delta': ConsoleDelta;
  'terminal://data': Extract<AppEvent, { type: 'terminal_data' }>['payload'];
  'terminal://tabs': null;
  'launcher://state': null;
  'video://state': null;
  'tray://preset': PresetDescriptor;
}
export function subscribe<K extends keyof Channels>(channel: K, handler: (payload: Channels[K]) => void) {
  if (isDesktop()) return listen<Channels[K]>(channel, event => handler(event.payload));
  const listener = (event: Event) => handler((event as CustomEvent<Channels[K]>).detail);
  window.addEventListener(channel, listener);
  return Promise.resolve(() => window.removeEventListener(channel, listener));
}
export const subscribeAppEvents = (handler: (event: AppEvent) => void) => subscribe('poptools://event', handler);

export function describeError(error: unknown): string {
  return typeof error === 'object' && error && 'message' in error ? String(error.message) : String(error);
}
export function reportError(error: unknown) {
  window.dispatchEvent(new CustomEvent('workbench-error', { detail: describeError(error) }));
}

// Resolve asynchronous Tauri registration even if React unmounts before listen resolves.
export function release(subscription: Promise<() => void>) {
  return () => { void subscription.then(unlisten => unlisten()).catch(reportError); };
}
