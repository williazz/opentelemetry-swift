import OpenTelemetryAgent
import OpenTelemetryApi
import ScreenInstrumentation
import UIKit
import os

@MainActor
final class Tour {
  static let shared = Tour()
  let arm = App.args.string(forKey: "GateArm") ?? "off"
  let scenario = App.args.string(forKey: "GateScenario") ?? "idle"
  let base = App.args.string(forKey: "GateBase").flatMap(URL.init(string:))
  let log = OSLog(subsystem: "io.opentelemetry.maingate", category: .pointsOfInterest)
  let scope = "io.opentelemetry.maingate"
  let label = UILabel(frame: CGRect(x: 32, y: 200, width: 240, height: 60))
  var link: CADisplayLink?

  func mark(_ name: String) {
    os_signpost(.event, log: log, name: "gate", "%{public}@", name)
    let wall = UInt64(Date().timeIntervalSince1970 * 1e9)
    os_signpost(.event, log: log, name: "sync", "%{public}llu", wall)
  }

  func start() {
    mark("start")
    if arm == "manual" { Manual.start(base!) }
    if arm == "launcher" { try! OpenTelemetryAgent.start() }
  }

  func run(in view: UIView) {
    guard scenario != "idle" else { return }
    mark("scene")
    let report = OpenTelemetryAgent.startReport
    if arm == "autostart" || arm == "launcher" {
      if report?.providers.values.filter({ $0 == .installed }).count != 3 ||
        report?.instrumentations.filter({ $0.key != "crash" && $0.value == .installed }).count != 15 {
        mark("install-error")
      }
    } else if report != nil {
      mark("install-error")
    }
    view.addSubview(label)
    label.text = "MainGate"
    if scenario == "tour" {
      link = CADisplayLink(target: self, selector: #selector(frame))
      link?.preferredFramesPerSecond = 60
      link?.add(to: .main, forMode: .common)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
      self.inject(1)
      switch self.scenario {
      case "hang":
        self.mark("block")
        Thread.sleep(forTimeInterval: 0.65)
        self.mark("recover")
      case "nav", "tour":
        for i in 1 ... 4 {
          DispatchQueue.main.asyncAfter(deadline: .now() + Double(i)) {
            let name = "Page\(i)"
            self.label.text = name
            self.mark(name)
            if self.arm != "off" { ScreenTrackerProvider.getInstance().setCurrent(screen: name) }
          }
        }
      case "network":
        for i in 1 ... 4 {
          URLSession.shared.dataTask(with: self.base!.appendingPathComponent("get/\(i)")) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 && data?.count == 256 {
              DispatchQueue.main.async { self.mark("http\(i)") }
            }
          }.resume()
        }
      default: break
      }
    }
    let periodic = scenario == "tour"
    DispatchQueue.main.asyncAfter(deadline: .now() + (periodic ? 53 : 6)) { self.inject(2) }
    if !periodic {
      let manual = arm == "manual"
      DispatchQueue.global().asyncAfter(deadline: .now() + 8) {
        if manual { Manual.flush() } else { OpenTelemetryAgent.forceFlush() }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + (periodic ? 66 : 11)) {
      self.link?.invalidate()
      self.mark("done")
    }
  }

  @objc func frame(_ sender: CADisplayLink) {
    label.center.x = 180 + 40 * sin(sender.timestamp * 2)
  }

  func inject(_ step: Int) {
    mark("step\(step)")
    guard arm != "off" else { return }
    let attributes: [String: AttributeValue] = ["gate.scenario": .string(scenario), "gate.step": .int(step),
                                               "gate.ready": .bool(true), "gate.ratio": .double(0.25)]
    let sdk = OpenTelemetry.instance
    let span = sdk.tracerProvider.get(instrumentationName: scope).spanBuilder(spanName: "gate.step").startSpan()
    for (key, value) in attributes { span.setAttribute(key: key, value: value) }
    span.end()
    sdk.loggerProvider.get(instrumentationScopeName: scope).logRecordBuilder()
      .setEventName("gate.event").setBody(.string("ready")).setAttributes(attributes).emit()
    var counter = sdk.meterProvider.meterBuilder(name: scope).build().counterBuilder(name: "gate.steps").build()
    counter.add(value: step, attributes: ["gate.scenario": .string(scenario)])
  }
}
