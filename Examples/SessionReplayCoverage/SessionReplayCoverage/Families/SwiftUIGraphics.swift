/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI
import UIKit

enum SwiftUIGraphicsFamily: CoverageFamily {
  static let name = "SwiftUIGraphics"

  @MainActor static var screens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.graphics.shapes",
                     components: ["Rectangle", "RoundedRectangle", "Circle", "Ellipse", "Capsule", "UnevenRoundedRectangle", "ConcentricRectangle",
                                  "ContainerRelativeShape", "Path", "Shape", "AnyShape", "containerShape"]) {
        hosting(SBTiles("Shapes", columns: 3, [
          SUISample("Rectangle#fill", "Rectangle", height: 80) { Rectangle().fill(.blue) },
          SUISample("RoundedRectangle#circular", "circular r20", height: 80) { RoundedRectangle(cornerRadius: 20, style: .circular).fill(.orange) },
          SUISample("RoundedRectangle#continuous", "continuous r20", height: 80) { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.green) },
          SUISample("Circle#fill", "Circle", height: 80) { Circle().fill(.purple) },
          SUISample("Ellipse#fill", "Ellipse", height: 80) { Ellipse().fill(.pink) },
          SUISample("Capsule#fill", "Capsule", height: 80) { Capsule().fill(.teal).frame(height: 44) },
          SUISample("UnevenRoundedRectangle#mixed", "Uneven radii", height: 80) {
            UnevenRoundedRectangle(topLeadingRadius: 30, bottomLeadingRadius: 4, bottomTrailingRadius: 30, topTrailingRadius: 4).fill(.indigo)
          },
          SUISample("ConcentricRectangle#in-container", "Concentric", height: 80) {
            ConcentricRectangle().fill(.orange).padding(8)
              .background(Color.gray.opacity(0.25), in: .rect(cornerRadius: 28))
              .containerShape(.rect(cornerRadius: 28))
          },
          SUISample("ContainerRelativeShape#inset", "ContainerRelative", height: 80) {
            ContainerRelativeShape().inset(by: 8).fill(.mint)
              .background(Color.gray.opacity(0.25), in: .rect(cornerRadius: 24))
              .containerShape(.rect(cornerRadius: 24))
          },
          SUISample("Path#star", "Path star", height: 80) { SBStar().fill(.yellow).stroke(.orange, lineWidth: 2) },
          SUISample("Shape#custom-wave", "custom Shape", height: 80) { SBWave().fill(.cyan.gradient) },
          SUISample("AnyShape#capsule", "AnyShape", height: 80) { AnyShape(Capsule()).fill(.brown).frame(height: 50) },
          SUISample("Rectangle#dark-background", "on dark", height: 80) {
            Rectangle().fill(.white).padding(14).background(.black)
          },
          SUISample("Circle#symbol-overlay", "Circle + symbol", height: 80) {
            Circle().fill(.blue.gradient).overlay(Image(systemName: "checkmark").font(.title.bold()).foregroundStyle(.white))
          },
          SUISample("containerShape#rounded", "containerShape", height: 80) {
            ContainerRelativeShape().fill(.red.opacity(0.8)).containerShape(.rect(cornerRadius: 12))
          },
        ]))
      },
      CoverageScreen(id: "swiftui.graphics.shape-strokes",
                     components: ["OffsetShape", "RotatedShape", "ScaledShape", "TransformedShape", "ButtonBorderShape", "TextInputBorderShape",
                                  "DefaultGlassEffectShape", "StrokeShapeView", "StrokeBorderShapeView", "FillShapeView", "stroke", "strokeBorder", "trim"]) {
        hosting(SBTiles("Shape transforms and strokes", columns: 3, [
          SUISample("OffsetShape#xy", "offset(x:y:)", height: 80) { Circle().offset(x: 12, y: 8).fill(.blue).border(.gray.opacity(0.3)) },
          SUISample("RotatedShape#30", "rotation 30°", height: 80) { Rectangle().rotation(.degrees(30)).fill(.orange).padding(14) },
          SUISample("ScaledShape#half", "scale 0.5", height: 80) { Circle().scale(0.5).fill(.green).border(.gray.opacity(0.3)) },
          SUISample("TransformedShape#skew", "transform skew", height: 80) {
            Rectangle().transform(CGAffineTransform(a: 1, b: 0, c: 0.4, d: 1, tx: 0, ty: 0)).fill(.purple).padding(.trailing, 30)
          },
          SUISample("ButtonBorderShape#capsule", "ButtonBorder capsule", height: 80) { ButtonBorderShape.capsule.fill(.pink).frame(height: 44) },
          SUISample("ButtonBorderShape#rounded", "ButtonBorder r12", height: 80) { ButtonBorderShape.roundedRectangle(radius: 12).fill(.teal).frame(height: 44) },
          SUISample("TextInputBorderShape#capsule", "TextInputBorder", height: 80) {
            if #available(iOS 27.0, *) {
              TextInputBorderShape.capsule.stroke(.gray, lineWidth: 2).frame(height: 40)
            } else {
              Color.clear
            }
          },
          SUISample("DefaultGlassEffectShape#fill", "DefaultGlassShape", height: 80) { DefaultGlassEffectShape().fill(.indigo).frame(height: 44) },
          SUISample("StrokeShapeView#line", "stroke 6", height: 80) { Circle().stroke(.orange, lineWidth: 6).padding(4) },
          SUISample("StrokeBorderShapeView#border", "strokeBorder 8", height: 80) { Circle().strokeBorder(.blue, lineWidth: 8) },
          SUISample("FillShapeView#fill-stroke", "fill + stroke", height: 80) { Circle().fill(.yellow).stroke(.red, lineWidth: 4).padding(4) },
          SUISample("stroke#dash", "dashed stroke", height: 80) {
            RoundedRectangle(cornerRadius: 14).stroke(.green, style: StrokeStyle(lineWidth: 4, dash: [10, 6])).padding(4)
          },
          SUISample("trim#arc", "trim 0–0.7", height: 80) {
            Circle().trim(from: 0, to: 0.7).stroke(.mint, style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90)).padding(6)
          },
          SUISample("strokeBorder#dash-capsule", "strokeBorder dash", height: 80) {
            Capsule().strokeBorder(.purple, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [2, 9])).frame(height: 50)
          },
          SUISample("stroke#line-join", "path miter join", height: 80) {
            Path { p in p.move(to: CGPoint(x: 10, y: 70)); p.addLine(to: CGPoint(x: 50, y: 10)); p.addLine(to: CGPoint(x: 90, y: 70)) }
              .stroke(.red, style: StrokeStyle(lineWidth: 8, lineJoin: .miter))
          },
        ]))
      },
      CoverageScreen(id: "swiftui.graphics.gradients",
                     components: ["LinearGradient", "RadialGradient", "AngularGradient", "EllipticalGradient", "Gradient", "AnyGradient", "MeshGradient",
                                  "ImagePaint", "AnyShapeStyle", "Shader", "foregroundStyle"]) {
        hosting(SBTiles("Gradients and paints", columns: 3, [
          SUISample("LinearGradient#diagonal", "Linear", height: 90) {
            LinearGradient(colors: [.orange, .pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
          },
          SUISample("RadialGradient#center", "Radial", height: 90) {
            RadialGradient(colors: [.yellow, .orange, .red], center: .center, startRadius: 4, endRadius: 60)
          },
          SUISample("AngularGradient#conic", "Angular", height: 90) {
            AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center).clipShape(.circle)
          },
          SUISample("EllipticalGradient#ellipse", "Elliptical", height: 90) {
            EllipticalGradient(colors: [.white, .cyan, .blue], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.6)
          },
          SUISample("Gradient#stops", "Gradient stops", height: 90) {
            LinearGradient(gradient: Gradient(stops: [.init(color: .green, location: 0), .init(color: .green, location: 0.4),
                                                      .init(color: .blue, location: 0.6), .init(color: .blue, location: 1)]),
                           startPoint: .leading, endPoint: .trailing)
          },
          SUISample("AnyGradient#color", "Color.gradient", height: 90) { RoundedRectangle(cornerRadius: 16).fill(Color.indigo.gradient) },
          SUISample("MeshGradient#3x3", "MeshGradient", height: 90) {
            MeshGradient(width: 3, height: 3, points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.8, 0.3], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                         colors: [.red, .purple, .indigo, .orange, .white, .blue, .yellow, .green, .mint])
          },
          SUISample("ImagePaint#tiled-photo", "ImagePaint", height: 90) {
            Rectangle().fill(ImagePaint(image: Image.sbPhoto, scale: 0.08))
          },
          SUISample("AnyShapeStyle#tint", "AnyShapeStyle", height: 90) {
            RoundedRectangle(cornerRadius: 16).fill(AnyShapeStyle(.tint)).tint(.orange)
          },
          SUISample("Shader#checker-fill", "Shader fill", height: 90) {
            Rectangle().fill(ShaderLibrary.sbChecker(.color(.orange), .color(.white), .float(10)))
          },
          SUISample("foregroundStyle#gradient-text", "gradient text", height: 90) {
            Text("Hello").font(.system(size: 34, weight: .black))
              .foregroundStyle(LinearGradient(colors: [.blue, .purple], startPoint: .leading, endPoint: .trailing))
          },
          SUISample("foregroundStyle#palette", "palette 3 styles", height: 90) {
            Image(systemName: "person.3.sequence.fill").font(.system(size: 40)).symbolRenderingMode(.palette).foregroundStyle(.red, .green, .blue)
          },
          SUISample("foregroundStyle#hierarchical", "primary/secondary", height: 90) {
            VStack(alignment: .leading) {
              Text("Primary").foregroundStyle(.primary)
              Text("Secondary").foregroundStyle(.secondary)
              Text("Tertiary").foregroundStyle(.tertiary)
            }
            .foregroundStyle(.orange, .blue, .green)
          },
          SUISample("LinearGradient#dark-mode", "on black", height: 90) {
            LinearGradient(colors: [.black, .gray], startPoint: .top, endPoint: .bottom)
              .overlay(Text("Dark").foregroundStyle(.white).font(.headline))
          },
          SUISample("RadialGradient#opacity", "fade to clear", height: 90) {
            RadialGradient(colors: [.blue, .blue.opacity(0)], center: .center, startRadius: 0, endRadius: 50)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.graphics.gradient-usage", components: ["LinearGradient", "RadialGradient", "AngularGradient", "EllipticalGradient",
                                                                         "MeshGradient", "foregroundStyle", "background"]) {
        hosting(SBGradientUsage())
      },
      CoverageScreen(id: "swiftui.graphics.colors",
                     components: ["Color", "Divider", "ColorPicker", "backgroundStyle", "tint", "labelsHidden", "labelsVisibility", "menuIndicator",
                                  "preferredColorScheme"],
                     states: [SB.state("light", 0, then: { $0.overrideUserInterfaceStyle = .unspecified }),
                              SB.state("dark", 1, hold: 4, then: { $0.overrideUserInterfaceStyle = .dark }),
                              SB.state("preferred-dark-sheet", 2, hold: 4.5, present: true, then: { $0.overrideUserInterfaceStyle = .unspecified })]) {
        stepped { SBColorsScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.graphics.materials-glass",
                     components: ["Material", "glassEffect", "GlassEffectContainer", "glassEffectID", "backgroundExtensionEffect"],
                     states: [SB.state("collapsed", 0), SB.state("expanded", 1, hold: 4.5), SB.state("collapsed-again", 0, hold: 4.5)]) {
        stepped { SBMaterialsScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.graphics.canvas", components: ["Canvas"]) {
        hosting(SampleGrid("Canvas", [
          SUISample("Canvas#paths", "paths, fill, stroke", height: 150) { SBCanvasPaths() },
          SUISample("Canvas#text", "draw Text", height: 150) {
            Canvas { context, size in
              context.draw(Text("Canvas text").font(.title2.bold()).foregroundStyle(.blue), at: CGPoint(x: size.width / 2, y: size.height / 3))
              context.draw(Text("rotated").font(.headline).foregroundStyle(.orange), at: CGPoint(x: size.width / 2, y: size.height * 0.7))
            }
          },
          SUISample("Canvas#image", "draw Image", height: 150) {
            Canvas { context, size in
              context.clip(to: Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10), cornerRadius: 18))
              context.draw(Image.sbPhoto, in: CGRect(origin: .zero, size: size))
            }
          },
          SUISample("Canvas#symbols", "resolveSymbol", height: 150) {
            Canvas { context, size in
              for index in 0 ..< 3 {
                if let symbol = context.resolveSymbol(id: index) {
                  context.draw(symbol, at: CGPoint(x: size.width * (CGFloat(index) + 0.5) / 3, y: size.height / 2))
                }
              }
            } symbols: {
              Image(systemName: "star.fill").font(.largeTitle).foregroundStyle(.yellow).tag(0)
              Image(systemName: "heart.fill").font(.largeTitle).foregroundStyle(.red).tag(1)
              Circle().fill(.green).frame(width: 36, height: 36).tag(2)
            }
          },
          SUISample("Canvas#filters", "shadow, blur, opacity", height: 150) {
            Canvas { context, size in
              var shadowed = context
              shadowed.addFilter(.shadow(color: .black.opacity(0.5), radius: 6, x: 4, y: 4))
              shadowed.fill(Path(ellipseIn: CGRect(x: 20, y: 30, width: 70, height: 70)), with: .color(.orange))
              var blurred = context
              blurred.addFilter(.blur(radius: 4))
              blurred.opacity = 0.6
              blurred.fill(Path(CGRect(x: size.width - 90, y: 30, width: 70, height: 70)), with: .color(.blue))
            }
          },
          SUISample("Canvas#transform-blend", "transform, blend", height: 150) {
            Canvas { context, size in
              context.translateBy(x: size.width / 2, y: size.height / 2)
              for index in 0 ..< 6 {
                var copy = context
                copy.rotate(by: .degrees(Double(index) * 30))
                copy.blendMode = .multiply
                copy.fill(Path(CGRect(x: -50, y: -10, width: 100, height: 20)), with: .color([.red, .orange, .yellow, .green, .blue, .purple][index]))
              }
            }
          },
        ]))
      },
    ]
      + SwiftUIGraphicsFamily.effectScreens
  }
}

private struct SBStar: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let outer = min(rect.width, rect.height) / 2, inner = outer * 0.45
    for index in 0 ..< 10 {
      let angle = Double(index) * .pi / 5 - .pi / 2
      let radius = index.isMultiple(of: 2) ? outer : inner
      let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
      if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
  }
}

private struct SBWave: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
    for x in stride(from: rect.minX, through: rect.maxX, by: 2) {
      path.addLine(to: CGPoint(x: x, y: rect.midY + sin(x / rect.width * 2 * .pi) * rect.height / 4))
    }
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    path.closeSubpath()
    return path
  }
}

private struct SBCanvasPaths: View {
  var body: some View {
    Canvas { context, size in
      let rect = CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8)
      context.fill(Path(roundedRect: rect, cornerRadius: 16),
                   with: .linearGradient(Gradient(colors: [.mint, .blue]), startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
      var line = Path()
      line.move(to: CGPoint(x: rect.minX + 10, y: rect.maxY - 20))
      line.addCurve(to: CGPoint(x: rect.maxX - 10, y: rect.minY + 20), control1: CGPoint(x: rect.midX, y: rect.maxY),
                    control2: CGPoint(x: rect.midX, y: rect.minY))
      context.stroke(line, with: .color(.white), style: StrokeStyle(lineWidth: 5, lineCap: .round))
      context.stroke(Path(ellipseIn: CGRect(x: rect.midX - 20, y: rect.midY - 20, width: 40, height: 40)), with: .color(.yellow), lineWidth: 4)
    }
  }
}

private struct SBColorsScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    SBTiles("Colors and styles", columns: 3, [
      SUISample("Color#system", "system colors", height: 70) {
        HStack(spacing: 2) { ForEach([Color.red, .orange, .yellow, .green, .blue, .purple], id: \.self) { $0 } }
      },
      SUISample("Color#rgb", "RGB + opacity", height: 70) {
        ZStack {
          Color(red: 0.2, green: 0.6, blue: 0.4)
          Color(red: 1, green: 0.4, blue: 0.2).opacity(0.5).padding(14)
        }
      },
      SUISample("Color#semantic", "label / background", height: 70) {
        Text("label").foregroundStyle(Color(uiColor: .label)).frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Color(uiColor: .secondarySystemBackground))
      },
      SUISample("Divider#horizontal", "Divider", height: 70) {
        VStack { Text("Above"); Divider(); Text("Below") }
      },
      SUISample("Divider#vertical", "Divider in HStack", height: 70) {
        HStack { Text("Left"); Divider(); Text("Right") }.frame(height: 40)
      },
      SUISample("ColorPicker#labeled", "ColorPicker", height: 70) {
        ColorPicker("Tint", selection: .constant(.orange))
      },
      SUISample("ColorPicker#no-alpha", "supportsOpacity off", height: 70) {
        ColorPicker("Fill", selection: .constant(.blue), supportsOpacity: false)
      },
      SUISample("labelsHidden#color-picker", "labelsHidden", height: 70) {
        ColorPicker("Hidden", selection: .constant(.green)).labelsHidden()
      },
      SUISample("labelsVisibility#hidden", "labelsVisibility", height: 70) {
        Toggle("Hidden label", isOn: .constant(true)).labelsVisibility(.hidden)
      },
      SUISample("backgroundStyle#orange", "backgroundStyle", height: 70) {
        Circle().fill(.background).backgroundStyle(Color.orange.gradient)
      },
      SUISample("tint#orange", "tint button", height: 70) {
        Button("Tinted") {}.buttonStyle(.borderedProminent).tint(.orange)
      },
      SUISample("tint#toggle", "tint toggle", height: 70) {
        Toggle("", isOn: .constant(true)).labelsHidden().tint(.purple)
      },
      SUISample("menuIndicator#visible", "menuIndicator visible", height: 70) {
        Menu("Sort") { Button("Name") {} }.menuIndicator(.visible).buttonStyle(.bordered)
      },
      SUISample("menuIndicator#hidden", "menuIndicator hidden", height: 70) {
        Menu("Sort") { Button("Name") {} }.menuIndicator(.hidden).buttonStyle(.bordered)
      },
      SUISample("Color#dark-background", "white on black", height: 70) {
        Color.black.overlay(Circle().fill(.white).padding(16))
      },
    ])
    .coverage("Color#screen")
    .sheet(isPresented: step.binding(2)) {
      VStack(alignment: .leading, spacing: 14) {
        Text("preferredColorScheme(.dark)").font(.title3.bold())
        Toggle("Dark toggle", isOn: .constant(true))
        HStack { ForEach([Color.red, .orange, .green, .blue], id: \.self) { Circle().fill($0).frame(width: 36) } }
        Button("Button") {}.buttonStyle(.borderedProminent)
        Spacer(minLength: 0)
      }
      .padding(24)
      .presentationDetents([.medium])
      .preferredColorScheme(.dark)
      .coverage("preferredColorScheme#dark-sheet")
    }
  }
}

private struct SBMaterialsScreen: View {
  @ObservedObject var step: SBStep
  @Namespace private var glass

  private func onPhoto<V: View>(@ViewBuilder _ content: () -> V) -> some View {
    ZStack {
      Image.sbPhoto.resizable().scaledToFill().frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).clipped()
      content()
    }
    .clipShape(.rect(cornerRadius: 12))
  }

  var body: some View {
    SBTiles("Materials and glass", columns: 3, [
      SUISample("Material#ultraThin", "ultraThin", height: 84) { onPhoto { Text("ultraThin").padding(10).background(.ultraThinMaterial, in: .rect(cornerRadius: 10)) } },
      SUISample("Material#thin", "thin", height: 84) { onPhoto { Text("thin").padding(10).background(.thinMaterial, in: .rect(cornerRadius: 10)) } },
      SUISample("Material#regular", "regular", height: 84) { onPhoto { Text("regular").padding(10).background(.regularMaterial, in: .rect(cornerRadius: 10)) } },
      SUISample("Material#thick", "thick", height: 84) { onPhoto { Text("thick").padding(10).background(.thickMaterial, in: .rect(cornerRadius: 10)) } },
      SUISample("Material#ultraThick", "ultraThick", height: 84) { onPhoto { Text("ultraThick").padding(10).background(.ultraThickMaterial, in: .rect(cornerRadius: 10)) } },
      SUISample("Material#bar", "bar", height: 84) { onPhoto { Text("bar").frame(maxWidth: .infinity).padding(10).background(.bar) } },
      SUISample("glassEffect#regular", "glass regular", height: 84) { onPhoto { Text("Glass").font(.headline).padding(12).glassEffect() } },
      SUISample("glassEffect#clear", "glass clear", height: 84) { onPhoto { Text("Clear").font(.headline).padding(12).glassEffect(.clear) } },
      SUISample("glassEffect#tint", "glass tint", height: 84) {
        onPhoto { Text("Tint").font(.headline).foregroundStyle(.white).padding(12).glassEffect(.regular.tint(.orange)) }
      },
      SUISample("glassEffect#interactive-circle", "interactive circle", height: 84) {
        onPhoto { Image(systemName: "heart.fill").font(.title2).frame(width: 52, height: 52).glassEffect(.regular.interactive(), in: .circle) }
      },
      SUISample("GlassEffectContainer#merged", "container merge", height: 84) {
        onPhoto {
          GlassEffectContainer(spacing: 24) {
            HStack(spacing: 4) {
              Image(systemName: "pencil").frame(width: 40, height: 40).glassEffect()
              Image(systemName: "eraser").frame(width: 40, height: 40).glassEffect()
            }
          }
        }
      },
      SUISample("backgroundExtensionEffect#photo", "background extension", height: 84) {
        Image.sbPhoto.resizable().scaledToFill().frame(width: 70, height: 50).clipped()
          .backgroundExtensionEffect()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      },
      SUISample("glassEffectID#morph", "glassEffectID morph", full: true, height: 110) {
        onPhoto {
          GlassEffectContainer(spacing: 30) {
            HStack(spacing: 16) {
              Image(systemName: "plus").frame(width: 56, height: 56).glassEffect().glassEffectID("plus", in: glass)
              if step.value == 1 {
                Image(systemName: "camera").frame(width: 56, height: 56).glassEffect().glassEffectID("camera", in: glass)
                Image(systemName: "photo").frame(width: 56, height: 56).glassEffect().glassEffectID("photo", in: glass)
              }
            }
          }
          .animation(.spring(duration: 1.6, bounce: 0.3), value: step.value)
        }
      },
      SUISample("GlassEffectContainer#toolbar", "glass toolbar on dark", full: true, height: 80) {
        ZStack {
          Color.black
          GlassEffectContainer {
            HStack(spacing: 20) {
              ForEach(["house", "magnifyingglass", "bell", "person"], id: \.self) { Image(systemName: $0).font(.title3) }
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
            .glassEffect()
          }
        }
        .clipShape(.rect(cornerRadius: 12))
      },
    ])
  }
}

private struct SBGradientUsage: View {
  private let sunset = LinearGradient(colors: [.orange, .pink, .purple], startPoint: .leading, endPoint: .trailing)

  var body: some View {
    SBTiles("Gradients as fill, foreground, background", columns: 3, [
      SUISample("LinearGradient#button-background", "button background", height: 70) {
        Text("Continue").font(.headline).foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 10).background(sunset, in: .capsule)
      },
      SUISample("LinearGradient#foreground-text", "foreground text", height: 70) {
        Text("Gradient").font(.system(size: 26, weight: .heavy)).foregroundStyle(sunset)
      },
      SUISample("LinearGradient#symbol", "foreground symbol", height: 70) {
        Image(systemName: "flame.fill").font(.system(size: 40)).foregroundStyle(LinearGradient(colors: [.yellow, .red], startPoint: .top, endPoint: .bottom))
      },
      SUISample("LinearGradient#card-background", "card background", height: 70) {
        VStack(alignment: .leading) { Text("Card").font(.headline); Text("Subtitle").font(.caption) }
          .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(10)
          .background(LinearGradient(colors: [.blue, .teal], startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 14))
      },
      SUISample("LinearGradient#stroke", "stroke", height: 70) {
        RoundedRectangle(cornerRadius: 14).stroke(sunset, lineWidth: 6).padding(4)
      },
      SUISample("LinearGradient#overlay-fade", "overlay fade on photo", height: 70) {
        Image.sbPhoto.resizable().scaledToFill().frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).clipped()
          .overlay(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
          .overlay(alignment: .bottomLeading) { Text("Title").font(.headline).foregroundStyle(.white).padding(6) }
      },
      SUISample("RadialGradient#background", "radial background", height: 70) {
        Text("Radial").font(.headline).frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(RadialGradient(colors: [.yellow, .orange.opacity(0.2)], center: .center, startRadius: 2, endRadius: 70))
      },
      SUISample("RadialGradient#foreground", "radial foreground", height: 70) {
        Circle().fill(RadialGradient(colors: [.white, .blue], center: .topLeading, startRadius: 4, endRadius: 70)).frame(width: 60)
      },
      SUISample("AngularGradient#ring", "angular ring stroke", height: 70) {
        Circle().stroke(AngularGradient(colors: [.red, .yellow, .green, .blue, .red], center: .center), lineWidth: 10).frame(width: 56)
      },
      SUISample("AngularGradient#text", "angular text", height: 70) {
        Text("Spin").font(.system(size: 30, weight: .black)).foregroundStyle(AngularGradient(colors: [.purple, .orange, .purple], center: .center))
      },
      SUISample("EllipticalGradient#background", "elliptical background", height: 70) {
        Color.clear.background(EllipticalGradient(colors: [.mint, .indigo], center: .center), in: .rect(cornerRadius: 14))
      },
      SUISample("EllipticalGradient#capsule", "elliptical capsule", height: 70) {
        Capsule().fill(EllipticalGradient(colors: [.white, .pink], center: .top)).frame(height: 40)
      },
      SUISample("MeshGradient#background", "mesh background", height: 70) {
        Text("Mesh").font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(MeshGradient(width: 2, height: 2, points: [[0, 0], [1, 0], [0, 1], [1, 1]], colors: [.purple, .blue, .orange, .pink]))
      },
      SUISample("LinearGradient#progress", "gradient progress bar", height: 70) {
        Capsule().fill(.gray.opacity(0.2)).frame(height: 14)
          .overlay(alignment: .leading) { Capsule().fill(sunset).frame(width: 80, height: 14) }
      },
      SUISample("background#gradient-safe-area", "full-bleed background", height: 70) {
        Text("Hero").font(.title2.bold()).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(LinearGradient(colors: [.indigo, .black], startPoint: .top, endPoint: .bottom))
      },
    ])
  }
}
