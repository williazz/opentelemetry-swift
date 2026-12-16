/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import CoreML
import Foundation
import os

extension InstrumentsEvalScenario {
  /// A 156-byte neural network (one inner product layer, y = 2x over 4 values) made with coremltools, so the eval
  /// needs no model file in the repository.
  static let evalModelBase64 = """
  CAESPQoOCgF4GgkqBwoBBBDAgARSDgoBeRoJKgcKAQQQwIAEogYaChhJbnN0cnVtZW50cyBldmFsOiB5ID0gMniiH1gKVgoCZmMSAXgaAXniCEkIBBAE\
  ogFCCkAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAABA
  """

  /// Compiles the model, loads it synchronously with three compute-unit settings and once asynchronously, runs 20
  /// predictions after each load, and fails one load on purpose. Each compile and load is bracketed by a `truth`
  /// signpost.
  static func runCoreML() {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("eval-coreml-\(seed)")
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let source = directory.appendingPathComponent("EvalNN.mlmodel")
    guard let data = Data(base64Encoded: evalModelBase64), (try? data.write(to: source)) != nil else {
      mark("coreml model-write-failed")
      return
    }
    let compiled: URL? = truth("kind=coreml step=compile expect=ok") { try? MLModel.compileModel(at: source) }
    guard let compiled else {
      mark("coreml compile-failed")
      return
    }
    Thread.sleep(forTimeInterval: 0.5)
    for (name, units) in [("cpu_only", MLComputeUnits.cpuOnly), ("all", .all), ("cpu_and_gpu", .cpuAndGPU)] {
      let configuration = MLModelConfiguration()
      configuration.computeUnits = units
      let model = truth("kind=coreml step=load units=\(name) expect=ok") {
        try? MLModel(contentsOf: compiled, configuration: configuration)
      }
      predict(model)
      Thread.sleep(forTimeInterval: 0.5)
    }
    let done = DispatchSemaphore(value: 0)
    var asyncModel: MLModel?
    let id = OSSignpostID(log: signpostLog)
    os_signpost(.begin, log: signpostLog, name: "truth", signpostID: id, "%{public}@",
                "kind=coreml step=load-async units=all expect=ok")
    MLModel.load(contentsOf: compiled, configuration: MLModelConfiguration()) { result in
      os_signpost(.end, log: signpostLog, name: "truth", signpostID: id)
      asyncModel = try? result.get()
      done.signal()
    }
    done.wait()
    predict(asyncModel)
    Thread.sleep(forTimeInterval: 0.5)
    let missing = truth("kind=coreml step=load-missing expect=error") { () -> Error? in
      do {
        _ = try MLModel(contentsOf: directory.appendingPathComponent("Missing.mlmodelc"))
        return nil
      } catch {
        return error
      }
    }
    if missing == nil {
      mark("coreml missing-model-loaded")
    }
    Thread.sleep(forTimeInterval: 1)
  }

  private static func predict(_ model: MLModel?) {
    guard let model, let array = try? MLMultiArray(shape: [4], dataType: .double) else { return }
    for x in 0 ..< 20 {
      for index in 0 ..< 4 {
        array[index] = NSNumber(value: Double(x + index))
      }
      guard let input = try? MLDictionaryFeatureProvider(dictionary: ["x": MLFeatureValue(multiArray: array)]),
            let output = try? model.prediction(from: input).featureValue(for: "y")?.multiArrayValue,
            output[0].doubleValue == Double(2 * x) else {
        mark("coreml prediction-mismatch x=\(x)")
        continue
      }
    }
  }
}
