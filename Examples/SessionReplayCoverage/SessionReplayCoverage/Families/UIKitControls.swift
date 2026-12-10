/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

@MainActor
enum UIKitControlsFamily: CoverageFamily {
  nonisolated static let name = "UIKitControls"

  static var screens: [CoverageScreen] {
    [switchScreen, buttonTypes, buttonConfigurationStyles, buttonGlass, buttonConfigurationOptions, buttonMenus,
     segmented, sliderScreen, stepperScreen, pageControl, progress, activity,
     datePickerCompact, datePickerInline, datePickerWheels, pickerView, colorWell, refreshControl]
  }

  static var switchScreen: CoverageScreen {
    CoverageScreen(id: "uikit.controls.switch", components: ["UISwitch"],
                   states: [CoverageState("initial"),
                            CoverageState("toggled") { controller in
                              KitA.find(UISwitch.self, in: controller.view, id: "switch-toggle")?.setOn(true, animated: true)
                            }]) {
      SampleGridViewController("UISwitch", [
        Sample(id: "UISwitch#off", caption: "off", height: 40) { let s = UISwitch(); s.accessibilityIdentifier = "switch-toggle"; return s },
        Sample(id: "UISwitch#on", caption: "on", height: 40) { let s = UISwitch(); s.isOn = true; return s },
        Sample(id: "UISwitch#tint", caption: "onTintColor orange", height: 40) {
          let s = UISwitch(); s.isOn = true; s.onTintColor = .systemOrange; return s
        },
        Sample(id: "UISwitch#disabled", caption: "disabled", height: 40) { let s = UISwitch(); s.isOn = true; s.isEnabled = false; return s },
        Sample(id: "UISwitch#disabled-off", caption: "disabled off", height: 40) { let s = UISwitch(); s.isEnabled = false; return s },
        Sample(id: "UISwitch#thumb", caption: "thumbTintColor, off tint", height: 40) {
          let s = UISwitch(); s.thumbTintColor = .systemYellow; s.backgroundColor = .systemGray3; s.layer.cornerRadius = 15.5; return s
        },
        KitA.hug("UISwitch#dark-on", "dark, on", height: 50, backdrop: .dark) { let s = UISwitch(); s.isOn = true; return s },
        KitA.hug("UISwitch#dark-off", "dark, off", height: 50, backdrop: .dark) { UISwitch() },
        KitA.hug("UISwitch#scaled", "transform scale 1.5", height: 60) { let s = UISwitch(); s.isOn = true; s.transform = CGAffineTransform(scaleX: 1.5, y: 1.5); return s },
      ])
    }
  }

  private static func button(_ type: UIButton.ButtonType = .system, _ title: String? = nil, _ configure: (UIButton) -> Void = { _ in }) -> UIButton {
    let button = UIButton(type: type)
    if let title { button.setTitle(title, for: .normal) }
    configure(button)
    return button
  }

  static var buttonTypes: CoverageScreen {
    CoverageScreen(id: "uikit.controls.button-types", components: ["UIButton", "UIButton.ButtonType"]) {
      SampleGridViewController("UIButton types and legacy states", [
        KitA.hug("UIButton#system", "system, title") { button(.system, "Button") },
        KitA.hug("UIButton#system-disabled", "system, disabled") { button(.system, "Disabled") { $0.isEnabled = false } },
        KitA.hug("UIButton#system-image", "setImage + title") {
          button(.system, " Share") { $0.setImage(KitA.symbol("square.and.arrow.up"), for: .normal) }
        },
        KitA.hug("UIButton#tint", "tintColor pink") { button(.system, "Tinted") { $0.tintColor = .systemPink } },
        KitA.hug("UIButton.ButtonType#detailDisclosure", "detailDisclosure") { button(.detailDisclosure) },
        KitA.hug("UIButton.ButtonType#infoLight", "infoLight") { button(.infoLight) },
        KitA.hug("UIButton.ButtonType#contactAdd", "contactAdd") { button(.contactAdd) },
        KitA.hug("UIButton.ButtonType#close", "close") { button(.close) },
        KitA.hug("UIButton#custom-background", "custom, background, radius") {
          button(.custom, "  Continue  ") {
            $0.backgroundColor = .systemIndigo; $0.setTitleColor(.white, for: .normal); $0.layer.cornerRadius = 10
            $0.titleLabel?.font = .boldSystemFont(ofSize: 17)
          }
        },
        KitA.hug("UIButton#selected", "custom, isSelected") {
          button(.custom) {
            $0.setTitle("Unselected", for: .normal); $0.setTitle("Selected ✓", for: .selected)
            $0.setTitleColor(.systemGray, for: .normal); $0.setTitleColor(.systemGreen, for: .selected); $0.isSelected = true
          }
        },
        KitA.hug("UIButton#background-image", "setBackgroundImage resizable") {
          button(.custom, "  Stretched  ") {
            $0.setBackgroundImage(KitImagesArt.bubble(.systemTeal).resizableImage(withCapInsets: UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)), for: .normal)
            $0.setTitleColor(.white, for: .normal)
          }
        },
        KitA.hug("UIButton#attributed", "setAttributedTitle") {
          button(.system) {
            let title = NSMutableAttributedString(string: "Sign ", attributes: [.font: UIFont.systemFont(ofSize: 17)])
            title.append(NSAttributedString(string: "up", attributes: [.font: UIFont.boldSystemFont(ofSize: 17), .underlineStyle: 1]))
            $0.setAttributedTitle(title, for: .normal)
          }
        },
        KitA.hug("UIButton#image-only", "symbol image only, large") {
          button(.system) { $0.setImage(KitA.symbol("heart.fill", .init(pointSize: 30)), for: .normal); $0.tintColor = .systemRed }
        },
        KitA.hug("UIButton#dark", "system on dark", backdrop: .dark) { button(.system, "Dark button") },
      ])
    }
  }

  private static func configured(_ configuration: UIButton.Configuration, _ title: String = "Button", _ change: (inout UIButton.Configuration) -> Void = { _ in }) -> UIButton {
    var configuration = configuration
    configuration.title = title
    change(&configuration)
    return UIButton(configuration: configuration)
  }

  static var buttonConfigurationStyles: CoverageScreen {
    CoverageScreen(id: "uikit.controls.button-configuration", components: ["UIButton.Configuration"]) {
      SampleGridViewController("UIButton.Configuration styles", [
        KitA.hug("UIButton.Configuration#filled", "filled") { configured(.filled(), "Filled") },
        KitA.hug("UIButton.Configuration#tinted", "tinted") { configured(.tinted(), "Tinted") },
        KitA.hug("UIButton.Configuration#gray", "gray") { configured(.gray(), "Gray") },
        KitA.hug("UIButton.Configuration#plain", "plain") { configured(.plain(), "Plain") },
        KitA.hug("UIButton.Configuration#borderless", "borderless") { configured(.borderless(), "Borderless") },
        KitA.hug("UIButton.Configuration#bordered", "bordered") { configured(.bordered(), "Bordered") },
        KitA.hug("UIButton.Configuration#borderedProminent", "borderedProminent") { configured(.borderedProminent(), "Prominent") },
        KitA.hug("UIButton.Configuration#borderedTinted", "borderedTinted") { configured(.borderedTinted(), "Bordered tinted") },
        KitA.hug("UIButton.Configuration#filled-disabled", "filled, disabled") {
          let b = configured(.filled(), "Disabled"); b.isEnabled = false; return b
        },
        KitA.hug("UIButton.Configuration#filled-orange", "baseBackgroundColor orange") {
          configured(.filled(), "Orange") { $0.baseBackgroundColor = .systemOrange; $0.baseForegroundColor = .black }
        },
        KitA.hug("UIButton.Configuration#filled-dark", "filled on dark", backdrop: .dark) { configured(.filled(), "Dark filled") },
        KitA.hug("UIButton.Configuration#tinted-dark", "tinted on dark", backdrop: .dark) { configured(.tinted(), "Dark tinted") },
        KitA.hug("UIButton.Configuration#full-width", "filled, full width large", height: 60, full: true, fill: true) {
          configured(.filled(), "Continue") { $0.buttonSize = .large; $0.cornerStyle = .large }
        },
      ])
    }
  }

  static var buttonGlass: CoverageScreen {
    CoverageScreen(id: "uikit.controls.button-glass", components: ["UIButton.Configuration"]) {
      SampleGridViewController("UIButton.Configuration Liquid Glass", [
        KitA.hug("UIButton.Configuration#glass", "glass") { configured(.glass(), "Glass") },
        KitA.hug("UIButton.Configuration#prominentGlass", "prominentGlass") { configured(.prominentGlass(), "Prominent") },
        KitA.hug("UIButton.Configuration#clearGlass", "clearGlass") { configured(.clearGlass(), "Clear") },
        KitA.hug("UIButton.Configuration#prominentClearGlass", "prominentClearGlass") { configured(.prominentClearGlass(), "Prom. clear") },
        KitA.hug("UIButton.Configuration#glass-photo", "glass over photo", height: 80, backdrop: .photo) { configured(.glass(), "Glass") },
        KitA.hug("UIButton.Configuration#prominentGlass-photo", "prominentGlass over photo", height: 80, backdrop: .photo) {
          configured(.prominentGlass(), "Prominent")
        },
        KitA.hug("UIButton.Configuration#clearGlass-photo", "clearGlass over photo", height: 80, backdrop: .photo) { configured(.clearGlass(), "Clear") },
        KitA.hug("UIButton.Configuration#glass-icon", "glass, symbol only, over photo", height: 80, backdrop: .photo) {
          configured(.glass(), "") { $0.title = nil; $0.image = KitA.symbol("xmark") }
        },
        KitA.hug("UIButton.Configuration#glass-tinted", "prominentGlass tint orange", height: 60) {
          let b = configured(.prominentGlass(), "Orange"); b.tintColor = .systemOrange; return b
        },
        KitA.hug("UIButton.Configuration#glass-dark", "glass on dark", height: 60, backdrop: .dark) { configured(.glass(), "Dark glass") },
      ])
    }
  }

  static var buttonConfigurationOptions: CoverageScreen {
    CoverageScreen(id: "uikit.controls.button-options", components: ["UIButton.Configuration"],
                   states: [CoverageState("initial"),
                            CoverageState("toggled-selection") { controller in
                              if let b = KitA.find(UIButton.self, in: controller.view, id: "button-toggle") { b.isSelected.toggle() }
                            }]) {
      SampleGridViewController("UIButton.Configuration options", [
        KitA.hug("UIButton.Configuration#subtitle", "subtitle, titleAlignment leading", height: 60) {
          configured(.filled(), "Download") { $0.subtitle = "12.4 MB"; $0.titleAlignment = .leading }
        },
        KitA.hug("UIButton.Configuration#subtitle-center", "subtitle, titleAlignment center", height: 60) {
          configured(.tinted(), "Upgrade") { $0.subtitle = "Pro plan"; $0.titleAlignment = .center }
        },
        KitA.hug("UIButton.Configuration#image-leading", "imagePlacement leading") {
          configured(.filled(), "Leading") { $0.image = KitA.symbol("star.fill"); $0.imagePadding = 6 }
        },
        KitA.hug("UIButton.Configuration#image-trailing", "imagePlacement trailing") {
          configured(.filled(), "Trailing") { $0.image = KitA.symbol("chevron.right"); $0.imagePlacement = .trailing; $0.imagePadding = 6 }
        },
        KitA.hug("UIButton.Configuration#image-top", "imagePlacement top", height: 70) {
          configured(.gray(), "Top") { $0.image = KitA.symbol("camera.fill"); $0.imagePlacement = .top; $0.imagePadding = 4 }
        },
        KitA.hug("UIButton.Configuration#image-bottom", "imagePlacement bottom", height: 70) {
          configured(.gray(), "Bottom") { $0.image = KitA.symbol("arrow.down"); $0.imagePlacement = .bottom; $0.imagePadding = 4 }
        },
        KitA.hug("UIButton.Configuration#activity", "showsActivityIndicator") {
          configured(.filled(), "Saving") { $0.showsActivityIndicator = true }
        },
        KitA.hug("UIButton.Configuration#capsule", "cornerStyle capsule") { configured(.filled(), "Capsule") { $0.cornerStyle = .capsule } },
        KitA.hug("UIButton.Configuration#mini", "buttonSize mini") { configured(.tinted(), "Mini") { $0.buttonSize = .mini } },
        KitA.hug("UIButton.Configuration#large", "buttonSize large") { configured(.tinted(), "Large") { $0.buttonSize = .large } },
        KitA.hug("UIButton.Configuration#attributed", "attributedTitle") {
          configured(.plain(), "") {
            var title = AttributedString("Styled title")
            title.font = UIFont.systemFont(ofSize: 18, weight: .heavy)
            title.foregroundColor = UIColor.systemPurple
            $0.attributedTitle = title
          }
        },
        KitA.hug("UIButton.Configuration#selected", "changesSelectionAsPrimaryAction") {
          let b = configured(.bordered(), "Follow") { $0.image = KitA.symbol("plus"); $0.imagePadding = 4 }
          b.accessibilityIdentifier = "button-toggle"
          b.changesSelectionAsPrimaryAction = true
          b.configurationUpdateHandler = { button in
            var c = button.configuration
            c?.title = button.isSelected ? "Following" : "Follow"
            c?.image = KitA.symbol(button.isSelected ? "checkmark" : "plus")
            button.configuration = c
          }
          return b
        },
        KitA.hug("UIButton.Configuration#background", "background cornerRadius, stroke") {
          configured(.plain(), "Outlined") {
            $0.background.strokeColor = .systemGreen; $0.background.strokeWidth = 2; $0.background.cornerRadius = 4
            $0.baseForegroundColor = .systemGreen
          }
        },
      ])
    }
  }

  static let menuItems = [
    KitACanvasController.Item(id: "UIButton.showsMenuAsPrimaryAction#button", caption: "showsMenuAsPrimaryAction", frame: CGRect(x: 24, y: 120, width: 180, height: 50)) {
      var configuration = UIButton.Configuration.gray()
      configuration.title = "Options"
      configuration.image = KitA.symbol("ellipsis.circle")
      configuration.imagePadding = 6
      let b = UIButton(configuration: configuration)
      b.menu = UIMenu(children: [
        UIAction(title: "Copy", image: KitA.symbol("doc.on.doc")) { _ in },
        UIAction(title: "Share", image: KitA.symbol("square.and.arrow.up")) { _ in },
        UIMenu(title: "", options: .displayInline, children: [UIAction(title: "Delete", image: KitA.symbol("trash"), attributes: .destructive) { _ in }]),
      ])
      b.showsMenuAsPrimaryAction = true
      return b
    },
    KitACanvasController.Item(id: "UIButton.changesSelectionAsPrimaryAction#popup", caption: "pop-up button", frame: CGRect(x: 236, y: 120, width: 180, height: 50)) {
      let b = UIButton(configuration: .bordered())
      b.menu = UIMenu(children: ["Newest", "Oldest", "Popular"].enumerated().map { index, title in
        UIAction(title: title, state: index == 1 ? .on : .off) { _ in }
      })
      b.showsMenuAsPrimaryAction = true
      b.changesSelectionAsPrimaryAction = true
      return b
    },
    KitACanvasController.Item(id: "UIButton.menu#long-press", caption: "menu on long press", frame: CGRect(x: 24, y: 210, width: 180, height: 50)) {
      var configuration = UIButton.Configuration.filled()
      configuration.title = "Hold me"
      let b = UIButton(configuration: configuration)
      b.menu = UIMenu(title: "Actions", children: [UIAction(title: "Pin", image: KitA.symbol("pin")) { _ in },
                                                   UIAction(title: "Mute", image: KitA.symbol("bell.slash")) { _ in }])
      return b
    },
  ]

  private static func closeMenus(_ controller: UIViewController) {
    var buttons: [UIButton] = []
    func collect(_ view: UIView) { if let b = view as? UIButton { buttons.append(b) }; view.subviews.forEach(collect) }
    collect(controller.view)
    buttons.forEach { $0.contextMenuInteraction?.dismissMenu() }
  }

  static var buttonMenus: CoverageScreen {
    CoverageScreen(id: "uikit.controls.button-menus", components: ["UIButton.showsMenuAsPrimaryAction", "UIButton.changesSelectionAsPrimaryAction", "UIButton.menu"],
                   states: [
                     CoverageState("initial"),
                     CoverageState("menu-open", gesture: menuItems[0].center, hold: 4.5) { controller in
                       closeMenus(controller)
                       KitA.markWhenShown("UIButton.showsMenuAsPrimaryAction#menu") { KitA.findMenuPlatter() }
                     },
                     CoverageState("popup-open", gesture: menuItems[1].center, hold: 4.5) { controller in
                       closeMenus(controller)
                       KitA.markWhenShown("UIButton.changesSelectionAsPrimaryAction#menu") { KitA.findMenuPlatter() }
                     },
                     CoverageState("long-press-menu", gesture: {
                       if case let .tap(x, y) = menuItems[2].center { return .longPress(x: x, y: y, seconds: 1.0) }
                       return nil
                     }(), hold: 4.5) { controller in
                       closeMenus(controller)
                       KitA.markWhenShown("UIButton.menu#menu") { KitA.findMenuPlatter() }
                     },
                   ]) {
      KitACanvasController("UIButton menus", menuItems)
    }
  }
}
