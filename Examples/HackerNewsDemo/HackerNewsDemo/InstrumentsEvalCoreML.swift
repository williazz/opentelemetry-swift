/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import CoreML
import Foundation
import os

extension InstrumentsEvalScenario {
  /// A 257-byte linear regressor (y = 2x) made with Create ML, so the eval needs no model file in the repository.
  static let evalModelBase64 = """
  CAESawoHCgF4GgISAFIHCgF5GgISAFoBeaIGUwoYSW5zdHJ1bWVudHMgZXZhbDogeSA9IDJ4EgExGg1PcGVuVGVsZW1ldHJ5ogYkChpjb20uYXBwbGUu\
  Y3JlYXRlbWwudmVyc2lvbhIGMjYuNi4yygyOAQqLAQo5CAESKwoHCgF4GgISAFIgChN2ZWN0b3JpemVkX2ZlYXR1cmVzGgkqBwoBARDAgATSJQcKBQoB\
  eBABCk4IARIxCiAKE3ZlY3Rvcml6ZWRfZmVhdHVyZXMaCSoHCgEBEMCABFIHCgF5GgISAFoBeaIGAOISFgoKCghrUdYxh8L/PxIIeXRiXbG2sT8=
  """

  /// Compiles the model, loads it synchronously with three compute-unit settings and once asynchronously, runs 20
  /// predictions after each load, and fails one load on purpose. Each compile and load is bracketed by a `truth`
  /// signpost.
  static func runCoreML() {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("eval-coreml-\(seed)")
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let source = directory.appendingPathComponent("EvalLinear.mlmodel")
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
    _ = truth("kind=coreml step=load-missing expect=error") {
      try? MLModel(contentsOf: directory.appendingPathComponent("Missing.mlmodelc"))
    }
    Thread.sleep(forTimeInterval: 1)
  }

  private static func predict(_ model: MLModel?) {
    guard let model else { return }
    for x in 0 ..< 20 {
      let input = try? MLDictionaryFeatureProvider(dictionary: ["x": Double(x)])
      if let input {
        _ = try? model.prediction(from: input)
      }
    }
  }
}
