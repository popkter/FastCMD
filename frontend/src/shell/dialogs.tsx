import { createContext, lazy, Suspense, useCallback, useContext, useRef, useState, type ReactNode } from 'react';
import type { ToolDefinition } from '../api/types';
const Host = lazy(() => import('./DialogHost'));
export type DialogRequest =
  | { kind: 'confirm'; title: string; message: string; action: string; finish: (accept: boolean) => void }
  | { kind: 'importConflict'; incoming: string; existing: string; finish: (choice: ImportChoice) => void }
  | { kind: 'editor'; tool?: ToolDefinition; finish: (tool?: ToolDefinition) => void };
type ImportChoice = 'copy' | 'replace' | 'cancel';
interface Dialogs {
  importConflict: (incoming:string, existing:string) => Promise<ImportChoice>;
  confirm: (title: string, message: string, action: string) => Promise<boolean>;
  edit: (tool?: ToolDefinition) => Promise<ToolDefinition | undefined>;
}
const Context = createContext<Dialogs | null>(null);
export const useDialogs = () => useContext(Context)!;
export function DialogProvider({children}: {children: ReactNode}) {
  const queue = useRef<DialogRequest[]>([]);
  const [request, setRequest] = useState<DialogRequest>();
  const enqueue = useCallback((dialog: DialogRequest) => {
    queue.current.push(dialog);
    setRequest(queue.current[0]);
  }, []);
  const next = () => { queue.current.shift(); setRequest(queue.current[0]); };
  const dialogs: Dialogs = {
    importConflict: (incoming,existing) => new Promise(resolve => enqueue({kind:'importConflict', incoming, existing, finish:resolve})),
    confirm: (title, message, action) => new Promise(resolve => enqueue({kind: 'confirm', title, message, action, finish: resolve})),
    edit: tool => new Promise(resolve => enqueue({kind: 'editor', tool, finish: resolve})),
  };
  return <Context.Provider value={dialogs}>{children}
    {request && <Suspense fallback={null}><Host request={request} next={next}/></Suspense>}
  </Context.Provider>;
}
