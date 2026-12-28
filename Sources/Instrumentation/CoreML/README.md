# Core ML instrumentation

`CoreMLInstrumentation` records a span for every Core ML model load and compilation. It is the production
counterpart of the load and compile intervals in Instruments' Core ML instrument.

```mermaid
flowchart LR
  app["MLModel(contentsOf:)<br/>MLModel.load(contentsOf:configuration:)<br/>MLModel.compileModel(at:)<br/>generated model classes"] --> wrap["CoreMLInstrumentation<br/>wraps the MLModel class methods"]
  wrap --> original["Core ML"]
  wrap --> spans["TracerProvider<br/>scope io.opentelemetry.coreml"]
```

## Usage

```swift
import CoreMLInstrumentation

CoreMLInstrumentation.install()
```

Install it before the app loads its first model. It wraps these class methods of `MLModel`, calls the original every
time with the same arguments, and returns its result unchanged:

- `modelWithContentsOfURL:error:` (`MLModel(contentsOf:)`)
- `modelWithContentsOfURL:configuration:error:` (`MLModel(contentsOf:configuration:)`, used by Xcode's generated
  model classes)
- `loadContentsOfURL:configuration:completionHandler:` (`MLModel.load(contentsOf:configuration:)`)
- `compileModelAtURL:error:` and `compileModelAtURL:completionHandler:` (`MLModel.compileModel(at:)`)

## Spans

| Span | Attributes |
| --- | --- |
| `ios.coreml.load` | `ios.coreml.model.name` (the file name without its extension), `ios.coreml.compute_units` (`cpu_only`, `cpu_and_gpu`, `all`, `cpu_and_neural_engine`; when a configuration was passed), `ios.coreml.async` |
| `ios.coreml.compile` | `ios.coreml.model.name`, `ios.coreml.async` |

A failed load or compilation sets the span's status to error and `error.type` to the error's domain and code.

## Limits

- Predictions are not recorded. `MLModel` hands them to private engine classes, and a span per prediction would cost
  more than many models' inference.
- `MLModel.load(_:configuration:)` with an `MLModelAsset` is not wrapped.
- Core ML's methods call each other, so only the outermost call gets a span. While an asynchronous load or
  compilation of a model is in flight, a synchronous load of the same file on another thread gets none.
- Which compute unit ran the model (CPU, GPU or Neural Engine) has no public API at run time.
