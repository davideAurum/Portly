/**
 * Shared by the providers: puts a flat list of folders in tree order (every parent before its
 * children, siblings in name order, the system folders first), and drops what would loop or has no
 * parent in the list from under a parent that does not exist.
 */
import type { MailFolderNode } from '@portly/shared';

export function orderFolders(nodes: readonly MailFolderNode[]): MailFolderNode[] {
  const ids = new Set(nodes.map((n) => n.id));
  const children = new Map<string | null, MailFolderNode[]>();
  for (const node of nodes) {
    // A parent that is not in the list (or the node itself) leaves the node at the top.
    const parent = node.parentId !== null && node.parentId !== node.id && ids.has(node.parentId) ? node.parentId : null;
    const list = children.get(parent) ?? [];
    list.push(parent === node.parentId ? node : { ...node, parentId: null });
    children.set(parent, list);
  }
  const rank = (n: MailFolderNode): number => (n.role === null ? 1 : 0);
  const compare = (a: MailFolderNode, b: MailFolderNode): number => rank(a) - rank(b) || a.name.localeCompare(b.name, undefined, { sensitivity: 'base' });
  const out: MailFolderNode[] = [];
  const seen = new Set<string>();
  const visit = (parent: string | null): void => {
    for (const node of [...(children.get(parent) ?? [])].sort(compare)) {
      if (seen.has(node.id)) continue;
      seen.add(node.id);
      out.push(node);
      visit(node.id);
    }
  };
  visit(null);
  // A cycle among the folders never reached from the top: list them at the top rather than lose them.
  for (const node of nodes) if (!seen.has(node.id)) out.push({ ...node, parentId: null });
  return out;
}
