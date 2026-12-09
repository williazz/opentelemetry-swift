<script lang="ts">
  import { onMount, untrack } from "svelte";
  import type { HTMLAttributes } from "svelte/elements";
  import {
    defineOtelSessionReplay,
    type OtelSessionReplayElement,
    type ReplayErrorDetail,
    type ReplayEventDetail,
    type ReplaySource,
  } from "@otel-session-replay/element";

  type ReplayEventHandler = (event: CustomEvent<ReplayEventDetail>) => void;
  type ReplayEventName = "loadedmetadata" | "timeupdate" | "screenchange" | "play" | "pause" | "ended" | "progress";
  type ReplayEventProps = { [K in ReplayEventName as `on${K}`]?: ReplayEventHandler };

  interface Props
    extends Omit<HTMLAttributes<HTMLElement>, `on${ReplayEventName}` | "onerror" | "autoplay" | "loop">,
      ReplayEventProps {
    source?: ReplaySource | null;
    sessionId?: string | null;
    autoplay?: boolean;
    loop?: boolean;
    speed?: number;
    hideControls?: boolean;
    tweenMs?: number | null;
    currentTime?: number;
    screen?: string | null;
    element?: OtelSessionReplayElement | null;
    onerror?: (event: CustomEvent<ReplayErrorDetail>) => void;
  }

  let {
    source = null,
    sessionId = null,
    autoplay = false,
    loop = false,
    speed = 1,
    hideControls = false,
    tweenMs = null,
    currentTime = $bindable(0),
    screen = $bindable(null),
    element = $bindable(null),
    onloadedmetadata,
    ontimeupdate,
    onscreenchange,
    onplay,
    onpause,
    onended,
    onprogress,
    onerror,
    ...rest
  }: Props = $props();

  let defined = $state(false);
  let reportedTime = 0;

  onMount(() => {
    defineOtelSessionReplay();
    defined = true;
  });

  $effect(() => {
    const target = element;
    const value = source;
    if (defined && target) untrack(() => (target.source = value));
  });

  $effect(() => {
    const target = element;
    const seconds = currentTime;
    if (defined && target && seconds !== reportedTime) untrack(() => target.seek(seconds));
  });

  function sync(event: CustomEvent<ReplayEventDetail>, handler: ReplayEventHandler | undefined): void {
    reportedTime = event.detail.currentTime;
    currentTime = reportedTime;
    screen = event.detail.screen;
    handler?.(event);
  }

  export function play(): Promise<void> {
    return element?.play() ?? Promise.resolve();
  }

  export function pause(): void {
    element?.pause();
  }

  export function seek(seconds: number): void {
    element?.seek(seconds);
  }
</script>

<otel-session-replay
  bind:this={element}
  {...rest}
  session-id={sessionId ?? undefined}
  autoplay={autoplay ? "" : undefined}
  loop={loop ? "" : undefined}
  hide-controls={hideControls ? "" : undefined}
  speed={String(speed)}
  tween-ms={tweenMs ?? undefined}
  onloadedmetadata={(event: CustomEvent<ReplayEventDetail>) => sync(event, onloadedmetadata)}
  ontimeupdate={(event: CustomEvent<ReplayEventDetail>) => sync(event, ontimeupdate)}
  onscreenchange={(event: CustomEvent<ReplayEventDetail>) => sync(event, onscreenchange)}
  onplay={(event: CustomEvent<ReplayEventDetail>) => sync(event, onplay)}
  onpause={(event: CustomEvent<ReplayEventDetail>) => sync(event, onpause)}
  onended={(event: CustomEvent<ReplayEventDetail>) => sync(event, onended)}
  onprogress={(event: CustomEvent<ReplayEventDetail>) => sync(event, onprogress)}
  onerror={(event: CustomEvent<ReplayErrorDetail>) => onerror?.(event)}
></otel-session-replay>
