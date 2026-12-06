/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SessionReplay
import SwiftUI
import UIKit
import WebKit

/// Screens that exercise what session replay can and cannot see: images, a web view, animation,
/// a sheet, the keyboard, SwiftUI drawing, and login forms that exercise masking. Each is
/// reachable in one tap from the lab's list.
final class ReplayLabViewController: UITableViewController {
  private enum Row: String, CaseIterable {
    case images = "Images"
    case webView = "Web View"
    case animation = "Animation"
    case sheet = "Sheet"
    case keyboard = "Keyboard"
    case swiftUI = "SwiftUI Shapes"
    case loginUIKit = "Login (UIKit)"
    case loginSwiftUI = "Login (SwiftUI)"
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "Replay Lab"
    tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
  }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { Row.allCases.count }

  override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
    var content = cell.defaultContentConfiguration()
    content.text = Row.allCases[indexPath.row].rawValue
    cell.contentConfiguration = content
    cell.accessoryType = .disclosureIndicator
    return cell
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    let row = Row.allCases[indexPath.row]
    switch row {
    case .images: show(ImageGridViewController(), sender: self)
    case .webView: show(WebViewController(), sender: self)
    case .animation: show(AnimationViewController(), sender: self)
    case .keyboard: show(KeyboardViewController(), sender: self)
    case .swiftUI:
      let host = UIHostingController(rootView: SwiftUIShapesView())
      host.title = row.rawValue
      show(host, sender: self)
    case .loginUIKit: show(LoginViewController(), sender: self)
    case .loginSwiftUI:
      let host = UIHostingController(rootView: SwiftUILoginView())
      host.title = row.rawValue
      show(host, sender: self)
    case .sheet:
      let sheet = UIHostingController(rootView: LabSheetView())
      sheet.modalPresentationStyle = .pageSheet
      sheet.sheetPresentationController?.detents = [.medium(), .large()]
      present(sheet, animated: true)
    }
  }
}

private final class ImageGridViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    title = "Images"
    view.backgroundColor = .systemBackground
    let grid = UIStackView()
    grid.axis = .vertical
    grid.spacing = 12
    grid.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(grid)
    NSLayoutConstraint.activate([
      grid.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
      grid.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      grid.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
    ])
    let palette: [UIColor] = [.systemBlue, .systemOrange, .systemTeal, .systemRed, .systemPurple, .systemYellow]
    for rowIndex in 0 ..< 3 {
      let row = UIStackView()
      row.axis = .horizontal
      row.spacing = 12
      row.distribution = .fillEqually
      for column in 0 ..< 2 {
        let index = rowIndex * 2 + column
        let imageView = UIImageView(image: Self.gradient(palette[index], palette[(index + 2) % palette.count], seed: index))
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = 12
        imageView.heightAnchor.constraint(equalToConstant: 150).isActive = true
        row.addArrangedSubview(imageView)
      }
      grid.addArrangedSubview(row)
    }
    let caption = UILabel()
    caption.text = "Six generated images"
    caption.font = .preferredFont(forTextStyle: .headline)
    grid.addArrangedSubview(caption)
  }

  /// A diagonal gradient with a circle, distinct per seed, drawn in code so the demo ships no assets.
  static func gradient(_ from: UIColor, _ to: UIColor, seed: Int) -> UIImage {
    let size = CGSize(width: 300, height: 300)
    return UIGraphicsImageRenderer(size: size).image { context in
      let colors = [from.cgColor, to.cgColor] as CFArray
      let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
      context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
      UIColor.white.withAlphaComponent(0.8).setFill()
      let radius = CGFloat(40 + seed * 12)
      context.cgContext.fillEllipse(in: CGRect(x: 150 - radius, y: 150 - radius, width: radius * 2, height: radius * 2))
    }
  }
}

private final class WebViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    title = "Web View"
    view.backgroundColor = .systemBackground
    let webView = WKWebView(frame: view.bounds)
    webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(webView)
    webView.loadHTMLString("""
    <html><head><meta name="viewport" content="width=device-width"></head>
    <body style="font-family:-apple-system;padding:24px"><h1>Inside a web view</h1>
    <p>This text renders in another process, so replay shows a placeholder here.</p></body></html>
    """, baseURL: nil)
  }
}

private final class AnimationViewController: UIViewController {
  private let square = UIView(frame: CGRect(x: 24, y: 200, width: 80, height: 80))

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "Animation"
    view.backgroundColor = .systemBackground
    square.backgroundColor = .systemOrange
    square.layer.cornerRadius = 16
    view.addSubview(square)
    let spinner = UIActivityIndicatorView(style: .large)
    spinner.center = CGPoint(x: view.bounds.midX, y: 420)
    spinner.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin]
    spinner.startAnimating()
    view.addSubview(spinner)
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    UIView.animate(withDuration: 1.5, delay: 0, options: [.autoreverse, .repeat, .curveEaseInOut]) {
      self.square.frame.origin.x = self.view.bounds.width - 104
    }
  }
}

private final class KeyboardViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    title = "Keyboard"
    view.backgroundColor = .systemBackground
    let name = UITextField(frame: CGRect(x: 24, y: 160, width: view.bounds.width - 48, height: 44))
    name.borderStyle = .roundedRect
    name.placeholder = "Your name"
    name.autoresizingMask = [.flexibleWidth]
    let password = UITextField(frame: CGRect(x: 24, y: 216, width: view.bounds.width - 48, height: 44))
    password.borderStyle = .roundedRect
    password.placeholder = "Password"
    password.isSecureTextEntry = true
    password.autoresizingMask = [.flexibleWidth]
    view.addSubview(name)
    view.addSubview(password)
  }
}

private struct SwiftUIShapesView: View {
  var body: some View {
    VStack(spacing: 20) {
      Text("Drawn by SwiftUI")
        .font(.title2.bold())
      HStack(spacing: 16) {
        Circle().fill(Color.blue).frame(width: 80, height: 80)
        RoundedRectangle(cornerRadius: 16).fill(Color.orange).frame(width: 80, height: 80)
        Capsule().fill(Color.teal).frame(width: 80, height: 40)
      }
      Text("Shapes, text and a button")
        .foregroundColor(.secondary)
      Button("Tap me") {}
        .buttonStyle(.borderedProminent)
      Spacer()
    }
    .padding(.top, 40)
  }
}

private struct LabSheetView: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("A sheet").font(.title.bold())
      Text("Presented over the lab at a medium detent. Swipe down to close.")
      Spacer()
    }
    .padding(24)
  }
}

/// A UIKit login form with every kind of field masking treats differently, prefilled with values
/// the eval's privacy check expects never to find in replay.
private final class LoginViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    title = "Login (UIKit)"
    view.backgroundColor = .systemBackground
    addField(y: 160, text: "ada@example.com", placeholder: "Email") { $0.textContentType = .username }
    addField(y: 216, text: "hunter2-uikit", placeholder: "Password") { $0.isSecureTextEntry = true }
    addField(y: 272, text: "visible-pass-1", placeholder: "Password, shown") { $0.textContentType = .password }
    addField(y: 328, text: "424242", placeholder: "One-time code") { $0.textContentType = .oneTimeCode }
    addField(y: 384, text: "4111111111111111", placeholder: "Card number") { $0.textContentType = .creditCardNumber }

    let balance = UIView(frame: CGRect(x: 24, y: 448, width: view.bounds.width - 48, height: 32))
    balance.autoresizingMask = [.flexibleWidth]
    balance.sessionReplayPrivacy = .mask
    let balanceLabel = UILabel(frame: balance.bounds)
    balanceLabel.text = "Balance $1,024"
    balance.addSubview(balanceLabel)
    view.addSubview(balance)

    let account = UIView(frame: CGRect(x: 24, y: 488, width: view.bounds.width - 48, height: 32))
    account.autoresizingMask = [.flexibleWidth]
    account.sessionReplayPrivacy = .hide
    let accountLabel = UILabel(frame: account.bounds)
    accountLabel.text = "Account 5555"
    account.addSubview(accountLabel)
    view.addSubview(account)
  }

  private func addField(y: CGFloat, text: String, placeholder: String, configure: (UITextField) -> Void) {
    let field = UITextField(frame: CGRect(x: 24, y: y, width: view.bounds.width - 48, height: 44))
    field.borderStyle = .roundedRect
    field.autoresizingMask = [.flexibleWidth]
    field.placeholder = placeholder
    field.text = text
    configure(field)
    view.addSubview(field)
  }
}

/// The SwiftUI counterpart: `TextField`, `SecureField`, a one-time-code field and the
/// `sessionReplayPrivacy(_:)` modifier.
private struct SwiftUILoginView: View {
  @State private var email = "grace@example.com"
  @State private var password = "hunter2-swiftui"
  @State private var code = "535353"

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      TextField("Email", text: $email)
        .textContentType(.username)
      SecureField("Password", text: $password)
      TextField("One-time code", text: $code)
        .textContentType(.oneTimeCode)
      Text("Balance $2,048").sessionReplayPrivacy(.mask)
      Text("Account 9876").sessionReplayPrivacy(.hide)
      Spacer()
    }
    .textFieldStyle(.roundedBorder)
    .padding(24)
  }
}
