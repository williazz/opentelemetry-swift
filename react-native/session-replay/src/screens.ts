import NativeOTelSessionReplay from "./specs/NativeOTelSessionReplay"

let current: string | undefined

/** Names the screen on show. Replay records it as `app.screen.name` on each frame and tap until
 * the next name. Does nothing when the native module isn't linked. */
export function setScreenName(name: string): void {
  if (name === current) return
  current = name
  NativeOTelSessionReplay?.setScreenName(name)
}

/** The part of a React Navigation container ref that `trackNavigation` uses. */
export interface NavigationRefLike {
  addListener(event: "ready" | "state", callback: () => void): () => void
  isReady(): boolean
  getCurrentRoute(): { name: string } | undefined
}

/** Names each screen after the focused route of a React Navigation container, from its ref.
 * Call it once, before or after the container mounts; it returns a function that stops. */
export function trackNavigation(ref: NavigationRefLike): () => void {
  const update = () => {
    const route = ref.getCurrentRoute()
    if (route) setScreenName(route.name)
  }
  const stops = [ref.addListener("ready", update), ref.addListener("state", update)]
  if (ref.isReady()) update()
  return () => stops.forEach((stop) => stop())
}
