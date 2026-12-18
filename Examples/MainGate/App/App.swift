import OpenTelemetryAgent
import OpenTelemetryApi
import OpenTelemetrySdk
import SessionReplay
import UIKit

@main
final class App: UIResponder, UIApplicationDelegate {
  static let args = UserDefaults.standard
  static let probe = args.string(forKey: "Probe")
  static let mask = MaskProbe()

  func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    if Self.probe != nil { Self.mask.start() } else { Tour.shared.start() }
    return true
  }

  func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                   options: UIScene.ConnectionOptions) -> UISceneConfiguration {
    let config = UISceneConfiguration(name: nil, sessionRole: session.role)
    config.delegateClass = Scene.self
    return config
  }
}

final class Scene: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
    let window = UIWindow(windowScene: scene as! UIWindowScene)
    self.window = window
    let root = UIViewController()
    root.view.backgroundColor = .white
    window.rootViewController = root
    if App.probe != nil { App.mask.show(in: root.view) }
    window.makeKeyAndVisible()
    if App.probe == nil { Tour.shared.run(in: root.view) }
  }
}

final class Capture: LogRecordExporter, @unchecked Sendable {
  let lock = NSLock()
  var bodies: [String] = []

  func export(logRecords: [ReadableLogRecord], explicitTimeout: TimeInterval?) -> ExportResult {
    lock.withLock {
      for record in logRecords where record.eventName?.hasPrefix("session.replay.") == true {
        if case let .string(body) = record.body { bodies.append(body) }
      }
    }
    return .success
  }

  func shutdown(explicitTimeout: TimeInterval?) {}
  func forceFlush(explicitTimeout: TimeInterval?) -> ExportResult { .success }
}

@MainActor
final class MaskProbe {
  let capture = Capture()
  var result = [String: String]()

  func start() {
    do {
      var config = try AgentConfiguration.load()
      result["service"] = config.resourceAttributes["service.name"]?.description
      config.instrumentation.sessionReplay.configure = { options in
        self.result["text"] = options.privacy.text.rawValue
        self.result["images"] = options.privacy.images.rawValue
      }
      OpenTelemetry.registerLoggerProvider(loggerProvider: LoggerProviderBuilder()
        .with(processors: [SimpleLogRecordProcessor(logRecordExporter: capture)]).build())
      let report = try OpenTelemetryAgent.start(config)
      for (name, outcome) in report.instrumentations { result[name] = outcome.description }
    } catch {
      result["error"] = String(describing: error)
    }
  }

  func show(in view: UIView) {
    let label = UILabel(frame: CGRect(x: 20, y: 200, width: 280, height: 40))
    label.text = "LabelCanary"
    view.addSubview(label)
    for i in 0 ... 1 {
      let input = UITextField(frame: CGRect(x: 20, y: 300 + i * 100, width: 280, height: 40))
      input.isSecureTextEntry = i == 1
      input.text = i == 0 ? "FieldCanary" : "SecureCanary"
      view.addSubview(input)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
      let body = self.capture.lock.withLock { self.capture.bodies.joined() }
      for key in ["LabelCanary", "FieldCanary", "SecureCanary", "\"m\":"] {
        self.result[key] = String(body.contains(key))
      }
      self.result["replayed"] = String(!body.isEmpty)
      let file = URL.documentsDirectory.appendingPathComponent(App.probe! + ".json")
      try! JSONEncoder().encode(self.result).write(to: file, options: .atomic)
    }
  }
}
