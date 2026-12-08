/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

@MainActor
extension UIKitControlsFamily {
  private static func datePicker(_ mode: UIDatePicker.Mode, _ style: UIDatePickerStyle, _ configure: (UIDatePicker) -> Void = { _ in }) -> UIDatePicker {
    let picker = UIDatePicker()
    picker.locale = KitA.locale
    picker.timeZone = KitA.utc
    picker.calendar = Calendar(identifier: .gregorian)
    picker.datePickerMode = mode
    picker.preferredDatePickerStyle = style
    picker.date = KitA.fixedDate
    configure(picker)
    return picker
  }

  static let compactItems = [
    KitACanvasController.Item(id: "UIDatePickerStyle#compact-date", caption: "compact, date", frame: CGRect(x: 24, y: 120, width: 180, height: 50)) {
      datePicker(.date, .compact)
    },
    KitACanvasController.Item(id: "UIDatePicker#compact-time", caption: "compact, time", frame: CGRect(x: 236, y: 120, width: 180, height: 50)) {
      datePicker(.time, .compact)
    },
    KitACanvasController.Item(id: "UIDatePicker#compact-date-time", caption: "compact, dateAndTime", frame: CGRect(x: 24, y: 200, width: 392, height: 50)) {
      datePicker(.dateAndTime, .compact)
    },
    KitACanvasController.Item(id: "UIDatePicker#compact-tint", caption: "compact, tintColor orange", frame: CGRect(x: 24, y: 280, width: 180, height: 50)) {
      datePicker(.date, .compact) { $0.tintColor = .systemOrange }
    },
    KitACanvasController.Item(id: "UIDatePicker#compact-disabled", caption: "compact, disabled", frame: CGRect(x: 236, y: 280, width: 180, height: 50)) {
      datePicker(.date, .compact) { $0.isEnabled = false }
    },
  ]

  private static let pickerOverlayNames = ["_UIDatePickerOverlayView", "_UIDatePickerContainerView", "_UIDatePickerCalendarView", "UICalendarView"]

  static var datePickerCompact: CoverageScreen {
    CoverageScreen(id: "uikit.controls.datepicker-compact", components: ["UIDatePicker", "UIDatePickerStyle"],
                   states: [
                     CoverageState("initial"),
                     CoverageState("calendar-open", gesture: compactItems[0].center, hold: 5) { _ in
                       KitA.markWhenShown("UIDatePicker#compact-calendar") {
                         KitA.presenter.presentedViewController?.view ?? KitA.findSystemView(pickerOverlayNames)
                       }
                     },
                     CoverageState("time-open", gesture: compactItems[1].center, hold: 5) { _ in
                       KitA.dismissPresented()
                       KitA.markWhenShown("UIDatePicker#compact-time-wheels") {
                         KitA.presenter.presentedViewController?.view ?? KitA.findSystemView(pickerOverlayNames)
                       }
                     },
                   ]) {
      KitACanvasController("UIDatePicker compact", compactItems)
    }
  }

  static var datePickerInline: CoverageScreen {
    CoverageScreen(id: "uikit.controls.datepicker-inline", components: ["UIDatePicker", "UIDatePickerStyle"]) {
      SampleGridViewController("UIDatePicker inline", [
        KitA.hug("UIDatePickerStyle#inline-date", "inline, date", height: 340, full: true, fill: true) { datePicker(.date, .inline) },
        KitA.hug("UIDatePicker#inline-date-time", "inline, dateAndTime, tint orange", height: 420, full: true, fill: true) {
          datePicker(.dateAndTime, .inline) { $0.tintColor = .systemOrange }
        },
      ])
    }
  }

  static var datePickerWheels: CoverageScreen {
    CoverageScreen(id: "uikit.controls.datepicker-wheels", components: ["UIDatePicker", "UIDatePickerStyle"]) {
      SampleGridViewController("UIDatePicker wheels", [
        KitA.hug("UIDatePickerStyle#wheels-date", "wheels, date", height: 216, full: true, fill: true) { datePicker(.date, .wheels) },
        KitA.hug("UIDatePicker#wheels-time", "wheels, time", height: 216, fill: true) { datePicker(.time, .wheels) },
        KitA.hug("UIDatePicker#countdown", "countDownTimer", height: 216, fill: true) {
          datePicker(.countDownTimer, .wheels) { $0.countDownDuration = 5400 }
        },
        KitA.hug("UIDatePicker#year-month", "yearAndMonth", height: 216, fill: true) { datePicker(.yearAndMonth, .wheels) },
        KitA.hug("UIDatePicker#wheels-dark", "wheels, time, dark", height: 216, backdrop: .dark, fill: true) { datePicker(.time, .wheels) },
      ])
    }
  }

  static var pickerView: CoverageScreen {
    CoverageScreen(id: "uikit.controls.pickerview", components: ["UIPickerView"],
                   states: [CoverageState("initial"),
                            CoverageState("spun") { controller in
                              KitA.find(UIPickerView.self, in: controller.view, id: "picker-spin")?.selectRow(6, inComponent: 0, animated: true)
                            }]) {
      SampleGridViewController("UIPickerView", [
        KitA.tile("UIPickerView#single", "one component", height: 216) {
          let picker = KitPicker([["Red", "Orange", "Yellow", "Green", "Blue", "Indigo", "Violet", "Black"]], selected: [2])
          picker.accessibilityIdentifier = "picker-spin"
          return picker
        },
        KitA.tile("UIPickerView#custom-rows", "viewForRow colour swatches", height: 216) {
          KitPicker([["", "", "", "", ""]], selected: [1], swatches: [.systemRed, .systemOrange, .systemGreen, .systemBlue, .systemPurple])
        },
        KitA.tile("UIPickerView#components", "three components", height: 216, full: true) {
          KitPicker([(1...12).map { "\($0)" }, (0..<60).map { String(format: "%02d", $0) }, ["AM", "PM"]], selected: [8, 30, 1])
        },
        KitA.hug("UIPickerView#dark", "dark", height: 230, full: true, backdrop: .dark, fill: true) {
          KitPicker([["Small", "Medium", "Large", "Extra large"], ["Mild", "Hot"]], selected: [1, 1])
        },
      ])
    }
  }

  static let wellItems = [
    KitACanvasController.Item(id: "UIColorWell#default", caption: "no colour", frame: CGRect(x: 24, y: 120, width: 120, height: 60)) {
      UIColorWell()
    },
    KitACanvasController.Item(id: "UIColorWell#selected", caption: "selectedColor orange", frame: CGRect(x: 160, y: 120, width: 120, height: 60)) {
      let well = UIColorWell(); well.selectedColor = .systemOrange; return well
    },
    KitACanvasController.Item(id: "UIColorWell#alpha", caption: "supportsAlpha, title", frame: CGRect(x: 296, y: 120, width: 120, height: 60)) {
      let well = UIColorWell(); well.title = "Fill"; well.supportsAlpha = true; well.selectedColor = UIColor.systemBlue.withAlphaComponent(0.4); return well
    },
    KitACanvasController.Item(id: "UIColorWell#disabled", caption: "isEnabled false", frame: CGRect(x: 24, y: 210, width: 120, height: 60)) {
      let well = UIColorWell(); well.selectedColor = .systemGreen; well.isEnabled = false; return well
    },
    KitACanvasController.Item(id: "UIColorWell#large", caption: "60 pt frame", frame: CGRect(x: 160, y: 210, width: 120, height: 80)) {
      let well = UIColorWell()
      well.selectedColor = .systemPink
      NSLayoutConstraint.activate([well.widthAnchor.constraint(equalToConstant: 60), well.heightAnchor.constraint(equalToConstant: 60)])
      return well
    },
  ]

  static var colorWell: CoverageScreen {
    CoverageScreen(id: "uikit.controls.colorwell", components: ["UIColorWell"],
                   states: [
                     CoverageState("initial"),
                     CoverageState("picker-open", gesture: wellItems[1].center, hold: 5) { _ in
                       KitA.markWhenShown("UIColorWell#picker") { KitA.presenter.presentedViewController?.view }
                     },
                   ]) {
      KitACanvasController("UIColorWell", wellItems)
    }
  }

  static var refreshControl: CoverageScreen {
    CoverageScreen(id: "uikit.controls.refresh", components: ["UIRefreshControl"],
                   states: [
                     CoverageState("initial"),
                     CoverageState("refreshing", hold: 4.5) { controller in (controller as? KitRefreshController)?.begin() },
                     CoverageState("ended") { controller in (controller as? KitRefreshController)?.refreshControl?.endRefreshing() },
                   ]) {
      KitRefreshController()
    }
  }
}

final class KitPicker: UIPickerView, UIPickerViewDataSource, UIPickerViewDelegate {
  private let columns: [[String]]
  private let swatches: [UIColor]

  init(_ columns: [[String]], selected: [Int], swatches: [UIColor] = []) {
    self.columns = columns
    self.swatches = swatches
    super.init(frame: .zero)
    dataSource = self
    delegate = self
    for (component, row) in selected.enumerated() { selectRow(row, inComponent: component, animated: false) }
  }

  required init?(coder: NSCoder) { fatalError() }

  func numberOfComponents(in pickerView: UIPickerView) -> Int { columns.count }
  func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int { columns[component].count }

  func pickerView(_ pickerView: UIPickerView, viewForRow row: Int, forComponent component: Int, reusing view: UIView?) -> UIView {
    if !swatches.isEmpty {
      let swatch = UIView(frame: CGRect(x: 0, y: 0, width: 120, height: 26))
      let fill = UIView(frame: CGRect(x: 10, y: 3, width: 100, height: 20))
      fill.backgroundColor = swatches[row % swatches.count]
      fill.layer.cornerRadius = 6
      swatch.addSubview(fill)
      return swatch
    }
    let label = (view as? UILabel) ?? UILabel()
    label.text = columns[component][row]
    label.textAlignment = .center
    label.font = .systemFont(ofSize: 21)
    return label
  }
}

final class KitRefreshController: UITableViewController {
  init() { super.init(style: .plain) }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
    let control = UIRefreshControl()
    refreshControl = control
    control.tintColor = .systemOrange
    control.attributedTitle = NSAttributedString(string: "Refreshing feed", attributes: [.foregroundColor: UIColor.systemOrange])
    control.coverage("UIRefreshControl#tinted-title")
    tableView.coverage("UIRefreshControl#table")
  }

  func begin() {
    guard let control = refreshControl else { return }
    control.beginRefreshing()
    tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top - control.frame.height), animated: true)
  }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 20 }

  override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
    var content = cell.defaultContentConfiguration()
    content.text = "Feed item \(indexPath.row + 1)"
    cell.contentConfiguration = content
    return cell
  }
}
