<script lang="ts">
  import { asset } from "$app/paths";
  import { OtelSessionReplay } from "@otel-session-replay/svelte";

  let player: ReturnType<typeof OtelSessionReplay> | undefined = $state();
  let currentTime = $state(0);
  let screen: string | null = $state(null);
  let speed = $state(1);
</script>

<main>
  <h1 data-testid="framework">Svelte</h1>
  <p><a href="/" data-sveltekit-reload>All frameworks</a></p>

  <OtelSessionReplay
    bind:this={player}
    bind:currentTime
    bind:screen
    source={asset("session.json.gz")}
    {speed}
    data-testid="replay"
    style="height: 640px"
  />

  <div class="controls">
    <button type="button" data-testid="play" onclick={() => player?.play()}>Play</button>
    <button type="button" data-testid="pause" onclick={() => player?.pause()}>Pause</button>
    <button type="button" data-testid="seek" onclick={() => player?.seek(31.2)}>Seek to 31.2 s</button>
    <label>
      Speed
      <select data-testid="speed" bind:value={speed}>
        <option value={0.5}>0.5×</option>
        <option value={1}>1×</option>
        <option value={2}>2×</option>
        <option value={4}>4×</option>
      </select>
    </label>
  </div>

  <dl>
    <dt>Time</dt>
    <dd><output data-testid="time">{currentTime.toFixed(1)}</output> s</dd>
    <dt>Screen</dt>
    <dd><output data-testid="screen">{screen ?? ""}</output></dd>
  </dl>
</main>

<style>
  main {
    margin: 0 auto;
    max-width: 720px;
    padding: 24px;
    font: 15px/1.5 system-ui, sans-serif;
  }
  .controls {
    display: flex;
    gap: 8px;
    align-items: center;
    margin-top: 12px;
  }
  dl {
    display: grid;
    grid-template-columns: max-content 1fr;
    gap: 4px 12px;
  }
  dd {
    margin: 0;
    font-variant-numeric: tabular-nums;
  }
</style>
