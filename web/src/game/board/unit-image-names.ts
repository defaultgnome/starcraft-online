// Node runs this file too (scripts/import-unit-images.mjs), so it has no runtime imports.

/** The part of the generated content data that says which image names exist. */
export type ProfileData = {
  units: { id: string; weapons: { keywords: object[] }[] }[];
};

const siege_suffix = ".siege";

/**
 * Why `files` cannot be the unit images, one line per problem; empty when they all can. A name is
 * `<profile_id>`, or `<profile_id>.siege` for a Unit with a Siege Mode weapon, plus any extension.
 * `releases` is the content data of every live rules version: a profile of any of them counts.
 */
export function imageNameProblems(files: string[], releases: ProfileData[]): string[] {
  const units = releases.flatMap((release) => release.units);
  const profiles = new Set(units.map((unit) => unit.id));
  const sieged = new Set(units.filter(hasSiegeMode).map((unit) => unit.id));
  const seen = new Map<string, string>();
  const problems: string[] = [];
  for (const file of files) {
    const stem = file.slice(0, file.lastIndexOf("."));
    const siege = stem.endsWith(siege_suffix);
    const profile = siege ? stem.slice(0, -siege_suffix.length) : stem;
    const first = seen.get(stem);
    seen.set(stem, file);
    if (!profiles.has(profile)) problems.push(`${file}: no such profile`);
    else if (siege && !sieged.has(profile)) problems.push(`${file}: ${profile} has no Siege Mode`);
    else if (first) problems.push(`${first} and ${file}: both would be ${stem}.webp`);
  }
  return problems;
}

function hasSiegeMode(unit: ProfileData["units"][number]): boolean {
  return unit.weapons.some((weapon) => weapon.keywords.some((keyword) => "siege_mode" in keyword));
}
