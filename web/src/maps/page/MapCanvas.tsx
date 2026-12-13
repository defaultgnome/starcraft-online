// The canvas: sizes itself, turns pointer events into world coordinates, and redraws on change.
import { createEffect, createMemo, createSignal, onSettled } from "solid-js";
import { sizeBackingStore, watchRatio, watchSize } from "../../canvas-element";
import { faction } from "../../theme";
import { artImage } from "./art-images";
import { middle_button, pointerInput, watchSpaceHeld, watchWheelZoom } from "./canvas-input";
import { type CanvasOverlay, drawMap, type Scene } from "./draw";
import { cursorFor } from "./cursor";
import type { Gesture, PointerInput, Tool } from "./interaction";
import type { PointerPhase } from "./page-state";
import { readPalette } from "./palette";
import type { Viewport } from "./viewport";

interface MapCanvasProps {
  scene: () => Scene;
  view: () => Viewport;
  onView: (view: Viewport) => void;
  onPointer: (phase: PointerPhase, input: PointerInput) => void;
  onDoubleClick: () => void;
  /** The pointer was cancelled or its capture taken away: drop any drag. */
  onCancel: () => void;
  tool: () => Tool;
  gesture: () => Gesture;
  onResize: (width: number, height: number) => void;
  overlays: () => readonly CanvasOverlay[];
  /** Changes whenever an overlay needs repainting. */
  redraw_token: () => number;
}

export function MapCanvas(props: MapCanvasProps) {
  let canvas: HTMLCanvasElement | undefined;
  const [space_held, setSpaceHeld] = createSignal(false);
  const painter = createMapPainter(props, () => canvas);

  onSettled(() => {
    const element = canvas;
    if (element === undefined) return;
    const stops = [
      watchSize(element, painter.resize),
      watchWheelZoom(
        element,
        () => props.view(),
        (view) => props.onView(view),
      ),
      watchSpaceHeld(element, space_held, setSpaceHeld),
      // A new ratio needs a new backing store.
      watchRatio(painter.rescale),
    ];
    return () => {
      for (const stop of stops) stop();
      painter.cancel();
    };
  });

  const inputOf = (event: PointerEvent) => {
    const rect = (event.currentTarget as HTMLElement).getBoundingClientRect();
    return pointerInput(props.view(), rect, event, space_held());
  };

  return (
    <canvas
      ref={(element) => {
        canvas = element;
      }}
      class="block size-full touch-none select-none"
      style={{
        cursor: cursorFor({
          tool: props.tool(),
          gesture: props.gesture().kind,
          space_held: space_held(),
        }),
      }}
      tabindex="0"
      aria-label="Map canvas"
      onPointerDown={(event) => {
        event.currentTarget.focus();
        event.currentTarget.setPointerCapture(event.pointerId);
        props.onPointer("down", inputOf(event));
      }}
      onPointerMove={(event) => props.onPointer("move", inputOf(event))}
      onPointerUp={(event) => {
        props.onPointer("up", inputOf(event));
        event.currentTarget.releasePointerCapture(event.pointerId);
      }}
      // The middle button pans; unprevented it also starts the browser's page autoscroll.
      onMouseDown={(event) => {
        if (event.button === middle_button) event.preventDefault();
      }}
      onContextMenu={(event) => event.preventDefault()}
      onPointerCancel={() => props.onCancel()}
      onLostPointerCapture={() => props.onCancel()}
      onDblClick={() => props.onDoubleClick()}
    />
  );
}

/** Repaints at most once per animation frame, whenever what is drawn changes. */
function createMapPainter(props: MapCanvasProps, canvas: () => HTMLCanvasElement | undefined) {
  let frame = 0;
  const size = { width: 0, height: 0 };
  const palette = createMemo(() => {
    faction(); // the theme class changes with the faction; read the tokens again
    return readPalette(document.documentElement);
  });

  const paint = () => {
    frame = 0;
    const element = canvas();
    const context = element?.getContext("2d");
    if (element === undefined || context === null || context === undefined) return;
    const ratio = window.devicePixelRatio;
    context.setTransform(ratio, 0, 0, ratio, 0, 0);
    const art = (name: string) => artImage(name, requestDraw);
    drawMap(context, props.view(), palette(), props.scene(), size, props.overlays(), art);
  };
  const requestDraw = () => {
    if (frame === 0) frame = requestAnimationFrame(paint);
  };
  createEffect(
    () => [props.scene(), props.view(), palette(), props.overlays(), props.redraw_token()],
    () => requestDraw(),
  );

  const resize = (width: number, height: number) => {
    const element = canvas();
    if (element === undefined) return;
    sizeBackingStore(element, width, height);
    size.width = width;
    size.height = height;
    props.onResize(width, height);
    requestDraw();
  };

  return {
    resize,
    /** The pixel ratio changed: the same size needs another backing store. */
    rescale: () => resize(size.width, size.height),
    cancel: () => cancelAnimationFrame(frame),
  };
}
