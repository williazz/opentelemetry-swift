// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/widgets.dart';

/// How replay treats a subtree, as `UIView.sessionReplayPrivacy` does for UIKit views.
enum ReplayPrivacyOverride {
  /// Masks all text and draws images as placeholders.
  mask,

  /// Sends text as shown and images as the native configuration allows.
  unmask,

  /// Draws the subtree as one empty placeholder and captures nothing inside it.
  hide,
}

/// Overrides replay privacy for [child] and everything inside it. The nearest override wins.
class ReplayPrivacy extends StatelessWidget {
  const ReplayPrivacy({super.key, required this.mode, required this.child});

  final ReplayPrivacyOverride mode;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
