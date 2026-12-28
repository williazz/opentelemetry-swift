/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryAgent
import Yams

/// Lets `AgentConfiguration.load()` read `opentelemetry-configuration.yaml` and `.yml`. The agent
/// finds this class by its Objective-C name, so linking the product is enough.
@objc(OTelAgentYAMLDocumentDecoder)
final class YAMLDocumentDecoder: NSObject, AgentYAMLDocumentDecoder {
  static func decodeYAML(_ text: String) throws -> Any? {
    try Yams.load(yaml: text)
  }
}
