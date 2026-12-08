/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import SessionReplay
  import Sessions
  import SwiftUI
  import UIKit
  import XCTest

  private final class SparklineView: UIView {
    override func draw(_ rect: CGRect) {
      let path = UIBezierPath()
      let values: [CGFloat] = [0.2, 0.5, 0.35, 0.8, 0.6, 0.9, 0.4, 0.7]
      for (index, value) in values.enumerated() {
        let point = CGPoint(x: bounds.width * CGFloat(index) / CGFloat(values.count - 1), y: bounds.height * (1 - value))
        index == 0 ? path.move(to: point) : path.addLine(to: point)
      }
      UIColor.systemBlue.setStroke()
      path.lineWidth = 2
      path.stroke()
    }
  }

  private final class RingView: UIView {
    override func draw(_ rect: CGRect) {
      let ring = UIBezierPath(arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: min(bounds.width, bounds.height) / 2 - 4,
                              startAngle: -.pi / 2, endAngle: .pi, clockwise: true)
      ring.lineWidth = 6
      UIColor.systemGreen.setStroke()
      ring.stroke()
    }
  }

  private final class BarsView: UIView {
    override func draw(_ rect: CGRect) {
      let heights: [CGFloat] = [0.3, 0.7, 0.5, 0.9, 0.6]
      let width = bounds.width / CGFloat(heights.count * 2)
      for (index, height) in heights.enumerated() {
        UIColor.systemOrange.setFill()
        UIRectFill(CGRect(x: width * CGFloat(index * 2), y: bounds.height * (1 - height), width: width, height: bounds.height * height))
      }
    }
  }

  private final class BadgeView: UIView {
    override func draw(_ rect: CGRect) {
      UIColor.systemPurple.setFill()
      UIBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), cornerRadius: 8).fill()
      ("NEW" as NSString).draw(at: CGPoint(x: 10, y: 6), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 14),
                                                                          .foregroundColor: UIColor.white])
    }
  }

  private final class GradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
  }

  private struct SwiftUISample: View {
    var body: some View {
      VStack(alignment: .leading, spacing: 10) {
        Text("SwiftUI header").font(.title2.bold())
        RoundedRectangle(cornerRadius: 12)
          .fill(LinearGradient(colors: [.purple, .blue], startPoint: .leading, endPoint: .trailing))
          .frame(height: 50)
        HStack(spacing: 12) {
          Circle()
            .fill(RadialGradient(colors: [.yellow, .orange], center: .center, startRadius: 2, endRadius: 36))
            .frame(width: 72, height: 72)
          Circle()
            .fill(AngularGradient(colors: [.red, .green, .blue, .red], center: .center))
            .frame(width: 72, height: 72)
          Circle().stroke(Color.teal, lineWidth: 4).frame(width: 72, height: 72)
        }
        Capsule().stroke(Color.pink, style: StrokeStyle(lineWidth: 2, dash: [6, 3])).frame(height: 32)
        Path { path in
          path.move(to: CGPoint(x: 0, y: 30))
          path.addCurve(to: CGPoint(x: 300, y: 10), control1: CGPoint(x: 100, y: -20), control2: CGPoint(x: 200, y: 60))
        }
        .stroke(Color.indigo, lineWidth: 3)
        .frame(height: 40)
        ForEach(0 ..< 6, id: \.self) { index in
          Text("SwiftUI row \(index) with some body text").font(.body)
        }
      }
      .padding(16)
    }
  }

  final class CaptureWalkBenchmarkTests: XCTestCase {
    private static let warmupWalks = 20
    private static let timedWalks = 200

    @MainActor
    func testCaptureWalkTime() throws {
      let screen = Self.makeScreen()
      defer { screen.window.isHidden = true }
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none, images: .content)),
                                      touches: { _ in }, clicks: { _ in })
      let window = screen.window

      func walk() -> ReplayCapture {
        source.capture(windows: [window], bounds: window.bounds, scale: 3)
      }
      func finish(_ capture: ReplayCapture) -> [CapturedWireframe] {
        var wireframes = capture.wireframes
        _ = capture.finish?(&wireframes)
        return wireframes
      }

      for _ in 0 ..< Self.warmupWalks {
        _ = finish(walk())
      }
      var walkMilliseconds: [Double] = []
      walkMilliseconds.reserveCapacity(Self.timedWalks)
      var wireframes: [CapturedWireframe] = []
      for _ in 0 ..< Self.timedWalks {
        let start = DispatchTime.now().uptimeNanoseconds
        let capture = walk()
        let end = DispatchTime.now().uptimeNanoseconds
        walkMilliseconds.append(Double(end - start) / 1_000_000)
        wireframes = finish(capture)
      }

      let sorted = walkMilliseconds.sorted()
      let median = (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
      let images = wireframes.filter { $0.wireframe.kind == .image }.count
      let texts = wireframes.filter { $0.wireframe.kind == .text }.count
      print(String(format: "BENCH walk_ms_median=%.4f walk_ms_p10=%.4f walk_ms_p90=%.4f walks=%d wireframes=%d images=%d texts=%d",
                   median, sorted[sorted.count / 10], sorted[sorted.count * 9 / 10], sorted.count, wireframes.count, images, texts))
      XCTAssertGreaterThan(wireframes.count, 0)
    }

    struct Screen {
      let window: UIWindow
      let host: UIViewController
    }

    @MainActor
    static func makeScreen() -> Screen {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 1800))
      let root = UIViewController()
      root.view.backgroundColor = .systemBackground
      window.rootViewController = root
      window.isHidden = false
      let canvas = root.view!

      addGradients(to: canvas)
      addShapes(to: canvas)
      addDrawnViews(to: canvas)
      addBitmapLayers(to: canvas)
      addLabels(to: canvas)

      let host = UIHostingController(rootView: SwiftUISample())
      root.addChild(host)
      host.view.frame = CGRect(x: 0, y: 1240, width: 390, height: 540)
      canvas.addSubview(host.view)
      host.didMove(toParent: root)

      canvas.layoutIfNeeded()
      for _ in 0 ..< 5 {
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        canvas.layoutIfNeeded()
      }
      for view in canvas.subviews {
        view.layer.displayIfNeeded()
      }
      return Screen(window: window, host: host)
    }

    @MainActor
    private static func addGradients(to canvas: UIView) {
      let types: [CAGradientLayerType] = [.axial, .radial, .conic]
      let palettes: [[UIColor]] = [[.systemRed, .systemOrange], [.systemBlue, .systemTeal, .systemGreen], [.systemPurple, .systemPink]]
      for index in 0 ..< 9 {
        let frame = CGRect(x: 10 + CGFloat(index % 3) * 125, y: 10 + CGFloat(index / 3) * 70, width: 115, height: 60)
        let layer: CAGradientLayer
        if index % 2 == 0 {
          let view = GradientView(frame: frame)
          view.layer.cornerRadius = 10
          canvas.addSubview(view)
          layer = view.layer as! CAGradientLayer
        } else {
          let container = UIView(frame: frame)
          canvas.addSubview(container)
          layer = CAGradientLayer()
          layer.frame = container.bounds
          container.layer.addSublayer(layer)
        }
        layer.type = types[index % 3]
        layer.colors = palettes[index / 3].map(\.cgColor)
        layer.locations = palettes[index / 3].count == 3 ? [0, 0.4, 1] : nil
        switch layer.type {
        case .radial, .conic:
          layer.startPoint = CGPoint(x: 0.5, y: 0.5)
          layer.endPoint = CGPoint(x: 1, y: 1)
        default:
          layer.startPoint = CGPoint(x: 0, y: 0)
          layer.endPoint = CGPoint(x: 1, y: CGFloat(index % 2))
        }
      }
    }

    @MainActor
    private static func addShapes(to canvas: UIView) {
      let container = UIView(frame: CGRect(x: 0, y: 230, width: 390, height: 170))
      canvas.addSubview(container)
      for index in 0 ..< 8 {
        let shape = CAShapeLayer()
        shape.frame = CGRect(x: 10 + CGFloat(index % 4) * 95, y: 10 + CGFloat(index / 4) * 80, width: 80, height: 70)
        let box = shape.bounds.insetBy(dx: 4, dy: 4)
        switch index {
        case 0: shape.path = UIBezierPath(ovalIn: box).cgPath
        case 1: shape.path = UIBezierPath(roundedRect: box, cornerRadius: 12).cgPath
        case 2:
          let line = UIBezierPath()
          line.move(to: CGPoint(x: box.minX, y: box.maxY))
          line.addLine(to: CGPoint(x: box.midX, y: box.minY))
          line.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
          shape.path = line.cgPath
        case 3:
          let star = UIBezierPath()
          for point in 0 ..< 10 {
            let radius = point % 2 == 0 ? box.width / 2 : box.width / 5
            let angle = CGFloat(point) * .pi / 5 - .pi / 2
            let vertex = CGPoint(x: box.midX + radius * cos(angle), y: box.midY + radius * sin(angle))
            point == 0 ? star.move(to: vertex) : star.addLine(to: vertex)
          }
          star.close()
          shape.path = star.cgPath
        case 4: shape.path = UIBezierPath(arcCenter: CGPoint(x: box.midX, y: box.midY), radius: 28, startAngle: 0,
                                          endAngle: .pi * 1.5, clockwise: true).cgPath
        case 5:
          let curve = UIBezierPath()
          curve.move(to: CGPoint(x: box.minX, y: box.midY))
          curve.addCurve(to: CGPoint(x: box.maxX, y: box.midY), controlPoint1: CGPoint(x: box.midX, y: box.minY - 20),
                         controlPoint2: CGPoint(x: box.midX, y: box.maxY + 20))
          shape.path = curve.cgPath
        case 6: shape.path = UIBezierPath(rect: box).cgPath
        default: shape.path = UIBezierPath(roundedRect: box, byRoundingCorners: [.topLeft, .bottomRight],
                                           cornerRadii: CGSize(width: 16, height: 16)).cgPath
        }
        let filled = index % 2 == 0
        shape.fillColor = filled ? UIColor.systemIndigo.cgColor : UIColor.clear.cgColor
        shape.strokeColor = UIColor.systemRed.cgColor
        shape.lineWidth = filled ? 1 : 3
        shape.lineDashPattern = index == 5 ? [6, 3] : nil
        container.layer.addSublayer(shape)
      }
      let spinner = CAShapeLayer()
      spinner.frame = CGRect(x: 195, y: 85, width: 0, height: 0)
      spinner.path = UIBezierPath(arcCenter: .zero, radius: 30, startAngle: 0, endAngle: .pi * 1.6, clockwise: true).cgPath
      spinner.fillColor = UIColor.clear.cgColor
      spinner.strokeColor = UIColor.systemTeal.cgColor
      spinner.lineWidth = 4
      container.layer.addSublayer(spinner)
    }

    @MainActor
    private static func addDrawnViews(to canvas: UIView) {
      let views: [UIView] = [SparklineView(), RingView(), BarsView(), BadgeView()]
      for (index, view) in views.enumerated() {
        view.frame = CGRect(x: 10 + CGFloat(index) * 95, y: 410, width: 85, height: 60)
        view.backgroundColor = .clear
        view.isOpaque = false
        canvas.addSubview(view)
        view.setNeedsDisplay()
      }
    }

    @MainActor
    private static func addBitmapLayers(to canvas: UIView) {
      let container = UIView(frame: CGRect(x: 0, y: 480, width: 390, height: 60))
      canvas.addSubview(container)
      for index in 0 ..< 2 {
        let plain = CALayer()
        plain.frame = CGRect(x: 10 + CGFloat(index) * 95, y: 5, width: 85, height: 50)
        plain.backgroundColor = (index == 0 ? UIColor.systemYellow : UIColor.systemMint).cgColor
        plain.cornerRadius = 8
        plain.borderWidth = 2
        plain.borderColor = UIColor.darkGray.cgColor
        container.layer.addSublayer(plain)
      }
      let photo = UIView(frame: CGRect(x: 200, y: 5, width: 80, height: 50))
      photo.layer.contents = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 10)).image { context in
        UIColor.systemBlue.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 10))
        UIColor.white.setFill()
        context.fill(CGRect(x: 4, y: 2, width: 8, height: 6))
      }.cgImage
      container.addSubview(photo)
    }

    @MainActor
    private static func addLabels(to canvas: UIView) {
      let column = UIStackView(frame: CGRect(x: 10, y: 550, width: 370, height: 680))
      column.axis = .vertical
      column.spacing = 6
      column.distribution = .fillEqually
      canvas.addSubview(column)
      let modes: [NSLineBreakMode] = [.byTruncatingTail, .byTruncatingMiddle, .byTruncatingHead, .byWordWrapping]
      var count = 0
      for rowIndex in 0 ..< 11 {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually
        column.addArrangedSubview(row)
        for columnIndex in 0 ..< 2 {
          let label = UILabel()
          label.text = "Label \(count) with text long enough to need fitting or truncation in its column"
          label.font = .systemFont(ofSize: 15, weight: columnIndex == 0 ? .semibold : .regular)
          label.textColor = .label
          label.lineBreakMode = modes[count % modes.count]
          label.numberOfLines = count % 5 == 0 ? 2 : 1
          if count % 3 == 0 {
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.5
          }
          if count % 4 == 1 {
            label.backgroundColor = UIColor.systemGray5
          }
          if rowIndex == 5 && columnIndex == 1 {
            let nested = UIStackView(arrangedSubviews: [label, UILabel()])
            nested.axis = .vertical
            (nested.arrangedSubviews[1] as! UILabel).text = "Nested caption"
            row.addArrangedSubview(nested)
            count += 1
          } else {
            row.addArrangedSubview(label)
          }
          count += 1
        }
      }
    }
  }

  private final class BenchPersistence: SessionPersistence, @unchecked Sendable {
    private var data: Data?
    func read() -> Data? { data }
    func write(_ data: Data) -> Bool { self.data = data; return true }
    func clear() -> Bool { data = nil; return true }
  }

  @MainActor
  private final class FixtureSource: ReplayCaptureSource {
    let inner: UIKitCaptureSource
    let window: UIWindow
    var walkMilliseconds: [Double] = []

    init(inner: UIKitCaptureSource, window: UIWindow) {
      self.inner = inner
      self.window = window
    }

    func capture() -> ReplayCapture? {
      let start = DispatchTime.now().uptimeNanoseconds
      let capture = inner.capture(windows: [window], bounds: window.bounds, scale: 3)
      walkMilliseconds.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
      return capture
    }
  }

  /// Sums the main-thread work items session replay runs before a deadline.
  private final class MainThreadMeter: @unchecked Sendable {
    var deadline = UInt64.max
    var nanoseconds: UInt64 = 0
    var items = 0

    func time<T>(_ body: () throws -> T) rethrows -> T {
      let start = DispatchTime.now().uptimeNanoseconds
      defer {
        if start < deadline {
          nanoseconds += DispatchTime.now().uptimeNanoseconds - start
          items += 1
        }
      }
      return try body()
    }
  }

  private func mainThreadCPUMicroseconds() -> Int {
    let thread = pthread_mach_thread_np(pthread_self())
    var info = thread_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return Int(info.user_time.seconds + info.system_time.seconds) * 1_000_000
      + Int(info.user_time.microseconds + info.system_time.microseconds)
  }

  /// Runs before `CaptureWalkBenchmarkTests` in the same process (XCTest orders classes by name),
  /// so its source, view tree and the SDK's per-process caches are cold.
  final class CaptureLaunchBenchmarkTests: XCTestCase {
    private static let launchWindowSeconds = 2.0

    @MainActor
    func testColdLaunch() throws {
      let screen = CaptureWalkBenchmarkTests.makeScreen()
      defer { screen.window.isHidden = true }
      let manager = try SessionManager(persistence: BenchPersistence())
      let logs = RecordedLogs()
      let meter = MainThreadMeter()
      let config = SessionReplayConfig(privacy: ReplayPrivacy(text: .none, images: .content))

      let cpuStart = mainThreadCPUMicroseconds()
      let launchStart = DispatchTime.now().uptimeNanoseconds
      meter.deadline = launchStart + UInt64(Self.launchWindowSeconds * 1_000_000_000)
      let (source, pipeline) = meter.time { () -> (FixtureSource, ReplayPipeline) in
        let inner = UIKitCaptureSource(config: config, touches: { _ in }, clicks: { _ in })
        let source = FixtureSource(inner: inner, window: screen.window)
        let pipeline = ReplayPipeline(config: config, source: source, logger: logs.logger,
                                  currentSession: { SessionReplayInstrumentation.replaySession(of: manager.peekSession()) },
                                  scheduleOnMain: { delay, work in
                                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                                      MainActor.assumeIsolated { meter.time { work() } }
                                    }
                                  })
        inner.onChange = { [weak pipeline] in meter.time { pipeline?.changed() } }
        pipeline.captureQueue.async { _ = manager.getSession() }
        pipeline.start()
        return (source, pipeline)
      }
      while DispatchTime.now().uptimeNanoseconds < meter.deadline {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
      }
      let cpuMicros = mainThreadCPUMicroseconds() - cpuStart
      pipeline.stop()
      pipeline.captureQueue.sync {}

      let firstWalk = try XCTUnwrap(source.walkMilliseconds.first)
      print(String(format: "LAUNCH first_walk_ms=%.4f launch_main_ms=%.4f launch_main_cpu_ms=%.3f launch_walks=%d launch_items=%d launch_records=%d",
                   firstWalk, Double(meter.nanoseconds) / 1_000_000, Double(cpuMicros) / 1000, source.walkMilliseconds.count,
                   meter.items, logs.records.count))
      XCTAssertGreaterThan(logs.records.count, 0)
    }
  }
#endif
