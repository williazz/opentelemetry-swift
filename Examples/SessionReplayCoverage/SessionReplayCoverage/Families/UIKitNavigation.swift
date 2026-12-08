/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

enum UIKitNavigationFamily: CoverageFamily {
  static let name = "UIKitNavigation"

  @MainActor static var screens: [CoverageScreen] {
    [navigationScreen, barButtonScreen, barsScreen, searchBarsScreen, tabBarControllerScreen, tabBarLegacyScreen,
     splitScreen, pageScrollScreen, pageCurlScreen, searchControllerScreen, searchContainerScreen, arrangementScreen]
  }
}

/// A plain list screen: rows in a scroll view, for containers to push, tab and split.
final class KitListViewController: UIViewController {
  let scrollView = UIScrollView()
  private let rows: Int
  private let rowTitle: String
  private let tint: UIColor?

  init(_ title: String, rows: Int = 30, rowTitle: String = "Row", tint: UIColor? = nil) {
    self.rows = rows
    self.rowTitle = rowTitle
    self.tint = tint
    super.init(nibName: nil, bundle: nil)
    self.title = title
  }

  required init?(coder: NSCoder) { fatalError() }

  var firstRow: UIView? { (scrollView.subviews.first { $0 is UIStackView } as? UIStackView)?.arrangedSubviews.first }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(scrollView)
    let stack = UIKitKit.stripes(rows, title: rowTitle)
    if let tint { stack.arrangedSubviews.enumerated().forEach { if $0.offset % 2 == 0 { $0.element.backgroundColor = tint.withAlphaComponent(0.15) } } }
    stack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(stack)
    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: view.topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
      stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor),
    ])
  }
}

@MainActor
extension UIViewController {
  /// The controller itself, or its first child of type `T` searching depth first.
  func descendant<T: UIViewController>(_ type: T.Type) -> T? {
    if let hit = self as? T { return hit }
    for child in children { if let hit = child.descendant(type) { return hit } }
    return nil
  }
}

@MainActor
extension UIKitNavigationFamily {
  /// The view UIKit draws a bar item with. UIKit has no public accessor, so this reads the
  /// item's private `view` only when the item responds to it.
  static func itemView(_ item: NSObject) -> UIView? {
    guard item.responds(to: NSSelectorFromString("view")) else { return nil }
    return item.value(forKey: "view") as? UIView
  }

  /// Marks the views of the screen's bar button items that carry an accessibility identifier, once laid out.
  static func markBarItems(of controller: UIViewController?) {
    UIKitKit.after(0.5) {
      guard let controller else { return }
      let navItem = controller.navigationItem
      let items = (navItem.leftBarButtonItems ?? []) + (navItem.rightBarButtonItems ?? [])
        + navItem.leadingItemGroups.flatMap(\.barButtonItems) + navItem.trailingItemGroups.flatMap(\.barButtonItems) + (controller.toolbarItems ?? [])
      for item in items {
        guard let id = item.accessibilityIdentifier, let view = itemView(item), view.window != nil else { continue }
        Coverage.mark(view, id)
      }
    }
  }

  static func markTopList(_ nav: UINavigationController, _ id: String) {
    UIKitKit.after(0.6) {
      if let row = (nav.topViewController as? KitListViewController)?.firstRow { Coverage.mark(row, id) }
    }
  }

  static var navigationScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.navigation-controller", components: ["UINavigationController", "UINavigationBar", "UIToolbar"], states: [
      CoverageState("large-title") { controller in
        guard let nav = controller as? UINavigationController else { return }
        nav.navigationBar.coverage("UINavigationBar#nav-controller")
        markTopList(nav, "UINavigationController#content")
      },
      CoverageState("scrolled-collapsed") { controller in
        guard let nav = controller as? UINavigationController, let list = nav.topViewController as? KitListViewController else { return }
        list.scrollView.setContentOffset(CGPoint(x: 0, y: 400), animated: true)
      },
      CoverageState("pushed", hold: 4) { controller in
        guard let nav = controller as? UINavigationController else { return }
        let detail = KitListViewController("Detail", rowTitle: "Detail row", tint: .systemTeal)
        detail.navigationItem.largeTitleDisplayMode = .never
        detail.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .edit)
        nav.pushViewController(detail, animated: true)
        markTopList(nav, "UINavigationController#content")
      },
      CoverageState("prompt") { controller in
        guard let nav = controller as? UINavigationController else { return }
        nav.topViewController?.navigationItem.prompt = "Prompt above the title"
        nav.topViewController?.navigationItem.subtitle = "Subtitle under the title"
      },
      CoverageState("custom-appearance") { controller in
        guard let nav = controller as? UINavigationController, let item = nav.topViewController?.navigationItem else { return }
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .systemOrange
        appearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        appearance.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        item.standardAppearance = appearance
        item.scrollEdgeAppearance = appearance
        item.compactAppearance = appearance
        nav.navigationBar.tintColor = .white
      },
      CoverageState("toolbar", hold: 4) { controller in
        guard let nav = controller as? UINavigationController else { return }
        nav.topViewController?.toolbarItems = [
          UIBarButtonItem(image: UIImage(systemName: "trash"), style: .plain, target: nil, action: nil),
          .flexibleSpace(),
          UIBarButtonItem(title: "Updated just now", style: .plain, target: nil, action: nil),
          .flexibleSpace(),
          UIBarButtonItem(image: UIImage(systemName: "square.and.pencil"), style: .plain, target: nil, action: nil),
        ]
        nav.setToolbarHidden(false, animated: true)
        nav.toolbar.coverage("UIToolbar#nav-controller")
      },
      CoverageState("popped", hold: 4) { controller in
        guard let nav = controller as? UINavigationController else { return }
        nav.setToolbarHidden(true, animated: false)
        nav.popViewController(animated: true)
        markTopList(nav, "UINavigationController#content")
      },
    ]) {
      let root = KitListViewController("Inbox")
      root.navigationItem.largeTitleDisplayMode = .always
      let nav = UINavigationController(rootViewController: root)
      nav.navigationBar.prefersLargeTitles = true
      return nav
    }
  }

  static func item(_ symbol: String, _ id: String) -> UIBarButtonItem {
    let item = UIBarButtonItem(image: UIImage(systemName: symbol), style: .plain, target: nil, action: nil)
    item.accessibilityIdentifier = id
    return item
  }

  static func titled(_ title: String, _ id: String) -> UIBarButtonItem {
    let item = UIBarButtonItem(title: title, style: .plain, target: nil, action: nil)
    item.accessibilityIdentifier = id
    return item
  }

  static var barButtonScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.bar-button-item", components: ["UIBarButtonItem", "UIBarButtonItemGroup"], states: [
      CoverageState("items", hold: 4) { controller in
        guard let nav = controller as? UINavigationController else { return }
        markBarItems(of: nav.topViewController)
      },
      CoverageState("groups", hold: 4) { controller in
        guard let nav = controller as? UINavigationController, let navItem = nav.topViewController?.navigationItem else { return }
        let group = UIBarButtonItemGroup.fixedGroup(items: [item("bold", "UIBarButtonItemGroup#fixed-bold"), item("italic", "UIBarButtonItemGroup#fixed-italic"),
                                                            item("underline", "UIBarButtonItemGroup#fixed-underline")])
        navItem.rightBarButtonItems = nil
        navItem.trailingItemGroups = [group]
        markBarItems(of: nav.topViewController)
      },
      CoverageState("disabled-tinted") { controller in
        guard let nav = controller as? UINavigationController, let navItem = nav.topViewController?.navigationItem else { return }
        navItem.leftBarButtonItems?.forEach { $0.isEnabled = false }
        navItem.trailingItemGroups.flatMap(\.barButtonItems).forEach { $0.tintColor = .systemOrange }
        nav.topViewController?.toolbarItems?.forEach { $0.tintColor = .systemPink }
      },
    ]) {
      let root = KitListViewController("Bar items")
      let add = UIBarButtonItem(systemItem: .add); add.accessibilityIdentifier = "UIBarButtonItem#system-add"
      let edit = UIBarButtonItem(title: "Edit", style: .plain, target: nil, action: nil); edit.accessibilityIdentifier = "UIBarButtonItem#title"
      let save = UIBarButtonItem(title: "Save", style: .prominent, target: nil, action: nil); save.accessibilityIdentifier = "UIBarButtonItem#prominent"
      let more = item("ellipsis", "UIBarButtonItem#menu")
      more.menu = UIMenu(children: [UIAction(title: "Duplicate", image: UIImage(systemName: "plus.square.on.square")) { _ in },
                                    UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in }])
      let bell = item("bell", "UIBarButtonItem#badge")
      bell.badge = .count(3)
      root.navigationItem.leftBarButtonItems = [add, edit]
      root.navigationItem.rightBarButtonItems = [save, more, bell]
      let compose = item("square.and.pencil", "UIBarButtonItem#toolbar-prominent"); compose.style = .prominent
      root.toolbarItems = [item("folder", "UIBarButtonItem#toolbar-symbol"), .flexibleSpace(),
                           titled("3 selected", "UIBarButtonItem#toolbar-title"),
                           .flexibleSpace(), compose]
      let nav = UINavigationController(rootViewController: root)
      nav.setToolbarHidden(false, animated: false)
      return nav
    }
  }

  static var barsScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.bars", components: ["UINavigationBar", "UIToolbar", "UITabBar", "UITabBarItem"], states: [
      CoverageState("initial") { controller in
        UIKitKit.after(0.5) {
          let items = (controller.sampleView("UITabBar#standalone") as? UITabBar)?.items ?? []
          for (item, id) in zip(items, ["UITabBarItem#selected", "UITabBarItem#badge", "UITabBarItem#system", "UITabBarItem#plain"]) {
            if let view = itemView(item) { Coverage.mark(view, id) }
          }
        }
      },
    ]) {
      SampleGridViewController("Standalone bars", [
        Sample(id: "UINavigationBar#standalone", caption: "UINavigationBar with back stack + item", width: .full, height: 54) {
          let bar = UINavigationBar()
          let back = UINavigationItem(title: "Settings")
          let top = UINavigationItem(title: "General")
          top.rightBarButtonItem = UIBarButtonItem(systemItem: .done)
          bar.setItems([back, top], animated: false)
          return bar
        },
        Sample(id: "UINavigationBar#large", caption: "prefersLargeTitles", width: .full, height: 100) {
          let bar = UINavigationBar()
          bar.prefersLargeTitles = true
          let top = UINavigationItem(title: "Library")
          top.largeTitleDisplayMode = .always
          top.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "person.crop.circle"), style: .plain, target: nil, action: nil)
          bar.setItems([top], animated: false)
          return bar
        },
        Sample(id: "UINavigationBar#appearance", caption: "opaque appearance, orange", width: .full, height: 54) {
          let bar = UINavigationBar()
          let appearance = UINavigationBarAppearance(); appearance.configureWithOpaqueBackground()
          appearance.backgroundColor = .systemOrange; appearance.titleTextAttributes = [.foregroundColor: UIColor.white]
          bar.standardAppearance = appearance; bar.scrollEdgeAppearance = appearance; bar.compactAppearance = appearance
          bar.tintColor = .white
          let top = UINavigationItem(title: "Orders")
          top.leftBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "line.3.horizontal"), style: .plain, target: nil, action: nil)
          bar.setItems([top], animated: false)
          return bar
        },
        Sample(id: "UIToolbar#items", caption: "UIToolbar symbols + flexible space", width: .full, height: 50) {
          let bar = UIToolbar()
          bar.items = [UIBarButtonItem(image: UIImage(systemName: "chevron.backward"), style: .plain, target: nil, action: nil), .flexibleSpace(),
                       UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), style: .plain, target: nil, action: nil), .flexibleSpace(),
                       UIBarButtonItem(image: UIImage(systemName: "book"), style: .plain, target: nil, action: nil), .fixedSpace(24),
                       UIBarButtonItem(image: UIImage(systemName: "square.on.square"), style: .plain, target: nil, action: nil)]
          return bar
        },
        Sample(id: "UIToolbar#appearance", caption: "UIToolbarAppearance dark, tinted", width: .full, height: 50) {
          let bar = UIToolbar()
          let appearance = UIToolbarAppearance(); appearance.configureWithOpaqueBackground(); appearance.backgroundColor = .systemIndigo
          bar.standardAppearance = appearance; bar.scrollEdgeAppearance = appearance
          bar.tintColor = .white
          bar.items = [UIBarButtonItem(title: "Cancel", style: .plain, target: nil, action: nil), .flexibleSpace(),
                       UIBarButtonItem(title: "Send", style: .done, target: nil, action: nil)]
          return bar
        },
        Sample(id: "UITabBar#standalone", caption: "UITabBar: selected, badge, system item", width: .full, height: 90) {
          let bar = UITabBar()
          let home = UITabBarItem(title: "Home", image: UIImage(systemName: "house"), selectedImage: UIImage(systemName: "house.fill"))
          let inbox = UITabBarItem(title: "Inbox", image: UIImage(systemName: "tray"), tag: 1); inbox.badgeValue = "12"
          let favorites = UITabBarItem(tabBarSystemItem: .favorites, tag: 2)
          let profile = UITabBarItem(title: "Profile", image: UIImage(systemName: "person"), tag: 3)
          bar.items = [home, inbox, favorites, profile]
          bar.selectedItem = home
          return bar.tagged("UITabBar#standalone")
        },
        Sample(id: "UITabBar#tinted", caption: "tintColor orange, badgeColor blue", width: .full, height: 90) {
          let bar = UITabBar()
          bar.tintColor = .systemOrange
          let items = [("Music", "music.note"), ("Radio", "dot.radiowaves.left.and.right"), ("Search", "magnifyingglass")].enumerated().map {
            UITabBarItem(title: $0.element.0, image: UIImage(systemName: $0.element.1), tag: $0.offset)
          }
          items[1].badgeValue = "New"; items[1].badgeColor = .systemBlue
          bar.items = items
          bar.selectedItem = items[0]
          return bar
        },
      ])
    }
  }

  static var searchBarsScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.search-bar", components: ["UISearchBar"]) {
      SampleGridViewController("UISearchBar", [
        Sample(id: "UISearchBar#default", caption: "default, placeholder", width: .full, height: 56) {
          let bar = UISearchBar(); bar.placeholder = "Search"; return bar
        },
        Sample(id: "UISearchBar#minimal", caption: "searchBarStyle minimal", width: .full, height: 56) {
          let bar = UISearchBar(); bar.searchBarStyle = .minimal; bar.placeholder = "Search messages"; return bar
        },
        Sample(id: "UISearchBar#text-cancel", caption: "text + cancel button", width: .full, height: 56) {
          let bar = UISearchBar(); bar.text = "Coffee near me"; bar.showsCancelButton = true; return bar
        },
        Sample(id: "UISearchBar#scope", caption: "scope bar", width: .full, height: 110) {
          let bar = UISearchBar(); bar.placeholder = "Search"; bar.scopeButtonTitles = ["All", "Unread", "Flagged"]
          bar.showsScopeBar = true; bar.selectedScopeButtonIndex = 1; return bar
        },
        Sample(id: "UISearchBar#prominent-tint", caption: "prominent, barTintColor + bookmark", width: .full, height: 56) {
          let bar = UISearchBar(); bar.searchBarStyle = .prominent; bar.barTintColor = .systemTeal; bar.showsBookmarkButton = true
          bar.placeholder = "Tinted"; return bar
        },
        Sample(id: "UISearchBar#prompt", caption: "prompt + tokens", width: .full, height: 90) {
          let bar = UISearchBar(); bar.prompt = "Find a contact"
          let token = UISearchToken(icon: UIImage(systemName: "person.fill"), text: "Friends")
          bar.searchTextField.tokens = [token]
          bar.text = "Al"
          return bar
        },
      ])
    }
  }

  static var tabBarControllerScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.tab-bar-controller", components: ["UITabBarController", "UITab", "UISearchTab", "UITabAccessory"], states: [
      CoverageState("first-tab") { controller in
        guard let tabs = controller as? UITabBarController else { return }
        tabs.tabBar.coverage("UITabBarController#floating-tab-bar")
        UIKitKit.after(0.6) {
          if let list = (tabs.selectedViewController as? UINavigationController)?.topViewController as? KitListViewController, let row = list.firstRow {
            Coverage.mark(row, "UITab#content")
          }
        }
      },
      CoverageState("second-tab-badge") { controller in
        guard let tabs = controller as? UITabBarController, tabs.tabs.count > 1 else { return }
        tabs.selectedTab = tabs.tabs[1]
      },
      CoverageState("bottom-accessory", hold: 4) { controller in
        guard let tabs = controller as? UITabBarController else { return }
        let icons = ["music.note", "play.fill"].map { symbol -> UIImageView in
          let icon = UIImageView(image: UIImage(systemName: symbol))
          icon.contentMode = .scaleAspectFit
          icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
          return icon
        }
        let content = UIStackView(arrangedSubviews: [icons[0], UIKitKit.label("Now Playing", weight: .semibold), icons[1]])
        content.spacing = 12; content.alignment = .center; content.isLayoutMarginsRelativeArrangement = true
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
        tabs.setBottomAccessory(UITabAccessory(contentView: content), animated: true)
        content.coverage("UITabAccessory#now-playing")
      },
      CoverageState("search-tab", hold: 4) { controller in
        guard let tabs = controller as? UITabBarController, let search = tabs.tabs.last else { return }
        tabs.selectedTab = search
        UIKitKit.after(0.8) {
          let list = (tabs.selectedViewController as? UINavigationController)?.topViewController
          list?.navigationItem.searchController?.searchBar.coverage("UISearchTab#search-bar")
        }
      },
    ]) {
      let tabs = UITabBarController()
      func tab(_ title: String, _ symbol: String, badge: String? = nil, tint: UIColor? = nil) -> UITab {
        let tab = UITab(title: title, image: UIImage(systemName: symbol), identifier: title) { _ in
          let list = KitListViewController(title, rowTitle: title, tint: tint)
          let nav = UINavigationController(rootViewController: list)
          nav.navigationBar.prefersLargeTitles = true
          return nav
        }
        tab.badgeValue = badge
        return tab
      }
      let search = UISearchTab { _ in
        let list = KitListViewController("Search", rows: 12, rowTitle: "Suggestion")
        let nav = UINavigationController(rootViewController: list)
        let searchController = UISearchController()
        searchController.searchBar.placeholder = "Shows, movies and more"
        list.navigationItem.searchController = searchController
        return nav
      }
      tabs.tabs = [tab("Listen Now", "play.circle"), tab("Library", "square.stack", badge: "4", tint: .systemPink), tab("Radio", "dot.radiowaves.left.and.right"), search]
      tabs.mode = .tabSidebar
      return tabs
    }
  }

  static var tabBarLegacyScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.tab-bar-controller-legacy", components: ["UITabBarController", "UITabBarItem"], states: [
      CoverageState("view-controllers") { controller in
        guard let tabs = controller as? UITabBarController else { return }
        tabs.tabBar.coverage("UITabBarController#view-controllers")
      },
      CoverageState("appearance") { controller in
        guard let tabs = controller as? UITabBarController else { return }
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .secondarySystemBackground
        appearance.stackedLayoutAppearance.selected.iconColor = .systemGreen
        appearance.stackedLayoutAppearance.selected.titleTextAttributes = [.foregroundColor: UIColor.systemGreen]
        tabs.tabBar.standardAppearance = appearance
        tabs.tabBar.scrollEdgeAppearance = appearance
        tabs.selectedIndex = 2
      },
    ]) {
      let tabs = UITabBarController()
      let specs: [(String, String, String?)] = [("Feed", "newspaper", nil), ("Messages", "message", "99+"), ("Alerts", "bell", "•"), ("More", "ellipsis", nil)]
      tabs.viewControllers = specs.enumerated().map { index, spec in
        let list = KitListViewController(spec.0, rowTitle: spec.0)
        list.tabBarItem = UITabBarItem(title: spec.0, image: UIImage(systemName: spec.1), tag: index)
        list.tabBarItem.badgeValue = spec.2
        return list
      }
      return tabs
    }
  }

  static var splitScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.split-view", components: ["UISplitViewController"], states: [
      CoverageState("primary") { controller in
        guard let split = controller as? UISplitViewController else { return }
        UIKitKit.after(0.6) {
          if let nav = split.viewController(for: .primary)?.navigationController ?? split.viewController(for: .compact) as? UINavigationController {
            nav.navigationBar.coverage("UISplitViewController#compact-bar")
          }
        }
      },
      CoverageState("secondary", hold: 4) { controller in
        guard let split = controller as? UISplitViewController else { return }
        split.show(.secondary)
        UIKitKit.after(0.8) {
          if let detail = split.viewController(for: .secondary) as? KitListViewController, let row = detail.firstRow {
            Coverage.mark(row, "UISplitViewController#secondary")
          }
        }
      },
      CoverageState("back-to-primary", hold: 4) { controller in
        (controller as? UISplitViewController)?.show(.primary)
      },
    ]) {
      let split = UISplitViewController(style: .doubleColumn)
      split.preferredDisplayMode = .oneBesideSecondary
      let primary = KitListViewController("Folders", rows: 10, rowTitle: "Folder")
      primary.navigationItem.largeTitleDisplayMode = .always
      split.setViewController(primary, for: .primary)
      split.setViewController(KitListViewController("Folder 1", rowTitle: "Note", tint: .systemYellow), for: .secondary)
      (split.viewController(for: .primary)?.navigationController)?.navigationBar.prefersLargeTitles = true
      return split
    }
  }

  static func page(_ index: Int) -> UIViewController {
    let colors: [UIColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPurple]
    let page = UIViewController()
    page.view.backgroundColor = .systemBackground
    let card = UIView()
    card.backgroundColor = colors[index % colors.count]
    card.layer.cornerRadius = 24
    card.translatesAutoresizingMaskIntoConstraints = false
    let number = UIKitKit.label("Page \(index + 1)", size: 40, weight: .bold, color: .white, align: .center)
    number.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(number)
    page.view.addSubview(card)
    NSLayoutConstraint.activate([
      card.leadingAnchor.constraint(equalTo: page.view.leadingAnchor, constant: 40),
      card.trailingAnchor.constraint(equalTo: page.view.trailingAnchor, constant: -40),
      card.topAnchor.constraint(equalTo: page.view.safeAreaLayoutGuide.topAnchor, constant: 40),
      card.bottomAnchor.constraint(equalTo: page.view.safeAreaLayoutGuide.bottomAnchor, constant: -60),
      number.centerXAnchor.constraint(equalTo: card.centerXAnchor),
      number.centerYAnchor.constraint(equalTo: card.centerYAnchor),
    ])
    page.view.tag = index
    return page
  }

  static func pageStates(_ id: String) -> [CoverageState] {
    func show(_ index: Int) -> CoverageState {
      CoverageState(index == 0 ? "page-1" : "page-\(index + 1)", hold: index == 0 ? nil : 4) { controller in
        guard let pages = controller as? KitPageViewController else { return }
        if index > 0 { pages.setViewControllers([pages.pages[index]], direction: .forward, animated: true) }
        UIKitKit.after(0.6) { if let card = pages.viewControllers?.first?.view.subviews.first { Coverage.mark(card, id) } }
      }
    }
    return [show(0), show(1), show(2)]
  }

  static var pageScrollScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.page-view-scroll", components: ["UIPageViewController"], states: pageStates("UIPageViewController#scroll")) {
      KitPageViewController(style: .scroll)
    }
  }

  static var pageCurlScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.page-view-curl", components: ["UIPageViewController"], states: pageStates("UIPageViewController#pageCurl")) {
      KitPageViewController(style: .pageCurl)
    }
  }

  static var searchControllerScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.search-controller", components: ["UISearchController"], states: [
      CoverageState("inactive") { controller in
        guard let nav = controller as? UINavigationController, let search = nav.topViewController?.navigationItem.searchController else { return }
        UIKitKit.after(0.5) { search.searchBar.coverage("UISearchController#search-bar") }
      },
      CoverageState("active-keyboard", hold: 4.5) { controller in
        guard let nav = controller as? UINavigationController, let search = nav.topViewController?.navigationItem.searchController else { return }
        search.isActive = true
        UIKitKit.after(0.4) { search.searchBar.becomeFirstResponder() }
      },
      CoverageState("typed-results", hold: 4.5) { controller in
        guard let nav = controller as? UINavigationController, let search = nav.topViewController?.navigationItem.searchController else { return }
        search.searchBar.text = "Apple"
        if let results = search.searchResultsController as? KitListViewController {
          results.view.isHidden = false
          UIKitKit.after(0.4) { if let row = results.firstRow { Coverage.mark(row, "UISearchController#results") } }
        }
      },
      CoverageState("scope-bar", hold: 4.5) { controller in
        guard let nav = controller as? UINavigationController, let search = nav.topViewController?.navigationItem.searchController else { return }
        search.searchBar.scopeButtonTitles = ["All", "Fruit", "Companies"]
        search.searchBar.selectedScopeButtonIndex = 2
        search.scopeBarActivation = .onSearchActivation
        search.searchBar.showsScopeBar = true
      },
      CoverageState("dismissed") { controller in
        guard let nav = controller as? UINavigationController, let search = nav.topViewController?.navigationItem.searchController else { return }
        search.searchBar.resignFirstResponder()
        search.isActive = false
      },
    ]) {
      let root = KitListViewController("Search")
      let results = KitListViewController("Results", rows: 6, rowTitle: "Apple result", tint: .systemGreen)
      let search = UISearchController(searchResultsController: results)
      search.searchBar.placeholder = "Search fruit"
      search.showsSearchResultsController = true
      root.navigationItem.searchController = search
      root.navigationItem.hidesSearchBarWhenScrolling = false
      root.navigationItem.preferredSearchBarPlacement = .stacked
      let nav = KitKeyboardNavigationController(rootViewController: root)
      nav.navigationBar.prefersLargeTitles = true
      return nav
    }
  }

  static var searchContainerScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.search-container", components: ["UISearchContainerViewController"], states: [
      CoverageState("initial") { controller in
        UIKitKit.after(0.8) {
          let container = (controller as? UINavigationController)?.topViewController as? UISearchContainerViewController
          container?.searchController.searchBar.coverage("UISearchContainerViewController#search-bar")
        }
      },
    ]) {
      let results = KitListViewController("Results", rows: 8, rowTitle: "Result")
      let search = UISearchController(searchResultsController: results)
      search.searchBar.placeholder = "Search in container"
      search.searchBar.text = "Res"
      let container = UISearchContainerViewController(searchController: search)
      let nav = UINavigationController(rootViewController: container)
      container.title = "Search container"
      return nav
    }
  }

  static var arrangementScreen: CoverageScreen {
    CoverageScreen(id: "uikit.navigation.arrangement", components: ["UIArrangementViewController"], states: [
      CoverageState("split") { controller in
        guard #available(iOS 27.1, *), let arrangement = controller.descendant(UIArrangementViewController.self) else { return }
        arrangement.updateArrangement(UISplitArrangement().axes(.vertical))
        markArrangement(arrangement)
      },
      CoverageState("overlay", hold: 4) { controller in
        guard #available(iOS 27.1, *), let arrangement = controller.descendant(UIArrangementViewController.self) else { return }
        arrangement.updateArrangement(UIOverlayArrangement(), animated: true)
        markArrangement(arrangement)
      },
    ]) {
      guard #available(iOS 27.1, *) else { return KitListViewController("UIArrangementViewController needs iOS 27.1", rows: 0) }
      let arrangement = UIArrangementViewController()
      arrangement.setViewController(KitListViewController("Primary", rowTitle: "Primary", tint: .systemBlue), for: .primary)
      arrangement.setViewController(KitListViewController("Secondary", rowTitle: "Secondary", tint: .systemOrange), for: .secondary)
      return arrangement
    }
  }

  @available(iOS 27.1, *)
  static func markArrangement(_ arrangement: UIArrangementViewController) {
    UIKitKit.after(0.8) {
      for (placement, id) in [(UIArrangementViewController.ViewPlacement.primary, "UIArrangementViewController#primary"), (.secondary, "UIArrangementViewController#secondary")] {
        if let list = arrangement.viewController(for: placement) as? KitListViewController, let row = list.firstRow { Coverage.mark(row, id) }
      }
    }
  }
}

/// A page view controller over four colored pages.
final class KitPageViewController: UIPageViewController, UIPageViewControllerDataSource {
  let pages = (0 ..< 4).map { UIKitNavigationFamily.page($0) }

  init(style: UIPageViewController.TransitionStyle) {
    super.init(transitionStyle: style, navigationOrientation: .horizontal, options: style == .pageCurl ? [.spineLocation: UIPageViewController.SpineLocation.min.rawValue] : nil)
    dataSource = self
    setViewControllers([pages[0]], direction: .forward, animated: false)
  }

  required init?(coder: NSCoder) { fatalError() }

  func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
    let index = viewController.view.tag
    return index > 0 ? pages[index - 1] : nil
  }

  func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
    let index = viewController.view.tag
    return index + 1 < pages.count ? pages[index + 1] : nil
  }

  func presentationCount(for pageViewController: UIPageViewController) -> Int { transitionStyle == .scroll ? pages.count : 0 }

  func presentationIndex(for pageViewController: UIPageViewController) -> Int { viewControllers?.first?.view.tag ?? 0 }
}

/// A navigation controller that marks the software keyboard as `UISearchController#keyboard` while it shows.
final class KitKeyboardNavigationController: UINavigationController {
  private var observers: [NSObjectProtocol] = []

  override func viewDidLoad() {
    super.viewDidLoad()
    observers.append(NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidChangeFrameNotification, object: nil, queue: .main) { note in
      let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
      MainActor.assumeIsolated {
        let screen = UIScreen.main.bounds
        Coverage.mark(rect: frame.flatMap { $0.intersects(screen) && $0.height > 0 ? $0.intersection(screen) : nil }, "UISearchController#keyboard")
      }
    })
  }

  deinit { observers.forEach(NotificationCenter.default.removeObserver) }
}
