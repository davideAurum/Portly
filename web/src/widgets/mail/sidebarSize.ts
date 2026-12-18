/**
 * The mail sidebar's width, which the owner sets by dragging its right border. At the smallest
 * width a row still shows its color dot, the first letters of the account's name and its switch;
 * the name is cut with an ellipsis and the unread count is dropped before the switch can leave.
 */
import { clampWidth } from '../SidebarResizer.tsx';

export const MAIL_SIDEBAR_MIN_WIDTH = 108;
export const MAIL_SIDEBAR_MAX_WIDTH = 320;
export const MAIL_SIDEBAR_DEFAULT_WIDTH = 160;

export function clampMailSidebarWidth(width: number): number {
  return clampWidth(width, MAIL_SIDEBAR_MIN_WIDTH, MAIL_SIDEBAR_MAX_WIDTH, MAIL_SIDEBAR_DEFAULT_WIDTH);
}
