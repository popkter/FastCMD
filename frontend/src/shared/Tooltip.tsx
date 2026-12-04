import {
  cloneElement,
  isValidElement,
  useCallback,
  useEffect,
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type FocusEvent,
  type MouseEvent,
  type PointerEvent,
  type ReactElement,
  type ReactNode,
  type Ref,
} from 'react';
import { createPortal } from 'react-dom';
import './Tooltip.css';

export type TooltipPlacement = 'top' | 'bottom' | 'left' | 'right';

export interface TooltipProps {
  content: ReactNode;
  shortcut?: string;
  placement?: TooltipPlacement;
  delay?: number;
  disabled?: boolean;
  maxWidth?: number;
  children: ReactElement;
}

interface TriggerProps {
  ref?: Ref<HTMLElement>;
  onPointerEnter?: (e: PointerEvent<HTMLElement>) => void;
  onPointerLeave?: (e: PointerEvent<HTMLElement>) => void;
  onPointerDown?: (e: PointerEvent<HTMLElement>) => void;
  onMouseEnter?: (e: MouseEvent<HTMLElement>) => void;
  onMouseLeave?: (e: MouseEvent<HTMLElement>) => void;
  onFocus?: (e: FocusEvent<HTMLElement>) => void;
  onBlur?: (e: FocusEvent<HTMLElement>) => void;
  onClick?: (e: MouseEvent<HTMLElement>) => void;
  'aria-describedby'?: string;
}

const GAP = 8;
const MARGIN = 8;

function assignRef<T>(ref: Ref<T> | undefined, value: T | null) {
  if (!ref) return;
  if (typeof ref === 'function') ref(value);
  else (ref as { current: T | null }).current = value;
}

function computePosition(
  trigger: DOMRect,
  tip: DOMRect,
  preferred: TooltipPlacement,
): { top: number; left: number; placement: TooltipPlacement } {
  const vw = window.innerWidth;
  const vh = window.innerHeight;
  let placement = preferred;

  if (preferred === 'top' && trigger.top - GAP - tip.height < MARGIN && vh - trigger.bottom > trigger.top) {
    placement = 'bottom';
  } else if (preferred === 'bottom' && trigger.bottom + GAP + tip.height > vh - MARGIN && trigger.top > vh - trigger.bottom) {
    placement = 'top';
  } else if (preferred === 'left' && trigger.left - GAP - tip.width < MARGIN && vw - trigger.right > trigger.left) {
    placement = 'right';
  } else if (preferred === 'right' && trigger.right + GAP + tip.width > vw - MARGIN && trigger.left > vw - trigger.right) {
    placement = 'left';
  }

  let top = 0;
  let left = 0;
  if (placement === 'top') {
    top = trigger.top - GAP - tip.height;
    left = trigger.left + (trigger.width - tip.width) / 2;
  } else if (placement === 'bottom') {
    top = trigger.bottom + GAP;
    left = trigger.left + (trigger.width - tip.width) / 2;
  } else if (placement === 'left') {
    top = trigger.top + (trigger.height - tip.height) / 2;
    left = trigger.left - GAP - tip.width;
  } else {
    top = trigger.top + (trigger.height - tip.height) / 2;
    left = trigger.right + GAP;
  }

  left = Math.max(MARGIN, Math.min(vw - tip.width - MARGIN, left));
  top = Math.max(MARGIN, Math.min(vh - tip.height - MARGIN, top));
  return { top: Math.round(top), left: Math.round(left), placement };
}

export function Tooltip({
  content,
  shortcut,
  placement = 'top',
  delay = 450,
  disabled = false,
  maxWidth = 320,
  children,
}: TooltipProps) {
  const id = useId();
  const triggerRef = useRef<HTMLElement | null>(null);
  const tipRef = useRef<HTMLDivElement | null>(null);
  const timerRef = useRef<number | null>(null);
  const [mounted, setMounted] = useState(false);
  const [open, setOpen] = useState(false);
  const [pos, setPos] = useState<{ top: number; left: number; placement: TooltipPlacement }>({
    top: -9999,
    left: -9999,
    placement,
  });

  const hasContent = !disabled && content !== null && content !== undefined && content !== false && content !== '';

  const clearTimer = useCallback(() => {
    if (timerRef.current !== null) {
      window.clearTimeout(timerRef.current);
      timerRef.current = null;
    }
  }, []);

  const hide = useCallback(() => {
    clearTimer();
    setOpen(false);
    setMounted(false);
  }, [clearTimer]);

  const scheduleShow = useCallback(() => {
    if (!hasContent) return;
    clearTimer();
    if (delay <= 0) {
      setMounted(true);
      return;
    }
    timerRef.current = window.setTimeout(() => {
      timerRef.current = null;
      setMounted(true);
    }, delay);
  }, [clearTimer, delay, hasContent]);

  useEffect(() => {
    if (!hasContent) hide();
  }, [hasContent, hide]);

  useEffect(() => () => clearTimer(), [clearTimer]);

  const reposition = useCallback(() => {
    const triggerEl = triggerRef.current;
    const tipEl = tipRef.current;
    if (!triggerEl || !tipEl) return;
    setPos(computePosition(triggerEl.getBoundingClientRect(), tipEl.getBoundingClientRect(), placement));
  }, [placement]);

  useLayoutEffect(() => {
    if (!mounted) return;
    reposition();
    const raf = window.requestAnimationFrame(() => {
      reposition();
      setOpen(true);
    });
    return () => window.cancelAnimationFrame(raf);
  }, [mounted, reposition, content, shortcut]);

  useEffect(() => {
    if (!mounted) return;
    const onKeyDown = (e: KeyboardEvent) => { if (e.key === 'Escape') hide(); };
    window.addEventListener('keydown', onKeyDown, true);
    window.addEventListener('scroll', hide, true);
    window.addEventListener('resize', hide);
    return () => {
      window.removeEventListener('keydown', onKeyDown, true);
      window.removeEventListener('scroll', hide, true);
      window.removeEventListener('resize', hide);
    };
  }, [mounted, hide]);

  if (!isValidElement<TriggerProps>(children)) return children;
  if (!hasContent) return children;

  const props = children.props;
  const childRef = (children as unknown as { ref?: Ref<HTMLElement> }).ref ?? props.ref;
  const describedBy = mounted ? [props['aria-describedby'], id].filter(Boolean).join(' ') : props['aria-describedby'];

  const trigger = cloneElement(children, {
    ref: (node: HTMLElement | null) => {
      triggerRef.current = node;
      assignRef(childRef, node);
    },
    'aria-describedby': describedBy,
    onPointerEnter: (e: PointerEvent<HTMLElement>) => {
      props.onPointerEnter?.(e);
      if (e.pointerType !== 'touch') scheduleShow();
    },
    onPointerLeave: (e: PointerEvent<HTMLElement>) => {
      props.onPointerLeave?.(e);
      hide();
    },
    onPointerDown: (e: PointerEvent<HTMLElement>) => {
      props.onPointerDown?.(e);
      hide();
    },
    onMouseEnter: (e: MouseEvent<HTMLElement>) => {
      props.onMouseEnter?.(e);
      scheduleShow();
    },
    onMouseLeave: (e: MouseEvent<HTMLElement>) => {
      props.onMouseLeave?.(e);
      hide();
    },
    onFocus: (e: FocusEvent<HTMLElement>) => {
      props.onFocus?.(e);
      if (e.currentTarget.matches?.(':focus-visible')) scheduleShow();
    },
    onBlur: (e: FocusEvent<HTMLElement>) => {
      props.onBlur?.(e);
      hide();
    },
    onClick: (e: MouseEvent<HTMLElement>) => {
      props.onClick?.(e);
      hide();
    },
  });

  const portal = mounted && typeof document !== 'undefined'
    ? createPortal(
      <div
        ref={tipRef}
        id={id}
        role="tooltip"
        className="pt-tooltip"
        data-open={open ? 'true' : 'false'}
        data-placement={pos.placement}
        style={{ top: pos.top, left: pos.left, maxWidth }}
      >
        <span className="pt-tooltip-text">{content}</span>
        {shortcut && <kbd className="pt-tooltip-kbd">{shortcut}</kbd>}
      </div>,
      document.body,
    )
    : null;

  return <>{trigger}{portal}</>;
}
