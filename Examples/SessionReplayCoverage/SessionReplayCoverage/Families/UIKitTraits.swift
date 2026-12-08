/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

enum UIKitTraitsFamily: CoverageFamily {
  static let name = "UIKitTraits"

  /// The orientation screen stays last: after it rotates, the Next tab is out of reach.
  @MainActor static var screens: [CoverageScreen] {
    [darkModeScreen, dynamicTypeScreen, contrastScreen, legibilityScreen, rtlScreen, safeAreaScreen, keyboardScreen, orientationScreen]
  }
}

/// A typical settings-like screen in a scroll view, laid out with Auto Layout, leading/trailing
/// anchors and Dynamic Type, so trait changes reflow it. Each part is marked `<prefix>#<part>`.
final class KitTraitsViewController: UIViewController {
  private let prefix: String
  let stack = UIStackView()

  init(_ prefix: String) {
    self.prefix = prefix
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { fatalError() }

  private func label(_ text: String, _ style: UIFont.TextStyle, color: UIColor = .label) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = .preferredFont(forTextStyle: style)
    label.adjustsFontForContentSizeCategory = true
    label.textColor = color
    label.numberOfLines = 0
    return label
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemGroupedBackground
    let scroll = UIScrollView()
    scroll.contentInsetAdjustmentBehavior = .always
    scroll.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(scroll)
    stack.axis = .vertical
    stack.spacing = 14
    stack.translatesAutoresizingMaskIntoConstraints = false
    scroll.addSubview(stack)

    let title = label("Account", .largeTitle)
    title.font = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: .systemFont(ofSize: 34, weight: .bold))
    let body = label("Your plan renews on March 12. Manage storage, notifications and privacy below.", .body, color: .secondaryLabel)

    let symbol = UIImageView(image: UIImage(systemName: "person.crop.circle.fill"))
    symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title1)
    symbol.tintColor = .systemBlue
    symbol.adjustsImageSizeForAccessibilityContentSizeCategory = true
    let name = label("Ada Lovelace", .headline)
    let row = UIStackView(arrangedSubviews: [symbol, name])
    row.spacing = 10
    row.alignment = .center

    let toggleRow = UIStackView(arrangedSubviews: [label("Notifications", .body), UISwitch()])
    (toggleRow.arrangedSubviews[1] as? UISwitch)?.isOn = true
    toggleRow.alignment = .center

    let segmented = UISegmentedControl(items: ["Day", "Week", "Month"])
    segmented.selectedSegmentIndex = 1

    let field = UITextField()
    field.borderStyle = .roundedRect
    field.placeholder = "Display name"
    field.text = "ada"
    field.font = .preferredFont(forTextStyle: .body)
    field.adjustsFontForContentSizeCategory = true

    var buttonConfig = UIButton.Configuration.filled()
    buttonConfig.title = "Upgrade Storage"
    buttonConfig.image = UIImage(systemName: "icloud.fill")
    buttonConfig.imagePadding = 8
    let button = UIButton(configuration: buttonConfig)

    let progress = UIProgressView(progressViewStyle: .default)
    progress.progress = 0.62

    let card = UIView()
    card.backgroundColor = .secondarySystemGroupedBackground
    card.layer.cornerRadius = 14
    let cardText = label("Storage: 62% of 200 GB used", .subheadline)
    cardText.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(cardText)
    NSLayoutConstraint.activate([
      cardText.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
      cardText.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
      cardText.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
      cardText.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
    ])

    let colors = UIStackView(arrangedSubviews: [UIColor.systemRed, .systemOrange, .systemGreen, .systemBlue, .systemPurple, .label, .systemGray].map { color in
      let swatch = UIView()
      swatch.backgroundColor = color
      swatch.layer.cornerRadius = 6
      return swatch
    })
    colors.distribution = .fillEqually
    colors.spacing = 6
    colors.heightAnchor.constraint(equalToConstant: 28).isActive = true

    let parts: [(String, UIView)] = [("title", title), ("body", body), ("symbol-row", row), ("switch-row", toggleRow), ("segmented", segmented),
                                    ("text-field", field), ("button", button), ("progress", progress), ("card", card), ("system-colors", colors)]
    for (part, view) in parts {
      stack.addArrangedSubview(view)
      view.coverage("\(prefix)#\(part)")
    }
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: view.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
      stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
      stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 32),
      stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -32),
    ])
  }
}

@MainActor
extension UIKitTraitsFamily {
  static var darkModeScreen: CoverageScreen {
    CoverageScreen(id: "uikit.traits.dark-mode", components: ["UIUserInterfaceStyle", "UIUserInterfaceLevel"], states: [
      CoverageState("light") { controller in controller.view.window?.overrideUserInterfaceStyle = .light },
      CoverageState("dark") { controller in controller.view.window?.overrideUserInterfaceStyle = .dark },
      CoverageState("dark-elevated-sheet", hold: 4.5) { controller in
        controller.view.window?.overrideUserInterfaceStyle = .dark
        let sheet = KitTraitsViewController("UIUserInterfaceLevel")
        if let presentation = sheet.sheetPresentationController { presentation.detents = [.medium()]; presentation.prefersGrabberVisible = true }
        UIKitKit.present(sheet, from: controller, id: "UIUserInterfaceLevel#elevated-sheet")
      },
    ]) { KitTraitsViewController("UIUserInterfaceStyle") }
  }

  static func contentSize(_ category: UIContentSizeCategory) -> @MainActor (UIViewController) -> Void {
    { controller in controller.view.window?.traitOverrides.preferredContentSizeCategory = category }
  }

  static var dynamicTypeScreen: CoverageScreen {
    CoverageScreen(id: "uikit.traits.dynamic-type", components: ["UIContentSizeCategory"], states: [
      CoverageState("large-default", enter: contentSize(.large)),
      CoverageState("accessibilityExtraLarge", enter: contentSize(.accessibilityExtraLarge)),
      CoverageState("extraSmall", enter: contentSize(.extraSmall)),
      CoverageState("extraExtraExtraLarge", enter: contentSize(.extraExtraExtraLarge)),
    ]) { KitTraitsViewController("UIContentSizeCategory") }
  }

  static var contrastScreen: CoverageScreen {
    CoverageScreen(id: "uikit.traits.contrast", components: ["UIAccessibilityContrast"], states: [
      CoverageState("normal"),
      CoverageState("high") { controller in controller.traitOverrides.accessibilityContrast = .high },
      CoverageState("high-dark") { controller in
        controller.traitOverrides.accessibilityContrast = .high
        controller.traitOverrides.userInterfaceStyle = .dark
      },
    ]) { KitTraitsViewController("UIAccessibilityContrast") }
  }

  static var legibilityScreen: CoverageScreen {
    CoverageScreen(id: "uikit.traits.bold-text", components: ["UILegibilityWeight"], states: [
      CoverageState("regular"),
      CoverageState("bold") { controller in controller.traitOverrides.legibilityWeight = .bold },
    ]) { KitTraitsViewController("UILegibilityWeight") }
  }

  static var rtlScreen: CoverageScreen {
    CoverageScreen(id: "uikit.traits.rtl", components: ["UITraitLayoutDirection", "UISemanticContentAttribute"], states: [
      CoverageState("left-to-right"),
      CoverageState("right-to-left") { controller in controller.view.window?.traitOverrides.layoutDirection = .rightToLeft },
    ]) {
      let screen = KitTraitsViewController("UITraitLayoutDirection")
      screen.loadViewIfNeeded()
      let arrow = UIImageView(image: UIImage(systemName: "arrow.forward.circle.fill"))
      arrow.contentMode = .scaleAspectFit
      arrow.setContentHuggingPriority(.required, for: .horizontal)
      let forced = UIStackView(arrangedSubviews: [arrow, UIKitKit.label("Forced RTL row: arrow first, text after")])
      forced.spacing = 8
      forced.semanticContentAttribute = .forceRightToLeft
      screen.stack.addArrangedSubview(forced)
      forced.coverage("UISemanticContentAttribute#forceRightToLeft")
      return screen
    }
  }

  static var safeAreaScreen: CoverageScreen {
    CoverageScreen(id: "uikit.traits.safe-area", components: ["UIView.safeAreaLayoutGuide", "UIViewController.additionalSafeAreaInsets"], states: [
      CoverageState("default"),
      CoverageState("additional-insets") { controller in
        controller.additionalSafeAreaInsets = UIEdgeInsets(top: 60, left: 0, bottom: 80, right: 0)
        UIView.animate(withDuration: 0.3) { controller.view.layoutIfNeeded() }
      },
    ]) {
      let screen = UIViewController()
      screen.view.backgroundColor = .systemIndigo
      let edge = UIKitKit.label("Background ignores the safe area", size: 13, color: .white, align: .center)
      let safe = UIView()
      safe.backgroundColor = .systemBackground
      safe.layer.cornerRadius = 16
      let text = UIKitKit.label("Pinned to safeAreaLayoutGuide, inset 24 pt", weight: .semibold, lines: 0, align: .center)
      for view in [edge, safe, text] { view.translatesAutoresizingMaskIntoConstraints = false }
      screen.view.addSubview(edge)
      screen.view.addSubview(safe)
      safe.addSubview(text)
      let guide = screen.view.safeAreaLayoutGuide
      NSLayoutConstraint.activate([
        edge.topAnchor.constraint(equalTo: screen.view.topAnchor, constant: 4),
        edge.centerXAnchor.constraint(equalTo: screen.view.centerXAnchor, constant: 60),
        safe.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
        safe.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -8),
        safe.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 32),
        safe.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24),
        text.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
        text.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
        text.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -40),
      ])
      safe.coverage("UIView.safeAreaLayoutGuide#card")
      text.coverage("UIViewController.additionalSafeAreaInsets#label")
      return screen
    }
  }

  static func focus(_ field: String, keyboard: String) -> CoverageState {
    CoverageState(field, hold: 4.5) { controller in
      guard let screen = controller as? KitFreeViewController, let input = screen.sampleView(field) as? UITextField else { return }
      screen.keyboardID = keyboard
      input.becomeFirstResponder()
      UIKitKit.after(0.8) {
        if let accessory = input.inputAccessoryView { Coverage.mark(accessory, "UIResponder.inputAccessoryView#toolbar") }
        if let custom = input.inputView { Coverage.mark(custom, "UIResponder.inputView#custom-pad") }
      }
    }
  }

  static var keyboardScreen: CoverageScreen {
    CoverageScreen(id: "uikit.traits.keyboard", components: ["UIKeyboardType", "UIKeyboardAppearance", "UIResponder.inputAccessoryView", "UIResponder.inputView"],
                   states: [
      CoverageState("fields"),
      focus("default", keyboard: "UIKeyboardType#default"),
      focus("numberPad", keyboard: "UIKeyboardType#numberPad"),
      focus("emailAddress", keyboard: "UIKeyboardType#emailAddress"),
      focus("accessory", keyboard: "UIKeyboardType#with-accessory"),
      focus("custom-input", keyboard: "UIResponder.inputView#keyboard-area"),
      focus("dark", keyboard: "UIKeyboardAppearance#dark"),
      CoverageState("dismissed") { controller in controller.view.endEditing(true) },
    ]) {
      let screen = KitFreeViewController("Keyboard and input views", build: { controller in
        let specs: [(String, String)] = [("default", "Default keyboard"), ("numberPad", "Number pad"), ("emailAddress", "Email"),
                                        ("accessory", "With inputAccessoryView"), ("custom-input", "With custom inputView"), ("dark", "Dark keyboard")]
        for (id, placeholder) in specs {
          let field = UITextField().tagged(id)
          field.borderStyle = .roundedRect
          field.placeholder = placeholder
          field.autocorrectionType = .no
          field.spellCheckingType = .no
          switch id {
          case "numberPad": field.keyboardType = .numberPad
          case "emailAddress": field.keyboardType = .emailAddress
          case "dark": field.keyboardAppearance = .dark
          case "accessory":
            let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 440, height: 44))
            bar.items = [UIBarButtonItem(image: UIImage(systemName: "chevron.up"), style: .plain, target: nil, action: nil),
                         UIBarButtonItem(image: UIImage(systemName: "chevron.down"), style: .plain, target: nil, action: nil),
                         .flexibleSpace(), UIBarButtonItem(systemItem: .done)]
            field.inputAccessoryView = bar
          case "custom-input":
            let pad = UIInputView(frame: CGRect(x: 0, y: 0, width: 440, height: 260), inputViewStyle: .keyboard)
            let grid = UIStackView()
            grid.axis = .vertical; grid.distribution = .fillEqually; grid.spacing = 8
            grid.frame = pad.bounds.insetBy(dx: 32, dy: 16)
            grid.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            for row in [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["😀", "0", "⌫"]] {
              let line = UIStackView(arrangedSubviews: row.map { key in
                var config = UIButton.Configuration.gray(); config.title = key
                return UIButton(configuration: config)
              })
              line.distribution = .fillEqually; line.spacing = 8
              grid.addArrangedSubview(line)
            }
            pad.addSubview(grid)
            field.inputView = pad
          default: break
          }
          controller.view.addSubview(field)
        }
      }, place: { controller, content in
        for (index, id) in ["default", "numberPad", "emailAddress", "accessory", "custom-input", "dark"].enumerated() {
          controller.sampleView(id)?.frame = CGRect(x: content.minX, y: content.minY + CGFloat(index) * 52, width: content.width, height: 40)
        }
      })
      screen.marksKeyboard()
      return screen
    }
  }

  static var orientationScreen: CoverageScreen {
    CoverageScreen(id: "uikit.traits.orientation", components: ["UIInterfaceOrientation"], states: [
      CoverageState("portrait"),
      CoverageState("landscapeRight", hold: 5) { _ in Tour.shared.rotate(to: .landscapeRight) },
    ]) {
      SampleGridViewController("Orientation (rotates last; Next is unreachable after)", [
        Sample(id: "UIInterfaceOrientation#label", caption: "label", height: 60) {
          UIKitKit.label("The quick brown fox jumps over the lazy dog.", lines: 0)
        },
        Sample(id: "UIInterfaceOrientation#button", caption: "filled button", height: 60) {
          var config = UIButton.Configuration.filled(); config.title = "Continue"
          return UIButton(configuration: config)
        },
        Sample(id: "UIInterfaceOrientation#photo", caption: "photo, aspect fill", height: 120) { UIKitKit.photoBackdrop() },
        Sample(id: "UIInterfaceOrientation#controls", caption: "switch + slider", height: 120) {
          let toggle = UISwitch(); toggle.isOn = true
          let slider = UISlider(); slider.value = 0.3
          let stack = UIStackView(arrangedSubviews: [toggle, slider]); stack.axis = .vertical; stack.spacing = 12; stack.alignment = .leading
          slider.widthAnchor.constraint(equalToConstant: 150).isActive = true
          return stack
        },
        Sample(id: "UIInterfaceOrientation#full-width", caption: "full-width bar", width: .full, height: 50) {
          let bar = UIView(); bar.backgroundColor = .systemTeal; bar.layer.cornerRadius = 10; return bar
        },
      ])
    }
  }
}
