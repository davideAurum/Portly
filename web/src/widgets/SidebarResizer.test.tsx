import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { SidebarResizer, clampWidth } from './SidebarResizer.tsx';

function setup(width = 150) {
  const onResize = vi.fn();
  render(<SidebarResizer width={width} min={100} max={300} onResize={onResize} label="List width" />);
  return { onResize, grip: screen.getByRole('separator', { name: 'List width' }) };
}

describe('SidebarResizer', () => {
  it('moves the width with the pointer and saves it when the drag ends', () => {
    const { onResize, grip } = setup(150);
    fireEvent.pointerDown(grip, { button: 0, clientX: 200, pointerId: 1 });
    fireEvent.pointerMove(grip, { clientX: 230, pointerId: 1 });
    expect(onResize).toHaveBeenLastCalledWith(180, false);
    fireEvent.pointerUp(grip, { clientX: 240, pointerId: 1 });
    expect(onResize).toHaveBeenLastCalledWith(190, true);
  });

  it('ignores movement without a drag', () => {
    const { onResize, grip } = setup();
    fireEvent.pointerMove(grip, { clientX: 500, pointerId: 1 });
    expect(onResize).not.toHaveBeenCalled();
  });

  it('works from the keyboard and saves each step', () => {
    const { onResize, grip } = setup(150);
    fireEvent.keyDown(grip, { key: 'ArrowRight' });
    expect(onResize).toHaveBeenLastCalledWith(162, true);
    fireEvent.keyDown(grip, { key: 'ArrowLeft', shiftKey: true });
    expect(onResize).toHaveBeenLastCalledWith(102, true);
    fireEvent.keyDown(grip, { key: 'Home' });
    expect(onResize).toHaveBeenLastCalledWith(100, true);
    fireEvent.keyDown(grip, { key: 'End' });
    expect(onResize).toHaveBeenLastCalledWith(300, true);
  });

  it('says its range to assistive technology', () => {
    const { grip } = setup(150);
    expect(grip.getAttribute('aria-valuenow')).toBe('150');
    expect(grip.getAttribute('aria-valuemin')).toBe('100');
    expect(grip.getAttribute('aria-valuemax')).toBe('300');
  });
});

describe('clampWidth', () => {
  it('keeps a width within its limits and falls back for a non-number', () => {
    expect(clampWidth(50, 100, 300, 150)).toBe(100);
    expect(clampWidth(999, 100, 300, 150)).toBe(300);
    expect(clampWidth(150.6, 100, 300, 150)).toBe(151);
    expect(clampWidth(Number.NaN, 100, 300, 150)).toBe(150);
  });
});
