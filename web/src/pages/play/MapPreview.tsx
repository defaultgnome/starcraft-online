// A map from above: its terrain and size. Mission Markers come with the Deployment Card, which
// the Draft picks after the game starts.
import { For } from "solid-js";
import { terrainInDrawOrder } from "../../game/board/battlefield";
import type { ContentMap, Point, TerrainKind } from "../../gen/data";
import { sizeLabel } from "./map-choice";

/** The board's terrain colours (`--map-*`): the same under every theme. */
const kind_classes: Record<TerrainKind, string> = {
  wall: "fill-(--map-wall)/30 stroke-(--map-wall)",
  platform: "fill-(--map-platform)/30 stroke-(--map-platform)",
  ramp: "fill-(--map-hint)/30 stroke-(--map-hint)",
  grass: "fill-(--map-ok)/15 stroke-(--map-ok)",
};

const points = (footprint: readonly Point[]) =>
  footprint.map((point) => `${point.x},${point.y}`).join(" ");

export function MapPreview(props: { map: ContentMap }) {
  return (
    <div class="fr h-[190px] flex-none overflow-hidden">
      <svg
        viewBox={`0 0 ${props.map.width} ${props.map.height}`}
        role="img"
        aria-label={`Terrain of ${props.map.name}`}
        class="absolute inset-0 size-full p-2"
      >
        <rect
          width={props.map.width}
          height={props.map.height}
          class="fill-(--map-field) stroke-(--map-edge)"
          stroke-width="6"
          vector-effect="non-scaling-stroke"
        />
        <For each={terrainInDrawOrder(props.map.terrain, [])}>
          {(placed) => (
            <>
              <polygon
                points={points(placed.terrain.footprint)}
                class={kind_classes[placed.terrain.kind]}
                vector-effect="non-scaling-stroke"
              />
              <For each={placed.terrain.access_points}>
                {(access) => (
                  <line
                    x1={access.a.x}
                    y1={access.a.y}
                    x2={access.b.x}
                    y2={access.b.y}
                    class="stroke-(--map-access)"
                    stroke-width="3"
                    vector-effect="non-scaling-stroke"
                  />
                )}
              </For>
            </>
          )}
        </For>
      </svg>
      <span class="cap t1 absolute bottom-2 left-2.5">{sizeLabel(props.map)}</span>
    </div>
  );
}
