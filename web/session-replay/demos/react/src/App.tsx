import { OtelSessionReplay, type OtelSessionReplayHandle, type ReplayEventDetail } from "@otel-session-replay/react";
import { useRef, useState } from "react";

const SOURCE = `${import.meta.env.BASE_URL}session.json.gz`;
const SPEEDS = [0.5, 1, 2, 4];

export function App() {
  const replay = useRef<OtelSessionReplayHandle>(null);
  const [time, setTime] = useState(0);
  const [screen, setScreen] = useState<string | null>(null);
  const [speed, setSpeed] = useState(1);
  const update = (detail: ReplayEventDetail) => {
    setTime(detail.currentTime);
    setScreen(detail.screen);
  };

  return (
    <main>
      <a href="/">All frameworks</a>
      <h1 data-testid="framework">React</h1>
      <div className="toolbar">
        <button type="button" data-testid="play" onClick={() => replay.current?.play()}>Play</button>
        <button type="button" data-testid="pause" onClick={() => replay.current?.pause()}>Pause</button>
        <button type="button" data-testid="seek" onClick={() => replay.current?.seek(31.2)}>Seek to 31.2 s</button>
        <label>
          Speed{" "}
          <select data-testid="speed" value={speed} onChange={(event) => setSpeed(Number(event.target.value))}>
            {SPEEDS.map((s) => <option key={s} value={s}>{s}×</option>)}
          </select>
        </label>
        <span>Time <output data-testid="time">{time.toFixed(1)}</output> s</span>
        <span>Screen <output data-testid="screen">{screen ?? ""}</output></span>
      </div>
      <OtelSessionReplay
        ref={replay}
        data-testid="replay"
        style={{ height: 640 }}
        source={SOURCE}
        speed={speed}
        onLoadedMetadata={update}
        onTimeUpdate={update}
        onScreenChange={update}
        onError={({ error }) => console.error(error)}
      />
    </main>
  );
}
