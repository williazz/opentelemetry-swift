"use client";

import { OtelSessionReplay, useOtelSessionReplay } from "@otel-session-replay/react";
import { useState } from "react";

const SPEEDS = [0.5, 1, 2, 4];

export function ReplayDemo({ source }: { source: string }) {
  const replay = useOtelSessionReplay();
  const [speed, setSpeed] = useState(1);

  return (
    <>
      <div className="toolbar">
        <button type="button" data-testid="play" onClick={() => replay.play()}>Play</button>
        <button type="button" data-testid="pause" onClick={() => replay.pause()}>Pause</button>
        <button type="button" data-testid="seek" onClick={() => replay.seek(31.2)}>Seek to 31.2 s</button>
        <label>
          Speed{" "}
          <select data-testid="speed" value={speed} onChange={(event) => setSpeed(Number(event.target.value))}>
            {SPEEDS.map((s) => <option key={s} value={s}>{s}×</option>)}
          </select>
        </label>
        <span>Time <output data-testid="time">{replay.currentTime.toFixed(1)}</output> s</span>
        <span>Screen <output data-testid="screen">{replay.screen ?? ""}</output></span>
      </div>
      <OtelSessionReplay
        {...replay.props}
        data-testid="replay"
        style={{ height: 640 }}
        source={source}
        speed={speed}
        onError={({ error }) => console.error(error)}
      />
    </>
  );
}
