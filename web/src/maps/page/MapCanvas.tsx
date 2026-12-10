// The canvas: sizes itself, turns pointer events into world coordinates, and redraws on change.
import { createEffect, createMemo, createSignal, onSettled } from "solid-js";
import { faction } from "../../theme";
import { artImage } from "./art-images";
import { type CanvasOverlay, drawMap, type Scene } from "./draw";
import { cursorFor } from "./cursor";
import { type Gesture, type PointerInput, spaceStartsPan, type Tool } from "./interaction";
import type { PointerPhase } from "./page-state";
import { readPalette } from "./palette";
import { toWorld, type Viewport, zoomAt } from "./viewport";

const zoom_step = 1.15;
const middle_button = 1;

// biome-ignore lint/complexity/noExcessiveLinesPerFunction: split tracked in follow-up
export function MapCanvas(props: {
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
}) {
  let canvas: HTMLCanvasElement | undefined;
  let frame = 0;
  const [space_held, setSpaceHeld] = createSignal(false);
  const size = { width: 0, height: 0 };
  const palette = createMemo(() => {
    faction(); // the theme class changes with the faction; read the tokens again
    return readPalette(document.documentElement);
  });

  const paint = () => {
    frame = 0;
    const context = canvas?.getContext("2d");
    if (canvas === undefined || context === null || context === undefined) return;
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
    if (canvas === undefined) return;
    const ratio = window.devicePixelRatio;
    canvas.width = Math.round(width * ratio);
    canvas.height = Math.round(height * ratio);
    size.width = width;
    size.height = height;
    props.onResize(width, height);
    requestDraw();
  };

  onSettled(() => {
    const element = canvas;
    if (element === undefined) return;
    const observer = new ResizeObserver(([entry]) => {
      if (entry !== undefined) resize(entry.contentRect.width, entry.contentRect.height);
    });
    observer.observe(element);
    // Non-passive, or the page would scroll while the wheel zooms.
    const onWheel = (event: WheelEvent) => {
      event.preventDefault();
      const rect = element.getBoundingClientRect();
      const factor = event.deltaY < 0 ? zoom_step : 1 / zoom_step;
      props.onView(
        zoomAt(props.view(), event.clientX - rect.left, event.clientY - rect.top, factor),
      );
    };
    element.addEventListener("wheel", onWheel, { passive: false });
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.code !== "Space") return;
      const takes = spaceStartsPan({
        held: space_held(),
        canvas_focused: document.activeElement === element,
        canvas_hovered: element.matches(":hover"),
        nothing_focused: document.activeElement === document.body,
      });
      if (takes) {
        setSpaceHeld(true);
        event.preventDefault();
      }
    };
    const onKeyUp = (event: KeyboardEvent) => {
      if (event.code === "Space") setSpaceHeld(false);
    };
    // A key released while the window had no focus never reaches keyup.
    const onBlur = () => {
      setSpaceHeld(false);
    };
    // A zoom or a move to another screen changes the pixel ratio: resize the backing store.
    let ratio_query: MediaQueryList | null = null;
    const onRatioChange = () => {
      resize(size.width, size.height);
      watchRatio();
    };
    const watchRatio = () => {
      ratio_query = matchMedia(`(resolution: ${window.devicePixelRatio}dppx)`);
      ratio_query.addEventListener("change", onRatioChange, { once: true });
    };
    watchRatio();
    window.addEventListener("keydown", onKeyDown);
    window.addEventListener("keyup", onKeyUp);
    window.addEventListener("blur", onBlur);
    return () => {
      observer.disconnect();
      element.removeEventListener("wheel", onWheel);
      window.removeEventListener("keydown", onKeyDown);
      window.removeEventListener("keyup", onKeyUp);
      window.removeEventListener("blur", onBlur);
      ratio_query?.removeEventListener("change", onRatioChange);
      cancelAnimationFrame(frame);
    };
  });

  const inputOf = (event: PointerEvent): PointerInput => {
    const rect = (event.currentTarget as HTMLElement).getBoundingClientRect();
    const screen_x = event.clientX - rect.left;
    const screen_y = event.clientY - rect.top;
    return {
      world: toWorld(props.view(), screen_x, screen_y),
      screen_x,
      screen_y,
      // Space plus drag pans, like the middle button.
      button: space_held() && event.button === 0 ? middle_button : event.button,
      shift: event.shiftKey,
      alt: event.altKey,
    };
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
