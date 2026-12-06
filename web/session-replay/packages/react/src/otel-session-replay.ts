"use client";

import {
  defineOtelSessionReplay,
  TAG_NAME,
  type OtelSessionReplayElement,
  type ReplayErrorDetail,
  type ReplayEventDetail,
  type ReplaySource,
} from "@otel-session-replay/element";
import { createElement, forwardRef, useEffect, useImperativeHandle, useRef, type HTMLAttributes } from "react";

type DetailEvent = "loadedmetadata" | "timeupdate" | "screenchange" | "play" | "pause" | "ended" | "progress";

const EVENT_PROPS = {
  onLoadedMetadata: "loadedmetadata",
  onTimeUpdate: "timeupdate",
  onScreenChange: "screenchange",
  onPlay: "play",
  onPause: "pause",
  onEnded: "ended",
  onProgress: "progress",
  onError: "error",
} as const satisfies Record<string, DetailEvent | "error">;

type EventProps = {
  [K in keyof typeof EVENT_PROPS]?: (detail: (typeof EVENT_PROPS)[K] extends "error" ? ReplayErrorDetail : ReplayEventDetail) => void;
};

export interface OtelSessionReplayProps extends Omit<HTMLAttributes<HTMLElement>, keyof EventProps>, EventProps {
  /** What to play. Set as the element's `source` property; keep it referentially stable, since a new value reloads. */
  source?: ReplaySource | null;
  /** The `session.id` to play when the source holds several. */
  sessionId?: string | null;
  autoplay?: boolean;
  loop?: boolean;
  /** Playback rate. */
  speed?: number;
  hideControls?: boolean;
  /** Longest tween between frames, in milliseconds; `0` steps. */
  tweenMs?: number;
}

export interface OtelSessionReplayHandle {
  play(): Promise<void>;
  pause(): void;
  /** Moves to `seconds` since the session's first frame. */
  seek(seconds: number): void;
  /** The `<otel-session-replay>` element, or `null` before mount. */
  readonly element: OtelSessionReplayElement | null;
}

/** Renders `<otel-session-replay>`, registering it on the client only. */
export const OtelSessionReplay = forwardRef<OtelSessionReplayHandle, OtelSessionReplayProps>(function OtelSessionReplay(
  { source, sessionId, autoplay, loop, speed, hideControls, tweenMs, onLoadedMetadata, onTimeUpdate, onScreenChange, onPlay, onPause, onEnded, onProgress, onError, className, ...attributes },
  ref,
) {
  const elementRef = useRef<OtelSessionReplayElement>(null);
  const handlers = useRef<EventProps>({});

  useEffect(() => {
    handlers.current = { onLoadedMetadata, onTimeUpdate, onScreenChange, onPlay, onPause, onEnded, onProgress, onError };
  });

  useEffect(() => {
    defineOtelSessionReplay();
    const element = elementRef.current!;
    const listeners = Object.entries(EVENT_PROPS).map(([prop, type]) => {
      const listener = (event: Event) => handlers.current[prop as keyof EventProps]?.((event as CustomEvent).detail);
      element.addEventListener(type, listener);
      return () => element.removeEventListener(type, listener);
    });
    return () => listeners.forEach((remove) => remove());
  }, []);

  useEffect(() => {
    elementRef.current!.sessionId = sessionId ?? null;
  }, [sessionId]);
  useEffect(() => {
    elementRef.current!.autoplay = !!autoplay;
  }, [autoplay]);
  useEffect(() => {
    elementRef.current!.loop = !!loop;
  }, [loop]);
  useEffect(() => {
    elementRef.current!.hideControls = !!hideControls;
  }, [hideControls]);
  useEffect(() => {
    if (tweenMs === undefined) elementRef.current!.removeAttribute("tween-ms");
    else elementRef.current!.tweenMs = tweenMs;
  }, [tweenMs]);
  useEffect(() => {
    if (speed !== undefined) elementRef.current!.playbackRate = speed;
  }, [speed]);
  useEffect(() => {
    elementRef.current!.source = source ?? null;
  }, [source]);

  useImperativeHandle(
    ref,
    () => ({
      play: () => elementRef.current?.play() ?? Promise.resolve(),
      pause: () => elementRef.current?.pause(),
      seek: (seconds) => elementRef.current?.seek(seconds),
      get element() {
        return elementRef.current;
      },
    }),
    [],
  );

  return createElement(TAG_NAME, { ...attributes, class: className, ref: elementRef });
});
