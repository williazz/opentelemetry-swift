/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import AVFoundation
import UIKit
import UniformTypeIdentifiers

enum UIKitPresentationFamily: CoverageFamily {
  static let name = "UIKitPresentation"

  @MainActor static var screens: [CoverageScreen] {
    [alertScreen, sheetScreen, modalScreen, popoverScreen, menuScreen, contextMenuScreen, pickerScreen, systemControllerScreen,
     documentBrowserScreen, documentScreen]
  }
}

/// What a presentation shows: a title, a line of text and a tinted card, kept clear of the Next tab.
final class KitModalViewController: UIViewController {
  private let heading: String
  private let color: UIColor
  private let clear: Bool
  let card = UIView()

  init(_ heading: String, color: UIColor = .systemBackground, clearBackground: Bool = false) {
    self.heading = heading
    self.color = color
    self.clear = clearBackground
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = clear ? UIColor.black.withAlphaComponent(0.35) : color
    card.backgroundColor = clear ? .systemBackground : .secondarySystemBackground
    card.layer.cornerRadius = 20
    card.translatesAutoresizingMaskIntoConstraints = false
    let title = UIKitKit.label(heading, size: 22, weight: .bold)
    let body = UIKitKit.label("Presented content with a few lines of text so replay has something to draw.", color: .secondaryLabel, lines: 0)
    let symbol = UIImageView(image: UIImage(systemName: "rectangle.stack.fill"))
    symbol.tintColor = .systemBlue
    symbol.contentMode = .scaleAspectFit
    let stack = UIStackView(arrangedSubviews: [symbol, title, body])
    stack.axis = .vertical
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(stack)
    view.addSubview(card)
    NSLayoutConstraint.activate([
      card.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
      card.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
      card.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 32),
      symbol.heightAnchor.constraint(equalToConstant: 44),
      stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
      stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
      stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -20),
    ])
  }
}

/// A presentation controller that shows the presented view as a centered card over a dimming view.
final class KitCardPresentationController: UIPresentationController {
  private let dimming = UIView()

  override var frameOfPresentedViewInContainerView: CGRect {
    guard let bounds = containerView?.bounds else { return .zero }
    return CGRect(x: 48, y: bounds.midY - 170, width: bounds.width - 80, height: 340)
  }

  override func presentationTransitionWillBegin() {
    dimming.backgroundColor = UIColor.black.withAlphaComponent(0.4)
    dimming.frame = containerView?.bounds ?? .zero
    containerView?.insertSubview(dimming, at: 0)
    presentedView?.layer.cornerRadius = 28
    presentedView?.clipsToBounds = true
  }

  override func containerViewDidLayoutSubviews() {
    super.containerViewDidLayoutSubviews()
    dimming.frame = containerView?.bounds ?? .zero
    presentedView?.frame = frameOfPresentedViewInContainerView
  }
}

/// Supplies the card presentation for custom transitions.
final class KitCardTransitioning: NSObject, UIViewControllerTransitioningDelegate {
  static let shared = KitCardTransitioning()

  func presentationController(forPresented presented: UIViewController, presenting: UIViewController?, source: UIViewController) -> UIPresentationController? {
    KitCardPresentationController(presentedViewController: presented, presenting: presenting)
  }
}

/// Keeps popovers as popovers on iPhone.
final class KitPopoverDelegate: NSObject, UIPopoverPresentationControllerDelegate {
  static let shared = KitPopoverDelegate()

  func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }
}

final class KitTextDocument: UIDocument {
  var text = "Session replay coverage document.\n\nUIDocumentViewController shows this document's title and a rename menu in its navigation bar."

  override func contents(forType typeName: String) throws -> Any { Data(text.utf8) }

  override func load(fromContents contents: Any, ofType typeName: String?) throws {
    if let data = contents as? Data { text = String(decoding: data, as: UTF8.self) }
  }
}

final class KitDocumentViewController: UIDocumentViewController {
  private let textView = UITextView()

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    textView.isEditable = false
    textView.font = .preferredFont(forTextStyle: .body)
    textView.textContainerInset = UIEdgeInsets(top: 16, left: 24, bottom: 16, right: 24)
    textView.frame = view.bounds
    textView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(textView)
  }

  override func documentDidOpen() {
    super.documentDidOpen()
    textView.text = (document as? KitTextDocument)?.text
  }
}

@MainActor
extension UIKitPresentationFamily {
  static func presenterScreen(_ heading: String, buttons: [(String, String)] = []) -> KitFreeViewController {
    let screen = KitFreeViewController(heading, build: { controller in
      let note = UIKitKit.label("The presenting screen stays behind each presentation.", color: .secondaryLabel, lines: 0).tagged("note")
      controller.view.addSubview(note)
      for (id, title) in buttons {
        var config = UIButton.Configuration.filled()
        config.title = title
        let button = UIButton(configuration: config).tagged(id)
        controller.view.addSubview(button)
      }
    }, place: { controller, content in
      controller.sampleView("note")?.frame = CGRect(x: content.minX, y: content.minY, width: content.width, height: 44)
      let frames: [String: CGRect] = [
        "source-top": CGRect(x: content.maxX - 120, y: content.minY + 60, width: 120, height: 44),
        "source-middle": CGRect(x: content.midX - 70, y: content.minY + 300, width: 140, height: 44),
        "source-bottom": CGRect(x: content.minX + 20, y: content.maxY - 80, width: 140, height: 44),
        "zoom-source": CGRect(x: content.minX + 20, y: content.minY + 120, width: 160, height: 120),
      ]
      for (id, frame) in frames { controller.sampleView(id)?.frame = frame }
    })
    screen.marksKeyboard()
    return screen
  }

  static func alert(_ name: String, style: UIAlertController.Style, actionID: String? = nil, keyboardID: String? = nil,
                    _ build: @escaping (UIAlertController) -> Void) -> CoverageState {
    CoverageState(name, hold: 4) { controller in
      (controller as? KitFreeViewController)?.keyboardID = keyboardID
      let alert = UIAlertController(title: style == .alert ? "Delete draft?" : nil,
                                    message: style == .alert ? "This can't be undone." : "Choose what to do with 3 photos", preferredStyle: style)
      build(alert)
      UIKitKit.present(alert, from: controller, id: "UIAlertController#\(name)")
      if let actionID { Coverage.mark(alert.view, actionID) }
    }
  }

  static var alertScreen: CoverageScreen {
    CoverageScreen(id: "uikit.presentation.alert", components: ["UIAlertController", "UIAlertAction"], states: [
      CoverageState("presenter"),
      alert("alert", style: .alert) { a in
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.addAction(UIAlertAction(title: "Delete", style: .destructive))
      },
      alert("alert-text-fields", style: .alert, keyboardID: "UIAlertController#keyboard") { a in
        a.title = "Sign in"; a.message = "Enter your account details"
        a.addTextField { $0.placeholder = "Email"; $0.text = "ada@example.com" }
        a.addTextField { $0.placeholder = "Password"; $0.isSecureTextEntry = true }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        let sign = UIAlertAction(title: "Sign In", style: .default)
        a.addAction(sign); a.preferredAction = sign
      },
      alert("alert-stacked", style: .alert, actionID: "UIAlertAction#stacked-destructive") { a in
        a.title = "Save changes?"
        ["Save", "Save as Copy", "Don't Save"].forEach { a.addAction(UIAlertAction(title: $0, style: $0 == "Don't Save" ? .destructive : .default)) }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
      },
      alert("actionSheet", style: .actionSheet) { a in
        a.title = "Photos"
        a.addAction(UIAlertAction(title: "Share", style: .default))
        a.addAction(UIAlertAction(title: "Add to Album", style: .default))
        a.addAction(UIAlertAction(title: "Delete 3 Photos", style: .destructive))
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
      },
      alert("actionSheet-disabled", style: .actionSheet, actionID: "UIAlertAction#disabled") { a in
        let disabled = UIAlertAction(title: "Print (unavailable)", style: .default); disabled.isEnabled = false
        a.addAction(UIAlertAction(title: "Copy", style: .default)); a.addAction(disabled)
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.view.tintColor = .systemOrange
      },
    ]) { presenterScreen("UIAlertController") }
  }

  static func sheet(_ name: String, configure: @escaping (UISheetPresentationController) -> Void, nested: Bool = false) -> CoverageState {
    CoverageState(name, hold: 4.5) { controller in
      let content = UINavigationController(rootViewController: KitListViewController("Sheet: \(name)", rows: 12, rowTitle: "Sheet row"))
      if let sheet = content.sheetPresentationController { configure(sheet) }
      UIKitKit.present(content, from: controller, id: "UISheetPresentationController#\(name)")
      guard nested else { return }
      UIKitKit.after(1.0) {
        let inner = KitModalViewController("Nested sheet")
        if let sheet = inner.sheetPresentationController { sheet.detents = [.medium()]; sheet.prefersGrabberVisible = true }
        content.present(inner, animated: true) { Coverage.mark(inner.view, "UISheetPresentationController#nested-inner") }
      }
    }
  }

  static var sheetScreen: CoverageScreen {
    CoverageScreen(id: "uikit.presentation.sheet", components: ["UISheetPresentationController"], states: [
      sheet("medium-grabber") { $0.detents = [.medium(), .large()]; $0.prefersGrabberVisible = true },
      sheet("large") { $0.detents = [.large()] },
      sheet("custom-detent") { $0.detents = [.custom { _ in 260 }]; $0.prefersGrabberVisible = true },
      sheet("corner-undimmed") {
        $0.detents = [.medium()]; $0.preferredCornerRadius = 40; $0.largestUndimmedDetentIdentifier = .medium
      },
      sheet("edge-attached-scroll") {
        $0.detents = [.medium(), .large()]; $0.selectedDetentIdentifier = .large; $0.prefersScrollingExpandsWhenScrolledToEdge = false
        $0.prefersEdgeAttachedInCompactHeight = true
      },
      sheet("nested", configure: { $0.detents = [.large()] }, nested: true),
    ]) { presenterScreen("UISheetPresentationController") }
  }

  static func modal(_ name: String, id: String, _ configure: @escaping (UIViewController) -> Void, mark: ((UIViewController) -> UIView?)? = nil) -> CoverageState {
    CoverageState(name, hold: 4.5) { controller in
      let presented = KitModalViewController(name, color: .systemBackground, clearBackground: name == "overFullScreen")
      configure(presented)
      UIKitKit.present(presented, from: controller, id: id, markView: mark)
    }
  }

  static var modalScreen: CoverageScreen {
    CoverageScreen(id: "uikit.presentation.modal-styles", components: ["UIViewController", "UIModalPresentationStyle", "UIViewControllerTransitioningDelegate", "UIViewController.Transition"],
                   states: [
      CoverageState("presenter"),
      modal("pageSheet", id: "UIModalPresentationStyle#pageSheet") { $0.modalPresentationStyle = .pageSheet },
      modal("formSheet", id: "UIModalPresentationStyle#formSheet") { $0.modalPresentationStyle = .formSheet },
      modal("fullScreen", id: "UIViewController#fullScreen") { $0.modalPresentationStyle = .fullScreen },
      modal("overFullScreen", id: "UIModalPresentationStyle#overFullScreen", { $0.modalPresentationStyle = .overFullScreen },
            mark: { ($0 as? KitModalViewController)?.card }),
      modal("crossDissolve", id: "UIModalPresentationStyle#crossDissolve") { $0.modalPresentationStyle = .fullScreen; $0.modalTransitionStyle = .crossDissolve },
      modal("custom-card", id: "UIViewControllerTransitioningDelegate#card") {
        $0.modalPresentationStyle = .custom; $0.transitioningDelegate = KitCardTransitioning.shared
      },
      CoverageState("zoom-transition", hold: 4.5) { controller in
        let presented = KitModalViewController("Zoom transition", color: .systemTeal)
        presented.preferredTransition = .zoom { [weak controller] _ in controller?.sampleView("zoom-source") }
        UIKitKit.present(presented, from: controller, id: "UIViewController.Transition#zoom")
      },
    ]) {
      let screen = presenterScreen("UIViewController presentations")
      let source = UIImageView(image: UIKitKit.photo)
      source.contentMode = .scaleAspectFill; source.clipsToBounds = true; source.layer.cornerRadius = 12
      screen.retained.append(source.tagged("zoom-source"))
      screen.loadViewIfNeeded()
      screen.view.addSubview(source)
      return screen
    }
  }

  static func popover(_ name: String, source: String, arrows: UIPopoverArrowDirection, adapts: Bool) -> CoverageState {
    CoverageState(name, hold: 4.5) { controller in
      let content = KitModalViewController("Popover")
      content.preferredContentSize = CGSize(width: 280, height: 220)
      content.modalPresentationStyle = .popover
      if let popover = content.popoverPresentationController {
        popover.sourceView = controller.sampleView(source)
        popover.permittedArrowDirections = arrows
        if !adapts { popover.delegate = KitPopoverDelegate.shared }
      }
      UIKitKit.present(content, from: controller, id: "UIPopoverPresentationController#\(name)")
    }
  }

  static var popoverScreen: CoverageScreen {
    CoverageScreen(id: "uikit.presentation.popover", components: ["UIPopoverPresentationController"], states: [
      CoverageState("presenter"),
      popover("arrow-up", source: "source-top", arrows: .up, adapts: false),
      popover("arrow-down", source: "source-bottom", arrows: .down, adapts: false),
      popover("arrow-any", source: "source-middle", arrows: .any, adapts: false),
      popover("adaptive-sheet", source: "source-middle", arrows: .any, adapts: true),
    ]) {
      presenterScreen("UIPopoverPresentationController", buttons: [("source-top", "Top"), ("source-middle", "Middle"), ("source-bottom", "Bottom")])
    }
  }

  static var richMenu: UIMenu {
    let sort = UIMenu(title: "Sort By", image: UIImage(systemName: "arrow.up.arrow.down"), children: [
      UIAction(title: "Date", state: .on) { _ in }, UIAction(title: "Name") { _ in }, UIAction(title: "Size") { _ in },
    ])
    let inline = UIMenu(title: "", options: .displayInline, children: [
      UIAction(title: "Select", image: UIImage(systemName: "checkmark.circle")) { _ in },
      UIAction(title: "New Folder", image: UIImage(systemName: "folder.badge.plus")) { _ in },
    ])
    let deferred = UIDeferredMenuElement { completion in
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        completion([UIAction(title: "Loaded later", image: UIImage(systemName: "clock")) { _ in }])
      }
    }
    return UIMenu(title: "Files", children: [
      inline, sort,
      UIAction(title: "Show Hidden", subtitle: "Off", image: UIImage(systemName: "eye")) { _ in },
      UIAction(title: "Disabled", attributes: .disabled) { _ in },
      deferred,
      UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in },
    ])
  }

  static func menuButton(_ id: String, _ title: String, menu: UIMenu, style: UIButton.Configuration = .filled()) -> UIButton {
    var config = style
    config.title = title
    config.image = UIImage(systemName: "chevron.down")
    config.imagePlacement = .trailing
    config.imagePadding = 6
    let button = UIButton(configuration: config)
    button.menu = menu
    button.showsMenuAsPrimaryAction = true
    return button.tagged(id)
  }

  static func openMenu(_ id: String, _ markID: String, alsoMark: String? = nil) -> CoverageState {
    CoverageState(markID.components(separatedBy: "#").last ?? markID, hold: 4.5) { controller in
      UIKitKit.dismissAll(controller)
      (controller.sampleView(id) as? UIButton)?.performPrimaryAction()
      for mark in [markID, alsoMark].compactMap({ $0 }) {
        UIKitKit.after(0.3) { UIKitKit.markSystemView(["_UIContextMenuView", "ContextMenuListView", "_UIContextMenuContainerView"], mark) }
      }
    }
  }

  static var menuScreen: CoverageScreen {
    CoverageScreen(id: "uikit.presentation.menu", components: ["UIMenu", "UIAction", "UIDeferredMenuElement"], states: [
      CoverageState("buttons"),
      openMenu("menu-rich", "UIMenu#rich", alsoMark: "UIDeferredMenuElement#uncached"),
      openMenu("menu-palette", "UIMenu#palette"),
      openMenu("menu-single", "UIAction#single-selection"),
    ]) {
      let palette = UIMenu(title: "Highlight", options: .displayAsPalette, children: [UIColor.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue].map { color in
        UIAction(image: UIImage(systemName: "circle.fill")?.withTintColor(color, renderingMode: .alwaysOriginal)) { _ in }
      })
      let single = UIMenu(title: "Quality", options: .singleSelection, children: ["Auto", "High", "Data Saver"].map { UIAction(title: $0, state: $0 == "High" ? .on : .off) { _ in } })
      return SampleGridViewController("UIMenu / UIAction", [
        Sample(id: "UIMenu#button", caption: "button: rich menu", height: 50) { menuButton("menu-rich", "Files", menu: richMenu) },
        Sample(id: "UIMenu#palette-button", caption: "button: palette menu", height: 50) { menuButton("menu-palette", "Color", menu: UIMenu(children: [palette]), style: .tinted()) },
        Sample(id: "UIAction#single-button", caption: "button: singleSelection", height: 50) { menuButton("menu-single", "Quality", menu: single, style: .gray()) },
        Sample(id: "UIAction#button-primary", caption: "UIAction as primaryAction", height: 50) {
          UIButton(configuration: .borderedProminent(), primaryAction: UIAction(title: "Primary", image: UIImage(systemName: "bolt.fill")) { _ in })
        },
      ])
    }
  }

  static var contextMenuScreen: CoverageScreen {
    CoverageScreen(id: "uikit.presentation.context-menu", components: ["UIContextMenuInteraction", "UIEditMenuInteraction"], states: [
      CoverageState("targets"),
      CoverageState("context-menu-preview", gesture: .longPress(x: 118, y: 172, seconds: 1.2), hold: 5) { controller in
        UIKitKit.after(1.6) { UIKitKit.markSystemView(["_UIContextMenuContainerView", "_UIContextMenuView"], "UIContextMenuInteraction#preview-menu") }
      },
      CoverageState("edit-menu", hold: 4.5) { controller in
        UIKitKit.dismissAll(controller)
        guard let target = controller.sampleView("UIEditMenuInteraction#text"),
              let interaction = target.interactions.compactMap({ $0 as? UIEditMenuInteraction }).first else { return }
        let configuration = UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: target.bounds.midX, y: 10))
        interaction.presentEditMenu(with: configuration)
        UIKitKit.after(0.4) { UIKitKit.markSystemView(["EditMenu", "_UIContextMenuView"], "UIEditMenuInteraction#menu") }
      },
    ]) {
      let screen = SampleGridViewController("UIContextMenuInteraction / UIEditMenuInteraction", [
        Sample(id: "UIContextMenuInteraction#target", caption: "long-press: context menu with preview", width: .half, height: 140) {
          let image = UIKitKit.photoBackdrop()
          image.layer.cornerRadius = 16
          image.isUserInteractionEnabled = true
          let delegate = KitContextMenuDelegate()
          image.addInteraction(UIContextMenuInteraction(delegate: delegate))
          objc_setAssociatedObject(image, "delegate", delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
          return image
        },
        Sample(id: "UIEditMenuInteraction#text", caption: "edit menu (programmatic)", width: .half, height: 140) {
          let label = UIKitKit.label("Selectable text that shows Copy, Look Up and Share.", lines: 0)
          label.isUserInteractionEnabled = true
          label.backgroundColor = .secondarySystemBackground
          let delegate = KitEditMenuDelegate()
          label.addInteraction(UIEditMenuInteraction(delegate: delegate))
          objc_setAssociatedObject(label, "delegate", delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
          return label.tagged("UIEditMenuInteraction#text")
        },
      ])
      return screen
    }
  }

  static func system(_ name: String, id: String, hold: Double = 5, make: @escaping @MainActor (UIViewController) -> UIViewController?) -> CoverageState {
    CoverageState(name, hold: hold) { controller in
      guard let presented = make(controller) else { return UIKitKit.dismissAll(controller) }
      UIKitKit.present(presented, from: controller, id: id)
    }
  }

  static var pickerScreen: CoverageScreen {
    CoverageScreen(id: "uikit.presentation.pickers", components: ["UIColorPickerViewController", "UIFontPickerViewController", "UIDocumentPickerViewController", "UIImagePickerController"],
                   states: [
      CoverageState("presenter"),
      system("color-picker", id: "UIColorPickerViewController#sheet") { _ in
        let picker = UIColorPickerViewController(); picker.selectedColor = .systemOrange; picker.title = "Accent"; return picker
      },
      system("color-picker-no-alpha", id: "UIColorPickerViewController#no-alpha") { _ in
        let picker = UIColorPickerViewController(); picker.selectedColor = .systemTeal; picker.supportsAlpha = false; return picker
      },
      system("font-picker", id: "UIFontPickerViewController#sheet") { _ in
        let config = UIFontPickerViewController.Configuration(); config.includeFaces = true
        return UIFontPickerViewController(configuration: config)
      },
      system("document-picker", id: "UIDocumentPickerViewController#open") { _ in
        UIDocumentPickerViewController(forOpeningContentTypes: [.pdf, .image, .plainText])
      },
      system("image-picker", id: "UIImagePickerController#photoLibrary") { _ in
        guard UIImagePickerController.isSourceTypeAvailable(.photoLibrary) else { return nil }
        let picker = UIImagePickerController(); picker.sourceType = .photoLibrary; return picker
      },
    ]) { presenterScreen("Pickers") }
  }

  static var systemControllerScreen: CoverageScreen {
    CoverageScreen(id: "uikit.presentation.system-controllers", components: ["UIActivityViewController", "UIReferenceLibraryViewController"],
                   states: [
      CoverageState("presenter"),
      system("activity", id: "UIActivityViewController#share-sheet") { _ in
        UIActivityViewController(activityItems: ["Session replay coverage", URL(string: "https://opentelemetry.io")!], applicationActivities: nil)
      },
      system("reference-library", id: "UIReferenceLibraryViewController#term") { _ in UIReferenceLibraryViewController(term: "replay") },
    ]) { presenterScreen("System view controllers") }
  }

  static var documentBrowserScreen: CoverageScreen {
    CoverageScreen(id: "uikit.presentation.document-browser", components: ["UIDocumentBrowserViewController"], states: [
      CoverageState("browser", hold: 5) { controller in
        UIKitKit.after(0.5) { controller.view.coverage("UIDocumentBrowserViewController#browse") }
      },
    ]) {
      let browser = UIDocumentBrowserViewController(forOpening: [.plainText, .pdf])
      browser.allowsDocumentCreation = true
      return browser
    }
  }

  static var documentScreen: CoverageScreen {
    CoverageScreen(id: "uikit.presentation.document-view", components: ["UIDocumentViewController"], states: [
      CoverageState("document", hold: 4) { controller in
        guard let nav = controller as? UINavigationController else { return }
        nav.navigationBar.coverage("UIDocumentViewController#title-bar")
        UIKitKit.after(0.6) {
          if let text = UIKitKit.find(UITextView.self, in: nav.topViewController?.view) { Coverage.mark(text, "UIDocumentViewController#content") }
        }
      },
    ]) {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent("Coverage Notes.txt")
      try? Data(KitTextDocument(fileURL: url).text.utf8).write(to: url)
      let document = KitTextDocument(fileURL: url)
      let viewer = KitDocumentViewController(document: document)
      return UINavigationController(rootViewController: viewer)
    }
  }
}

final class KitContextMenuDelegate: NSObject, UIContextMenuInteractionDelegate {
  func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
    UIContextMenuConfiguration(identifier: nil, previewProvider: {
      let preview = UIViewController()
      let image = UIImageView(image: UIKitKit.photo)
      image.contentMode = .scaleAspectFill
      image.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
      preview.view.addSubview(image)
      preview.preferredContentSize = CGSize(width: 300, height: 200)
      return preview
    }, actionProvider: { _ in
      UIMenu(children: [
        UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in },
        UIAction(title: "Share", image: UIImage(systemName: "square.and.arrow.up")) { _ in },
        UIAction(title: "Favorite", image: UIImage(systemName: "heart")) { _ in },
        UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in },
      ])
    })
  }
}

final class KitEditMenuDelegate: NSObject, UIEditMenuInteractionDelegate {
  func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
    UIMenu(children: [
      UIAction(title: "Copy") { _ in }, UIAction(title: "Look Up") { _ in }, UIAction(title: "Translate") { _ in }, UIAction(title: "Share…") { _ in },
    ])
  }
}
