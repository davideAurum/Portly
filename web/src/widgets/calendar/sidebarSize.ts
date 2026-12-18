/**
 * The calendar sidebar's width, which the owner sets by dragging its right border. At the
 * smallest width a row still shows its color box, the first letters of the name and the eye; the
 * name is cut with an ellipsis before the eye can ever leave the sidebar.
 */
import { clampWidth } from '../SidebarResizer.tsx';

export const SIDEBAR_MIN_WIDTH = 104;
export const SIDEBAR_MAX_WIDTH = 320;
export const SIDEBAR_DEFAULT_WIDTH = 156;

export function clampSidebarWidth(width: number): number {
  return clampWidth(width, SIDEBAR_MIN_WIDTH, SIDEBAR_MAX_WIDTH, SIDEBAR_DEFAULT_WIDTH);
}
