import { readFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";

export const FIXTURES = new URL("../../../fixtures/", import.meta.url);

export function fixtureBytes(name: string): Uint8Array {
  return new Uint8Array(gunzipSync(readFileSync(new URL(name, FIXTURES))));
}

export function fixtureText(name: string): string {
  return new TextDecoder().decode(fixtureBytes(name));
}

/** Renames first-generation `app.replay.*` event and attribute names to `session.replay.*` in OTLP JSON. */
export function toSecondGeneration(otlpJson: string): string {
  return otlpJson.replaceAll('"app.replay.', '"session.replay.');
}
