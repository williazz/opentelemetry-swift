import { beforeEach, describe, expect, it, vi } from "vitest"

const native = vi.hoisted(() => ({ setScreenName: vi.fn() }))
vi.mock("../src/specs/NativeOTelSessionReplay", () => ({ default: native }))

type Listener = () => void

function navigationRef(ready: boolean, route?: string) {
  const listeners: Record<string, Listener[]> = {}
  const ref = {
    route,
    ready,
    addListener(event: "ready" | "state", callback: Listener) {
      ;(listeners[event] ??= []).push(callback)
      return () => {
        listeners[event] = listeners[event].filter((listener) => listener !== callback)
      }
    },
    isReady: () => ref.ready,
    getCurrentRoute: () => (ref.route ? { name: ref.route } : undefined),
    emit(event: "ready" | "state", route: string) {
      ref.route = route
      for (const listener of listeners[event] ?? []) listener()
    },
    listenerCount: () => Object.values(listeners).flat().length,
  }
  return ref
}

describe("screen names", () => {
  beforeEach(async () => {
    vi.resetModules()
    native.setScreenName.mockClear()
  })

  it("forwards each new name once", async () => {
    const { setScreenName } = await import("../src/screens")

    setScreenName("Login")
    setScreenName("Login")
    setScreenName("Welcome")

    expect(native.setScreenName.mock.calls).toEqual([["Login"], ["Welcome"]])
  })

  it("names the focused route when the container becomes ready and on each state change", async () => {
    const { trackNavigation } = await import("../src/screens")
    const ref = navigationRef(false)

    trackNavigation(ref)
    ref.emit("ready", "Login")
    ref.emit("state", "Demo")

    expect(native.setScreenName.mock.calls).toEqual([["Login"], ["Demo"]])
  })

  it("names the current route at once when the container is already ready", async () => {
    const { trackNavigation } = await import("../src/screens")

    trackNavigation(navigationRef(true, "Welcome"))

    expect(native.setScreenName.mock.calls).toEqual([["Welcome"]])
  })

  it("stops listening when its returned function is called", async () => {
    const { trackNavigation } = await import("../src/screens")
    const ref = navigationRef(true, "Welcome")

    const stop = trackNavigation(ref)
    stop()
    ref.emit("state", "Podcast")

    expect(ref.listenerCount()).toBe(0)
    expect(native.setScreenName.mock.calls).toEqual([["Welcome"]])
  })
})
