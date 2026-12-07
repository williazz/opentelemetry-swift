# InteractionInstrumentation

Experimental

**`InteractionInstrumentation`**, in the `InteractionInstrumentation` product, records every tap in an iOS app as an `app.widget.click` event, or as `app.screen.click` when the tap lands on no widget and `capturesScreenClicks` is on. It needs no session replay.

```mermaid
flowchart LR
  down["touch down<br/>(UIEvent, phase began)"] --> hook["UIEventHook<br/>before UIApplication.sendEvent"]
  up["touch up<br/>(phase ended, within tapSlop)"] --> hook
  hook --> resolve["WidgetResolver (main thread)<br/>marked SwiftUI view, else nearest UIControl,<br/>cell or view with a tap recognizer"]
  resolve --> emit["TapEmitter (utility queue)<br/>app.widget.click / app.screen.click"]
  emit --> logger["LoggerProvider"]
```

The hook runs before the app receives the event, so the widget is read from the hierarchy the user saw. Only the lookup runs on the main thread; the log record is built and emitted on a utility queue.

## Constructor

- [`InteractionInstrumentation(configuration:loggerProvider:)`](InteractionInstrumentation.swift)
  - : Starts recording taps. Call it on the main thread. `loggerProvider` defaults to `OpenTelemetry.instance.loggerProvider`.

## Properties

- [`InteractionInstrumentation.configuration`](InteractionInstrumentation.swift) Read only
  - : The `InteractionConfiguration` it was created with.
- [`InteractionInstrumentation.instrumentationScopeName`](InteractionInstrumentation.swift) Read only
  - : `io.opentelemetry.interaction`, the scope of every event it emits.

## Methods

- [`InteractionInstrumentation.stop()`](InteractionInstrumentation.swift)
  - : Stops recording. The `sendEvent(_:)` replacement stays installed and calls no observer for this instance.
- [`View.interactionWidget(id:name:)`](UIKit/InteractionWidgetMarker.swift)
  - : Gives a SwiftUI view a widget identity: a tap inside it becomes `app.widget.click` with `id` as `app.widget.id` and `name` as `app.widget.name`. The smallest marked view under the finger wins.
- [`UIEventHook.addObserver(_:)`](UIKit/UIEventHook.swift), [`UIEventHook.removeObserver(_:)`](UIKit/UIEventHook.swift)
  - : Show every event `UIApplication` dispatches to an observer before the app receives it. Other instrumentations that watch touches, such as session replay, can share this one hook.

## Events

- `app.widget.click`
  - : A tap on a widget. Attributes: `app.widget.id` (always), `app.screen.id` (when an owning view controller is found), `app.widget.name` (with `capturesWidgetName`), `app.screen.coordinate.x` and `.y` (with `capturesCoordinates`). The timestamp is the touch-up's hardware event time.
- `app.screen.click`
  - : A tap on no widget, only with `capturesScreenClicks`. Attributes: `app.screen.coordinate.x`, `app.screen.coordinate.y` and `app.screen.id`.

### `InteractionConfiguration`

- `capturesWidgetName` Optional
  - : Whether `app.widget.click` carries `app.widget.name`. Default `false`: the name is usually the widget's visible text.
- `capturesCoordinates` Optional
  - : Whether `app.widget.click` carries the tap's coordinates in screen pixels. Default `false`: exact positions on a custom PIN pad give its code away.
- `capturesScreenClicks` Optional
  - : Whether a tap on no widget becomes `app.screen.click`. Default `false`, for the same reason.
- `tapSlop` Optional
  - : How far, in points, a touch may move and still count as a tap. Default `10`.

## Description

A tap is a touch that lifts within `tapSlop` of where it went down; drags, scrolls and touches a gesture recognizer cancels are not taps. The widget is found in this order:

1. In SwiftUI, the smallest view marked with `interactionWidget(id:name:)` under the finger.
2. The touched view or its nearest ancestor that is a `UIControl`, a `UITableViewCell`, a `UICollectionViewCell` or has an enabled `UITapGestureRecognizer`. SwiftUI's `Toggle`, `List` rows and other views SwiftUI renders with UIKit are found this way.
3. The touched view itself when it has an `accessibilityIdentifier`.

`app.widget.id` is the marked id, else the first non-empty `accessibilityIdentifier` from the touched view up to the widget, else a path from the screen's view controller down to the widget: type names with positions among siblings of the same type, and index paths for cells, such as `MyApp.CartViewController/UIView[0]/UIStackView[0]/UIButton[1]`. The path stays the same across launches while the layout does, but contains UIKit and SwiftUI private type names that an OS update can change; set identifiers for widgets you query by id.

`app.widget.name` is the widget's `accessibilityLabel`, else a button's title, else the text of the first `UILabel` inside it. UIKit fills in default accessibility labels only while an assistive technology runs, so the label is read directly.

`app.screen.id` is the type name of the view controller that owns the tapped view, or for a `UIHostingController` the type of its root SwiftUI view, such as `MyApp.CartView`.

SwiftUI keeps `accessibilityIdentifier(_:)` and accessibility labels out of process memory until an assistive technology asks for them: with VoiceOver off, a `UIHostingController`'s accessibility tree is empty. A SwiftUI `Button` or `onTapGesture` view without `interactionWidget(id:name:)` therefore has no widget identity, and its taps become `app.screen.click` when `capturesScreenClicks` is on and nothing otherwise.

Taps on the system keyboard never reach the app, so they are not recorded.

## Examples

### Record taps on widgets

```swift
import InteractionInstrumentation

let interaction = InteractionInstrumentation()
```

A tap on `UIButton` with `accessibilityIdentifier` `checkout.pay` emits:

```text
app.widget.click  app.widget.id=checkout.pay  app.screen.id=MyApp.CartViewController
```

### Name a SwiftUI button and record coordinates

```swift
let interaction = InteractionInstrumentation(configuration: InteractionConfiguration(
  capturesWidgetName: true, capturesCoordinates: true))

Button("Pay") { pay() }
  .interactionWidget(id: "checkout.pay", name: "Pay")
```

```text
app.widget.click  app.widget.id=checkout.pay  app.widget.name=Pay
                  app.screen.coordinate.x=660  app.screen.coordinate.y=1413  app.screen.id=MyApp.CartView
```

## Specifications

- [`app.widget.click` and `app.screen.click`](https://github.com/open-telemetry/semantic-conventions-client-side/blob/b445d40e030b453b480b8829a5755f5d02e04ef2/model/app/events.yaml), client-side semantic conventions, development.
- [`app.widget.*`, `app.screen.*` attributes](https://github.com/open-telemetry/semantic-conventions-client-side/blob/b445d40e030b453b480b8829a5755f5d02e04ef2/model/app/registry.yaml): "The location of the click event MUST be provided in absolute screen pixels."

## Compatibility

| Platform | Supported |
| --- | --- |
| iOS, iPadOS, Mac Catalyst 15+ | Yes |
| tvOS, watchOS, visionOS, macOS | No: the module builds, but `InteractionInstrumentation` and `UIEventHook` exist only on iOS |

## Related

- [`Sessions`](../Sessions/README.md), which adds `session.id` to these events.
