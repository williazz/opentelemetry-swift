import type { DeclaredAnimation } from "./animation.js";

export type Rect = [x: number, y: number, width: number, height: number];

export type WireframeKind = "s" | "t" | "i" | "p" | "k";

export interface WireframeText {
  v?: string;
  m?: number;
  c?: string;
  s?: number;
  b?: 1;
  /** CSS font weight, 100 to 900; overrides `b` when present. */
  wt?: number;
  a?: "l" | "c" | "r";
  top?: 1;
  ln?: number;
  ff?: "serif" | "mono" | "rounded";
  /** Stretches in another colour than `c`, such as links: start and length in UTF-16 units of `v`, and `RRGGBB[AA]`. */
  sp?: [start: number, length: number, color: string][];
  /** How far the app may shrink the font to fit the frame, 0...1, when it shrinks text at all. */
  ms?: number;
  /** Where text that still overflows is cut: head, middle or clip; absent for the default, an ellipsis at the end. */
  tr?: "h" | "m" | "t" | "c";
  /** Set when the frame is the line's own width in the app's font: the line is drawn stretched to fill it. */
  fit?: 1;
}

/**
 * A gradient a shape fills its frame with, as `CAGradientLayer` draws it: kind (axial, radial, conic), colours
 * as `RRGGBB[AA]`, each colour's location 0...1, and start and end points in unit coordinates of the frame.
 */
export interface WireframeGradient {
  ty: "a" | "r" | "c";
  c: string[];
  l?: number[];
  p?: [x0: number, y0: number, x1: number, y1: number];
}

/**
 * A path a shape draws instead of its rectangle: SVG path data (`M`, `L`, `Q`, `C`, `Z`, absolute) in points from
 * the frame's origin, fill and stroke as `RRGGBB[AA]`, line width, dash pattern and the even-odd rule. `d` is absent
 * when privacy hid the path or it was too long; the shape's `bg` then stands in.
 */
export interface WireframePath {
  d?: string;
  fc?: string;
  sc?: string;
  lw?: number;
  dp?: number[];
  eo?: 1;
}

/** Where a player can fetch an animated image's encoded source, to animate it in place of the recorded frame. */
export interface WireframeAsset {
  /** Lowercase hex SHA-256 of the encoded bytes. */
  h?: string;
  /** The http(s) URL the app loaded the image from. */
  u?: string;
  /** The encoded format, such as `image/gif`. */
  mt?: string;
  /** Epoch milliseconds at which a loop of the animation started in the app. */
  st?: number;
}

/**
 * A path that clips a wireframe, as an ancestor layer's shape mask clips it: SVG path data in the grammar of
 * `WireframePath.d`, in points from `o`, a point on the screen, and the even-odd rule. It steps when a tween or
 * a declared animation moves the frame.
 */
export interface ClipPath {
  o: [x: number, y: number];
  d: string;
  eo?: 1;
}

export interface Wireframe {
  id: number;
  k: WireframeKind;
  f: Rect;
  cl?: Rect;
  /** A path clipping the wireframe inside `cl`; players that can't trace it draw the wireframe unclipped. */
  cp?: ClipPath;
  bg?: string;
  bc?: string;
  bw?: number;
  cr?: number;
  op?: number;
  t?: WireframeText;
  im?: string;
  lb?: string;
  /** A gradient drawn over `bg`, which then only stands in for players that can't draw it. */
  gr?: WireframeGradient;
  /** A path drawn instead of the rectangle; `bg` then only stands in for players that can't draw it. */
  pa?: WireframePath;
  /** An animated image's source; players that load it draw the animation instead of `im`'s frame. */
  ai?: WireframeAsset;
  /** Rotation in radians about the frame's centre, set by a declared `transform.rotation` animation. */
  rot?: number;
  /** The map a `map` placeholder stands for: its type, and its camera when that was recorded. */
  mp?: MapCamera;
  /** The playback of a `video` placeholder. */
  vd?: VideoPlayback;
}

/**
 * What a map view shows: its type, and where it looks (centre and visible span in degrees, heading and
 * pitch in degrees) when the camera was recorded. Without `c` only the type is known.
 */
export interface MapCamera {
  c?: [latitude: number, longitude: number];
  span?: [latitudeDelta: number, longitudeDelta: number];
  hd?: number;
  pt?: number;
  ty?: "standard" | "satellite" | "hybrid" | "muted";
  dk?: 1;
}

/** A video layer's playback: `t` milliseconds of media at epoch milliseconds `at`, advancing at `r`. */
export interface VideoPlayback {
  st: "play" | "pause" | "wait";
  t?: number;
  at?: number;
  d?: number;
  r?: number;
  vr?: Rect;
  u?: string;
}

export type WireframeUpdate = { id: number } & { [K in Exclude<keyof Wireframe, "id">]?: Wireframe[K] | null };

export type TouchSample = [timeMs: number, phase: 0 | 1 | 2, x: number, y: number];

export type ViewportTuple = [width: number, height: number, scale: number];

/** A scroll container's content offset: wireframes `first` through `last`, in paint order, sit at offset (`x`, `y`). */
export type ScrollTuple = [containerId: number, first: number, last: number, x: number, y: number];

/** A scroll offset sampled at display rate between records, at epoch milliseconds `ms`. */
export type ScrollSampleTuple = [containerId: number, ms: number, x: number, y: number];

export interface SnapshotBody {
  v: number;
  ts: number;
  vp: ViewportTuple;
  scr?: string;
  wf: Wireframe[];
  tch?: TouchSample[];
  an?: DeclaredAnimation[];
  /** Every scroll container on screen. A single tuple is accepted. */
  sc?: ScrollTuple | ScrollTuple[];
  st?: [walks: number, walkMicros: number];
}

export interface MutationBody {
  v: number;
  ts: number;
  vp?: ViewportTuple;
  scr?: string | null;
  add?: [previousId: number | null, wireframe: Wireframe][];
  rm?: number[];
  up?: WireframeUpdate[];
  tch?: TouchSample[];
  an?: DeclaredAnimation[];
  /** Every scroll container on screen, replacing the previous list, when any changed; `[]` when none remain. A single tuple is accepted. */
  sc?: ScrollTuple | ScrollTuple[];
  /** Scroll offsets sampled since the previous record, one tuple or a list. */
  ss?: ScrollSampleTuple | ScrollSampleTuple[];
  st?: [walks: number, walkMicros: number];
}

export interface ResourceBody {
  v: number;
  id: string;
  mt: string;
  w: number;
  h: number;
  d: string;
}

/** A tap from an `app.screen.click` or `app.widget.click` event, in absolute screen pixels. */
export interface ClickBody {
  x: number;
  y: number;
  widget?: string;
}

/**
 * A `session.replay.web` body: rrweb events from the page in the web view whose placeholder wireframe is `wv`.
 * A large batch arrives as consecutive chunks, `ck: [index, count]`, whose `ep` strings join into the `ev` array.
 */
export interface WebBody {
  v: number;
  ts: number;
  wv: number;
  /** The web view's content insets in points: top, left, bottom, right. */
  in?: [top: number, left: number, bottom: number, right: number];
  ev?: WebEvent[];
  ck?: [index: number, count: number];
  ep?: string;
  /** Batches and bytes the app dropped for this web view since its previous record. */
  dr?: [batches: number, bytes: number];
}

/** An rrweb `eventWithTime`, opaque to this package apart from its type and epoch-millisecond timestamp. */
export interface WebEvent {
  type: number;
  timestamp: number;
  data?: unknown;
}

/** One web view's page, as the rrweb events recorded in it and the insets it was shown with. */
export interface WebViewStream {
  /** The placeholder wireframe id, `wv`. */
  id: number;
  /** Events by timestamp. */
  events: WebEvent[];
  /** `[ms, top, left, bottom, right]` by time. */
  insets: [ms: number, top: number, left: number, bottom: number, right: number][];
  /** Lost web records, as sequence gaps in the session's rrweb counter. */
  gaps: [after: number, before: number][];
}

export type ReplayRecordKind = "snapshot" | "mutation" | "resource" | "click" | "web";

interface RecordBase {
  /** Epoch milliseconds. */
  timeMs: number;
  sessionId: string;
  sequence?: number | undefined;
  /** `app.screen.name` when the record carries it. */
  screen?: string | undefined;
}

export type SnapshotRecord = RecordBase & { kind: "snapshot"; body: SnapshotBody };
export type MutationRecord = RecordBase & { kind: "mutation"; body: MutationBody };
export type ResourceRecord = RecordBase & { kind: "resource"; body: ResourceBody };
export type ClickRecord = RecordBase & { kind: "click"; body: ClickBody };
export type WebRecord = RecordBase & { kind: "web"; body: WebBody };

/** One replay log record, normalized from either event-name generation. */
export type ReplayRecord = SnapshotRecord | MutationRecord | ResourceRecord | ClickRecord | WebRecord;

export interface Viewport {
  width: number;
  height: number;
  scale: number;
}

export interface ScrollPosition {
  container: number;
  first: number;
  last: number;
  x: number;
  y: number;
}

export interface Frame {
  /** Epoch milliseconds of the walk that captured it. */
  timeMs: number;
  kind: "snapshot" | "mutation";
  sequence: number | undefined;
  viewport: Viewport;
  screen: string | null;
  /** Wireframes as presented at `timeMs`, in paint order. */
  wireframes: Wireframe[];
  /** Scroll containers' content offsets at `timeMs`. */
  scroll?: ScrollPosition[];
}

export interface Touch {
  timeMs: number;
  phase: 0 | 1 | 2;
  x: number;
  y: number;
}

export interface ReplayResource {
  id: string;
  mimeType: string;
  width: number;
  height: number;
  /** Base64 image bytes. */
  data: string;
}

export interface Timeline {
  /** Declared animations, by begin time. */
  animations?: DeclaredAnimation[];
  /** Each scroll container's offsets over time, `[ms, x, y]` by time: the samples and every frame's offset. */
  scrollOffsets?: Map<number, [ms: number, x: number, y: number][]>;
  sessionId: string;
  startMs: number;
  endMs: number;
  frames: Frame[];
  touches: Touch[];
  resources: Map<string, ReplayResource>;
  /** Sequence gaps, each the last sequence seen and the next one, meaning lost records. */
  gaps: [after: number, before: number][];
  /** When each wireframe id first appears, in epoch milliseconds. */
  firstSeenMs?: Map<number, number>;
  /** Pages recorded in web views, by placeholder wireframe id. */
  webViews?: Map<number, WebViewStream>;
}

export interface SessionSummary {
  id: string;
  records: number;
  startMs: number;
  endMs: number;
}
