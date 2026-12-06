import type { DeclaredAnimation } from "./animation.js";

export type Rect = [x: number, y: number, width: number, height: number];

export type WireframeKind = "s" | "t" | "i" | "p" | "k";

export interface WireframeText {
  v?: string;
  m?: number;
  c?: string;
  s?: number;
  b?: 1;
  a?: "l" | "c" | "r";
  top?: 1;
  ln?: number;
}

export interface Wireframe {
  id: number;
  k: WireframeKind;
  f: Rect;
  cl?: Rect;
  bg?: string;
  bc?: string;
  bw?: number;
  cr?: number;
  op?: number;
  t?: WireframeText;
  im?: string;
  lb?: string;
  /** Rotation in radians about the frame's centre, set by a declared `transform.rotation` animation. */
  rot?: number;
}

export type WireframeUpdate = { id: number } & { [K in Exclude<keyof Wireframe, "id">]?: Wireframe[K] | null };

export type TouchSample = [timeMs: number, phase: 0 | 1 | 2, x: number, y: number];

export type ViewportTuple = [width: number, height: number, scale: number];

export interface SnapshotBody {
  v: number;
  ts: number;
  vp: ViewportTuple;
  scr?: string;
  wf: Wireframe[];
  tch?: TouchSample[];
  an?: DeclaredAnimation[];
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

export type ReplayRecordKind = "snapshot" | "mutation" | "resource" | "click";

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

/** One replay log record, normalized from either event-name generation. */
export type ReplayRecord = SnapshotRecord | MutationRecord | ResourceRecord | ClickRecord;

export interface Viewport {
  width: number;
  height: number;
  scale: number;
}

export interface Frame {
  /** Epoch milliseconds of the walk that captured it. */
  timeMs: number;
  kind: "snapshot" | "mutation";
  sequence: number | undefined;
  viewport: Viewport;
  screen: string | null;
  wireframes: Wireframe[];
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
  sessionId: string;
  startMs: number;
  endMs: number;
  frames: Frame[];
  touches: Touch[];
  resources: Map<string, ReplayResource>;
  /** Sequence gaps, each the last sequence seen and the next one, meaning lost records. */
  gaps: [after: number, before: number][];
}

export interface SessionSummary {
  id: string;
  records: number;
  startMs: number;
  endMs: number;
}
