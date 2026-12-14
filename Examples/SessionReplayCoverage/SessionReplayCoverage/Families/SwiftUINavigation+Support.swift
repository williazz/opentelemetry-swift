/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI
import UIKit

/// The step a stepped SwiftUI screen shows; tour states set it from `enter`.
@MainActor
final class SBStep: ObservableObject {
  @Published var value = 0

  /// True while the screen is at step `n`; setting it false (a dismissal) returns to step 0.
  func binding(_ n: Int) -> Binding<Bool> {
    Binding(get: { self.value == n }, set: { if !$0, self.value == n { self.value = 0 } })
  }

  func binding(_ steps: Set<Int>) -> Binding<Bool> {
    Binding(get: { steps.contains(self.value) }, set: { if !$0, steps.contains(self.value) { self.value = 0 } })
  }

  func item<T>(_ n: Int, _ value: T) -> Binding<T?> {
    Binding(get: { self.value == n ? value : nil }, set: { if $0 == nil, self.value == n { self.value = 0 } })
  }
}

@MainActor
protocol SBStepHosting: UIViewController {
  var step: SBStep { get }
}

final class SBStepHost<V: View>: UIHostingController<V>, SBStepHosting {
  let step: SBStep

  init(step: SBStep, rootView: V) {
    self.step = step
    super.init(rootView: rootView)
  }

  @MainActor required dynamic init?(coder: NSCoder) { fatalError() }
}

/// Hosts a SwiftUI screen whose tour states drive an `SBStep`.
@MainActor
func stepped<V: View>(_ build: (SBStep) -> V) -> UIViewController {
  let step = SBStep()
  return SBStepHost(step: step, rootView: build(step))
}

/// Builds tour states for stepped screens and marks system UI, such as bars and presented
/// controllers, that has no SwiftUI view of ours.
@MainActor
enum SB {
  private static var transient: Set<String> = []
  private static var generation = 0

  /// A state that moves the screen to step `n`. `present` drops any presentation still up, then
  /// presents, and dismisses its own presentation 0.8 s before the hold ends, so the next state's
  /// presentation is up by the time the tour records its regions; `keepsPresented` skips that for a
  /// state whose next state works on the same presentation. `marks` are system views found by
  /// predicate in the scene's windows; `presented` marks the topmost presented controller's frame
  /// (a rect: SwiftUI reuses one alert controller for every alert);
  /// `hides` drops SwiftUI regions whose views stay laid out under a pushed or covering view.
  static func state(_ name: String, _ n: Int, hold: Double? = nil, gesture: CoverageGesture? = nil, present: Bool = false,
                    keepsPresented: Bool = false, animated: Bool = true, after: Double = 0.9,
                    marks: [(String, (UIView) -> Bool)] = [], presented: String? = nil, hides: [String] = [],
                    then: (@MainActor (UIViewController) -> Void)? = nil) -> CoverageState {
    CoverageState(name, gesture: gesture, hold: hold) { vc in
      clear()
      generation += 1
      let mine = generation
      guard let step = (vc as? SBStepHosting)?.step else { return }
      if present {
        if step.value == 0 || step.value == n {
          set(step, n, animated: false)
        } else {
          set(step, 0, animated: false)
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard generation == mine else { return }
            set(step, n, animated: false)
          }
        }
        if !keepsPresented, n != 0 {
          DispatchQueue.main.asyncAfter(deadline: .now() + max(1.5, (hold ?? 3.5) - 0.8)) {
            guard generation == mine else { return }
            set(step, 0, animated: true)
          }
        }
      } else {
        set(step, n, animated: animated)
      }
      then?(vc)
      DispatchQueue.main.asyncAfter(deadline: .now() + after) {
        guard generation == mine else { return }
        for (id, match) in marks { mark(vc, id, match) }
        if let presented { markPresented(vc, presented) }
        for id in hides { Coverage.setSwiftUIFrame(nil, id) }
      }
    }
  }

  static func set(_ step: SBStep, _ n: Int, animated: Bool) {
    guard step.value != n else { return }
    if animated {
      step.value = n
    } else {
      var transaction = Transaction()
      transaction.disablesAnimations = true
      withTransaction(transaction) { step.value = n }
    }
  }

  static func clear() {
    for id in transient { Coverage.mark(rect: nil, id) }
    transient.removeAll()
  }

  /// Marks the frame, in screen points, of the first visible view in the scene matching `match`.
  static func mark(_ vc: UIViewController, _ id: String, _ match: (UIView) -> Bool) {
    guard let rect = find(vc, match).map({ $0.convert($0.bounds, to: nil) }), rect.width > 0, rect.height > 0 else { return }
    transient.insert(id)
    Coverage.mark(rect: rect, id)
  }

  static func markPresented(_ vc: UIViewController, _ id: String) {
    var top = vc.view.window?.rootViewController
    while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
    guard let top, top !== vc.view.window?.rootViewController, let view = top.view, view.window != nil else { return }
    transient.insert(id)
    Coverage.mark(rect: view.convert(view.bounds, to: nil), id)
  }

  static func find(_ vc: UIViewController, _ match: (UIView) -> Bool) -> UIView? {
    let windows = vc.view.window?.windowScene?.windows.filter { !($0 is TourOverlayWindow) } ?? []
    for window in windows.reversed() where !window.isHidden {
      if let hit = search(window, match) { return hit }
    }
    return nil
  }

  private static func search(_ view: UIView, _ match: (UIView) -> Bool) -> UIView? {
    if view.isHidden || view.alpha < 0.01 { return nil }
    if match(view) { return view }
    for sub in view.subviews { if let hit = search(sub, match) { return hit } }
    return nil
  }

  static func kind<T: UIView>(_ type: T.Type) -> (UIView) -> Bool { { $0 is T } }
  static func named(_ fragment: String) -> (UIView) -> Bool { { NSStringFromClass(type(of: $0)).contains(fragment) } }
}

/// A title and a grid of samples with a chosen column count, for screens with many small samples.
struct SBTiles: View {
  let heading: String
  let columns: Int
  let samples: [SUISample]

  init(_ heading: String, columns: Int = 3, _ samples: [SUISample]) {
    self.heading = heading
    self.columns = columns
    self.samples = samples
  }

  private var rows: [[SUISample]] {
    var rows: [[SUISample]] = []
    for sample in samples {
      if sample.full || rows.last.map({ $0.count == columns || $0.first!.full }) ?? true { rows.append([sample]) } else { rows[rows.count - 1].append(sample) }
    }
    return rows
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(heading).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).frame(height: 20)
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        HStack(alignment: .top, spacing: 12) {
          ForEach(row, id: \.id) { sample in
            VStack(spacing: 3) {
              sample.view
                .frame(maxWidth: .infinity, minHeight: sample.height, maxHeight: sample.height)
                .modifier(SBMarkIf(id: sample.marksView ? sample.id : nil))
              Text(sample.caption).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).frame(height: 12)
            }
          }
          if !row[0].full { ForEach(row.count ..< columns, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) } }
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 28)
    .padding(.top, 8)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(uiColor: .systemBackground))
  }
}

struct SBMarkIf: ViewModifier {
  let id: String?
  func body(content: Content) -> some View {
    if let id { content.coverage(id) } else { content }
  }
}

enum SBResource {
  static let photoURL = Bundle.main.url(forResource: "sample-photo", withExtension: "jpg")!
  static let videoURL = Bundle.main.url(forResource: "sample-video", withExtension: "mp4")!
  @MainActor static let photo: UIImage = UIImage(contentsOfFile: photoURL.path) ?? UIImage()
}

extension Image {
  static var sbPhoto: Image { Image(uiImage: SBResource.photo) }
}
