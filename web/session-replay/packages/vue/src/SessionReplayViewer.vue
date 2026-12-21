<script setup lang="ts">
import {
  defineOtelSessionReplay,
  type OtelSessionReplayElement,
  type ReplayErrorDetail,
  type ReplayEventDetail,
  type ReplaySource,
} from "@otel-session-replay/element";
import { onMounted, shallowRef, toRaw, watch } from "vue";

export interface OtelSessionReplayProps {
  source?: ReplaySource | null;
  sessionId?: string | null;
  autoplay?: boolean;
  loop?: boolean;
  speed?: number;
  hideControls?: boolean;
  tweenMs?: number;
  currentTime?: number;
}

const props = defineProps<OtelSessionReplayProps>();

const emit = defineEmits<{
  loadedmetadata: [detail: ReplayEventDetail];
  timeupdate: [detail: ReplayEventDetail];
  screenchange: [detail: ReplayEventDetail];
  play: [detail: ReplayEventDetail];
  pause: [detail: ReplayEventDetail];
  ended: [detail: ReplayEventDetail];
  progress: [detail: ReplayEventDetail];
  error: [detail: ReplayErrorDetail];
  "update:currentTime": [seconds: number];
}>();

const element = shallowRef<OtelSessionReplayElement | null>(null);
let emittedTime: number | undefined;

function detail<T>(event: Event): T {
  return (event as CustomEvent<T>).detail;
}

function seek(seconds: number): void {
  element.value?.seek(seconds);
}

function onLoadedMetadata(event: Event): void {
  emit("loadedmetadata", detail(event));
  if (props.currentTime !== undefined && props.currentTime !== emittedTime) seek(props.currentTime);
}

function onTimeUpdate(event: Event): void {
  const replay = detail<ReplayEventDetail>(event);
  emittedTime = replay.currentTime;
  emit("timeupdate", replay);
  emit("update:currentTime", replay.currentTime);
}

onMounted(() => {
  defineOtelSessionReplay();
  watch(
    () => props.source,
    (source) => {
      if (element.value) element.value.source = source == null ? null : toRaw(source);
    },
    { immediate: true },
  );
});

watch(
  () => props.currentTime,
  (seconds) => {
    if (seconds !== undefined && seconds !== emittedTime) seek(seconds);
  },
);

defineExpose({
  element,
  play: (): Promise<void> => element.value?.play() ?? Promise.resolve(),
  pause: (): void => element.value?.pause(),
  seek,
});
</script>

<template>
  <otel-session-replay
    ref="element"
    :session-id="sessionId ?? undefined"
    :autoplay="autoplay || undefined"
    :loop="loop || undefined"
    :hide-controls="hideControls ? '' : undefined"
    :speed="speed"
    :tween-ms="tweenMs"
    @loadedmetadata="onLoadedMetadata"
    @timeupdate="onTimeUpdate"
    @screenchange="emit('screenchange', detail($event))"
    @play="emit('play', detail($event))"
    @pause="emit('pause', detail($event))"
    @ended="emit('ended', detail($event))"
    @progress="emit('progress', detail($event))"
    @error="emit('error', detail($event))"
  />
</template>
