import { sectionOf } from "./guard";

/** Where the back-to-your-table banner shows. Not on Play: its tab already leads to the table. */
export function offersTableOn(pathname: string): boolean {
  return sectionOf(pathname) === "lists";
}
