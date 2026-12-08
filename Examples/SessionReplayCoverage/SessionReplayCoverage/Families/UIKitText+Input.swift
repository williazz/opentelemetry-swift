/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

@MainActor
extension UIKitTextFamily {
  private static func field(_ tag: String? = nil, _ configure: (UITextField) -> Void) -> UITextField {
    let field = UITextField()
    field.accessibilityIdentifier = tag
    field.borderStyle = .roundedRect
    configure(field)
    return field
  }

  static func focus(_ tag: String, keyboard id: String) -> @MainActor (UIViewController) -> Void {
    { controller in
      KitA.dismissPresented()
      KitA.markKeyboard(id)
      KitA.find(UIView.self, in: controller.view, id: tag)?.becomeFirstResponder()
    }
  }

  static var textField: CoverageScreen {
    CoverageScreen(id: "uikit.text.textfield", components: ["UITextField", "UITextField.BorderStyle", "UITextField.leftView",
                                                             "UITextField.clearButtonMode", "UITextField.isSecureTextEntry"],
                   states: [
                     CoverageState("initial"),
                     CoverageState("editing", hold: 4.5, enter: focus("tf-edit", keyboard: "UITextField#keyboard")),
                     CoverageState("typed", hold: 4) { controller in
                       KitA.markKeyboard("UITextField#keyboard")
                       let field = KitA.find(UITextField.self, in: controller.view, id: "tf-edit")
                       field?.becomeFirstResponder()
                       field?.insertText("typed text")
                     },
                     CoverageState("secure-editing", hold: 4.5, enter: focus("tf-secure", keyboard: "UITextField#keyboard-secure")),
                     CoverageState("number-pad", hold: 4.5, enter: focus("tf-number", keyboard: "UITextField#keyboard-number-pad")),
                   ]) {
      SampleGridViewController("UITextField", [
        KitA.tile("UITextField#placeholder", "roundedRect placeholder", height: 36) { field("tf-edit") { $0.placeholder = "Email address" } },
        KitA.tile("UITextField#text", "roundedRect text", height: 36) { field { $0.text = "Jane Appleseed" } },
        KitA.tile("UITextField.BorderStyle#line", "borderStyle line", height: 36) { field { $0.borderStyle = .line; $0.text = "Line" } },
        KitA.tile("UITextField.BorderStyle#bezel", "borderStyle bezel", height: 36) { field { $0.borderStyle = .bezel; $0.text = "Bezel" } },
        KitA.tile("UITextField.BorderStyle#none", "borderStyle none, gray fill", height: 36) {
          field { $0.borderStyle = .none; $0.backgroundColor = .systemGray6; $0.layer.cornerRadius = 8; $0.placeholder = "  Plain field" }
        },
        KitA.tile("UITextField.leftView#icon", "leftView symbol", height: 36) {
          field {
            let icon = UIImageView(image: KitA.symbol("envelope"))
            icon.tintColor = .secondaryLabel
            $0.leftView = icon; $0.leftViewMode = .always; $0.placeholder = "Mail"
          }
        },
        KitA.tile("UITextField.clearButtonMode#always", "clearButtonMode always", height: 36) {
          field { $0.text = "Clear me"; $0.clearButtonMode = .always }
        },
        KitA.tile("UITextField.isSecureTextEntry#text", "secure entry", height: 36) {
          field("tf-secure") { $0.isSecureTextEntry = true; $0.text = "hunter22"; $0.textContentType = .password }
        },
        KitA.tile("UITextField#disabled", "isEnabled false", height: 36) { field { $0.text = "Disabled"; $0.isEnabled = false } },
        KitA.tile("UITextField#attributed-placeholder", "attributedPlaceholder", height: 36) {
          field { $0.attributedPlaceholder = NSAttributedString(string: "Orange hint", attributes: [.foregroundColor: UIColor.systemOrange]) }
        },
        KitA.tile("UITextField#large-right", "font 24, right aligned", height: 44) {
          field { $0.text = "$1,250"; $0.font = .systemFont(ofSize: 24, weight: .semibold); $0.textAlignment = .right }
        },
        KitA.tile("UITextField#number", "keyboardType numberPad", height: 44) {
          field("tf-number") { $0.placeholder = "PIN"; $0.keyboardType = .numberPad; $0.textAlignment = .center }
        },
        KitA.hug("UITextField#dark", "dark appearance", height: 56, backdrop: .dark, fill: true) {
          field { $0.text = "Dark field"; $0.keyboardAppearance = .dark }
        },
        KitA.tile("UITextField#right-view", "rightView button", height: 56) {
          field {
            let button = UIButton(type: .system)
            button.setImage(KitA.symbol("eye.slash"), for: .normal)
            $0.rightView = button; $0.rightViewMode = .always; $0.text = "With rightView"
          }
        },
      ])
    }
  }

  static var textView: CoverageScreen {
    func view(_ tag: String? = nil, _ configure: (UITextView) -> Void) -> UITextView {
      let view = UITextView()
      view.accessibilityIdentifier = tag
      view.font = .systemFont(ofSize: 15)
      view.layer.borderColor = UIColor.separator.cgColor
      view.layer.borderWidth = 1
      view.layer.cornerRadius = 8
      configure(view)
      return view
    }
    let long = (1...12).map { "Line \($0): \(pangram)." }.joined(separator: "\n")
    return CoverageScreen(id: "uikit.text.textview", components: ["UITextView", "UITextView.dataDetectorTypes"],
                          states: [
                            CoverageState("initial"),
                            CoverageState("scrolled") { controller in
                              let view = KitA.find(UITextView.self, in: controller.view, id: "tv-long")
                              view?.setContentOffset(CGPoint(x: 0, y: 120), animated: true)
                              view?.flashScrollIndicators()
                            },
                            CoverageState("selection", hold: 4.5) { controller in
                              KitA.markKeyboard("UITextView#keyboard")
                              let view = KitA.find(UITextView.self, in: controller.view, id: "tv-edit")
                              view?.becomeFirstResponder()
                              view?.selectedRange = NSRange(location: 0, length: 8)
                            },
                            CoverageState("editing", hold: 4.5) { controller in
                              KitA.markKeyboard("UITextView#keyboard")
                              let view = KitA.find(UITextView.self, in: controller.view, id: "tv-edit")
                              view?.becomeFirstResponder()
                              view?.selectedRange = NSRange(location: (view?.text as NSString?)?.length ?? 0, length: 0)
                              view?.insertText(" More text.")
                            },
                          ]) {
      SampleGridViewController("UITextView", [
        KitA.tile("UITextView#editable", "editable", height: 90) { view("tv-edit") { $0.text = "Editable text view. Tap to edit." } },
        KitA.tile("UITextView#readonly", "isEditable false", height: 90) {
          view { $0.text = "Read-only text with a gray background."; $0.isEditable = false; $0.backgroundColor = .systemGray6 }
        },
        KitA.tile("UITextView#attributed", "attributedText", height: 90) {
          view {
            let string = NSMutableAttributedString(string: "Attributed ", attributes: [.font: UIFont.boldSystemFont(ofSize: 18)])
            string.append(NSAttributedString(string: "text view ", attributes: [.foregroundColor: UIColor.systemPurple, .font: UIFont.systemFont(ofSize: 15)]))
            string.append(NSAttributedString(string: "with styles", attributes: [.underlineStyle: 1, .font: UIFont.italicSystemFont(ofSize: 15)]))
            $0.attributedText = string
          }
        },
        KitA.tile("UITextView.dataDetectorTypes#all", "data detectors", height: 90) {
          view {
            $0.text = "Call +1 (415) 555-0100 or visit https://example.com on March 3, 2026."
            $0.isEditable = false; $0.dataDetectorTypes = .all
          }
        },
        KitA.tile("UITextView#scrolling", "scrollable long text", height: 120, full: true) { view("tv-long") { $0.text = long } },
        KitA.tile("UITextView#insets", "textContainerInset 16, yellow", height: 90) {
          view { $0.text = "Padded text view"; $0.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16); $0.backgroundColor = .systemYellow.withAlphaComponent(0.3) }
        },
        KitA.tile("UITextView#centered", "centre aligned, large", height: 90) {
          view { $0.text = "Centred\ntext"; $0.textAlignment = .center; $0.font = .systemFont(ofSize: 24, weight: .medium) }
        },
        KitA.tile("UITextView#dark", "dark appearance", height: 90) {
          view { $0.text = "Dark text view"; $0.overrideUserInterfaceStyle = .dark; $0.backgroundColor = .black; $0.textColor = .white }
        },
        KitA.tile("UITextView#no-scroll", "isScrollEnabled false, sized", height: 90) {
          view { $0.text = pangram + ". " + pangram; $0.isScrollEnabled = false; $0.isEditable = false }
        },
      ])
    }
  }

  static var searchField: CoverageScreen {
    func search(_ tag: String? = nil, _ configure: (UISearchTextField) -> Void) -> UISearchTextField {
      let field = UISearchTextField()
      field.accessibilityIdentifier = tag
      configure(field)
      return field
    }
    return CoverageScreen(id: "uikit.text.searchfield", components: ["UISearchTextField", "UISearchToken"],
                          states: [
                            CoverageState("initial"),
                            CoverageState("editing", hold: 4.5, enter: focus("sf-tokens", keyboard: "UISearchTextField#keyboard")),
                          ]) {
      SampleGridViewController("UISearchTextField", [
        KitA.tile("UISearchTextField#placeholder", "placeholder", height: 36, full: true) { search { $0.placeholder = "Search" } },
        KitA.tile("UISearchTextField#text", "text", height: 36, full: true) { search { $0.text = "session replay" } },
        KitA.tile("UISearchToken#tokens", "tokens and text", height: 36, full: true) {
          search("sf-tokens") {
            $0.tokens = [UISearchToken(icon: KitA.symbol("photo"), text: "Photos"),
                         UISearchToken(icon: KitA.symbol("calendar"), text: "2026")]
            $0.text = "beach"
          }
        },
        KitA.tile("UISearchToken#tinted", "tokenBackgroundColor orange", height: 36, full: true) {
          search {
            $0.tokens = [UISearchToken(icon: nil, text: "Tag")]
            $0.tokenBackgroundColor = .systemOrange
          }
        },
        KitA.tile("UISearchTextField#disabled", "isEnabled false", height: 36) { search { $0.text = "Disabled"; $0.isEnabled = false } },
        KitA.tile("UISearchTextField#tint", "tintColor pink", height: 36) { search { $0.placeholder = "Tinted"; $0.tintColor = .systemPink } },
        KitA.hug("UISearchTextField#dark", "dark appearance", height: 56, full: true, backdrop: .dark, fill: true) { search { $0.placeholder = "Search dark" } },
      ])
    }
  }

  static var inputViews: CoverageScreen {
    CoverageScreen(id: "uikit.text.inputviews", components: ["UIInputView", "UIInputViewController", "UITextField.inputAccessoryView"],
                   states: [
                     CoverageState("initial"),
                     CoverageState("accessory", hold: 4.5) { controller in
                       KitA.markKeyboard("UITextField.inputAccessoryView#keyboard")
                       KitA.find(UITextField.self, in: controller.view, id: "iv-accessory")?.becomeFirstResponder()
                     },
                     CoverageState("custom-input-view", hold: 4.5) { controller in
                       KitA.markKeyboard("UIInputView#custom-keyboard")
                       KitA.find(UITextField.self, in: controller.view, id: "iv-input")?.becomeFirstResponder()
                     },
                     CoverageState("input-view-controller", hold: 4.5) { controller in
                       KitA.markKeyboard("UIInputViewController#keyboard")
                       KitA.find(UITextField.self, in: controller.view, id: "iv-controller")?.becomeFirstResponder()
                     },
                   ]) {
      SampleGridViewController("UIInputView, inputAccessoryView, UIInputViewController", [
        KitA.tile("UITextField.inputAccessoryView#field", "field with toolbar accessory", height: 36, full: true) {
          let field = UITextField()
          field.borderStyle = .roundedRect
          field.placeholder = "Accessory toolbar"
          field.accessibilityIdentifier = "iv-accessory"
          let accessory = KitInputViews.keypad(["Bold", "Italic", "Link", "Done"], height: 48, style: .keyboard)
          accessory.coverage("UIInputView#accessory")
          field.inputAccessoryView = accessory
          return field
        },
        KitA.tile("UIInputView#field", "field with custom inputView", height: 36, full: true) {
          let field = UITextField()
          field.borderStyle = .roundedRect
          field.placeholder = "Custom keypad"
          field.accessibilityIdentifier = "iv-input"
          let keypad = KitInputViews.keypad(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"], height: 220, style: .keyboard)
          keypad.coverage("UIInputView#custom")
          field.inputView = keypad
          return field
        },
        KitA.tile("UIInputViewController#field", "field with inputViewController", height: 36, full: true) {
          let field = KitInputViews.ControllerField()
          field.borderStyle = .roundedRect
          field.placeholder = "Input view controller"
          field.accessibilityIdentifier = "iv-controller"
          return field
        },
        KitA.tile("UIInputView#keyboard-style", "standalone, style keyboard", height: 60, full: true) {
          KitInputViews.keypad(["A", "B", "C", "D"], height: 60, style: .keyboard)
        },
        KitA.tile("UIInputView#default-style", "standalone, style default", height: 60, full: true) {
          KitInputViews.keypad(["A", "B", "C", "D"], height: 60, style: .default)
        },
      ])
    }
  }

  static var cursor: CoverageScreen {
    func cursor(_ configure: (UIStandardTextCursorView) -> Void = { _ in }) -> UIView {
      let cursor = UIStandardTextCursorView(frame: CGRect(x: 0, y: 0, width: 3, height: 28))
      cursor.translatesAutoresizingMaskIntoConstraints = false
      NSLayoutConstraint.activate([cursor.widthAnchor.constraint(equalToConstant: 3), cursor.heightAnchor.constraint(equalToConstant: 28)])
      configure(cursor)
      return cursor
    }
    return CoverageScreen(id: "uikit.text.cursor", components: ["UIStandardTextCursorView"],
                          states: [
                            CoverageState("initial"),
                            CoverageState("field-cursor", hold: 4.5, enter: focus("cursor-field", keyboard: "UIStandardTextCursorView#keyboard")),
                          ]) {
      SampleGridViewController("UIStandardTextCursorView", [
        KitA.hug("UIStandardTextCursorView#default", "default tint") { cursor() },
        KitA.hug("UIStandardTextCursorView#orange", "tintColor orange") { cursor { $0.tintColor = .systemOrange } },
        KitA.hug("UIStandardTextCursorView#blinking", "isBlinking") { cursor { $0.isBlinking = true } },
        KitA.hug("UIStandardTextCursorView#dark", "on dark", backdrop: .dark) { cursor { $0.tintColor = .systemYellow } },
        KitA.tile("UIStandardTextCursorView#in-field", "system cursor in a focused field", height: 36, full: true) {
          field("cursor-field") { $0.text = "Cursor here" }
        },
      ])
    }
  }

  static var pickers: CoverageScreen {
    CoverageScreen(id: "uikit.text.pickers", components: ["UIFontPickerViewController", "UITextFormattingViewController", "UIFont"],
                   states: [
                     CoverageState("initial"),
                     CoverageState("font-picker", hold: 4.5) { _ in
                       KitA.present(UIFontPickerViewController(), "UIFontPickerViewController#sheet")
                     },
                     CoverageState("font-picker-faces", hold: 4.5) { _ in
                       let configuration = UIFontPickerViewController.Configuration()
                       configuration.includeFaces = true
                       configuration.displayUsingSystemFont = true
                       KitA.present(UIFontPickerViewController(configuration: configuration), "UIFontPickerViewController#system-font-faces")
                     },
                     CoverageState("text-formatting", hold: 4.5) { _ in
                       let controller = UITextFormattingViewController(configuration: UITextFormattingViewController.Configuration())
                       controller.modalPresentationStyle = .pageSheet
                       KitA.present(controller, "UITextFormattingViewController#sheet") {
                         $0.sheetPresentationController?.detents = [.medium()]
                       }
                     },
                   ]) {
      SampleGridViewController("UIFontPickerViewController, UITextFormattingViewController", [
        KitA.tile("UIFont#picker-sample", "font the pickers present over", height: 60, full: true) {
          let label = UILabel()
          label.text = "Pick a font"
          label.font = .systemFont(ofSize: 34, weight: .bold)
          return label
        },
      ])
    }
  }
}

@MainActor
enum KitInputViews {
  static func keypad(_ keys: [String], height: CGFloat, style: UIInputView.Style) -> UIInputView {
    let input = UIInputView(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: height), inputViewStyle: style)
    input.allowsSelfSizing = true
    let rows = keys.count > 5 ? 2 : 1
    let perRow = Int((Double(keys.count) / Double(rows)).rounded(.up))
    let column = UIStackView()
    column.axis = .vertical
    column.distribution = .fillEqually
    column.spacing = 8
    column.translatesAutoresizingMaskIntoConstraints = false
    for row in 0..<rows {
      let stack = UIStackView()
      stack.distribution = .fillEqually
      stack.spacing = 8
      for key in keys.dropFirst(row * perRow).prefix(perRow) {
        var configuration = UIButton.Configuration.filled()
        configuration.title = key
        configuration.baseBackgroundColor = .systemBackground
        configuration.baseForegroundColor = .label
        stack.addArrangedSubview(UIButton(configuration: configuration))
      }
      column.addArrangedSubview(stack)
    }
    input.addSubview(column)
    NSLayoutConstraint.activate([
      column.leadingAnchor.constraint(equalTo: input.leadingAnchor, constant: 8),
      column.trailingAnchor.constraint(equalTo: input.trailingAnchor, constant: -8),
      column.topAnchor.constraint(equalTo: input.topAnchor, constant: 6),
      column.bottomAnchor.constraint(equalTo: input.bottomAnchor, constant: -6),
      input.heightAnchor.constraint(equalToConstant: height),
    ])
    return input
  }

  final class KeypadController: UIInputViewController {
    override func viewDidLoad() {
      super.viewDidLoad()
      let keypad = KitInputViews.keypad(["+", "-", "×", "÷", "="], height: 120, style: .keyboard)
      keypad.coverage("UIInputViewController#input-view")
      inputView = keypad
    }
  }

  final class ControllerField: UITextField {
    private lazy var controller = KeypadController()
    override var inputViewController: UIInputViewController? { controller }
  }
}
