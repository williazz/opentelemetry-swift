/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
#if NETWORK_CONNECTIVITY
  import NetworkStatus
#endif
import OpenTelemetryApi
import OpenTelemetrySdk

// The `netflap` and `netcost` scenarios of Examples/InstrumentsEval. `netflap` keeps a steady
// stream of spans, log records and requests going while the harness takes the host's default
// route away and back; `netcost` times what the connectivity processors add to one span or record.
extension InstrumentsEvalScenario {
  static let networkFlapSeconds: TimeInterval = 40
  static let costBlocks = 20
  static let costSignalsPerBlock = 2_000

  static func runNetworkFlap() {
    let tracer = OpenTelemetry.instance.tracerProvider.get(instrumentationName: scope)
    let logger = OpenTelemetry.instance.loggerProvider.get(instrumentationScopeName: scope)
    let end = Date().addingTimeInterval(networkFlapSeconds)
    var index = 0
    while Date() < end {
      let span = tracer.spanBuilder(spanName: "eval.tick").startSpan()
      span.setAttribute(key: "eval.phase", value: "net")
      span.setAttribute(key: "eval.index", value: index)
      span.end()
      logger.logRecordBuilder()
        .setBody(.string("eval.net"))
        .setAttributes(["eval.phase": .string("net"), "eval.index": .int(index)])
        .emit()
      if index.isMultiple(of: 10) {
        var components = URLComponents(url: serverURL.appendingPathComponent("eval/bytes"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "n", value: "16"), URLQueryItem(name: "i", value: String(index / 10))]
        URLSession.shared.dataTask(with: components.url!) { _, _, _ in }.resume()
      }
      index += 1
      Thread.sleep(forTimeInterval: 0.1)
    }
    Thread.sleep(forTimeInterval: 2)
  }

  static func runNetworkCost() {
    #if NETWORK_CONNECTIVITY
      let deadline = Date().addingTimeInterval(5)
      while NetworkConnectivity.shared.current() == nil, Date() < deadline {
        Thread.sleep(forTimeInterval: 0.05)
      }
      let attributeCount = NetworkConnectivity.shared.current()?.attributes.count ?? 0
      let plainTracer = TracerProviderBuilder().build().get(instrumentationName: "cost")
      let connectedTracer = TracerProviderBuilder().add(spanProcessor: NetworkConnectivitySpanProcessor()).build()
        .get(instrumentationName: "cost")
      let plainLogger = LoggerProviderBuilder().with(processors: [DiscardingLogRecordProcessor()]).build()
        .get(instrumentationScopeName: "cost")
      let connectedLogger = LoggerProviderBuilder()
        .with(processors: [NetworkConnectivityLogRecordProcessor(nextProcessor: DiscardingLogRecordProcessor())]).build()
        .get(instrumentationScopeName: "cost")
      var generator = SeededGenerator(seed: seed)
      var spans: [String: [Double]] = ["plain": [], "connected": []]
      var logs: [String: [Double]] = ["plain": [], "connected": []]
      mark("netcost start attributes=\(attributeCount)")
      for _ in 0 ..< costBlocks {
        for arm in ["plain", "connected"].shuffled(using: &generator) {
          let tracer = arm == "plain" ? plainTracer : connectedTracer
          spans[arm]!.append(cpuNanosecondsPerSignal {
            tracer.spanBuilder(spanName: "cost").startSpan().end()
          })
        }
        for arm in ["plain", "connected"].shuffled(using: &generator) {
          let logger = arm == "plain" ? plainLogger : connectedLogger
          logs[arm]!.append(cpuNanosecondsPerSignal {
            logger.logRecordBuilder().setBody(.string("cost")).emit()
          })
        }
      }
      mark("netcost end")
      let encode = { (values: [Double]) in values.map { String(format: "%.1f", $0) }.joined(separator: ",") }
      OpenTelemetry.instance.loggerProvider.get(instrumentationScopeName: scope).logRecordBuilder()
        .setEventName("eval.cost")
        .setAttributes([
          "eval.cost.attribute_count": .int(attributeCount),
          "eval.cost.signals_per_block": .int(costSignalsPerBlock),
          "eval.cost.span_plain_ns": .string(encode(spans["plain"]!)),
          "eval.cost.span_connected_ns": .string(encode(spans["connected"]!)),
          "eval.cost.log_plain_ns": .string(encode(logs["plain"]!)),
          "eval.cost.log_connected_ns": .string(encode(logs["connected"]!)),
        ])
        .emit()
    #else
      mark("netcost unsupported")
    #endif
  }

  /// Thread CPU time per call of `body`, over `costSignalsPerBlock` calls.
  private static func cpuNanosecondsPerSignal(_ body: () -> Void) -> Double {
    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    for _ in 0 ..< costSignalsPerBlock {
      body()
    }
    return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / Double(costSignalsPerBlock)
  }
}

private final class DiscardingLogRecordProcessor: LogRecordProcessor {
  func onEmit(logRecord: ReadableLogRecord) {}
  func shutdown(explicitTimeout: TimeInterval?) -> ExportResult { .success }
  func forceFlush(explicitTimeout: TimeInterval?) -> ExportResult { .success }
}
