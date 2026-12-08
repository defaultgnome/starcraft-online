/** A section's heading. A guest's account section has nothing to edit or save. */
export function sectionHead(section: { id: string; title: string }, guest: boolean) {
  if (guest && section.id === "account") return { title: "Account", saves: false };
  return { title: section.title, saves: true };
}
