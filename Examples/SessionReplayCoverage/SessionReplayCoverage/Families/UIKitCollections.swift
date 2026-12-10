/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

@MainActor
enum UIKitCollectionsFamily: CoverageFamily {
  nonisolated static let name = "UIKitCollections"

  static var screens: [CoverageScreen] {
    [tablePlain, tableGrouped, tableInsetGrouped, collectionGrid, collectionOrthogonal, listInsetGrouped, listAppearances,
     selfSizing, listContent, backgroundConfiguration, contentUnavailable, scrollView, stackView]
  }

  private static func table(_ controller: UIViewController) -> KitTableController? { controller as? KitTableController }

  static var tablePlain: CoverageScreen {
    typealias Row = KitTableController.Row
    let first: [Row] = [
      Row(id: "UITableViewCell#default", style: .default) {
        $0.textLabel?.text = "Default style"; $0.imageView?.image = KitA.symbol("star.fill"); $0.accessoryType = .disclosureIndicator
      },
      Row(id: "UITableViewCell#subtitle", style: .subtitle) {
        $0.textLabel?.text = "Subtitle style"; $0.detailTextLabel?.text = "Detail text under the title"; $0.accessoryType = .checkmark
      },
      Row(id: "UITableViewCell#value1", style: .value1) { $0.textLabel?.text = "Value 1"; $0.detailTextLabel?.text = "Detail"; $0.accessoryType = .detailButton },
      Row(id: "UITableViewCell#value2", style: .value2) {
        $0.textLabel?.text = "Value 2"; $0.detailTextLabel?.text = "Detail beside label"; $0.accessoryType = .detailDisclosureButton
      },
      Row(id: "UITableViewCell#switch", style: .default) {
        $0.textLabel?.text = "accessoryView switch"; let s = UISwitch(); s.isOn = true; $0.accessoryView = s
      },
      Row(id: "UITableViewCell#swipe", style: .default) { $0.textLabel?.text = "Swipe me left" },
    ]
    let names = ["Bravo", "Charlie", "Delta", "Echo", "Foxtrot", "Golf"]
    let sections = [KitTableController.Section(header: "Cell styles", headerId: "UITableViewHeaderFooterView#plain-header", rows: first)]
      + names.map { name in
        KitTableController.Section(header: name, rows: (1...5).map { index in Row { $0.textLabel?.text = "\(name) \(index)" } })
      }
    return CoverageScreen(id: "uikit.collections.table-plain", components: ["UITableView", "UITableViewController", "UITableViewCell", "UITableViewHeaderFooterView", "UIContextualAction"],
                          states: [
                            CoverageState("initial"),
                            CoverageState("selected") { table($0)?.tableView.selectRow(at: IndexPath(row: 1, section: 0), animated: true, scrollPosition: .none) },
                            CoverageState("editing", hold: 4) { controller in
                              table(controller)?.tableView.deselectRow(at: IndexPath(row: 1, section: 0), animated: false)
                              table(controller)?.setEditing(true, animated: true)
                            },
                            CoverageState("scrolled") { controller in
                              table(controller)?.setEditing(false, animated: false)
                              table(controller)?.tableView.scrollToRow(at: IndexPath(row: 2, section: 3), at: .top, animated: true)
                            },
                            CoverageState("swipe-actions", gesture: .swipe(x: 300, y: Double(KitTableController.swipeRowCenterY), direction: "left"), hold: 4.5) { controller in
                              table(controller)?.tableView.setContentOffset(CGPoint(x: 0, y: -(table(controller)?.tableView.adjustedContentInset.top ?? 0)), animated: false)
                              KitA.markWhenShown("UIContextualAction#trailing", occludes: false) { KitA.findSystemView(["UISwipeActionPullView"]) }
                            },
                          ]) {
      KitTableController(style: .plain, sections: sections, indexTitles: ["A"] + names.map { String($0.prefix(1)) },
                         tableId: "UITableView#plain", controllerId: "UITableViewController#plain")
    }
  }

  static var tableGrouped: CoverageScreen {
    typealias Row = KitTableController.Row
    func content(_ configuration: UIListContentConfiguration, _ change: @escaping (inout UIListContentConfiguration) -> Void) -> (UITableViewCell) -> Void {
      { cell in var c = configuration; change(&c); cell.contentConfiguration = c }
    }
    let sections = [
      KitTableController.Section(header: "Account", footer: "Grouped footer text explains the section below its rows.",
                                 headerId: "UITableViewHeaderFooterView#grouped-header", footerId: "UITableViewHeaderFooterView#grouped-footer", rows: [
        Row(id: "UIListContentConfiguration#table-cell", make: content(.cell()) { $0.text = "Name"; $0.image = KitA.symbol("person") }),
        Row(id: "UIListContentConfiguration#table-valueCell", make: content(.valueCell()) { $0.text = "Plan"; $0.secondaryText = "Pro" }),
        Row(id: "UIListContentConfiguration#table-subtitleCell", make: content(.subtitleCell()) { $0.text = "Email"; $0.secondaryText = "jane@example.com" }),
      ]),
      KitTableController.Section(header: "Notifications", rows: [
        Row(id: "UITableViewCell#grouped-switch") { $0.textLabel?.text = "Push"; let s = UISwitch(); s.isOn = true; $0.accessoryView = s },
        Row { $0.textLabel?.text = "Email digest"; $0.accessoryView = UISwitch() },
        Row { $0.textLabel?.text = "Sounds"; $0.accessoryType = .disclosureIndicator },
      ]),
      KitTableController.Section(header: nil, rows: [
        Row(id: "UITableViewCell#destructive") {
          var c = UIListContentConfiguration.cell(); c.text = "Sign out"; c.textProperties.color = .systemRed; c.textProperties.alignment = .center
          $0.contentConfiguration = c
        },
      ]),
    ]
    return CoverageScreen(id: "uikit.collections.table-grouped", components: ["UITableView.Style", "UITableViewHeaderFooterView", "UIListContentConfiguration", "UITableViewCell"]) {
      KitTableController(style: .grouped, sections: sections, tableId: "UITableView.Style#grouped")
    }
  }

  static var tableInsetGrouped: CoverageScreen {
    typealias Row = KitTableController.Row
    func settings(_ title: String, _ symbol: String, _ color: UIColor, value: String? = nil) -> (UITableViewCell) -> Void {
      { cell in
        var c = UIListContentConfiguration.valueCell()
        c.text = title
        c.secondaryText = value
        c.image = KitA.symbol(symbol, .init(pointSize: 14, weight: .semibold))
        c.imageProperties.tintColor = color
        cell.contentConfiguration = c
        cell.accessoryType = .disclosureIndicator
      }
    }
    let sections = [
      KitTableController.Section(header: "Inset grouped", headerId: "UITableViewHeaderFooterView#inset-header", rows: [
        Row(id: "UITableView.Style#insetGrouped-row", make: settings("Wi-Fi", "wifi", .systemBlue, value: "Home")),
        Row(make: settings("Bluetooth", "dot.radiowaves.left.and.right", .systemBlue, value: "On")),
        Row(make: settings("Battery", "battery.100", .systemGreen)),
      ]),
      KitTableController.Section(header: "Backgrounds", rows: [
        Row(id: "UIBackgroundConfiguration#table-orange") { cell in
          var c = UIListContentConfiguration.cell(); c.text = "Orange background"; c.textProperties.color = .white
          cell.contentConfiguration = c
          var b = UIBackgroundConfiguration.listCell(); b.backgroundColor = .systemOrange
          cell.backgroundConfiguration = b
        },
        Row(id: "UITableViewCell#selected-style") { cell in cell.textLabel?.text = "Selected row" },
        Row(id: "UITableViewCell#multiline") { cell in
          var c = UIListContentConfiguration.subtitleCell()
          c.text = "Multi-line cell"
          c.secondaryText = "Self-sizing rows grow to fit long secondary text that wraps onto two or three lines in an inset grouped table."
          cell.contentConfiguration = c
        },
      ]),
    ]
    return CoverageScreen(id: "uikit.collections.table-inset-grouped", components: ["UITableView.Style", "UIBackgroundConfiguration", "UITableViewCell"],
                          states: [CoverageState("initial"),
                                   CoverageState("selected") { controller in
                                     table(controller)?.tableView.allowsMultipleSelection = true
                                     table(controller)?.tableView.selectRow(at: IndexPath(row: 1, section: 0), animated: true, scrollPosition: .none)
                                     table(controller)?.tableView.selectRow(at: IndexPath(row: 1, section: 1), animated: true, scrollPosition: .none)
                                   }]) {
      KitTableController(style: .insetGrouped, sections: sections, tableId: "UITableView.Style#insetGrouped")
    }
  }

  static var collectionGrid: CoverageScreen {
    CoverageScreen(id: "uikit.collections.grid", components: ["UICollectionView", "UICollectionViewController", "UICollectionViewCell", "UICollectionReusableView",
                                                              "UICollectionViewCompositionalLayout", "UICollectionViewDiffableDataSource"],
                   states: [
                     CoverageState("initial"),
                     CoverageState("selected") { ($0 as? UICollectionViewController)?.collectionView.selectItem(at: IndexPath(item: 1, section: 0), animated: true, scrollPosition: []) },
                     CoverageState("scrolled") { ($0 as? UICollectionViewController)?.collectionView.scrollToItem(at: IndexPath(item: 0, section: 2), at: .top, animated: true) },
                   ]) {
      KitGridController()
    }
  }

  static var collectionOrthogonal: CoverageScreen {
    CoverageScreen(id: "uikit.collections.orthogonal", components: ["UICollectionViewCompositionalLayout", "UICollectionLayoutSectionOrthogonalScrollingBehavior"],
                   states: [
                     CoverageState("initial"),
                     CoverageState("scrolled-sideways") { controller in
                       var scrollers: [UIScrollView] = []
                       func collect(_ view: UIView) {
                         if let s = view as? UIScrollView, !(s is UICollectionView) { scrollers.append(s) }
                         view.subviews.forEach(collect)
                       }
                       collect(controller.view)
                       for s in scrollers { s.setContentOffset(CGPoint(x: min(260, max(0, s.contentSize.width - s.bounds.width)), y: 0), animated: true) }
                     },
                   ]) {
      KitOrthogonalController()
    }
  }

  static var listInsetGrouped: CoverageScreen {
    CoverageScreen(id: "uikit.collections.list", components: ["UICollectionViewListCell", "UICollectionLayoutListConfiguration", "UICellAccessory", "UIListContentConfiguration"],
                   states: [
                     CoverageState("initial"),
                     CoverageState("editing", hold: 4) { ($0 as? KitListController)?.collectionView.isEditing = true },
                     CoverageState("collapsed") { controller in
                       (controller as? KitListController)?.collectionView.isEditing = false
                       (controller as? KitListController)?.setOutline(expanded: false)
                     },
                   ]) {
      KitListController()
    }
  }

  static var listAppearances: CoverageScreen {
    func list(_ appearance: UICollectionLayoutListConfiguration.Appearance, _ name: String) -> Sample {
      KitA.tile("UICollectionLayoutListConfiguration#\(name)", name, height: 330) {
        KitListView(appearance: appearance, header: name.capitalized, items: ["Inbox", "Drafts", "Sent", "Archive", "Trash"], symbols: true)
      }
    }
    return CoverageScreen(id: "uikit.collections.list-appearances", components: ["UICollectionLayoutListConfiguration"]) {
      SampleGridViewController("UICollectionLayoutListConfiguration appearances", [
        list(.plain, "plain"), list(.grouped, "grouped"), list(.sidebar, "sidebar"), list(.sidebarPlain, "sidebarPlain"),
      ])
    }
  }

  static var selfSizing: CoverageScreen {
    let texts = ["Short", "A medium length row that wraps onto a second line in a half-width list.",
                 "A much longer row of text that keeps going so the self-sizing cell has to grow to three or four lines before it ends.",
                 "Two\nexplicit lines"]
    return CoverageScreen(id: "uikit.collections.self-sizing", components: ["UICollectionViewListCell"]) {
      SampleGridViewController("Self-sizing list cells", [
        KitA.tile("UICollectionViewListCell#self-sizing", "estimated heights, insetGrouped", height: 380, full: true) {
          KitListView(appearance: .insetGrouped, header: "Self-sizing", items: texts, symbols: false, subtitle: "Secondary text")
        },
        KitA.tile("UICollectionViewListCell#self-sizing-plain", "plain, no separators", height: 300, full: true) {
          KitListView(appearance: .plain, header: nil, items: texts, symbols: false, separators: false)
        },
      ])
    }
  }

  static var listContent: CoverageScreen {
    func content(_ id: String, _ caption: String, _ configuration: UIListContentConfiguration, height: CGFloat = 50, _ change: (inout UIListContentConfiguration) -> Void = { _ in }) -> Sample {
      var c = configuration
      c.text = c.text ?? "Title"
      change(&c)
      let final = c
      return KitA.tile(id, caption, height: height) {
        let view = UIListContentView(configuration: final)
        view.backgroundColor = .secondarySystemBackground
        return view
      }
    }
    return CoverageScreen(id: "uikit.collections.list-content", components: ["UIListContentView", "UIListContentConfiguration"]) {
      SampleGridViewController("UIListContentView and UIListContentConfiguration", [
        content("UIListContentView#cell", "cell, image", .cell()) { $0.image = KitA.symbol("folder") },
        content("UIListContentConfiguration#subtitleCell", "subtitleCell", .subtitleCell()) { $0.secondaryText = "Subtitle" },
        content("UIListContentConfiguration#valueCell", "valueCell", .valueCell()) { $0.secondaryText = "Value" },
        content("UIListContentConfiguration#sidebarCell", "sidebarCell", .sidebarCell()) { $0.image = KitA.symbol("tray") },
        content("UIListContentConfiguration#sidebarSubtitleCell", "sidebarSubtitleCell", .sidebarSubtitleCell()) { $0.secondaryText = "Detail" },
        content("UIListContentConfiguration#accompaniedSidebarCell", "accompaniedSidebarCell", .accompaniedSidebarCell()) { $0.image = KitA.symbol("star") },
        content("UIListContentConfiguration#header", "header", .header()) { $0.text = "Header" },
        content("UIListContentConfiguration#footer", "footer", .footer()) { $0.text = "Footer text in a smaller font" },
        content("UIListContentConfiguration#plainHeader", "plainHeader", .plainHeader()) { $0.text = "Plain header" },
        content("UIListContentConfiguration#groupedHeader", "groupedHeader", .groupedHeader()) { $0.text = "Grouped header" },
        content("UIListContentConfiguration#prominentInsetGroupedHeader", "prominentInsetGroupedHeader", .prominentInsetGroupedHeader()) { $0.text = "Prominent" },
        content("UIListContentConfiguration#extraProminentInsetGroupedHeader", "extraProminentInsetGroupedHeader", .extraProminentInsetGroupedHeader()) { $0.text = "Extra" },
        content("UIListContentConfiguration#custom-props", "textProperties, imageProperties", .subtitleCell(), height: 70) {
          $0.text = "Custom"; $0.secondaryText = "Orange, bold, tinted"; $0.image = KitA.symbol("flame.fill")
          $0.textProperties.font = .boldSystemFont(ofSize: 19); $0.textProperties.color = .systemOrange
          $0.imageProperties.tintColor = .systemRed; $0.imageToTextPadding = 16
        },
        content("UIListContentConfiguration#horizontal", "prefersSideBySideTextAndSecondaryText", .subtitleCell(), height: 70) {
          $0.text = "Side"; $0.secondaryText = "by side"; $0.prefersSideBySideTextAndSecondaryText = true
        },
      ])
    }
  }

  static var backgroundConfiguration: CoverageScreen {
    func background(_ id: String, _ caption: String, _ configuration: UIBackgroundConfiguration, selected: Bool = false, photo: Bool = false) -> Sample {
      KitA.tile("UIBackgroundConfiguration#\(id)", caption, height: 56) {
        let cell = UICollectionViewListCell(frame: CGRect(x: 0, y: 0, width: 180, height: 56))
        var content = cell.defaultContentConfiguration()
        content.text = id
        cell.contentConfiguration = content
        cell.backgroundConfiguration = configuration
        cell.isSelected = selected
        if photo {
          let host = UIImageView(image: KitA.photo)
          host.contentMode = .scaleAspectFill
          host.clipsToBounds = true
          host.isUserInteractionEnabled = true
          cell.frame = CGRect(x: 8, y: 8, width: 160, height: 40)
          cell.autoresizingMask = [.flexibleWidth]
          host.addSubview(cell)
          return host
        }
        return cell
      }
    }
    var orange = UIBackgroundConfiguration.clear()
    orange.backgroundColor = .systemOrange
    orange.cornerRadius = 16
    var stroke = UIBackgroundConfiguration.clear()
    stroke.strokeColor = .systemBlue
    stroke.strokeWidth = 2
    stroke.cornerRadius = 10
    stroke.backgroundInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
    var blur = UIBackgroundConfiguration.clear()
    blur.visualEffect = UIBlurEffect(style: .systemThinMaterial)
    blur.cornerRadius = 12
    var image = UIBackgroundConfiguration.clear()
    image.image = KitA.photo
    image.imageContentMode = .scaleAspectFill
    image.cornerRadius = 8
    var custom = UIBackgroundConfiguration.clear()
    let gradient = UIImageView(image: KitImagesArt.gradientCircle())
    gradient.contentMode = .scaleToFill
    custom.customView = gradient
    return CoverageScreen(id: "uikit.collections.background-configuration", components: ["UIBackgroundConfiguration"]) {
      SampleGridViewController("UIBackgroundConfiguration", [
        background("listGroupedCell", "listGroupedCell", .listGroupedCell()),
        background("listPlainCell", "listPlainCell", .listPlainCell()),
        background("listSidebarCell", "listSidebarCell", .listSidebarCell()),
        background("listAccompaniedSidebarCell", "listAccompaniedSidebarCell", .listAccompaniedSidebarCell()),
        background("selected", "listGroupedCell, selected", .listGroupedCell(), selected: true),
        background("sidebar-selected", "listSidebarCell, selected", .listSidebarCell(), selected: true),
        background("listGroupedHeaderFooter", "listGroupedHeaderFooter", .listGroupedHeaderFooter()),
        background("listPlainHeaderFooter", "listPlainHeaderFooter", .listPlainHeaderFooter()),
        background("color-radius", "backgroundColor, cornerRadius 16", orange),
        background("stroke", "stroke, insets", stroke),
        background("visual-effect", "visualEffect blur over photo", blur, photo: true),
        background("image", "image aspectFill", image),
        background("custom-view", "customView", custom),
        background("clear", "clear()", .clear()),
      ])
    }
  }

  static var contentUnavailable: CoverageScreen {
    func set(_ controller: UIViewController, _ id: String, _ configuration: UIContentConfiguration?) {
      for old in ["empty", "loading", "search", "custom-dark"] { KitA.unmark("UIContentUnavailableConfiguration#\(old)") }
      controller.contentUnavailableConfiguration = configuration
      controller.view.coverage("UIContentUnavailableConfiguration#\(id)")
    }
    return CoverageScreen(id: "uikit.collections.content-unavailable", components: ["UIContentUnavailableConfiguration"],
                          states: [
                            CoverageState("empty") { controller in
                              var c = UIContentUnavailableConfiguration.empty()
                              c.image = KitA.symbol("tray")
                              c.text = "No Messages"
                              c.secondaryText = "New messages you receive appear here."
                              var button = UIButton.Configuration.filled()
                              button.title = "Compose"
                              c.button = button
                              set(controller, "empty", c)
                            },
                            CoverageState("loading", hold: 4) { set($0, "loading", UIContentUnavailableConfiguration.loading()) },
                            CoverageState("search") { set($0, "search", UIContentUnavailableConfiguration.search()) },
                            CoverageState("custom-dark") { controller in
                              var c = UIContentUnavailableConfiguration.empty()
                              c.image = KitA.symbol("wifi.exclamationmark")
                              c.text = "Offline"
                              c.textProperties.color = .white
                              c.secondaryText = "Check your connection."
                              c.secondaryTextProperties.color = .lightGray
                              c.imageProperties.tintColor = .systemYellow
                              c.background.backgroundColor = .black
                              set(controller, "custom-dark", c)
                            },
                          ]) {
      let controller = UIViewController()
      controller.view.backgroundColor = .systemBackground
      return controller
    }
  }

  static var scrollView: CoverageScreen {
    CoverageScreen(id: "uikit.collections.scrollview", components: ["UIScrollView", "UIScrollView.isPagingEnabled", "UIScrollView.zoomScale"],
                   states: [
                     CoverageState("initial"),
                     CoverageState("paged") { KitA.find(KitPagingScroll.self, in: $0.view)?.page(2) },
                     CoverageState("indicators") { controller in
                       let view = KitA.find(UIScrollView.self, in: controller.view, id: "scroll-vertical")
                       view?.setContentOffset(CGPoint(x: 0, y: 200), animated: true)
                       view?.flashScrollIndicators()
                     },
                     CoverageState("zoomed") { KitA.find(KitZoomScroll.self, in: $0.view)?.setZoomScale(2.5, animated: true) },
                   ]) {
      SampleGridViewController("UIScrollView", [
        KitA.tile("UIScrollView.isPagingEnabled#pages", "isPagingEnabled, 4 pages", height: 180, full: true) { KitPagingScroll() },
        KitA.tile("UIScrollView#vertical", "vertical, indicators", height: 240) {
          let scroll = UIScrollView()
          scroll.accessibilityIdentifier = "scroll-vertical"
          scroll.backgroundColor = .secondarySystemBackground
          let stack = UIStackView(arrangedSubviews: (1...20).map { KitA.label("Row \($0)", size: 17) })
          stack.axis = .vertical
          stack.spacing = 12
          stack.translatesAutoresizingMaskIntoConstraints = false
          scroll.addSubview(stack)
          NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
                                       stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 12),
                                       stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
                                       stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -24)])
          return scroll
        },
        KitA.tile("UIScrollView.zoomScale#photo", "zoomScale via delegate", height: 240) { KitZoomScroll() },
        KitA.tile("UIScrollView#inset", "contentInset 20, dark indicators", height: 120, full: true) {
          let scroll = UIScrollView()
          scroll.backgroundColor = .systemYellow.withAlphaComponent(0.3)
          scroll.contentInset = UIEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
          scroll.indicatorStyle = .black
          let content = UIView(frame: CGRect(x: 0, y: 0, width: 900, height: 60))
          content.backgroundColor = .systemOrange
          scroll.addSubview(content)
          scroll.contentSize = content.bounds.size
          scroll.contentOffset = CGPoint(x: -20, y: -20)
          return scroll
        },
      ])
    }
  }

  static var stackView: CoverageScreen {
    func chip(_ text: String, _ color: UIColor, height: CGFloat? = nil) -> UILabel {
      let label = KitA.label(" \(text) ", size: 14, color: .white)
      label.backgroundColor = color
      label.textAlignment = .center
      if let height { label.heightAnchor.constraint(equalToConstant: height).isActive = true }
      return label
    }
    func row(_ distribution: UIStackView.Distribution, _ name: String) -> Sample {
      KitA.tile("UIStackView.Distribution#\(name)", "distribution \(name)", height: 36, full: true) {
        let stack = UIStackView(arrangedSubviews: [chip("One", .systemRed), chip("Second", .systemGreen), chip("Third item", .systemBlue)])
        stack.distribution = distribution
        stack.spacing = 8
        stack.backgroundColor = .systemGray6
        return stack
      }
    }
    func aligned(_ alignment: UIStackView.Alignment, _ name: String) -> Sample {
      KitA.tile("UIStackView.Alignment#\(name)", "alignment \(name)", height: 60) {
        let big = chip("Big", .systemPurple, height: 56)
        big.font = .systemFont(ofSize: 28)
        let stack = UIStackView(arrangedSubviews: [big, chip("small", .systemTeal, height: 24), chip("mid", .systemPink, height: 40)])
        stack.alignment = alignment
        stack.spacing = 6
        stack.backgroundColor = .systemGray6
        return stack
      }
    }
    return CoverageScreen(id: "uikit.collections.stackview", components: ["UIStackView", "UIStackView.Distribution", "UIStackView.Alignment"]) {
      SampleGridViewController("UIStackView", [
        row(.fill, "fill"), row(.fillEqually, "fillEqually"), row(.fillProportionally, "fillProportionally"),
        row(.equalSpacing, "equalSpacing"), row(.equalCentering, "equalCentering"),
        aligned(.top, "top"), aligned(.center, "center"), aligned(.bottom, "bottom"), aligned(.firstBaseline, "firstBaseline"),
        KitA.tile("UIStackView#vertical", "vertical, spacing 4", height: 90) {
          let stack = UIStackView(arrangedSubviews: [chip("A", .systemRed), chip("B", .systemOrange), chip("C", .systemYellow)])
          stack.axis = .vertical
          stack.spacing = 4
          stack.distribution = .fillEqually
          return stack
        },
        KitA.tile("UIStackView#background-margins", "backgroundColor, layoutMargins, radius", height: 90) {
          let stack = UIStackView(arrangedSubviews: [chip("In", .systemIndigo), chip("Card", .systemIndigo)])
          stack.backgroundColor = .systemIndigo.withAlphaComponent(0.2)
          stack.layer.cornerRadius = 12
          stack.isLayoutMarginsRelativeArrangement = true
          stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
          stack.spacing = 8
          stack.distribution = .fillEqually
          return stack
        },
        KitA.tile("UIStackView#hidden-arranged", "middle subview isHidden", height: 36) {
          let hidden = chip("Hidden", .systemGray)
          hidden.isHidden = true
          let stack = UIStackView(arrangedSubviews: [chip("Left", .systemBrown), hidden, chip("Right", .systemBrown)])
          stack.distribution = .fillEqually
          stack.spacing = 8
          return stack
        },
        KitA.tile("UIStackView#nested", "nested stacks", height: 36) {
          let inner = UIStackView(arrangedSubviews: [chip("1", .systemMint), chip("2", .systemCyan)])
          inner.axis = .vertical
          inner.distribution = .fillEqually
          let stack = UIStackView(arrangedSubviews: [chip("Outer", .systemGray), inner])
          stack.distribution = .fillEqually
          stack.spacing = 4
          return stack
        },
      ])
    }
  }
}
