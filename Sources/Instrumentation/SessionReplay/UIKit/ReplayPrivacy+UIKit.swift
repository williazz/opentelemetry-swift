/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import UIKit

  public extension UIView {
    /// How replay treats this view and everything inside it, or `nil` to inherit from the nearest
    /// enclosing view that sets one, and otherwise follow `SessionReplayConfig.privacy`.
    var sessionReplayPrivacy: ReplayPrivacyOverride? {
      get { (objc_getAssociatedObject(self, &replayPrivacyKey) as? String).flatMap(ReplayPrivacyOverride.init(rawValue:)) }
      set { objc_setAssociatedObject(self, &replayPrivacyKey, newValue?.rawValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    /// `sessionReplayPrivacy` by its raw value, `mask`, `unmask` or `hide`, or `nil` to inherit, for
    /// Objective-C and for React Native components that set it by key without linking this module.
    /// An unknown value clears the override.
    @objc var sessionReplayPrivacyValue: String? {
      get { sessionReplayPrivacy?.rawValue }
      set { sessionReplayPrivacy = newValue.flatMap(ReplayPrivacyOverride.init(rawValue:)) }
    }
  }

  private nonisolated(unsafe) var replayPrivacyKey: UInt8 = 0

  /// Text inputs whose content replay treats as secure: always masked, at a fixed length.
  enum ReplaySensitiveText {
    static let contentTypes: Set<UITextContentType> = {
      var types: Set<UITextContentType> = [.password, .newPassword, .oneTimeCode, .creditCardNumber]
      if #available(iOS 17.0, *) {
        types.formUnion([.creditCardSecurityCode, .creditCardExpiration, .creditCardExpirationMonth,
                         .creditCardExpirationYear, .creditCardName, .creditCardGivenName, .creditCardMiddleName,
                         .creditCardFamilyName, .creditCardType])
      }
      return types
    }()

    /// Whether `view` is a text field or text view with secure entry or a sensitive content type.
    @MainActor
    static func isSensitive(_ view: UIView) -> Bool {
      switch view {
      case let field as UITextField: return isSensitive(secure: field.isSecureTextEntry, contentType: field.textContentType)
      case let textView as UITextView: return isSensitive(secure: textView.isSecureTextEntry, contentType: textView.textContentType)
      default: return false
      }
    }

    static func isSensitive(secure: Bool, contentType: UITextContentType?) -> Bool {
      secure || contentType.map(contentTypes.contains) == true
    }
  }
#endif
