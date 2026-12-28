/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import SwiftUI
  import UIKit

  @available(iOS 16.0, *)
  public extension View {
    /// Overrides how replay treats this view and everything inside it, as
    /// `UIView.sessionReplayPrivacy` does for UIKit.
    ///
    /// SwiftUI views have no view of their own to mark, so the content moves into a hosting
    /// controller of its own, whose view carries the override.
    func sessionReplayPrivacy(_ privacy: ReplayPrivacyOverride) -> some View {
      ReplayPrivacyHost(privacy: privacy, content: self)
    }
  }

  @available(iOS 16.0, *)
  private struct ReplayPrivacyHost<Content: View>: UIViewControllerRepresentable {
    let privacy: ReplayPrivacyOverride
    let content: Content

    func makeUIViewController(context: Context) -> UIHostingController<EnvironmentForwarding<Content>> {
      let host = UIHostingController(rootView: EnvironmentForwarding(environment: context.environment, content: content))
      host.sizingOptions = .intrinsicContentSize
      host.view.backgroundColor = .clear
      host.view.clipsToBounds = false
      host.view.sessionReplayPrivacy = privacy
      return host
    }

    func updateUIViewController(_ host: UIHostingController<EnvironmentForwarding<Content>>, context: Context) {
      host.rootView = EnvironmentForwarding(environment: context.environment, content: content)
      host.view.sessionReplayPrivacy = privacy
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController host: UIHostingController<EnvironmentForwarding<Content>>,
                      context: Context) -> CGSize? {
      host.sizeThatFits(in: proposal.replacingUnspecifiedDimensions(by: CGSize(width: CGFloat.infinity, height: .infinity)))
    }
  }

  /// A nested hosting controller starts from a default environment before iOS 18, so the
  /// enclosing environment is passed down explicitly.
  @available(iOS 16.0, *)
  private struct EnvironmentForwarding<Content: View>: View {
    let environment: EnvironmentValues
    let content: Content

    var body: some View {
      content.environment(\.self, environment)
    }
  }
#endif
