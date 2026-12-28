/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(CoreML) && canImport(ObjectiveC)

  import CoreML
  import Foundation
  import ObjectiveC
  import OpenTelemetryApi

  /// Records a span for every Core ML model load and compilation: `MLModel(contentsOf:)`,
  /// `MLModel(contentsOf:configuration:)`, `MLModel.load(contentsOf:configuration:)` and `MLModel.compileModel(at:)`,
  /// including the ones in Xcode's generated model classes.
  ///
  /// It wraps those class methods of `MLModel`; it calls the original every time, with the same arguments, and
  /// returns its result unchanged. Predictions are not wrapped.
  ///
  /// ```swift
  /// CoreMLInstrumentation.install()
  /// ```
  public final class CoreMLInstrumentation: @unchecked Sendable {
    public static let instrumentationScopeName = "io.opentelemetry.coreml"
    public static let loadSpanName = "ios.coreml.load"
    public static let compileSpanName = "ios.coreml.compile"
    public static let modelName = "ios.coreml.model.name"
    public static let computeUnits = "ios.coreml.compute_units"
    public static let asynchronous = "ios.coreml.async"

    private static let installLock = NSLock()
    private nonisolated(unsafe) static var installed: CoreMLInstrumentation?

    /// Whether `install` has run.
    package static var hasInstalled: Bool {
      installLock.withLock { installed != nil }
    }

    private let tracerProvider: TracerProvider?
    private let asyncLock = NSLock()
    private var asyncInFlight: [String: Int] = [:]
    private static let depthKey = "io.opentelemetry.coreml.depth"

    /// Starts recording model loads and compilations, once per process; later calls do nothing.
    ///
    /// - Parameter tracerProvider: The provider to record with. Defaults to the global one, read at each span.
    @discardableResult
    public static func install(tracerProvider: TracerProvider? = nil) -> CoreMLInstrumentation {
      installLock.withLock {
        if let installed {
          return installed
        }
        let instrumentation = CoreMLInstrumentation(tracerProvider: tracerProvider)
        instrumentation.wrapClassMethods()
        installed = instrumentation
        return instrumentation
      }
    }

    init(tracerProvider: TracerProvider?) {
      self.tracerProvider = tracerProvider
    }

    /// Runs `body` with this thread marked as inside a wrapped call. Core ML's own methods call each other (the
    /// asynchronous load calls the synchronous one on its queue, `MLModel(contentsOf:)` calls the configured
    /// variant), and only the outermost call gets a span.
    func outermost<T>(url: URL, _ body: (Bool) -> T) -> T {
      let thread = Thread.current.threadDictionary
      let depth = thread[Self.depthKey] as? Int ?? 0
      let isAsyncInner = asyncLock.withLock { asyncInFlight[url.path, default: 0] > 0 }
      thread[Self.depthKey] = depth + 1
      defer { thread[Self.depthKey] = depth }
      return body(depth == 0 && !isAsyncInner)
    }

    func beginAsync(url: URL) {
      asyncLock.withLock { asyncInFlight[url.path, default: 0] += 1 }
    }

    func endAsync(url: URL) {
      asyncLock.withLock {
        let count = asyncInFlight[url.path, default: 1] - 1
        asyncInFlight[url.path] = count > 0 ? count : nil
      }
    }

    func startSpan(_ name: String, url: URL, configuration: MLModelConfiguration?, asynchronous: Bool) -> Span {
      var builder = (tracerProvider ?? OpenTelemetry.instance.tracerProvider)
        .get(instrumentationName: Self.instrumentationScopeName)
        .spanBuilder(spanName: name)
        .setAttribute(key: Self.modelName, value: Self.modelName(of: url))
        .setAttribute(key: Self.asynchronous, value: asynchronous)
      if let configuration {
        builder = builder.setAttribute(key: Self.computeUnits, value: Self.name(of: configuration.computeUnits))
      }
      return builder.startSpan()
    }

    static func modelName(of url: URL) -> String {
      let name = url.deletingPathExtension().lastPathComponent
      let suffixLength = 37
      guard name.count > suffixLength else { return name }
      let suffix = name.suffix(suffixLength)
      guard suffix.first == "_", UUID(uuidString: String(suffix.dropFirst())) != nil else { return name }
      return String(name.dropLast(suffixLength))
    }

    static func end(_ span: Span, error: Error?) {
      if let error = error as NSError? {
        span.setAttribute(key: "error.type", value: "\(error.domain):\(error.code)")
        span.status = .error(description: error.localizedDescription)
      }
      span.end()
    }

    /// By raw value, because `cpuAndNeuralEngine` is newer than the package's deployment targets.
    static func name(of units: MLComputeUnits) -> String {
      switch units.rawValue {
      case 0: return "cpu_only"
      case 1: return "cpu_and_gpu"
      case 2: return "all"
      case 3: return "cpu_and_neural_engine"
      default: return "unknown"
      }
    }

    private func wrapClassMethods() {
      guard let meta = object_getClass(MLModel.self) else { return }
      wrapLoad(meta)
      wrapLoadWithConfiguration(meta)
      wrapAsyncLoad(meta)
      wrapCompile(meta)
      wrapAsyncCompile(meta)
    }

    private typealias ErrorPointer = AutoreleasingUnsafeMutablePointer<NSError?>?

    /// `+[MLModel modelWithContentsOfURL:error:]`
    private func wrapLoad(_ meta: AnyClass) {
      typealias Original = @convention(c) (AnyClass, Selector, NSURL, ErrorPointer) -> MLModel?
      let selector = NSSelectorFromString("modelWithContentsOfURL:error:")
      guard let method = class_getInstanceMethod(meta, selector) else { return }
      let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
      typealias Block = @convention(block) (AnyClass, NSURL, ErrorPointer) -> MLModel?
      let block: Block = { [self] receiver, url, error in
        outermost(url: url as URL) { isOutermost in
          let span = isOutermost
            ? startSpan(Self.loadSpanName, url: url as URL, configuration: nil, asynchronous: false) : nil
          var caught: NSError?
          let model = original(receiver, selector, url, &caught)
          error?.pointee = caught
          span.map { Self.end($0, error: model == nil ? caught : nil) }
          return model
        }
      }
      method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// `+[MLModel modelWithContentsOfURL:configuration:error:]`
    private func wrapLoadWithConfiguration(_ meta: AnyClass) {
      typealias Original = @convention(c) (AnyClass, Selector, NSURL, MLModelConfiguration, ErrorPointer) -> MLModel?
      let selector = NSSelectorFromString("modelWithContentsOfURL:configuration:error:")
      guard let method = class_getInstanceMethod(meta, selector) else { return }
      let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
      typealias Block = @convention(block) (AnyClass, NSURL, MLModelConfiguration, ErrorPointer) -> MLModel?
      let block: Block = { [self] receiver, url, configuration, error in
        outermost(url: url as URL) { isOutermost in
          let span = isOutermost
            ? startSpan(Self.loadSpanName, url: url as URL, configuration: configuration, asynchronous: false) : nil
          var caught: NSError?
          let model = original(receiver, selector, url, configuration, &caught)
          error?.pointee = caught
          span.map { Self.end($0, error: model == nil ? caught : nil) }
          return model
        }
      }
      method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// `+[MLModel loadContentsOfURL:configuration:completionHandler:]`
    private func wrapAsyncLoad(_ meta: AnyClass) {
      typealias Completion = @convention(block) (MLModel?, NSError?) -> Void
      typealias Original = @convention(c) (AnyClass, Selector, NSURL, MLModelConfiguration, @escaping Completion) -> Void
      let selector = NSSelectorFromString("loadContentsOfURL:configuration:completionHandler:")
      guard let method = class_getInstanceMethod(meta, selector) else { return }
      let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
      typealias Block = @convention(block) (AnyClass, NSURL, MLModelConfiguration, @escaping Completion) -> Void
      let block: Block = { [self] receiver, url, configuration, completion in
        outermost(url: url as URL) { isOutermost in
          guard isOutermost else {
            original(receiver, selector, url, configuration, completion)
            return
          }
          let span = startSpan(Self.loadSpanName, url: url as URL, configuration: configuration, asynchronous: true)
          beginAsync(url: url as URL)
          original(receiver, selector, url, configuration) { model, error in
            self.endAsync(url: url as URL)
            Self.end(span, error: model == nil ? error : nil)
            completion(model, error)
          }
        }
      }
      method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// `+[MLModel compileModelAtURL:error:]`
    private func wrapCompile(_ meta: AnyClass) {
      typealias Original = @convention(c) (AnyClass, Selector, NSURL, ErrorPointer) -> NSURL?
      let selector = NSSelectorFromString("compileModelAtURL:error:")
      guard let method = class_getInstanceMethod(meta, selector) else { return }
      let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
      typealias Block = @convention(block) (AnyClass, NSURL, ErrorPointer) -> NSURL?
      let block: Block = { [self] receiver, url, error in
        outermost(url: url as URL) { isOutermost in
          let span = isOutermost
            ? startSpan(Self.compileSpanName, url: url as URL, configuration: nil, asynchronous: false) : nil
          var caught: NSError?
          let compiled = original(receiver, selector, url, &caught)
          error?.pointee = caught
          span.map { Self.end($0, error: compiled == nil ? caught : nil) }
          return compiled
        }
      }
      method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// `+[MLModel compileModelAtURL:completionHandler:]`
    private func wrapAsyncCompile(_ meta: AnyClass) {
      typealias Completion = @convention(block) (NSURL?, NSError?) -> Void
      typealias Original = @convention(c) (AnyClass, Selector, NSURL, @escaping Completion) -> Void
      let selector = NSSelectorFromString("compileModelAtURL:completionHandler:")
      guard let method = class_getInstanceMethod(meta, selector) else { return }
      let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
      typealias Block = @convention(block) (AnyClass, NSURL, @escaping Completion) -> Void
      let block: Block = { [self] receiver, url, completion in
        outermost(url: url as URL) { isOutermost in
          guard isOutermost else {
            original(receiver, selector, url, completion)
            return
          }
          let span = startSpan(Self.compileSpanName, url: url as URL, configuration: nil, asynchronous: true)
          beginAsync(url: url as URL)
          original(receiver, selector, url) { compiled, error in
            self.endAsync(url: url as URL)
            Self.end(span, error: compiled == nil ? error : nil)
            completion(compiled, error)
          }
        }
      }
      method_setImplementation(method, imp_implementationWithBlock(block))
    }
  }

#endif
