/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

@MainActor
extension UIKitControlsFamily {
  private static func segments(_ items: [Any], selected: Int = 0, _ configure: (UISegmentedControl) -> Void = { _ in }) -> UISegmentedControl {
    let control = UISegmentedControl(items: items)
    control.selectedSegmentIndex = selected
    configure(control)
    return control
  }

  static var segmented: CoverageScreen {
    CoverageScreen(id: "uikit.controls.segmented", components: ["UISegmentedControl"],
                   states: [CoverageState("initial"),
                            CoverageState("changed") { controller in
                              KitA.find(UISegmentedControl.self, in: controller.view, id: "seg-change")?.selectedSegmentIndex = 2
                            }]) {
      SampleGridViewController("UISegmentedControl", [
        KitA.hug("UISegmentedControl#default", "3 segments, first selected", full: true) {
          segments(["Day", "Week", "Month"]) { $0.accessibilityIdentifier = "seg-change" }
        },
        KitA.hug("UISegmentedControl#five", "5 segments, fill width", full: true, fill: true) { segments(["1", "2", "3", "4", "5"], selected: 3) },
        KitA.hug("UISegmentedControl#images", "SF Symbol segments") {
          segments([KitA.symbol("list.bullet"), KitA.symbol("square.grid.2x2"), KitA.symbol("map")], selected: 1)
        },
        KitA.hug("UISegmentedControl#tint", "selectedSegmentTintColor orange") {
          segments(["On", "Off"]) { $0.selectedSegmentTintColor = .systemOrange; $0.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected) }
        },
        KitA.hug("UISegmentedControl#disabled", "isEnabled false") { segments(["A", "B", "C"], selected: 1) { $0.isEnabled = false } },
        KitA.hug("UISegmentedControl#segment-disabled", "one segment disabled") {
          segments(["Free", "Pro", "Team"]) { $0.setEnabled(false, forSegmentAt: 2) }
        },
        KitA.hug("UISegmentedControl#none", "no selection") { segments(["Left", "Right"], selected: UISegmentedControl.noSegment) },
        KitA.hug("UISegmentedControl#attributes", "custom title font and colour") {
          segments(["Bold", "Text"]) {
            $0.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 16, weight: .heavy), .foregroundColor: UIColor.systemTeal], for: .normal)
          }
        },
        KitA.hug("UISegmentedControl#proportional", "apportionsSegmentWidthsByContent", full: true) {
          segments(["S", "Medium", "A much longer segment"], selected: 2) { $0.apportionsSegmentWidthsByContent = true }
        },
        KitA.hug("UISegmentedControl#background", "backgroundColor yellow") { segments(["X", "Y"], selected: 0) { $0.backgroundColor = .systemYellow } },
        KitA.hug("UISegmentedControl#dark", "dark", height: 56, backdrop: .dark) { segments(["Light", "Dark"], selected: 1) },
      ])
    }
  }

  private static func slider(_ value: Float, _ configure: (UISlider) -> Void = { _ in }) -> UISlider {
    let slider = UISlider()
    slider.value = value
    configure(slider)
    return slider
  }

  static var sliderScreen: CoverageScreen {
    CoverageScreen(id: "uikit.controls.slider", components: ["UISlider", "UISlider.TrackConfiguration", "UISlider.Style"],
                   states: [CoverageState("initial"),
                            CoverageState("moved") { controller in
                              KitA.find(UISlider.self, in: controller.view, id: "slider-move")?.setValue(0.9, animated: true)
                            }]) {
      SampleGridViewController("UISlider", [
        KitA.hug("UISlider#half", "value 0.5", fill: true) { slider(0.5) { $0.accessibilityIdentifier = "slider-move" } },
        KitA.hug("UISlider#min", "value 0", fill: true) { slider(0) },
        KitA.hug("UISlider#max", "value 1", fill: true) { slider(1) },
        KitA.hug("UISlider#tracks", "min orange, max yellow", fill: true) {
          slider(0.6) { $0.minimumTrackTintColor = .systemOrange; $0.maximumTrackTintColor = .systemYellow }
        },
        KitA.hug("UISlider#thumb", "thumbTintColor red", fill: true) { slider(0.3) { $0.thumbTintColor = .systemRed } },
        KitA.hug("UISlider#disabled", "isEnabled false", fill: true) { slider(0.7) { $0.isEnabled = false } },
        KitA.hug("UISlider#value-images", "min/max value images", full: true, fill: true) {
          slider(0.4) { $0.minimumValueImage = KitA.symbol("speaker.fill"); $0.maximumValueImage = KitA.symbol("speaker.wave.3.fill") }
        },
        KitA.hug("UISlider#thumb-image", "setThumbImage custom", fill: true) {
          slider(0.5) { $0.setThumbImage(KitA.symbol("circle.fill", .init(pointSize: 22)).withTintColor(.systemPurple, renderingMode: .alwaysOriginal), for: .normal) }
        },
        KitA.hug("UISlider.Style#thumbless", "sliderStyle thumbless", fill: true) { slider(0.35) { $0.sliderStyle = .thumbless } },
        KitA.hug("UISlider.TrackConfiguration#ticks", "trackConfiguration 5 ticks", height: 60, full: true, fill: true) {
          slider(0.5) {
            $0.trackConfiguration = UISlider.TrackConfiguration(ticks: (0...4).map { UISlider.TrackConfiguration.Tick(position: Float($0) / 4) })
          }
        },
        KitA.hug("UISlider.TrackConfiguration#neutral", "neutralValue 0.5, continuous", height: 60, full: true, fill: true) {
          slider(0.8) {
            $0.trackConfiguration = UISlider.TrackConfiguration(allowsTickValuesOnly: false, neutralValue: 0.5,
                                                                ticks: [.init(position: 0), .init(position: 0.5), .init(position: 1)])
          }
        },
        KitA.hug("UISlider#dark", "dark", height: 56, full: true, backdrop: .dark, fill: true) { slider(0.65) },
      ])
    }
  }

  private static func stepper(_ value: Double, _ configure: (UIStepper) -> Void = { _ in }) -> UIStepper {
    let stepper = UIStepper()
    stepper.minimumValue = 0
    stepper.maximumValue = 10
    stepper.value = value
    configure(stepper)
    return stepper
  }

  static var stepperScreen: CoverageScreen {
    CoverageScreen(id: "uikit.controls.stepper", components: ["UIStepper"]) {
      SampleGridViewController("UIStepper", [
        KitA.hug("UIStepper#min", "value at minimum") { stepper(0) },
        KitA.hug("UIStepper#middle", "value 5") { stepper(5) },
        KitA.hug("UIStepper#max", "value at maximum") { stepper(10) },
        KitA.hug("UIStepper#disabled", "isEnabled false") { stepper(5) { $0.isEnabled = false } },
        KitA.hug("UIStepper#images", "custom increment/decrement images") {
          stepper(5) {
            $0.setIncrementImage(KitA.symbol("chevron.up"), for: .normal)
            $0.setDecrementImage(KitA.symbol("chevron.down"), for: .normal)
          }
        },
        KitA.hug("UIStepper#tint", "tintColor orange, background") {
          stepper(5) { $0.tintColor = .systemOrange; $0.backgroundColor = .systemOrange.withAlphaComponent(0.2); $0.layer.cornerRadius = 8 }
        },
        KitA.hug("UIStepper#wraps", "wraps, value label", full: true) {
          let row = UIStackView()
          row.spacing = 12
          row.alignment = .center
          let s = stepper(3) { $0.wraps = true }
          s.coverage("UIStepper#wraps-control")
          row.addArrangedSubview(KitA.label("Quantity: 3", size: 17))
          row.addArrangedSubview(s)
          return row
        },
        KitA.hug("UIStepper#dark", "dark", height: 56, backdrop: .dark) { stepper(4) },
      ])
    }
  }

  private static func pages(_ count: Int, current: Int, _ configure: (UIPageControl) -> Void = { _ in }) -> UIPageControl {
    let control = UIPageControl()
    control.numberOfPages = count
    control.currentPage = current
    control.pageIndicatorTintColor = .systemGray3
    control.currentPageIndicatorTintColor = .label
    configure(control)
    return control
  }

  static var pageControl: CoverageScreen {
    CoverageScreen(id: "uikit.controls.pagecontrol", components: ["UIPageControl", "UIPageControlTimerProgress"],
                   states: [CoverageState("initial"),
                            CoverageState("advanced") { controller in
                              KitA.find(UIPageControl.self, in: controller.view, id: "page-advance")?.currentPage = 3
                            }],
                   hold: 4) {
      SampleGridViewController("UIPageControl", [
        KitA.hug("UIPageControl#three", "3 pages, first") { pages(3, current: 0) },
        KitA.hug("UIPageControl#five", "5 pages, third") { pages(5, current: 2) { $0.accessibilityIdentifier = "page-advance" } },
        KitA.hug("UIPageControl#tint", "indicator tints") {
          pages(4, current: 1) { $0.pageIndicatorTintColor = .systemOrange.withAlphaComponent(0.3); $0.currentPageIndicatorTintColor = .systemOrange }
        },
        KitA.hug("UIPageControl#prominent", "backgroundStyle prominent") { pages(4, current: 2) { $0.backgroundStyle = .prominent } },
        KitA.hug("UIPageControl#minimal", "backgroundStyle minimal") { pages(4, current: 3) { $0.backgroundStyle = .minimal } },
        KitA.hug("UIPageControl#images", "preferredIndicatorImage star") {
          pages(5, current: 1) {
            $0.preferredIndicatorImage = KitA.symbol("star")
            $0.preferredCurrentPageIndicatorImage = KitA.symbol("star.fill")
          }
        },
        KitA.hug("UIPageControl#per-page-image", "setIndicatorImage page 0") {
          pages(4, current: 1) { $0.setIndicatorImage(KitA.symbol("location.fill"), forPage: 0) }
        },
        KitA.hug("UIPageControl#many", "20 pages") { pages(20, current: 10) },
        KitA.hug("UIPageControlTimerProgress#running", "timer progress, 3 s", height: 50) {
          pages(4, current: 0) {
            let progress = UIPageControlTimerProgress(preferredDuration: 3)
            $0.progress = progress
            progress.resumeTimer()
          }
        },
        KitA.hug("UIPageControl#vertical", "direction topToBottom", height: 110) { pages(4, current: 1) { $0.direction = .topToBottom } },
        KitA.hug("UIPageControl#single", "hidesForSinglePage false") { pages(1, current: 0) { $0.hidesForSinglePage = false } },
        KitA.hug("UIPageControl#dark", "dark, system default tints", height: 50, backdrop: .dark) {
          pages(5, current: 4) { $0.pageIndicatorTintColor = nil; $0.currentPageIndicatorTintColor = nil }
        },
      ])
    }
  }

  private static func progressView(_ value: Float, style: UIProgressView.Style = .default, _ configure: (UIProgressView) -> Void = { _ in }) -> UIProgressView {
    let view = UIProgressView(progressViewStyle: style)
    view.progress = value
    configure(view)
    return view
  }

  static var progress: CoverageScreen {
    CoverageScreen(id: "uikit.controls.progress", components: ["UIProgressView", "UIProgressView.Style"],
                   states: [CoverageState("initial"),
                            CoverageState("advanced") { controller in
                              KitA.find(UIProgressView.self, in: controller.view, id: "progress-advance")?.setProgress(0.95, animated: true)
                            }]) {
      SampleGridViewController("UIProgressView", [
        KitA.hug("UIProgressView#zero", "progress 0", height: 30, fill: true) { progressView(0) },
        KitA.hug("UIProgressView#third", "progress 0.3", height: 30, fill: true) { progressView(0.3) { $0.accessibilityIdentifier = "progress-advance" } },
        KitA.hug("UIProgressView#full", "progress 1", height: 30, fill: true) { progressView(1) },
        KitA.hug("UIProgressView.Style#bar", "style bar 0.6", height: 30, fill: true) { progressView(0.6, style: .bar) },
        KitA.hug("UIProgressView#tint", "progressTintColor orange, track", height: 30, fill: true) {
          progressView(0.5) { $0.progressTintColor = .systemOrange; $0.trackTintColor = .systemOrange.withAlphaComponent(0.2) }
        },
        KitA.hug("UIProgressView#observed", "observedProgress 7/10", height: 30, fill: true) {
          progressView(0) { let p = Progress(totalUnitCount: 10); p.completedUnitCount = 7; $0.observedProgress = p }
        },
        KitA.hug("UIProgressView#thick", "transform scaleY 4", height: 30, full: true, fill: true) {
          progressView(0.75) { $0.transform = CGAffineTransform(scaleX: 1, y: 4); $0.progressTintColor = .systemGreen }
        },
        KitA.hug("UIProgressView#dark", "dark", height: 50, full: true, backdrop: .dark, fill: true) { progressView(0.4) },
      ])
    }
  }

  private static func spinner(_ style: UIActivityIndicatorView.Style, _ configure: (UIActivityIndicatorView) -> Void = { _ in }) -> UIActivityIndicatorView {
    let view = UIActivityIndicatorView(style: style)
    view.startAnimating()
    configure(view)
    return view
  }

  static var activity: CoverageScreen {
    CoverageScreen(id: "uikit.controls.activity", components: ["UIActivityIndicatorView"], hold: 4) {
      SampleGridViewController("UIActivityIndicatorView", [
        KitA.hug("UIActivityIndicatorView#medium", "medium") { spinner(.medium) },
        KitA.hug("UIActivityIndicatorView#large", "large", height: 70) { spinner(.large) },
        KitA.hug("UIActivityIndicatorView#color", "color orange, large", height: 70) { spinner(.large) { $0.color = .systemOrange } },
        KitA.hug("UIActivityIndicatorView#stopped", "stopped, hidesWhenStopped false", height: 70) {
          spinner(.large) { $0.hidesWhenStopped = false; $0.stopAnimating() }
        },
        KitA.hug("UIActivityIndicatorView#scaled", "transform scale 2", height: 90) { spinner(.medium) { $0.transform = CGAffineTransform(scaleX: 2, y: 2) } },
        KitA.hug("UIActivityIndicatorView#background", "on gray rounded HUD", height: 90) {
          let hud = UIView()
          hud.backgroundColor = .systemGray5
          hud.layer.cornerRadius = 14
          let s = spinner(.large)
          s.translatesAutoresizingMaskIntoConstraints = false
          hud.addSubview(s)
          NSLayoutConstraint.activate([hud.widthAnchor.constraint(equalToConstant: 80), hud.heightAnchor.constraint(equalToConstant: 80),
                                       s.centerXAnchor.constraint(equalTo: hud.centerXAnchor), s.centerYAnchor.constraint(equalTo: hud.centerYAnchor)])
          return hud
        },
        KitA.hug("UIActivityIndicatorView#dark", "dark, large", height: 70, backdrop: .dark) { spinner(.large) },
        KitA.hug("UIActivityIndicatorView#dark-medium", "dark, medium white", height: 70, backdrop: .dark) { spinner(.medium) { $0.color = .white } },
      ])
    }
  }
}
