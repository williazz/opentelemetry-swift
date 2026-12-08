#if os(iOS)
  import ObjectiveC
  import SwiftUI
  import UIKit
  import XCTest

  @MainActor
  final class MaterialProbeTests: XCTestCase {
    private var out: [String] = []

    private func hex(_ c: CGColor?) -> String {
      guard let c else { return "-" }
      guard let rgb = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
            let p = rgb.components, p.count >= 4 else { return "?" }
      return p.map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
    }

    private func r(_ f: CGRect) -> String {
      String(format: "[%.1f %.1f %.1f %.1f]", f.minX, f.minY, f.width, f.height)
    }

    private func filterDesc(_ list: [Any]?) -> String {
      guard let list, !list.isEmpty else { return "" }
      return list.map { f -> String in
        guard let o = f as? NSObject else { return "\(f)" }
        var s = o.description
        if o.responds(to: NSSelectorFromString("name")), let n = o.value(forKey: "name") { s = "\(n)" }
        return s
      }.joined(separator: ", ")
    }

    private func dump(_ layer: CALayer, in root: CALayer, depth: Int = 0) {
      guard depth < 40 else { return }
      let cls = NSStringFromClass(type(of: layer))
      let view = (layer.delegate as? UIView).map { NSStringFromClass(type(of: $0)) } ?? ""
      var line = String(repeating: " ", count: depth) + cls + (view.isEmpty ? "" : " <\(view)>")
      line += " f=" + r(layer.convert(layer.bounds, to: root))
      if let bg = layer.backgroundColor { line += " bg=" + hex(bg) }
      if layer.cornerRadius > 0 { line += String(format: " cr=%.1f", layer.cornerRadius) }
      if layer.opacity < 1 { line += String(format: " op=%.2f", layer.opacity) }
      if layer.isHidden { line += " hidden" }
      if layer.masksToBounds { line += " clips" }
      if layer.borderWidth > 0 { line += String(format: " border=%.1f ", layer.borderWidth) + hex(layer.borderColor) }
      if let m = layer.mask {
        line += " mask=\(NSStringFromClass(type(of: m)))" + r(m.frame)
        if let s = m as? CAShapeLayer, let p = s.path { line += " maskpath=" + r(p.boundingBox) + " rule=\(s.fillRule.rawValue)" }
      }
      let filters = filterDesc(layer.filters)
      if !filters.isEmpty { line += " filters={\(filters)}" }
      if let cf = layer.compositingFilter { line += " comp=\(cf)" }
      if let s = layer as? CAShapeLayer, let p = s.path {
        line += " path=" + r(p.boundingBox) + " fill=" + hex(s.fillColor) + " rule=\(s.fillRule.rawValue)"
      }
      if let c = layer.contents { line += " contents=\(CFCopyTypeIDDescription(CFGetTypeID(c as CFTypeRef)) as String)" }
      if let v = layer.delegate as? UIView, let bg = v.backgroundColor, layer.backgroundColor == nil { line += " vbg=" + hex(bg.cgColor) }
      if let v = layer.delegate as? UIVisualEffectView { line += " effect=\(String(describing: v.effect))" }
      if let v = layer.delegate as? UILabel, let t = v.text { line += " text=\(t.prefix(20))" }
      out.append(line)
      if let m = layer.mask {
        out.append(String(repeating: " ", count: depth + 1) + "[mask tree]")
        dump(m, in: root, depth: depth + 2)
      }
      for s in layer.sublayers ?? [] { dump(s, in: root, depth: depth + 1) }
    }

    private func spin(_ s: TimeInterval) {
      RunLoop.main.run(until: Date().addingTimeInterval(s))
    }

    private func probe(_ title: String, _ window: UIWindow) {
      out.append("=== \(title)")
      let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden }
      for w in windows {
        out.append("window \(NSStringFromClass(type(of: w)))")
        dump(w.layer, in: w.layer)
      }
      if windows.isEmpty { dump(window.layer, in: window.layer) }
    }

    private func window(_ root: UIViewController) -> UIWindow {
      let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
      let w = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
      w.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
      w.rootViewController = root
      w.isHidden = false
      w.makeKey()
      return w
    }

    private struct Masks: View {
      var body: some View {
        VStack(spacing: 20) {
          LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing)
            .frame(width: 240, height: 120)
            .mask { Text("MASK").font(.system(size: 64, weight: .black)) }
          Color.purple.frame(width: 240, height: 120)
            .clipShape(EvenOdd(), style: FillStyle(eoFill: true))
          Color.orange.frame(width: 240, height: 120).clipShape(Circle())
          Color.green.frame(width: 240, height: 80).clipShape(RoundedRectangle(cornerRadius: 20))
          ScrollView(.horizontal) { Text("flowing text that is much wider than its clipped frame").fixedSize() }
            .frame(width: 120, height: 30).clipped()
        }
      }
    }

    private struct EvenOdd: Shape {
      func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addEllipse(in: rect)
        p.addEllipse(in: rect.insetBy(dx: rect.width / 4, dy: rect.height / 4))
        return p
      }
    }

    private struct Glass: View {
      var body: some View {
        VStack(spacing: 20) {
          if #available(iOS 26.0, *) {
            Text("Glass").padding().glassEffect()
            Text("Interactive").padding().glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 16))
            Text("Clear").padding().glassEffect(.clear, in: Capsule())
            Button("Glass button") {}.buttonStyle(.glass)
            Button("Prominent") {}.buttonStyle(.glassProminent)
          }
          Text("Thin").padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
          Text("Regular").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
          Text("Thick").padding().background(.thickMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.95))
      }
    }

    func skip_DumpMaterialsAndMasks() throws {
      let blur = UIViewController()
      blur.view.backgroundColor = .white
      let styles: [(String, UIBlurEffect.Style)] = [
        ("ultraThin", .systemUltraThinMaterial), ("thin", .systemThinMaterial), ("material", .systemMaterial),
        ("thick", .systemThickMaterial), ("chrome", .systemChromeMaterial), ("regular", .regular),
        ("prominent", .prominent), ("light", .light), ("extraLight", .extraLight), ("dark", .dark),
      ]
      for (i, s) in styles.enumerated() {
        let v = UIVisualEffectView(effect: UIBlurEffect(style: s.1))
        v.frame = CGRect(x: 10, y: 60 + CGFloat(i) * 70, width: 180, height: 60)
        blur.view.addSubview(v)
        let vib = UIVisualEffectView(effect: UIVibrancyEffect(blurEffect: UIBlurEffect(style: s.1), style: .fill))
        vib.frame = CGRect(x: 210, y: 60 + CGFloat(i) * 70, width: 180, height: 60)
        let label = UILabel(frame: CGRect(x: 4, y: 4, width: 100, height: 20))
        label.text = s.0
        vib.contentView.addSubview(label)
        blur.view.addSubview(vib)
      }
      var w = window(blur)
      spin(0.5)
      probe("blur styles (left blur, right vibrancy fill); order: \(styles.map(\.0))", w)
      w.isHidden = true

      for style in [UIAlertController.Style.alert, .actionSheet] {
        let root = UIViewController()
        root.view.backgroundColor = .systemGroupedBackground
        w = window(root)
        spin(0.3)
        let alert = UIAlertController(title: "Save changes?", message: "This can't be undone.", preferredStyle: style)
        alert.addAction(UIAlertAction(title: "Save", style: .default))
        alert.addAction(UIAlertAction(title: "Don't Save", style: .destructive))
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        root.present(alert, animated: false)
        spin(1.5)
        probe("alert style \(style.rawValue) presented=\(root.presentedViewController != nil)", w)
        root.dismiss(animated: false)
        spin(0.3)
        w.isHidden = true
      }

      let two = UIViewController()
      two.view.backgroundColor = .systemGroupedBackground
      w = window(two)
      spin(0.3)
      let alert2 = UIAlertController(title: "Delete?", message: nil, preferredStyle: .alert)
      alert2.addAction(UIAlertAction(title: "Cancel", style: .cancel))
      alert2.addAction(UIAlertAction(title: "Delete", style: .destructive))
      two.present(alert2, animated: false)
      spin(1.5)
      probe("alert two side-by-side actions", w)
      two.dismiss(animated: false)
      spin(0.3)
      w.isHidden = true

      let layerVC = UIViewController()
      layerVC.view.backgroundColor = .white
      let img = UIView(frame: CGRect(x: 40, y: 100, width: 200, height: 120))
      img.backgroundColor = .orange
      let circle = CAShapeLayer()
      circle.path = UIBezierPath(ovalIn: CGRect(x: 40, y: 0, width: 120, height: 120)).cgPath
      img.layer.mask = circle
      layerVC.view.addSubview(img)
      let maskView = UIView(frame: CGRect(x: 40, y: 260, width: 200, height: 120))
      maskView.backgroundColor = .blue
      let mv = UIView(frame: CGRect(x: 20, y: 20, width: 100, height: 80))
      mv.backgroundColor = .black
      mv.layer.cornerRadius = 30
      maskView.mask = mv
      layerVC.view.addSubview(maskView)
      w = window(layerVC)
      spin(0.3)
      probe("uikit masks", w)
      w.isHidden = true

      w = window(UIHostingController(rootView: Masks()))
      spin(1)
      probe("swiftui masks", w)
      w.isHidden = true

      w = window(UIHostingController(rootView: Glass()))
      spin(1)
      probe("swiftui glass and materials", w)
      w.isHidden = true

      var chunk = ""
      var n = 0
      for line in out {
        if chunk.utf8.count + line.utf8.count > 3500 {
          XCTFail("PROBE\(n) ¦ " + chunk)
          n += 1
          chunk = ""
        }
        chunk += line + " ¦ "
      }
      XCTFail("PROBE\(n) ¦ " + chunk + "PROBE-END")
    }
    private static let filterKeys: [String: [String]] = [
      "luminanceCurveMap": ["inputValues", "inputAmount"], "colorSaturate": ["inputAmount"],
      "colorBrightness": ["inputAmount"], "gaussianBlur": ["inputRadius"],
      "vibrantColorMatrix": ["inputColorMatrix"], "colorMatrix": ["inputColorMatrix"],
    ]

    private func filterValues(_ layer: CALayer, into lines: inout [String], depth: Int = 0) {
      guard depth < 40 else { return }
      for f in layer.filters ?? [] {
        guard let o = f as? NSObject, o.responds(to: NSSelectorFromString("name")), let name = o.value(forKey: "name") as? String,
              let keys = Self.filterKeys[name] else { continue }
        var s = "\(NSStringFromClass(type(of: layer))) <\((layer.delegate as? UIView).map { NSStringFromClass(type(of: $0)) } ?? "")> \(r(layer.frame)) \(name)"
        for k in keys { s += " \(k)=\(o.value(forKey: k).map { "\($0)" } ?? "nil")" }
        lines.append(s.replacingOccurrences(of: "\n", with: " "))
      }
      for s in layer.sublayers ?? [] { filterValues(s, into: &lines, depth: depth + 1) }
    }

    func testB_FilterValues() throws {
      let vc = UIViewController()
      vc.view.backgroundColor = .white
      let styles: [UIBlurEffect.Style] = [
        .regular, .prominent, .light, .extraLight, .dark, .systemThinMaterialDark, .systemThickMaterialDark, .systemChromeMaterialDark,
      ]
      for (i, s) in styles.enumerated() {
        let v = UIVisualEffectView(effect: UIBlurEffect(style: s))
        v.frame = CGRect(x: 10, y: 40 + CGFloat(i) * 60, width: 180, height: 50)
        vc.view.addSubview(v)
      }
      let w = window(vc)
      spin(0.5)
      var lines: [String] = []
      filterValues(w.layer, into: &lines)
      emit("FILTERS", lines)
      w.isHidden = true
    }
    private func emit(_ tag: String, _ lines: [String]) {
      var chunk = ""
      var n = 0
      for line in lines {
        if chunk.utf8.count + line.utf8.count > 3500 {
          XCTFail("\(tag)\(n) ¦ " + chunk)
          n += 1
          chunk = ""
        }
        chunk += line + " ¦ "
      }
      XCTFail("\(tag)\(n) ¦ " + chunk + "END")
    }

    func testA_Alerts() throws {
      var all: [String] = []
      for (title, style, actions) in [("Save changes?", UIAlertController.Style.alert, 4), ("Delete?", .alert, 2), ("Sheet", .actionSheet, 3)] {
        let root = UIViewController()
        root.view.backgroundColor = .systemGroupedBackground
        let w = window(root)
        spin(0.3)
        let alert = UIAlertController(title: title, message: "This can't be undone.", preferredStyle: style)
        for i in 0 ..< actions { alert.addAction(UIAlertAction(title: "Action \(i)", style: i == actions - 1 ? .cancel : (i == 1 ? .destructive : .default))) }
        root.present(alert, animated: false)
        spin(1.5)
        out = []
        out.append("=== \(title) style=\(style.rawValue) alertwindow=\(alert.view.window.map { NSStringFromClass(type(of: $0)) } ?? "nil") container=\(alert.presentationController?.containerView.map { NSStringFromClass(type(of: $0)) } ?? "nil")")
        if let top = alert.view.window ?? alert.presentationController?.containerView?.window {
          dump(top.layer, in: top.layer)
        } else {
          alert.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
          alert.view.layoutIfNeeded()
          dump(alert.view.layer, in: alert.view.layer)
        }
        all += out
        root.dismiss(animated: false)
        spin(0.3)
        w.isHidden = true
      }
      emit("ALERTS", all)
    }

    func testC_FilterIntrospection() throws {
      let vc = UIViewController()
      vc.view.backgroundColor = .white
      let host = UIHostingController(rootView: GlassOnly())
      let w = window(host)
      spin(1)
      var lines: [String] = []
      var filters: [NSObject] = []
      func collect(_ l: CALayer) {
        for f in l.filters ?? [] { if let o = f as? NSObject { filters.append(o) } }
        for s in l.sublayers ?? [] { collect(s) }
      }
      collect(w.layer)
      if let first = filters.first {
        var count: UInt32 = 0
        if let methods = class_copyMethodList(type(of: first), &count) {
          lines.append("CAFilter methods: " + (0 ..< Int(count)).map { NSStringFromSelector(method_getName(methods[$0])) }.joined(separator: " "))
          free(methods)
        }
      }
      for o in filters {
        let name = (o.responds(to: NSSelectorFromString("name")) ? o.value(forKey: "name") as? String : nil) ?? "?"
        var s = "filter \(name)"
        for sel in ["inputKeys", "outputKeys", "attributes", "inputs"] where o.responds(to: NSSelectorFromString(sel)) {
          s += " \(sel)=\(String(describing: o.value(forKey: sel)).replacingOccurrences(of: "\n", with: " ").prefix(800))"
        }
        lines.append(s)
      }
      emit("INTRO", lines)
      lines = []
      for o in filters.prefix(1) {
        lines.append("bogus=\(String(describing: o.value(forKey: "inputBogusKey")))")
      }
      emit("BOGUS", lines)
      w.isHidden = true
    }

    private struct GlassOnly: View {
      var body: some View {
        VStack(spacing: 20) {
          if #available(iOS 26.0, *) {
            Text("Glass").padding().glassEffect()
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.95))
      }
    }
  }
#endif
