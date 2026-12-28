/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import UIKit

  /// Finds the widget under a tap and the screen that owns it.
  @MainActor
  enum WidgetResolver {
    private static var hostingViewClasses: [ObjectIdentifier: Bool] = [:]
    private static var typeNames: [ObjectIdentifier: String] = [:]
    private static var screenNames: [ObjectIdentifier: String] = [:]

    static func resolve(view: UIView?, window: UIWindow, windowPoint: CGPoint) -> (widget: Widget?, screenId: String?) {
      guard let view else {
        return (WidgetMarkerView.widget(in: window, at: windowPoint), nil)
      }
      let screenId = owningViewController(of: view).map(screenName)
      if hostingView(containing: view) != nil, let marked = WidgetMarkerView.widget(in: window, at: windowPoint) {
        return (marked, screenId)
      }
      if let target = interactiveAncestor(of: view) {
        let id = accessibilityIdentifier(from: view, to: target) ?? structuralId(of: target, screenId: screenId)
        return (Widget(id: id, name: visibleName(of: target)), screenId)
      }
      if let id = view.accessibilityIdentifier, !id.isEmpty {
        return (Widget(id: id, name: visibleName(of: view)), screenId)
      }
      return (nil, screenId)
    }

    /// The nearest view, starting at `view`, that handles taps itself.
    static func interactiveAncestor(of view: UIView) -> UIView? {
      var current: UIView? = view
      while let candidate = current, !(candidate is UIWindow) {
        if candidate is UIControl || candidate is UITableViewCell || candidate is UICollectionViewCell
          || candidate.gestureRecognizers?.contains(where: { $0 is UITapGestureRecognizer && $0.isEnabled }) == true {
          return candidate
        }
        current = candidate.superview
      }
      return nil
    }

    /// Searches at most this many views below a widget for the label that names it.
    static let nameSearchBudget = 24

    /// The widget's accessibility label, else its button title, else the text of the first label
    /// inside it. UIKit fills in default accessibility labels only while an assistive technology runs.
    static func visibleName(of target: UIView) -> String? {
      if let label = target.accessibilityLabel, !label.isEmpty {
        return label
      }
      if let button = target as? UIButton, let title = button.currentTitle ?? button.configuration?.title, !title.isEmpty {
        return title
      }
      var queue: [UIView] = [target]
      var visited = 0
      while !queue.isEmpty, visited < nameSearchBudget {
        let view = queue.removeFirst()
        visited += 1
        if let label = view as? UILabel, let text = label.text, !text.isEmpty {
          return text
        }
        queue.append(contentsOf: view.subviews)
      }
      return nil
    }

    private static func accessibilityIdentifier(from view: UIView, to target: UIView) -> String? {
      var current: UIView? = view
      while let candidate = current {
        if let id = candidate.accessibilityIdentifier, !id.isEmpty {
          return id
        }
        if candidate === target {
          return nil
        }
        current = candidate.superview
      }
      return nil
    }

    /// A path of type names and sibling positions from the screen's root view down to `target`,
    /// with index paths for table and collection cells, for widgets without an accessibility identifier.
    static func structuralId(of target: UIView, screenId: String?) -> String {
      var components: [String] = []
      var current: UIView? = target
      while let view = current, !(view is UIWindow) {
        if let cell = view as? UITableViewCell, let table = enclosing(UITableView.self, of: cell),
           let indexPath = table.indexPath(for: cell) {
          components.append("\(typeName(of: cell))[\(indexPath.section).\(indexPath.row)]")
          current = table
          continue
        }
        if let cell = view as? UICollectionViewCell, let collection = enclosing(UICollectionView.self, of: cell),
           let indexPath = collection.indexPath(for: cell) {
          components.append("\(typeName(of: cell))[\(indexPath.section).\(indexPath.item)]")
          current = collection
          continue
        }
        components.append("\(typeName(of: view))[\(siblingPosition(of: view))]")
        if view.next is UIViewController {
          break
        }
        current = view.superview
      }
      if let screenId {
        components.append(screenId)
      }
      return components.reversed().joined(separator: "/")
    }

    private static func siblingPosition(of view: UIView) -> Int {
      guard let siblings = view.superview?.subviews else { return 0 }
      let viewType = type(of: view)
      var position = 0
      for sibling in siblings {
        if sibling === view {
          return position
        }
        if type(of: sibling) == viewType {
          position += 1
        }
      }
      return position
    }

    private static func enclosing<T: UIView>(_: T.Type, of view: UIView) -> T? {
      var current = view.superview
      while let candidate = current {
        if let match = candidate as? T {
          return match
        }
        current = candidate.superview
      }
      return nil
    }

    static func owningViewController(of view: UIView) -> UIViewController? {
      var responder: UIResponder? = view
      while let current = responder {
        if let controller = current as? UIViewController {
          return controller
        }
        responder = current.next
      }
      return nil
    }

    private static func hostingView(containing view: UIView) -> UIView? {
      var current: UIView? = view
      while let candidate = current, !(candidate is UIWindow) {
        let key = ObjectIdentifier(type(of: candidate))
        let isHost = hostingViewClasses[key] ?? {
          let isHost = NSStringFromClass(type(of: candidate)).contains("HostingView")
          hostingViewClasses[key] = isHost
          return isHost
        }()
        if isHost {
          return candidate
        }
        current = candidate.superview
      }
      return nil
    }

    static func typeName(of object: AnyObject) -> String {
      typeName(type(of: object))
    }

    /// The view controller's type name, or for a `UIHostingController` the type of its SwiftUI root
    /// view, without the modifiers wrapped around it.
    static func screenName(_ controller: UIViewController) -> String {
      let key = ObjectIdentifier(type(of: controller))
      if let name = screenNames[key] {
        return name
      }
      var name = cleaned(_typeName(type(of: controller), qualified: true))
      let full = _typeName(type(of: controller), qualified: true)
      let hostPrefix = "SwiftUI.UIHostingController<"
      if full.hasPrefix(hostPrefix), full.hasSuffix(">") {
        var content = String(full.dropFirst(hostPrefix.count).dropLast())
        let modifiedPrefix = "SwiftUI.ModifiedContent<"
        while content.hasPrefix(modifiedPrefix), let first = firstGenericArgument(of: String(content.dropFirst(modifiedPrefix.count))) {
          content = first
        }
        name = cleaned(content)
      }
      screenNames[key] = name
      return name
    }

    private static func firstGenericArgument(of arguments: String) -> String? {
      var depth = 0
      for (offset, character) in arguments.enumerated() {
        switch character {
        case "<": depth += 1
        case ">": depth -= 1
        case "," where depth == 0:
          return String(arguments.prefix(offset)).trimmingCharacters(in: .whitespaces)
        default: break
        }
      }
      return nil
    }

    private static func typeName(_ type: Any.Type) -> String {
      let key = ObjectIdentifier(type)
      if let name = typeNames[key] {
        return name
      }
      let name = cleaned(_typeName(type, qualified: true))
      typeNames[key] = name
      return name
    }

    /// The module-qualified type name without generic arguments, private-context markers or the
    /// `__C.` prefix of Objective-C classes, so it stays the same across builds.
    private static func cleaned(_ reflected: String) -> String {
      var name = reflected
      if let generic = name.firstIndex(of: "<") {
        name = String(name[..<generic])
      }
      if name.hasPrefix("__C.") {
        name.removeFirst(4)
      }
      while let start = name.range(of: "(unknown context at "), let end = name[start.upperBound...].range(of: ").") {
        name.removeSubrange(start.lowerBound ..< end.upperBound)
      }
      return name
    }
  }
#endif
