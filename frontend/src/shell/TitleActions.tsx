import { createContext, useContext, type ReactNode } from 'react';
import { createPortal } from 'react-dom';

// Standalone cards and workspace previews render their actions inline.
export const TitleSlot = createContext<HTMLElement | null>(null);
export function TitleActions({children, active = true}: {children: ReactNode; active?: boolean}) {
  const slot = useContext(TitleSlot);
  if (slot && !active) return null;
  return slot ? createPortal(children, slot) : <>{children}</>;
}
