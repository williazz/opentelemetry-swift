import type { ViewProps } from "react-native"
import { createElement } from "react"
import OTelReplayPrivacyView from "./specs/OTelReplayPrivacyViewNativeComponent"

/** How replay treats a subtree: `mask` replaces its text with its length and its images with
 * placeholders, `unmask` shows them (secure inputs stay masked), and `hide` draws an empty
 * placeholder and drops touches on it. */
export type ReplayPrivacyMode = "mask" | "unmask" | "hide"

export interface ReplayPrivacyProps extends ViewProps {
  mode: ReplayPrivacyMode
}

/** A view whose subtree replay treats as `mode` says, overriding the SDK's privacy settings. */
export function ReplayPrivacy(props: ReplayPrivacyProps) {
  return createElement(OTelReplayPrivacyView, props)
}
