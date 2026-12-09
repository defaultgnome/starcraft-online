/** The fan-made disclaimer. README.md carries the same text. */
export function Footer() {
  return (
    <footer class="tl flex-none px-5 py-3 text-center text-xs">
      A non-commercial fan-made game. Not affiliated with or endorsed by Blizzard Entertainment or
      Archon. StarCraft is a trademark of Blizzard Entertainment.
      <span class="ml-2 whitespace-nowrap">v{__APP_VERSION__}</span>
    </footer>
  );
}
