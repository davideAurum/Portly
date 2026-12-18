/**
 * The draggable right border of a widget sidebar (calendar, mail). Drag it, or focus it and use
 * the arrow keys (Shift: bigger steps; Home and End: the smallest and largest width). The width
 * changes while dragging (`save` false) and is saved when the drag ends or a key is pressed.
 */
import { useRef, useState, type KeyboardEvent, type PointerEvent } from 'react';
import styles from './SidebarResizer.module.css';

export const SIDEBAR_KEY_STEP = 12;
export const SIDEBAR_KEY_STEP_LARGE = 48;

export function clampWidth(width: number, min: number, max: number, fallback: number): number {
  if (!Number.isFinite(width)) return fallback;
  return Math.min(max, Math.max(min, Math.round(width)));
}

interface Props {
  /** The current width in px. */
  width: number;
  min: number;
  max: number;
  /** The border moved. `save` is false while dragging and true when the width is final. */
  onResize(width: number, save: boolean): void;
  label: string;
}

export function SidebarResizer({ width, min, max, onResize, label }: Props) {
  const drag = useRef<{ startX: number; startWidth: number } | null>(null);
  const [dragging, setDragging] = useState(false);

  const onPointerDown = (event: PointerEvent<HTMLDivElement>) => {
    if (event.button !== 0) return;
    drag.current = { startX: event.clientX, startWidth: width };
    setDragging(true);
    event.currentTarget.setPointerCapture?.(event.pointerId);
    event.preventDefault();
  };
  const onPointerMove = (event: PointerEvent<HTMLDivElement>) => {
    const d = drag.current;
    if (d) onResize(d.startWidth + event.clientX - d.startX, false);
  };
  const endDrag = (event: PointerEvent<HTMLDivElement>) => {
    const d = drag.current;
    if (!d) return;
    drag.current = null;
    setDragging(false);
    event.currentTarget.releasePointerCapture?.(event.pointerId);
    onResize(d.startWidth + event.clientX - d.startX, true);
  };
  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    const step = event.shiftKey ? SIDEBAR_KEY_STEP_LARGE : SIDEBAR_KEY_STEP;
    const next = event.key === 'ArrowLeft' ? width - step : event.key === 'ArrowRight' ? width + step : event.key === 'Home' ? min : event.key === 'End' ? max : null;
    if (next === null) return;
    event.preventDefault();
    onResize(next, true);
  };

  return (
    <div
      className={styles.grip}
      role="separator"
      aria-orientation="vertical"
      aria-label={label}
      aria-valuemin={min}
      aria-valuemax={max}
      aria-valuenow={width}
      tabIndex={0}
      data-no-grid-drag=""
      data-dragging={dragging ? 'true' : undefined}
      onPointerDown={onPointerDown}
      onPointerMove={onPointerMove}
      onPointerUp={endDrag}
      onPointerCancel={endDrag}
      onKeyDown={onKeyDown}
    />
  );
}
