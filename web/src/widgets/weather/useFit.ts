/**
 * Makes the weather card's content fit its height without a scrollbar. The card adds nothing it
 * has no room for: while the layout's content is taller than the layout, the level goes up by one
 * (the view hides the least useful part for that level, see Widget.tsx and `data-fit` in
 * Widget.module.css) until it fits or `max` is reached. A new size or new content starts again at
 * level 0, so a card made taller gets its parts back.
 *
 * The layout box itself does not change when a part is hidden (it fills the card), so hiding
 * parts never triggers the size observer again.
 */
import { useEffect, useLayoutEffect, useState, type RefObject } from 'react';

export function useFit(ref: RefObject<HTMLElement | null>, max: number, contentKey: string): number {
  // The level belongs to one content and one card size; a new one starts again at 0 (reset while
  // rendering, the way React documents for state that follows a prop).
  const [state, setState] = useState({ key: contentKey, size: 0, level: 0 });
  let current = state;
  if (state.key !== contentKey) {
    current = { key: contentKey, size: state.size, level: 0 };
    setState(current);
  }
  const { size, level } = current;

  // A new card size: measure again from the full content.
  useEffect(() => {
    const el = ref.current;
    if (!el || max <= 0 || typeof ResizeObserver !== 'function') return;
    let first = true;
    const observer = new ResizeObserver(() => {
      // The first callback only reports the size the card already has.
      if (first) {
        first = false;
        return;
      }
      setState((prev) => ({ key: prev.key, size: prev.size + 1, level: 0 }));
    });
    observer.observe(el);
    return () => observer.disconnect();
  }, [ref, max]);

  // Too tall for the card: hide one more part, before the browser paints.
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el || max <= 0) return;
    if (level < max && el.scrollHeight > el.clientHeight + 1) setState((prev) => ({ ...prev, level: prev.level + 1 }));
  }, [ref, max, level, size, contentKey]);

  return max <= 0 ? 0 : Math.min(level, max);
}
