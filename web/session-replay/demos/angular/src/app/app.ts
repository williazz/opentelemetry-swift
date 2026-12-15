import { Component, signal } from "@angular/core";
import { OtelSessionReplay, type ReplayEventDetail } from "@otel-session-replay/angular";

@Component({
  selector: "app-root",
  imports: [OtelSessionReplay],
  template: `
    <main>
      <h1 data-testid="framework">Angular</h1>
      <p><a href="/">All frameworks</a></p>

      <otel-session-replay
        #player="otelSessionReplay"
        data-testid="replay"
        style="height: 640px"
        [source]="source"
        [speed]="speed()"
        [(currentTime)]="currentTime"
        (screenchange)="onScreenChange($event)"
      ></otel-session-replay>

      <div class="controls">
        <button type="button" data-testid="play" (click)="player.play()">Play</button>
        <button type="button" data-testid="pause" (click)="player.pause()">Pause</button>
        <button type="button" data-testid="seek" (click)="player.seek(31.2)">Seek to 31.2 s</button>
        <label>
          Speed
          <select data-testid="speed" [value]="speed()" (change)="speed.set(+$any($event.target).value)">
            @for (option of speeds; track option) {
              <option [value]="option" [attr.selected]="option === speed() ? '' : null">{{ option }}×</option>
            }
          </select>
        </label>
      </div>

      <dl>
        <dt>Time</dt>
        <dd><output data-testid="time">{{ currentTime().toFixed(1) }}</output> s</dd>
        <dt>Screen</dt>
        <dd><output data-testid="screen">{{ screen() ?? "" }}</output></dd>
      </dl>
    </main>
  `,
  styles: `
    main {
      margin: 0 auto;
      max-width: 720px;
      padding: 24px;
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
  `,
})
export class App {
  protected readonly source = "session.json.gz";
  protected readonly speeds = [0.5, 1, 2, 4];
  protected readonly speed = signal(1);
  protected readonly currentTime = signal(0);
  protected readonly screen = signal<string | null>(null);

  protected onScreenChange(event: CustomEvent<ReplayEventDetail>): void {
    this.screen.set(event.detail.screen);
  }
}
