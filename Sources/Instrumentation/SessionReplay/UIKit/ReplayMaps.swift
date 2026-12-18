/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import UIKit

  /// Finds map views and reads what they show through Key-Value Coding. `MKMapView` is looked up by
  /// name, so apps that don't link MapKit don't load it.
  @MainActor
  enum ReplayMaps {
    private static let mapClass: AnyClass? = NSClassFromString("MKMapView")

    static func isMap(_ view: UIView) -> Bool {
      mapClass.map { view.isKind(of: $0) } ?? false
    }

    static func map(of view: UIView, includesCamera: Bool) -> ReplayMap {
      let type: ReplayMap.MapType = switch (value(view, "mapType") as? NSNumber)?.intValue ?? 0 {
      case 1, 3: .satellite
      case 2, 4: .hybrid
      case 5: .muted
      default: .standard
      }
      return ReplayMap(mapType: type, isDark: view.traitCollection.userInterfaceStyle == .dark,
                       camera: includesCamera ? camera(of: view) : nil)
    }

    static func camera(of view: UIView) -> ReplayMapCamera? {
      guard let region = value(view, "region") as? NSValue else { return nil }
      var size = 0
      NSGetSizeAndAlignment(region.objCType, &size, nil)
      guard size == 4 * MemoryLayout<Double>.size else { return nil }
      var raw: (Double, Double, Double, Double) = (0, 0, 0, 0)
      region.getValue(&raw, size: MemoryLayout.size(ofValue: raw))
      guard [raw.0, raw.1, raw.2, raw.3].allSatisfy(\.isFinite) else { return nil }
      let camera = value(view, "camera") as? NSObject
      let heading = (camera.flatMap { value($0, "heading") } as? NSNumber)?.doubleValue ?? 0
      let pitch = (camera.flatMap { value($0, "pitch") } as? NSNumber)?.doubleValue ?? 0
      return ReplayMapCamera(latitude: raw.0, longitude: raw.1, latitudeSpan: raw.2, longitudeSpan: raw.3,
                             heading: heading.isFinite ? heading : 0, pitch: pitch.isFinite ? pitch : 0)
    }

    private static func value(_ object: NSObject, _ key: String) -> Any? {
      object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }
  }
#endif
