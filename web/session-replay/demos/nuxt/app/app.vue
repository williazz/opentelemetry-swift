<script setup lang="ts">
import { OtelSessionReplay } from "@otel-session-replay/vue";
import { ref } from "vue";

const replay = ref<InstanceType<typeof OtelSessionReplay> | null>(null);
const currentTime = ref(0);
const screen = ref<string | null>(null);
const speed = ref(1);
const source = `${useRuntimeConfig().app.baseURL}session.json.gz`;
</script>

<template>
  <main>
    <p><a href="/">All frameworks</a></p>
    <h1 data-testid="framework">Nuxt</h1>
    <OtelSessionReplay
      ref="replay"
      v-model:current-time="currentTime"
      data-testid="replay"
      class="replay"
      :source="source"
      :speed="speed"
      @screenchange="screen = $event.screen"
    />
    <div class="controls">
      <button type="button" data-testid="play" @click="replay?.play()">Play</button>
      <button type="button" data-testid="pause" @click="replay?.pause()">Pause</button>
      <button type="button" data-testid="seek" @click="replay?.seek(31.2)">Seek to 31.2 s</button>
      <label>
        Speed
        <select v-model.number="speed" data-testid="speed">
          <option v-for="rate in [0.5, 1, 2, 4]" :key="rate" :value="rate">{{ rate }}×</option>
        </select>
      </label>
    </div>
    <dl>
      <dt>Time</dt>
      <dd><output data-testid="time">{{ currentTime.toFixed(1) }}</output> s</dd>
      <dt>Screen</dt>
      <dd><output data-testid="screen">{{ screen ?? "" }}</output></dd>
    </dl>
  </main>
</template>
