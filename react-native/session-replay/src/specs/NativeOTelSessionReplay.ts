import type { TurboModule } from "react-native"
import { TurboModuleRegistry } from "react-native"

export interface Spec extends TurboModule {
  setScreenName(name: string): void
}

export default TurboModuleRegistry.get<Spec>("OTelSessionReplay")
