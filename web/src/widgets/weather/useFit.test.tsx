import { render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { useRef } from 'react';
import { useFit } from './useFit.ts';

// jsdom has no layout: the probe's content is 300 px tall at level 0 and 80 px shorter per level,
// in a box 150 px tall.
function Probe({ max, contentKey = 'a' }: { max: number; contentKey?: string }) {
  const ref = useRef<HTMLDivElement>(null);
  const level = useFit(ref, max, contentKey);
  return <div ref={ref} data-testid="probe" data-level={level} />;
}

const originalScroll = Object.getOwnPropertyDescriptor(HTMLElement.prototype, 'scrollHeight');
const originalClient = Object.getOwnPropertyDescriptor(HTMLElement.prototype, 'clientHeight');

beforeEach(() => {
  Object.defineProperty(HTMLElement.prototype, 'scrollHeight', {
    configurable: true,
    get(this: HTMLElement) {
      return 300 - 80 * Number(this.getAttribute('data-level') ?? 0);
    },
  });
  Object.defineProperty(HTMLElement.prototype, 'clientHeight', { configurable: true, get: () => 150 });
});

afterEach(() => {
  if (originalScroll) Object.defineProperty(HTMLElement.prototype, 'scrollHeight', originalScroll);
  if (originalClient) Object.defineProperty(HTMLElement.prototype, 'clientHeight', originalClient);
});

describe('useFit', () => {
  it('hides parts, one level at a time, until the content fits', () => {
    render(<Probe max={3} />);
    expect(screen.getByTestId('probe').getAttribute('data-level')).toBe('2');
  });

  it('stops at the highest level it was given', () => {
    render(<Probe max={1} />);
    expect(screen.getByTestId('probe').getAttribute('data-level')).toBe('1');
  });

  it('does nothing when it may hide nothing (a compact card)', () => {
    render(<Probe max={0} />);
    expect(screen.getByTestId('probe').getAttribute('data-level')).toBe('0');
  });

  it('starts again from the full content when the content changes', () => {
    const { rerender } = render(<Probe max={3} contentKey="a" />);
    expect(screen.getByTestId('probe').getAttribute('data-level')).toBe('2');
    rerender(<Probe max={3} contentKey="b" />);
    expect(screen.getByTestId('probe').getAttribute('data-level')).toBe('2');
  });
});
