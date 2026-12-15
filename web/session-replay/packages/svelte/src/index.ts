import type { ComponentProps } from "svelte";
import OtelSessionReplay from "./OtelSessionReplay.svelte";

export { OtelSessionReplay };
export type OtelSessionReplayProps = ComponentProps<typeof OtelSessionReplay>;
export type {
  OtelSessionReplayElement,
  ReplayErrorDetail,
  ReplayEventDetail,
  ReplayLoader,
  ReplayPage,
  ReplayPageRequest,
  ReplayRecord,
  ReplaySource,
  SessionFile,
} from "@otel-session-replay/element";
