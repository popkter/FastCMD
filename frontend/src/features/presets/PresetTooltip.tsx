import type { ReactElement } from 'react';
import { Tooltip } from '../../shared/Tooltip';

interface PresetTooltipProps {
  text: string;
  children: ReactElement;
  placement?: 'top' | 'bottom' | 'left' | 'right';
  disabled?: boolean;
}

export function PresetTooltip({
  text,
  children,
  placement = 'top',
  disabled = false,
}: PresetTooltipProps) {
  return (
    <Tooltip content={text} placement={placement} disabled={disabled || !text}>
      {children}
    </Tooltip>
  );
}
