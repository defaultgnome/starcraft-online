// A Base as the engine measures it: round, or a capsule (an oval) or two crossed capsules (a
// cross), each every point within `radius` of a spine along the Model's facing.
import type { Base, Circle, Point } from "../../gen/engine";

/** Facings in a turn: the engine's `Facing` is a `u6`, 0 = +x, turning towards +y. */
export const facing_steps = 64;

export interface Spine {
  a: Point;
  b: Point;
}

export function baseHalfWidth(base: Base): number {
  if ("circle" in base) return base.circle.radius;
  return ("oval" in base ? base.oval : base.cross).radius;
}

/** Centre to the farthest point, whichever way the Base faces. */
export function baseReach(base: Base): number {
  if ("circle" in base) return base.circle.radius;
  const capsule = "oval" in base ? base.oval : base.cross;
  return capsule.radius + capsule.half_spine;
}

/** The unit vector of a facing; world and screen both have y pointing down, so no flip. */
export function facingVector(facing: number): Point {
  const angle = (facing * 2 * Math.PI) / facing_steps;
  return { x: Math.cos(angle), y: Math.sin(angle) };
}

/**
 * What the Base is round: one spine for an oval, two at right angles for a cross, none (one
 * point) for a circle, so every Base is a union of capsules.
 */
export function spinesOf(base: Base, centre: Point, facing: number): Spine[] {
  if ("circle" in base) return [{ a: centre, b: centre }];
  const { half_spine } = "oval" in base ? base.oval : base.cross;
  const arms = "oval" in base ? 1 : 2;
  return Array.from({ length: arms }, (_, arm) => {
    const way = facingVector(facing + (facing_steps / 4) * arm);
    const dx = half_spine * way.x;
    const dy = half_spine * way.y;
    return {
      a: { x: centre.x - dx, y: centre.y - dy },
      b: { x: centre.x + dx, y: centre.y + dy },
    };
  });
}

/** The engine's `directions.quadrant`: a direction's x and y at 65536, for steps 0 to 15. */
const quadrant: [number, number][] = [
  [65536, 0],
  [65220, 6424],
  [64277, 12785],
  [62714, 19024],
  [60547, 25080],
  [57798, 30893],
  [54491, 36410],
  [50660, 41576],
  [46341, 46341],
  [41576, 50660],
  [36410, 54491],
  [30893, 57798],
  [25080, 60547],
  [19024, 62714],
  [12785, 64277],
  [6424, 65220],
];

/** The engine's `directions.direction`, at 65536. */
function engineDirection(index: number): Point {
  const [x, y] = quadrant[index % 16] as [number, number];
  return [
    { x, y },
    { x: -y, y: x },
    { x: -x, y: -y },
    { x: y, y: -x },
  ][Math.floor(index / 16) % 4] as Point;
}

/**
 * `spinesOf` as the engine's integer geometry has it (`shapes.spine`): ends are
 * `centre ± trunc(half_spine · direction)`, so a check made with them agrees with the engine to
 * the unit. The drawing stays on `spinesOf`.
 */
export function engineSpines(base: Base, centre: Point, facing: number): Spine[] {
  if ("circle" in base) return [{ a: centre, b: centre }];
  const { half_spine } = "oval" in base ? base.oval : base.cross;
  const arms = "oval" in base ? 1 : 2;
  return Array.from({ length: arms }, (_, arm) => {
    const way = engineDirection((facing + (facing_steps / 4) * arm) % facing_steps);
    const dx = Math.trunc((half_spine * way.x) / 65536);
    const dy = Math.trunc((half_spine * way.y) / 65536);
    return {
      a: { x: centre.x - dx, y: centre.y - dy },
      b: { x: centre.x + dx, y: centre.y + dy },
    };
  });
}

function withinSpine(point: Point, { a, b }: Spine, distance: number): boolean {
  const [sx, sy] = [b.x - a.x, b.y - a.y];
  const length_squared = sx * sx + sy * sy;
  const along = sx * (point.x - a.x) + sy * (point.y - a.y);
  const squared = distance * distance;
  const end = along <= 0 ? a : b;
  if (along <= 0 || along >= length_squared) {
    return (point.x - end.x) ** 2 + (point.y - end.y) ** 2 <= squared;
  }
  const across = sx * (point.y - a.y) - sy * (point.x - a.x);
  return across * across <= squared * length_squared;
}

/**
 * The engine's `template.coversMost` in integers: a template of `radius` centred at `centre` covers
 * as much of the Model's base as any placement does. A template at least as wide as the base's
 * reach holds all of it (both ends of every spine within `radius - half width` of the centre);
 * a smaller one lies wholly within the base (the centre within `half width - radius` of a spine).
 */
export function coversMost(
  base: Base,
  position: Point,
  facing: number,
  radius: number,
  centre: Point,
): boolean {
  const spines = engineSpines(base, position, facing);
  const half = baseHalfWidth(base);
  if (radius >= baseReach(base)) {
    const within = radius - half;
    const point = { a: centre, b: centre };
    return (
      within >= 0 &&
      spines.every(
        (spine) => withinSpine(spine.a, point, within) && withinSpine(spine.b, point, within),
      )
    );
  }
  return half - radius >= 0 && spines.some((spine) => withinSpine(centre, spine, half - radius));
}

/** The Base of a token's `Circle`. */
export function baseOfCircle(circle: Circle): Base {
  if (circle.half_spine === 0) return { circle: { radius: circle.radius } };
  const capsule = { radius: circle.radius, half_spine: circle.half_spine };
  return circle.cross ? { cross: capsule } : { oval: capsule };
}

/** The point of the segment nearest `point`. */
export function nearestOnSpine(point: Point, { a, b }: Spine): Point {
  const [sx, sy] = [b.x - a.x, b.y - a.y];
  const length_squared = sx * sx + sy * sy;
  const along =
    length_squared === 0
      ? 0
      : Math.max(0, Math.min(1, ((point.x - a.x) * sx + (point.y - a.y) * sy) / length_squared));
  return { x: a.x + along * sx, y: a.y + along * sy };
}

/** How far `point` is from the segment. */
export function distanceToSpine(point: Point, spine: Spine): number {
  const near = nearestOnSpine(point, spine);
  return Math.hypot(point.x - near.x, point.y - near.y);
}
