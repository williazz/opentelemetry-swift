/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import CoreImage
import UIKit

@MainActor
enum UIKitImagesFamily: CoverageFamily {
  nonisolated static let name = "UIKitImages"

  static var screens: [CoverageScreen] {
    [contentModes, imageViewStyling, symbolConfiguration, symbolRendering, symbolEffects, imageSources, colors, colorEffect]
  }

  private static func imageView(_ image: UIImage?, _ mode: UIView.ContentMode = .scaleAspectFill, _ configure: (UIImageView) -> Void = { _ in }) -> UIImageView {
    let view = UIImageView(image: image)
    view.contentMode = mode
    view.clipsToBounds = true
    view.backgroundColor = .systemGray5
    configure(view)
    return view
  }

  static var contentModes: CoverageScreen {
    let modes: [(String, UIView.ContentMode)] = [
      ("scaleToFill", .scaleToFill), ("scaleAspectFit", .scaleAspectFit), ("scaleAspectFill", .scaleAspectFill), ("redraw", .redraw),
      ("center", .center), ("top", .top), ("bottom", .bottom), ("left", .left), ("right", .right),
      ("topLeft", .topLeft), ("topRight", .topRight), ("bottomLeft", .bottomLeft), ("bottomRight", .bottomRight),
    ]
    let small = KitImagesArt.scaled(KitA.photo, width: 120)
    return CoverageScreen(id: "uikit.images.contentmode", components: ["UIImageView", "UIView.ContentMode"]) {
      SampleGridViewController("UIImageView contentMode", modes.map { name, mode in
        KitA.tile("UIView.ContentMode#\(name)", name, height: 80) {
          imageView(mode == .scaleToFill || mode == .scaleAspectFit || mode == .scaleAspectFill || mode == .redraw ? KitA.photo : small, mode)
        }
      } + [KitA.tile("UIImageView#unclipped", "center, clipsToBounds false", height: 80) {
        imageView(small, .center) { $0.clipsToBounds = false; $0.backgroundColor = .systemYellow.withAlphaComponent(0.3) }
      }])
    }
  }

  static var imageViewStyling: CoverageScreen {
    CoverageScreen(id: "uikit.images.imageview", components: ["UIImageView", "UIImage"], hold: 4) {
      SampleGridViewController("UIImageView styling and state", [
        KitA.hug("UIImageView#avatar", "circle, cornerRadius 40", height: 90) {
          let view = imageView(KitA.photo)
          view.layer.cornerRadius = 40
          NSLayoutConstraint.activate([view.widthAnchor.constraint(equalToConstant: 80), view.heightAnchor.constraint(equalToConstant: 80)])
          return view
        },
        KitA.tile("UIImageView#border", "border 4 pt, radius 12", height: 90) {
          imageView(KitA.photo) { $0.layer.borderWidth = 4; $0.layer.borderColor = UIColor.systemOrange.cgColor; $0.layer.cornerRadius = 12 }
        },
        KitA.tile("UIImageView#shadow", "layer shadow, unclipped", height: 90) {
          imageView(KitA.photo, .scaleToFill) {
            $0.clipsToBounds = false
            $0.layer.shadowColor = UIColor.black.cgColor; $0.layer.shadowOpacity = 0.5; $0.layer.shadowRadius = 8; $0.layer.shadowOffset = CGSize(width: 0, height: 4)
          }
        },
        KitA.tile("UIImageView#alpha", "alpha 0.4", height: 90) { imageView(KitA.photo) { $0.alpha = 0.4 } },
        KitA.tile("UIImageView#highlighted", "highlightedImage, isHighlighted", height: 90) {
          imageView(KitA.symbol("star"), .scaleAspectFit) {
            $0.highlightedImage = KitA.symbol("star.fill"); $0.isHighlighted = true; $0.tintColor = .systemYellow; $0.backgroundColor = nil
          }
        },
        KitA.tile("UIImageView#animation-images", "animationImages, 1 s loop", height: 90) {
          imageView(nil, .scaleAspectFit) {
            $0.animationImages = ["moon", "moon.stars", "cloud.moon", "sun.max"].map { KitA.symbol($0, .init(pointSize: 40)) }
            $0.animationDuration = 1
            $0.tintColor = .systemIndigo
            $0.backgroundColor = nil
            $0.startAnimating()
          }
        },
        KitA.tile("UIImageView#preferred-symbol", "preferredSymbolConfiguration", height: 90) {
          imageView(KitA.symbol("bolt.circle"), .center) {
            $0.preferredSymbolConfiguration = .init(pointSize: 50, weight: .bold)
            $0.tintColor = .systemGreen
          }
        },
        KitA.tile("UIImageView#nil-image", "no image, background only", height: 90) { imageView(nil) { $0.backgroundColor = .systemTeal } },
        KitA.tile("UIImage#mirrored", "orientation upMirrored", height: 90) {
          imageView(UIImage(cgImage: KitA.photo.cgImage!, scale: KitA.photo.scale, orientation: .upMirrored))
        },
        KitA.tile("UIImage#rotated", "orientation right", height: 90) {
          imageView(UIImage(cgImage: KitA.photo.cgImage!, scale: KitA.photo.scale, orientation: .right), .scaleAspectFit)
        },
        KitA.tile("UIImageView#transform", "rotated 15°", height: 90) {
          imageView(KitA.photo) { $0.transform = CGAffineTransform(rotationAngle: .pi / 12) }
        },
        KitA.tile("UIImageView#dark-tint", "template tint on dark", height: 90) {
          imageView(KitA.symbol("moon.stars.fill"), .scaleAspectFit) { $0.tintColor = .systemYellow; $0.backgroundColor = .black }
        },
      ])
    }
  }

  static var symbolConfiguration: CoverageScreen {
    func symbol(_ id: String, _ caption: String, _ config: UIImage.SymbolConfiguration, name: String = "heart.circle", tint: UIColor? = nil) -> Sample {
      KitA.hug(id, caption, height: 64) {
        let view = UIImageView(image: KitA.symbol(name, config))
        if let tint { view.tintColor = tint }
        return view
      }
    }
    return CoverageScreen(id: "uikit.images.symbol-configuration", components: ["UIImage.SymbolConfiguration"]) {
      SampleGridViewController("UIImage.SymbolConfiguration", [
        symbol("UIImage.SymbolConfiguration#ultralight", "weight ultraLight 40", .init(pointSize: 40, weight: .ultraLight)),
        symbol("UIImage.SymbolConfiguration#regular", "weight regular 40", .init(pointSize: 40, weight: .regular)),
        symbol("UIImage.SymbolConfiguration#black", "weight black 40", .init(pointSize: 40, weight: .black)),
        symbol("UIImage.SymbolConfiguration#small", "scale small", .init(pointSize: 30, weight: .regular, scale: .small)),
        symbol("UIImage.SymbolConfiguration#large", "scale large", .init(pointSize: 30, weight: .regular, scale: .large)),
        symbol("UIImage.SymbolConfiguration#text-style", "textStyle largeTitle", .init(textStyle: .largeTitle)),
        symbol("UIImage.SymbolConfiguration#tiny", "pointSize 12", .init(pointSize: 12)),
        symbol("UIImage.SymbolConfiguration#fill-variant", "person.crop.circle.fill", .init(pointSize: 44), name: "person.crop.circle.fill", tint: .systemGray),
        symbol("UIImage.SymbolConfiguration#badge", "bell.badge", .init(pointSize: 36), name: "bell.badge", tint: .label),
        symbol("UIImage.SymbolConfiguration#slash", "wifi.slash", .init(pointSize: 36), name: "wifi.slash", tint: .systemRed),
        KitA.hug("UIImage.SymbolConfiguration#inline-text", "symbol beside text, baseline", height: 64) {
          let label = UILabel()
          let string = NSMutableAttributedString(string: "Weather ", attributes: [.font: UIFont.preferredFont(forTextStyle: .title2)])
          string.append(NSAttributedString(attachment: NSTextAttachment(image: KitA.symbol("cloud.sun.rain.fill", .init(textStyle: .title2)))))
          label.attributedText = string
          return label
        },
        KitA.hug("UIImage.SymbolConfiguration#rtl", "localized RTL arrow", height: 64) {
          let view = UIImageView(image: KitA.symbol("arrow.forward", .init(pointSize: 36)).imageFlippedForRightToLeftLayoutDirection())
          view.semanticContentAttribute = .forceRightToLeft
          return view
        },
      ])
    }
  }

  static var symbolRendering: CoverageScreen {
    func symbol(_ id: String, _ caption: String, _ name: String, _ config: UIImage.SymbolConfiguration, tint: UIColor? = nil,
                variable: Double? = nil, backdrop: KitA.Backdrop = .none) -> Sample {
      KitA.hug(id, caption, height: 64, backdrop: backdrop) {
        let base = config.applying(UIImage.SymbolConfiguration(pointSize: 40))
        let image = variable.flatMap { UIImage(systemName: name, variableValue: $0, configuration: base) } ?? KitA.symbol(name, base)
        let view = UIImageView(image: image)
        if let tint { view.tintColor = tint }
        return view
      }
    }
    return CoverageScreen(id: "uikit.images.symbol-rendering", components: ["UIImage.SymbolConfiguration", "UIImage.RenderingMode", "UIImage.SymbolVariableValueMode", "UIImage.SymbolColorRenderingMode"]) {
      SampleGridViewController("Symbol rendering modes and variable values", [
        symbol("UIImage.SymbolConfiguration#monochrome", "monochrome tint", "cloud.sun.rain.fill", .preferringMonochrome(), tint: .systemBlue),
        symbol("UIImage.SymbolConfiguration#hierarchical", "hierarchical orange", "cloud.sun.rain.fill", .init(hierarchicalColor: .systemOrange)),
        symbol("UIImage.SymbolConfiguration#palette", "palette 3 colours", "cloud.sun.rain.fill", .init(paletteColors: [.systemGray, .systemYellow, .systemBlue])),
        symbol("UIImage.SymbolConfiguration#multicolor", "multicolor", "cloud.sun.rain.fill", .preferringMulticolor()),
        symbol("UIImage.SymbolConfiguration#variable-0", "variableValue 0", "wifi", .init(scale: .default), variable: 0),
        symbol("UIImage.SymbolConfiguration#variable-half", "variableValue 0.5", "speaker.wave.3.fill", .init(scale: .default), variable: 0.5),
        symbol("UIImage.SymbolConfiguration#variable-full", "variableValue 1", "chart.bar.fill", .init(scale: .default), variable: 1),
        symbol("UIImage.SymbolVariableValueMode#draw", "variableValueMode draw 0.6", "thermometer.high", .init(variableValueMode: .draw), tint: .systemRed, variable: 0.6),
        symbol("UIImage.SymbolColorRenderingMode#gradient", "colorRenderingMode gradient", "heart.fill", .init(colorRenderingMode: .gradient), tint: .systemPink),
        KitA.hug("UIImage.RenderingMode#alwaysOriginal", "withTintColor alwaysOriginal", height: 64) {
          UIImageView(image: KitA.symbol("leaf.fill", .init(pointSize: 40)).withTintColor(.systemGreen, renderingMode: .alwaysOriginal))
        },
        KitA.hug("UIImage.RenderingMode#alwaysTemplate-photo", "photo alwaysTemplate, tint", height: 64) {
          let view = UIImageView(image: KitImagesArt.scaled(KitA.photo, width: 90).withRenderingMode(.alwaysTemplate))
          view.tintColor = .systemPurple
          return view
        },
        symbol("UIImage.SymbolConfiguration#dark", "hierarchical on dark", "cloud.sun.rain.fill", .preferringMulticolor(), backdrop: .dark),
      ])
    }
  }

  static var symbolEffects: CoverageScreen {
    func effect(_ id: String, _ caption: String, _ name: String, tint: UIColor = .systemBlue, _ apply: @escaping @MainActor (UIImageView) -> Void) -> Sample {
      KitA.hug(id, caption, height: 64) {
        let view = UIImageView(image: KitA.symbol(name, .init(pointSize: 40)))
        view.tintColor = tint
        view.accessibilityIdentifier = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { apply(view) }
        return view
      }
    }
    let repeating = SymbolEffectOptions.repeat(.continuous)
    return CoverageScreen(id: "uikit.images.symbol-effects", components: ["UIImageView.addSymbolEffect", "UIImageView.setSymbolImage"],
                          states: [
                            CoverageState("initial"),
                            CoverageState("replaced") { controller in
                              for (id, name) in [("UIImageView.setSymbolImage#replace", "pause.fill"), ("UIImageView.setSymbolImage#replace-off-up", "bell.slash.fill")] {
                                let view = KitA.find(UIImageView.self, in: controller.view, id: id)
                                view?.setSymbolImage(KitA.symbol(name, .init(pointSize: 40)), contentTransition: .replace)
                              }
                            },
                          ],
                          hold: 5) {
      SampleGridViewController("UIImageView symbol effects", [
        effect("UIImageView.addSymbolEffect#pulse", "pulse, repeating", "heart.fill", tint: .systemRed) { $0.addSymbolEffect(.pulse, options: repeating) },
        effect("UIImageView.addSymbolEffect#bounce", "bounce, repeating", "arrow.down.circle") { $0.addSymbolEffect(.bounce, options: repeating) },
        effect("UIImageView.addSymbolEffect#variable-color", "variableColor iterative", "wifi") {
          $0.addSymbolEffect(.variableColor.iterative, options: repeating)
        },
        effect("UIImageView.addSymbolEffect#scale", "scale up (indefinite)", "star.fill", tint: .systemYellow) { $0.addSymbolEffect(.scale.up) },
        effect("UIImageView.addSymbolEffect#rotate", "rotate, repeating", "arrow.trianglehead.2.clockwise") { $0.addSymbolEffect(.rotate, options: repeating) },
        effect("UIImageView.addSymbolEffect#breathe", "breathe, repeating", "heart.circle.fill", tint: .systemPink) { $0.addSymbolEffect(.breathe, options: repeating) },
        effect("UIImageView.addSymbolEffect#wiggle", "wiggle, repeating", "bell.fill", tint: .systemOrange) { $0.addSymbolEffect(.wiggle, options: repeating) },
        effect("UIImageView.addSymbolEffect#draw-on", "drawOn", "signature", tint: .label) { $0.addSymbolEffect(.drawOn, options: repeating) },
        effect("UIImageView.addSymbolEffect#disappear", "disappear (hidden)", "eye.fill") { $0.addSymbolEffect(.disappear) },
        effect("UIImageView.setSymbolImage#replace", "replace play → pause", "play.fill") { _ in },
        effect("UIImageView.setSymbolImage#replace-off-up", "replace bell → bell.slash", "bell.fill", tint: .systemIndigo) { _ in },
      ])
    }
  }

  static var imageSources: CoverageScreen {
    CoverageScreen(id: "uikit.images.sources", components: ["UIImage", "UIImage.resizableImage", "UIGraphicsImageRenderer", "UIImage.animatedImage"], hold: 4) {
      SampleGridViewController("UIImage sources: resizable, drawn, vector, CIImage", [
        KitA.tile("UIImage.resizableImage#stretch", "capInsets, stretch", height: 60, full: true) {
          imageView(KitImagesArt.bubble(.systemBlue).resizableImage(withCapInsets: UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12), resizingMode: .stretch), .scaleToFill) { $0.backgroundColor = nil }
        },
        KitA.tile("UIImage.resizableImage#tile", "resizingMode tile", height: 60, full: true) {
          imageView(KitImagesArt.checker().resizableImage(withCapInsets: .zero, resizingMode: .tile), .scaleToFill)
        },
        KitA.tile("UIGraphicsImageRenderer#gradient", "drawn gradient circle", height: 90) { imageView(KitImagesArt.gradientCircle(), .scaleAspectFit) },
        KitA.tile("UIImage#pdf-vector", "PDF page drawn to image", height: 90) { imageView(KitImagesArt.pdfRendered(), .scaleAspectFit) },
        KitA.tile("UIImage#ciimage", "UIImage(ciImage:) checkerboard", height: 90) { imageView(KitImagesArt.ciChecker(), .scaleAspectFit) },
        KitA.tile("UIImage.animatedImage#frames", "animatedImage, 4 frames", height: 90) {
          imageView(UIImage.animatedImage(with: [UIColor.systemRed, .systemOrange, .systemYellow, .systemGreen].map { KitImagesArt.swatch($0) }, duration: 1.2), .scaleAspectFit)
        },
        KitA.tile("UIImage#thumbnail", "preparingThumbnail 60×40", height: 90) {
          imageView(KitA.photo.preparingThumbnail(of: CGSize(width: 60, height: 40)), .center)
        },
        KitA.tile("UIImage#scale-1x", "low-res 1× bitmap, upscaled", height: 90) {
          imageView(KitImagesArt.scaled(KitA.photo, width: 24, scale: 1), .scaleAspectFill) { $0.layer.magnificationFilter = .nearest }
        },
        KitA.tile("UIImage#flipped", "withHorizontallyFlippedOrientation", height: 90) { imageView(KitA.photo.withHorizontallyFlippedOrientation()) },
        KitA.tile("UIImage#alignment-insets", "withAlignmentRectInsets", height: 90) {
          imageView(KitA.symbol("square.fill", .init(pointSize: 40)).withAlignmentRectInsets(UIEdgeInsets(top: -10, left: -10, bottom: -10, right: -10)), .center)
        },
        KitA.tile("UIImage#dark-asset", "image with dark trait (symbol)", height: 90) {
          let view = imageView(KitA.symbol("circle.lefthalf.filled", .init(pointSize: 44)), .center)
          view.overrideUserInterfaceStyle = .dark
          view.backgroundColor = .black
          view.tintColor = .white
          return view
        },
      ])
    }
  }

  static var colors: CoverageScreen {
    func swatch(_ id: String, _ caption: String, height: CGFloat = 50, full: Bool = false, _ color: UIColor, style: UIUserInterfaceStyle = .unspecified) -> Sample {
      KitA.tile("UIColor#\(id)", caption, height: height, full: full) {
        let view = UIView()
        view.backgroundColor = color
        view.layer.cornerRadius = 8
        view.overrideUserInterfaceStyle = style
        return view
      }
    }
    let dynamic = UIColor { $0.userInterfaceStyle == .dark ? .systemPurple : .systemOrange }
    return CoverageScreen(id: "uikit.images.color", components: ["UIColor"]) {
      SampleGridViewController("UIColor", [
        KitA.tile("UIColor#system-palette", "system colours", height: 40, full: true) {
          KitImagesArt.strip([.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemMint, .systemTeal, .systemCyan, .systemBlue,
                              .systemIndigo, .systemPurple, .systemPink, .systemBrown, .systemGray])
        },
        KitA.tile("UIColor#grays", "systemGray…systemGray6", height: 40, full: true) {
          KitImagesArt.strip([.systemGray, .systemGray2, .systemGray3, .systemGray4, .systemGray5, .systemGray6])
        },
        KitA.tile("UIColor#backgrounds", "system backgrounds", height: 40, full: true) {
          KitImagesArt.strip([.systemBackground, .secondarySystemBackground, .tertiarySystemBackground, .systemGroupedBackground,
                              .secondarySystemGroupedBackground, .systemFill, .secondarySystemFill, .separator])
        },
        KitA.tile("UIColor#labels", "label hierarchy", height: 40, full: true) {
          let stack = UIStackView(arrangedSubviews: [UIColor.label, .secondaryLabel, .tertiaryLabel, .quaternaryLabel, .placeholderText, .link].enumerated().map { index, color in
            KitA.label(["label", "secondary", "tertiary", "quaternary", "placeholder", "link"][index], size: 13, color: color)
          })
          stack.distribution = .equalSpacing
          return stack
        },
        swatch("dynamic-light", "dynamic provider, light", dynamic, style: .light),
        swatch("dynamic-dark", "dynamic provider, dark", dynamic, style: .dark),
        swatch("system-dark", "systemBackground in dark", .secondarySystemBackground, style: .dark),
        swatch("tint", "UIColor.tintColor", .tintColor),
        swatch("p3", "displayP3 red", UIColor(displayP3Red: 1, green: 0.1, blue: 0.1, alpha: 1)),
        swatch("srgb", "sRGB red", UIColor(red: 1, green: 0.1, blue: 0.1, alpha: 1)),
        swatch("alpha", "orange alpha 0.3", .systemOrange.withAlphaComponent(0.3)),
        swatch("hsb", "hue 0.55 sat 0.6", UIColor(hue: 0.55, saturation: 0.6, brightness: 0.9, alpha: 1)),
        swatch("white", "white 0.2", UIColor(white: 0.2, alpha: 1)),
        swatch("pattern", "patternImage checker", UIColor(patternImage: KitImagesArt.checker())),
        swatch("hdr", "exposure 2 (HDR)", UIColor(red: 1, green: 0.5, blue: 0, alpha: 1, exposure: 2)),
        swatch("cgcolor", "UIColor(cgColor:)", UIColor(cgColor: CGColor(red: 0, green: 0.45, blue: 0.7, alpha: 1))),
      ])
    }
  }

  static var colorEffect: CoverageScreen {
    func effectView(_ color: UIColor?, radius: CGFloat = 0) -> UIView {
      let box = imageView(KitA.photo)
      box.isUserInteractionEnabled = true
      let effect: UIVisualEffect? = {
        if #available(iOS 26.1, *) { return UIColorEffect(color: color) }
        return nil
      }()
      let view = UIVisualEffectView(effect: effect)
      view.layer.cornerRadius = radius
      view.clipsToBounds = true
      view.frame = CGRect(x: 16, y: 16, width: 150, height: 70)
      view.contentView.addSubview(KitA.label("  On top", size: 15, color: .white))
      view.contentView.subviews.first?.frame = CGRect(x: 0, y: 0, width: 150, height: 30)
      box.addSubview(view)
      return box
    }
    return CoverageScreen(id: "uikit.images.coloreffect", components: ["UIColorEffect"]) {
      SampleGridViewController("UIColorEffect in UIVisualEffectView", [
        KitA.tile("UIColorEffect#orange-alpha", "orange alpha 0.5 over photo", height: 110) { effectView(.systemOrange.withAlphaComponent(0.5)) },
        KitA.tile("UIColorEffect#solid", "solid blue, radius 12", height: 110) { effectView(.systemBlue, radius: 12) },
        KitA.tile("UIColorEffect#nil", "nil colour", height: 110) { effectView(nil) },
        KitA.tile("UIColorEffect#dark", "black alpha 0.7", height: 110) { effectView(.black.withAlphaComponent(0.7), radius: 20) },
      ])
    }
  }
}

/// Images drawn at runtime, so the families need no extra resources.
@MainActor
enum KitImagesArt {
  static func bubble(_ color: UIColor) -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { _ in
      color.setFill()
      UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 32, height: 32), cornerRadius: 10).fill()
    }
  }

  static func checker() -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
      UIColor.systemGray4.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
      UIColor.systemOrange.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
      context.fill(CGRect(x: 10, y: 10, width: 10, height: 10))
    }
  }

  static func swatch(_ color: UIColor) -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
      color.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
    }
  }

  static func gradientCircle() -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).image { context in
      let colors = [UIColor.systemBlue.cgColor, UIColor.systemPink.cgColor] as CFArray
      let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
      context.cgContext.addEllipse(in: CGRect(x: 0, y: 0, width: 80, height: 80))
      context.cgContext.clip()
      context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 80, y: 80), options: [])
    }
  }

  static func pdfRendered() -> UIImage {
    let bounds = CGRect(x: 0, y: 0, width: 100, height: 70)
    let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
      context.beginPage()
      UIColor.systemGreen.setFill()
      UIBezierPath(ovalIn: CGRect(x: 5, y: 5, width: 60, height: 60)).fill()
      UIColor.systemIndigo.setStroke()
      let path = UIBezierPath()
      path.move(to: CGPoint(x: 40, y: 60)); path.addLine(to: CGPoint(x: 95, y: 10))
      path.lineWidth = 6
      path.stroke()
      ("PDF" as NSString).draw(at: CGPoint(x: 62, y: 44), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 18)])
    }
    guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider), let page = document.page(at: 1) else {
      return KitA.symbol("doc")
    }
    return UIGraphicsImageRenderer(size: CGSize(width: 200, height: 140)).image { context in
      let cg = context.cgContext
      cg.translateBy(x: 0, y: 140)
      cg.scaleBy(x: 2, y: -2)
      cg.drawPDFPage(page)
    }
  }

  static func ciChecker() -> UIImage {
    let filter = CIFilter(name: "CICheckerboardGenerator", parameters: [
      "inputColor0": CIColor(color: .systemTeal), "inputColor1": CIColor(color: .white), "inputWidth": 12,
    ])
    let image = filter?.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: 96, height: 96)) ?? CIImage(color: .gray)
    return UIImage(ciImage: image)
  }

  static func scaled(_ image: UIImage, width: CGFloat, scale: CGFloat = 0) -> UIImage {
    let height = width * image.size.height / max(image.size.width, 1)
    let format = UIGraphicsImageRendererFormat()
    if scale > 0 { format.scale = scale }
    return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
      image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
    }
  }

  static func strip(_ colors: [UIColor]) -> UIView {
    let stack = UIStackView(arrangedSubviews: colors.map { color in
      let view = UIView()
      view.backgroundColor = color
      return view
    })
    stack.distribution = .fillEqually
    stack.layer.cornerRadius = 6
    stack.clipsToBounds = true
    return stack
  }
}
