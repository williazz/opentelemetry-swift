"use client";

import type { ReplayEventDetail } from "@otel-session-replay/element";
import { useMemo, useRef, useState, type RefObject } from "react";
import type { OtelSessionReplayHandle, OtelSessionReplayProps } from "./otel-session-replay.js";

export interface OtelSessionReplayState extends ReplayEventDetail {
  paused: boolean;
}

export interface UseOtelSessionReplay extends OtelSessionReplayState {
  /** Spread onto `<OtelSessionReplay>` to drive this state. */
  props: Pick<
    OtelSessionReplayProps,
    "onLoadedMetadata" | "onTimeUpdate" | "onScreenChange" | "onPlay" | "onPause" | "onEnded" | "onProgress"
  > & { ref: RefObject<OtelSessionReplayHandle | null> };
  play(): Promise<void>;
  pause(): void;
  seek(seconds: number): void;
}

const INITIAL: OtelSessionReplayState = { currentTime: 0, duration: NaN, screen: null, sessionId: null, paused: true };

/** Tracks a replay's time, screen and paused state through its events. */
export function useOtelSessionReplay(): UseOtelSessionReplay {
  const ref = useRef<OtelSessionReplayHandle>(null);
  const [state, setState] = useState(INITIAL);
  const props = useMemo(() => {
    const update = (paused?: boolean) => (detail: ReplayEventDetail) =>
      setState((previous) => ({ ...detail, paused: paused ?? previous.paused }));
    return {
      ref,
      onLoadedMetadata: update(),
      onTimeUpdate: update(),
      onScreenChange: update(),
      onProgress: update(),
      onPlay: update(false),
      onPause: update(true),
      onEnded: update(true),
    };
  }, []);
  return {
    ...state,
    props,
    play: () => ref.current?.play() ?? Promise.resolve(),
    pause: () => ref.current?.pause(),
    seek: (seconds) => ref.current?.seek(seconds),
  };
}
