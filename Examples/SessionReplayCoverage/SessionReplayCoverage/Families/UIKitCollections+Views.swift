/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import UIKit

/// A table controller driven by a static model, marking the rows and headers that carry ids.
final class KitTableController: UITableViewController {
  struct Row {
    var id: String?
    var style: UITableViewCell.CellStyle = .default
    var make: (UITableViewCell) -> Void
  }

  struct Section {
    var header: String?
    var footer: String?
    var headerId: String?
    var footerId: String?
    var rows: [Row]
  }

  /// The swipe row's centre in screen points on the plain table, where the scenario swipes.
  static let swipeRowCenterY = 421

  private let sections: [Section]
  private let indexTitles: [String]?
  private let tableId: String
  private let controllerId: String?

  init(style: UITableView.Style, sections: [Section], indexTitles: [String]? = nil, tableId: String, controllerId: String? = nil) {
    self.sections = sections
    self.indexTitles = indexTitles
    self.tableId = tableId
    self.controllerId = controllerId
    super.init(style: style)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    tableView.coverage(tableId)
    if let controllerId { tableView.coverage(controllerId) }
    tableView.sectionIndexColor = .systemOrange
  }

  override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].rows.count }

  override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let row = sections[indexPath.section].rows[indexPath.row]
    let reuse = "style-\(row.style.rawValue)-\(row.id ?? "plain")"
    let cell = tableView.dequeueReusableCell(withIdentifier: reuse) ?? UITableViewCell(style: row.style, reuseIdentifier: reuse)
    row.make(cell)
    KitA.markCell(cell, row.id)
    return cell
  }

  override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
    headerFooter(sections[section].header, id: sections[section].headerId)
  }

  override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
    headerFooter(sections[section].footer, id: sections[section].footerId)
  }

  private func headerFooter(_ text: String?, id: String?) -> UIView? {
    guard let text else { return nil }
    let view = UITableViewHeaderFooterView(reuseIdentifier: nil)
    var content = view.defaultContentConfiguration()
    content.text = text
    view.contentConfiguration = content
    if let id { view.coverage(id) }
    return view
  }

  override func sectionIndexTitles(for tableView: UITableView) -> [String]? {
    if indexTitles != nil { tableView.subviews.first { NSStringFromClass(type(of: $0)).contains("Index") }?.coverage("UITableView#index-titles") }
    return indexTitles
  }

  override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
    let delete = UIContextualAction(style: .destructive, title: "Delete") { _, _, done in done(false) }
    delete.image = KitA.symbol("trash")
    let flag = UIContextualAction(style: .normal, title: "Flag") { _, _, done in done(false) }
    flag.backgroundColor = .systemOrange
    return UISwipeActionsConfiguration(actions: [delete, flag])
  }

  override func tableView(_ tableView: UITableView, leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
    let pin = UIContextualAction(style: .normal, title: "Pin") { _, _, done in done(false) }
    pin.backgroundColor = .systemBlue
    return UISwipeActionsConfiguration(actions: [pin])
  }
}

/// A section header for collection views.
final class KitHeaderView: UICollectionReusableView {
  let label = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    label.font = .systemFont(ofSize: 20, weight: .bold)
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                                 label.centerYAnchor.constraint(equalTo: centerYAnchor)])
  }

  required init?(coder: NSCoder) { fatalError() }
}

/// A grid of coloured tiles in a compositional layout with a diffable data source.
final class KitGridController: UICollectionViewController {
  private var dataSource: UICollectionViewDiffableDataSource<Int, Int>!
  static let palette: [UIColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemTeal, .systemBlue, .systemIndigo, .systemPurple, .systemPink]

  init() {
    let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / 3), heightDimension: .fractionalHeight(1)))
    item.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
    let group = NSCollectionLayoutGroup.horizontal(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalWidth(1 / 3)),
                                                   repeatingSubitem: item, count: 3)
    let section = NSCollectionLayoutSection(group: group)
    section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 16, trailing: 20)
    let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(40)),
                                                             elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
    section.boundarySupplementaryItems = [header]
    super.init(collectionViewLayout: UICollectionViewCompositionalLayout(section: section))
  }

  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    collectionView.coverage("UICollectionView#grid")
    collectionView.coverage("UICollectionViewController#grid")
    collectionView.coverage("UICollectionViewCompositionalLayout#grid")
    collectionView.coverage("UICollectionViewDiffableDataSource#grid")
    let cells = UICollectionView.CellRegistration<UICollectionViewCell, Int> { cell, indexPath, item in
      var background = UIBackgroundConfiguration.clear()
      background.backgroundColor = KitGridController.palette[item % KitGridController.palette.count]
      background.cornerRadius = 12
      cell.backgroundConfiguration = background
      cell.configurationUpdateHandler = { cell, state in
        var updated = background
        if state.isSelected { updated.strokeColor = .label; updated.strokeWidth = 4 }
        cell.backgroundConfiguration = updated
      }
      var content = UIListContentConfiguration.cell()
      content.text = "\(item + 1)"
      content.textProperties.color = .white
      content.textProperties.font = .boldSystemFont(ofSize: 22)
      content.textProperties.alignment = .center
      cell.contentConfiguration = content
      let id: String? = switch item { case 0: "UICollectionViewCell#grid"; case 1: "UICollectionViewCell#grid-selectable"; default: nil }
      KitA.markCell(cell, id)
    }
    let headers = UICollectionView.SupplementaryRegistration<KitHeaderView>(elementKind: UICollectionView.elementKindSectionHeader) { header, _, indexPath in
      header.label.text = ["Recent", "Favourites", "Shared", "Archive"][indexPath.section % 4]
      KitA.markCell(header, indexPath.section == 0 ? "UICollectionReusableView#header" : nil)
    }
    dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
      collectionView.dequeueConfiguredReusableCell(using: cells, for: indexPath, item: item)
    }
    dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
      collectionView.dequeueConfiguredReusableSupplementary(using: headers, for: indexPath)
    }
    var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
    for section in 0..<4 {
      snapshot.appendSections([section])
      snapshot.appendItems(Array(section * 9..<section * 9 + 9))
    }
    dataSource.apply(snapshot, animatingDifferences: false)
  }
}

/// Sections that scroll sideways with each orthogonal scrolling behaviour.
final class KitOrthogonalController: UICollectionViewController {
  private var dataSource: UICollectionViewDiffableDataSource<Int, Int>!
  static let behaviors: [(String, UICollectionLayoutSectionOrthogonalScrollingBehavior, CGFloat, CGFloat)] = [
    ("continuous", .continuous, 0.8, 160),
    ("paging", .paging, 0.9, 120),
    ("groupPagingCentered", .groupPagingCentered, 0.7, 120),
    ("continuousGroupLeadingBoundary", .continuousGroupLeadingBoundary, 0.3, 60),
  ]

  init() {
    let layout = UICollectionViewCompositionalLayout { index, _ in
      let (_, behavior, width, height) = KitOrthogonalController.behaviors[index % 4]
      let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
      let group = NSCollectionLayoutGroup.horizontal(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(width), heightDimension: .absolute(height)),
                                                     subitems: [item])
      let section = NSCollectionLayoutSection(group: group)
      section.orthogonalScrollingBehavior = behavior
      section.interGroupSpacing = 10
      section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 24, bottom: 20, trailing: 24)
      let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(34)),
                                                               elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
      section.boundarySupplementaryItems = [header]
      return section
    }
    super.init(collectionViewLayout: layout)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    collectionView.coverage("UICollectionViewCompositionalLayout#orthogonal")
    let cells = UICollectionView.CellRegistration<UICollectionViewCell, Int> { cell, indexPath, item in
      var background = UIBackgroundConfiguration.clear()
      background.backgroundColor = KitGridController.palette[(item + indexPath.section * 2) % KitGridController.palette.count].withAlphaComponent(0.85)
      background.cornerRadius = 14
      cell.backgroundConfiguration = background
      var content = UIListContentConfiguration.subtitleCell()
      content.text = "Card \(indexPath.item + 1)"
      content.secondaryText = KitOrthogonalController.behaviors[indexPath.section % 4].0
      content.textProperties.color = .white
      content.secondaryTextProperties.color = .white
      cell.contentConfiguration = content
      let name = KitOrthogonalController.behaviors[indexPath.section % 4].0
      KitA.markCell(cell, indexPath.item == 0 ? "UICollectionLayoutSectionOrthogonalScrollingBehavior#\(name)" : nil)
    }
    let headers = UICollectionView.SupplementaryRegistration<KitHeaderView>(elementKind: UICollectionView.elementKindSectionHeader) { header, _, indexPath in
      header.label.text = KitOrthogonalController.behaviors[indexPath.section % 4].0
      header.label.font = .systemFont(ofSize: 15, weight: .semibold)
    }
    dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
      collectionView.dequeueConfiguredReusableCell(using: cells, for: indexPath, item: item)
    }
    dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
      collectionView.dequeueConfiguredReusableSupplementary(using: headers, for: indexPath)
    }
    var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
    for section in 0..<4 {
      snapshot.appendSections([section])
      snapshot.appendItems(Array(section * 10..<section * 10 + 8))
    }
    dataSource.apply(snapshot, animatingDifferences: false)
  }
}

/// An inset grouped list showing cell accessories and an expandable outline.
final class KitListController: UICollectionViewController {
  struct Item: Hashable {
    let title: String
    var kind = ""
  }

  private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
  private let outlineRoot = Item(title: "Folders", kind: "outline")

  init() {
    var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
    configuration.headerMode = .supplementary
    configuration.trailingSwipeActionsConfigurationProvider = { _ in
      UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: "Delete") { _, _, done in done(false) }])
    }
    super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
  }

  required init?(coder: NSCoder) { fatalError() }

  private static func badge(_ text: String) -> UIView {
    let label = UILabel()
    label.text = " \(text) "
    label.font = .systemFont(ofSize: 13, weight: .bold)
    label.textColor = .white
    label.backgroundColor = .systemRed
    label.layer.cornerRadius = 10
    label.clipsToBounds = true
    label.textAlignment = .center
    label.frame = CGRect(x: 0, y: 0, width: 30, height: 20)
    return label
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    collectionView.coverage("UICollectionLayoutListConfiguration#insetGrouped")
    let cells = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, item in
      var content: UIListContentConfiguration
      var id: String?
      switch item.kind {
      case "subtitle":
        content = .subtitleCell(); content.secondaryText = "Subtitle cell"; id = "UIListContentConfiguration#list-subtitleCell"
      case "value":
        content = .valueCell(); content.secondaryText = "Value"; id = "UIListContentConfiguration#list-valueCell"
      default:
        content = cell.defaultContentConfiguration()
      }
      content.text = item.title
      if item.kind == "disclosure" || item.kind == "outline" || item.kind == "child" { content.image = KitA.symbol(item.kind == "child" ? "doc" : "folder") }
      cell.contentConfiguration = content
      switch item.kind {
      case "disclosure": cell.accessories = [.disclosureIndicator()]; id = "UICollectionViewListCell#disclosure"
      case "checkmark": cell.accessories = [.checkmark()]; id = "UICellAccessory#checkmark"
      case "label": cell.accessories = [.label(text: "12"), .disclosureIndicator()]; id = "UICellAccessory#label"
      case "badge":
        cell.accessories = [.customView(configuration: .init(customView: KitListController.badge("3"), placement: .trailing()))]
        id = "UICellAccessory#custom-badge"
      case "detail": cell.accessories = [.detail()]; id = "UICellAccessory#detail"
      case "editing":
        cell.accessories = [.delete(displayed: .whenEditing), .reorder(displayed: .always), .multiselect(displayed: .whenEditing)]
        id = "UICellAccessory#delete-reorder"
      case "outline": cell.accessories = [.outlineDisclosure()]; id = "UICellAccessory#outlineDisclosure"
      case "child": cell.accessories = []; cell.indentationLevel = 1
      case "popup":
        cell.accessories = [.popUpMenu(UIMenu(children: [UIAction(title: "Daily") { _ in }, UIAction(title: "Weekly", state: .on) { _ in }]))]
        id = "UICellAccessory#popUpMenu"
      default: cell.accessories = []
      }
      KitA.markCell(cell, id)
    }
    let headers = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { header, _, indexPath in
      var content = UIListContentConfiguration.groupedHeader()
      content.text = ["Accessories", "Outline"][indexPath.section]
      header.contentConfiguration = content
    }
    dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
      collectionView.dequeueConfiguredReusableCell(using: cells, for: indexPath, item: item)
    }
    dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
      collectionView.dequeueConfiguredReusableSupplementary(using: headers, for: indexPath)
    }
    dataSource.reorderingHandlers.canReorderItem = { _ in true }
    var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
    snapshot.appendSections([0, 1])
    snapshot.appendItems([Item(title: "Disclosure", kind: "disclosure"), Item(title: "Subtitle", kind: "subtitle"), Item(title: "Version", kind: "value"),
                          Item(title: "Checkmark", kind: "checkmark"), Item(title: "Label accessory", kind: "label"), Item(title: "Badge", kind: "badge"),
                          Item(title: "Detail button", kind: "detail"), Item(title: "Repeat", kind: "popup"), Item(title: "Reorderable", kind: "editing")], toSection: 0)
    dataSource.apply(snapshot, animatingDifferences: false)
    setOutline(expanded: true)
  }

  func setOutline(expanded: Bool) {
    var outline = NSDiffableDataSourceSectionSnapshot<Item>()
    outline.append([outlineRoot])
    outline.append(["Work", "Personal", "Receipts"].map { Item(title: $0, kind: "child") }, to: outlineRoot)
    if expanded { outline.expand([outlineRoot]) } else { outline.collapse([outlineRoot]) }
    dataSource.apply(outline, to: 1, animatingDifferences: true)
  }
}

/// A self-contained list collection view, for side-by-side list appearances.
final class KitListView: UICollectionView {
  private var source: UICollectionViewDiffableDataSource<Int, String>!

  init(appearance: UICollectionLayoutListConfiguration.Appearance, header: String?, items: [String], symbols: Bool, subtitle: String? = nil,
       separators: Bool = true) {
    var configuration = UICollectionLayoutListConfiguration(appearance: appearance)
    configuration.headerMode = header == nil ? .none : .supplementary
    configuration.showsSeparators = separators
    super.init(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
    let cells = UICollectionView.CellRegistration<UICollectionViewListCell, String> { cell, indexPath, item in
      var content = subtitle == nil ? cell.defaultContentConfiguration() : .subtitleCell()
      content.text = item
      content.secondaryText = subtitle
      if symbols { content.image = KitA.symbol(["tray", "doc", "paperplane", "archivebox", "trash"][indexPath.item % 5]) }
      cell.contentConfiguration = content
      cell.accessories = symbols && indexPath.item == 0 ? [.label(text: "8")] : []
    }
    let headers = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { view, _, _ in
      var content = view.defaultContentConfiguration()
      content.text = header
      view.contentConfiguration = content
    }
    source = UICollectionViewDiffableDataSource(collectionView: self) { collectionView, indexPath, item in
      collectionView.dequeueConfiguredReusableCell(using: cells, for: indexPath, item: item)
    }
    source.supplementaryViewProvider = { collectionView, _, indexPath in
      collectionView.dequeueConfiguredReusableSupplementary(using: headers, for: indexPath)
    }
    var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
    snapshot.appendSections([0])
    snapshot.appendItems(items)
    source.apply(snapshot, animatingDifferences: false)
    if appearance == .sidebar || appearance == .sidebarPlain { selectItem(at: IndexPath(item: 1, section: 0), animated: false, scrollPosition: []) }
  }

  required init?(coder: NSCoder) { fatalError() }
}

/// A horizontally paging scroll view of coloured pages.
final class KitPagingScroll: UIScrollView {
  private var pages: [UIView] = []

  init() {
    super.init(frame: .zero)
    isPagingEnabled = true
    showsHorizontalScrollIndicator = true
    for index in 0..<4 {
      let page = UILabel()
      page.text = "Page \(index + 1)"
      page.textAlignment = .center
      page.font = .systemFont(ofSize: 30, weight: .bold)
      page.textColor = .white
      page.backgroundColor = KitGridController.palette[index * 2]
      addSubview(page)
      pages.append(page)
    }
  }

  required init?(coder: NSCoder) { fatalError() }

  override func layoutSubviews() {
    super.layoutSubviews()
    for (index, page) in pages.enumerated() {
      page.frame = CGRect(x: CGFloat(index) * bounds.width, y: 0, width: bounds.width, height: bounds.height)
    }
    contentSize = CGSize(width: bounds.width * CGFloat(pages.count), height: bounds.height)
  }

  func page(_ index: Int) { setContentOffset(CGPoint(x: bounds.width * CGFloat(index), y: 0), animated: true) }
}

/// A scroll view that zooms a photo through its delegate.
final class KitZoomScroll: UIScrollView, UIScrollViewDelegate {
  private let image = UIImageView(image: KitA.photo)

  init() {
    super.init(frame: .zero)
    delegate = self
    minimumZoomScale = 1
    maximumZoomScale = 4
    image.contentMode = .scaleAspectFill
    image.clipsToBounds = true
    addSubview(image)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func layoutSubviews() {
    super.layoutSubviews()
    if zoomScale == 1 {
      image.frame = CGRect(origin: .zero, size: bounds.size)
      contentSize = bounds.size
    }
  }

  func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
}
