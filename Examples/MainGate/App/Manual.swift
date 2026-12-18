import AppHang
import AudioSessionInstrumentation
import CoreDataInstrumentation
import CoreMLInstrumentation
import Foundation
import InteractionInstrumentation
import MetricKitInstrumentation
import MincoreLaunchInstrumentation
import NetworkStatus
import OpenTelemetryApi
import OpenTelemetryProtocolExporterHttp
import OpenTelemetrySdk
import ResourceExtension
import ScreenInstrumentation
import SessionReplay
import Sessions
import SignPostIntegration
import URLSessionInstrumentation
import Users
import Vitals

enum Manual {
  static var http: URLSessionInstrumentation?
  static var replay: SessionReplayInstrumentation?
  static var interaction: InteractionInstrumentation?
  static var kit: MetricKitInstrumentation?
  static var logs: BatchLogRecordProcessor?

  @MainActor static func start(_ base: URL) {
    let resource = DefaultResources().get().merging(other: Resource(attributes: ["service.name": .string("MainGate")]))
    let traces = base.appendingPathComponent("v1/traces")
    let records = base.appendingPathComponent("v1/logs")
    let metrics = base.appendingPathComponent("v1/metrics")
    SessionManagerProvider.register(sessionManager: SessionManager(configuration: SessionConfig(restorePersistedSession: false)))
    OpenTelemetry.registerPropagators(textPropagators: [W3CTraceContextPropagator()], baggagePropagator: W3CBaggagePropagator())
    let reader = PeriodicMetricReaderBuilder(exporter: OtlpHttpMetricExporter(endpoint: metrics, envVarHeaders: nil))
      .setInterval(timeInterval: 60).setExportTimeout(timeInterval: 30).build()
    OpenTelemetry.registerMeterProvider(meterProvider: MeterProviderSdk.builder().setResource(resource: resource)
      .registerMetricReader(reader: reader)
      .registerView(selector: InstrumentSelector.builder().setInstrument(name: ".*").build(), view: View.builder().build())
      .build())
    VitalsManagerProvider.register(vitalsManager: VitalsManager())
    let past: Set<String> = ["io.opentelemetry.lifecycle", "io.opentelemetry.kscrash"]
    let exporter = OtlpHttpTraceExporter(endpoint: traces, envVarHeaders: nil)
    OpenTelemetry.registerTracerProvider(tracerProvider: TracerProviderBuilder().with(resource: resource)
      .add(spanProcessor: SessionSpanProcessor())
      .add(spanProcessor: UserSpanProcessor())
      .add(spanProcessor: ScopeSkippingSpanProcessor(VitalsSpanProcessor(), skipping: past))
      .add(spanProcessor: ScopeSkippingSpanProcessor(ScreenSpanProcessor(), skipping: past))
      .add(spanProcessor: ScopeSkippingSpanProcessor(NetworkConnectivitySpanProcessor(), skipping: past))
      .add(spanProcessor: BatchSpanProcessor(spanExporter: exporter, scheduleDelay: 5))
      .add(spanProcessor: OSSignposterIntegration()).build())
    let batch = BatchLogRecordProcessor(logRecordExporter: OtlpHttpLogExporter(endpoint: records, envVarHeaders: nil), scheduleDelay: 5)
    logs = batch
    let network = ScopeSkippingLogRecordProcessor(NetworkConnectivityLogRecordProcessor(nextProcessor: batch),
                                                  skipping: past, nextProcessor: batch)
    let vitals = ScopeSkippingLogRecordProcessor(VitalsLogRecordProcessor(nextProcessor: network),
                                                 skipping: past.union([ReplayConstants.instrumentationScope]), nextProcessor: network)
    let screen = ScopeSkippingLogRecordProcessor(ScreenLogRecordProcessor(nextProcessor: vitals), skipping: past, nextProcessor: vitals)
    OpenTelemetry.registerLoggerProvider(loggerProvider: LoggerProviderBuilder().with(resource: resource)
      .with(processors: [SessionLogRecordProcessor(nextProcessor: UserLogRecordProcessor(nextProcessor: screen))]).build())
    SessionEventInstrumentation.install()
    MincoreLaunchInstrumentation.install()
    ScreenInstrumentation.install()
    NetworkChangeInstrumentation.install()
    http = URLSessionInstrumentation(configuration: URLSessionInstrumentationConfiguration(
      shouldInstrument: { request in ![records, metrics, traces].contains(where: { $0 == request.url }) },
      semanticConvention: .old, instrumentsSessionDelegatesOnResume: true))
    replay = SessionReplayInstrumentation()
    replay?.start()
    interaction = InteractionInstrumentation()
    var hang = AppHangInstrumentationConfiguration()
    hang.recordsHangsWhileTraced = true
    hang.jitterBusyRate = 0.5
    AppHangInstrumentation.install(configuration: hang)
    kit = MetricKitInstrumentation(configuration: MetricKitConfiguration())
    kit?.start()
    CoreDataInstrumentation.install()
    AudioSessionInstrumentation.install()
    CoreMLInstrumentation.install()
  }

  static func flush() {
    (OpenTelemetry.instance.tracerProvider as? TracerProviderSdk)?.forceFlush()
    _ = logs?.forceFlush(explicitTimeout: 5)
    _ = (OpenTelemetry.instance.meterProvider as? MeterProviderSdk)?.forceFlush()
  }
}
