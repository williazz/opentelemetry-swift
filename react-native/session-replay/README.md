# @opentelemetry-swift/react-native-session-replay

Experimental

**`@opentelemetry-swift/react-native-session-replay`** is an optional companion to the
OpenTelemetry Swift `SessionReplay` module for React Native apps on iOS. It names screens after
React Navigation routes and overrides replay privacy for a subtree from JavaScript.

```mermaid
flowchart LR
  N[NavigationContainer ref]:::y -->|trackNavigation| S[setScreenName]:::y
  S -->|TurboModule OTelSessionReplay| P[ScreenTracker.ScreenChange notification]:::b
  P --> R[SessionReplay: app.screen.name on frames and taps]:::p
  V["&lt;ReplayPrivacy mode&gt;"]:::y -->|Fabric OTelReplayPrivacyView| K[UIView.sessionReplayPrivacyValue]:::b
  K --> R
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef p fill:#f4cccc,stroke:#000,color:#b45f06
```

## Functions

- `setScreenName(name)`
  - : Names the screen on show. Replay records `name` as `app.screen.name` on each frame and tap
    until the next call. A repeated name is ignored.
- `trackNavigation(ref)`
  - : Calls `setScreenName` with the focused route's name when the container becomes ready and on
    each state change. `ref` is a React Navigation container ref, from
    `createNavigationContainerRef()` or `useNavigationContainerRef()`. Returns a function that
    stops tracking.

## Components

- `<ReplayPrivacy mode>`
  - : A `View` whose subtree replay treats as `mode` says, overriding the SDK's privacy settings:
    `"mask"` replaces text with its length and images with placeholders, `"unmask"` shows them
    (secure inputs stay masked), and `"hide"` draws an empty placeholder and drops touches on it.
    It takes every `View` prop.

## Description

The native SDK replays a React Native app without this package. It reads Fabric's
`RCTParagraphComponentView.attributedText` and the legacy `RCTTextView`'s text storage, and masks
all text by default. The package adds what only JavaScript knows: route names and per-component
privacy.

Neither native part links the `SessionReplay` module. The module posts the notification replay
already reads screen names from, and the component sets `sessionReplayPrivacyValue` on its view
by key, so the package works whether the app adds the SDK by Swift Package Manager or CocoaPods,
and does nothing when replay isn't in the app.

## Examples

### Name screens after routes

```tsx
import { NavigationContainer, createNavigationContainerRef } from "@react-navigation/native"
import { trackNavigation } from "@opentelemetry-swift/react-native-session-replay"

const navigationRef = createNavigationContainerRef()
trackNavigation(navigationRef)

export const App = () => <NavigationContainer ref={navigationRef}>{/* screens */}</NavigationContainer>
```

Each replay record then carries `app.screen.name`, such as `Login` or `DemoPodcastList`.

### Mask a balance, hide a card

```tsx
import { ReplayPrivacy } from "@opentelemetry-swift/react-native-session-replay"

<ReplayPrivacy mode="mask">
  <Text>{balance}</Text>
</ReplayPrivacy>
<ReplayPrivacy mode="hide">
  <CardDetails card={card} />
</ReplayPrivacy>
```

The balance replays as a bar the length of its text, and the card as an empty grey box.

## Compatibility

| Platform | Support |
| --- | --- |
| iOS, React Native 0.76 or later, New Architecture | Yes |
| iOS, legacy architecture | No: set `sessionReplayPrivacy` on native views instead |
| Android | No: the package has no Android code |

## Related

- [`SessionReplay` module](../../Sources/Instrumentation/SessionReplay/README.md)
- Eval: `Examples/SessionReplayPlayer/eval/apps/ignite/apply-rn-package.sh`
