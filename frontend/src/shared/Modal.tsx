import { useEffect, useId, useRef, type ReactNode } from 'react';
import { MaterialIcon } from '../theme/MaterialIcon';

export function Modal({ title, onClose, children }: { title: string; onClose: () => void; children: ReactNode }) {
  const ref = useRef<HTMLDialogElement>(null);
  const id = useId();
  useEffect(() => {
    const dialog = ref.current!;
    dialog.showModal();
    return () => dialog.close();
  }, []);
  return <dialog className="modal glass-surface" ref={ref} aria-labelledby={id}
    onCancel={event => { event.preventDefault(); onClose(); }}>
    <header className="row"><h2 id={id}>{title}</h2><button className="icon push" aria-label="关闭对话框" onClick={onClose}><MaterialIcon name="close" /></button></header>
    {children}
  </dialog>;
}
