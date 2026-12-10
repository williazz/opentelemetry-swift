/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI
import UIKit

extension SwiftUIGraphicsFamily {
  @MainActor static var effectScreens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.graphics.shadow-blur-mask", components: ["shadow", "ShadowStyle", "blur", "mask", "clipShape", "clipped", "border"]) {
        hosting(SBTiles("Shadow, blur, mask, clip", columns: 3, [
          SUISample("shadow#drop", "shadow r8", height: 80) {
            RoundedRectangle(cornerRadius: 14).fill(.white).shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 4).padding(10)
          },
          SUISample("shadow#colored", "colored shadow", height: 80) {
            Circle().fill(.orange).shadow(color: .orange, radius: 12).padding(12)
          },
          SUISample("ShadowStyle#inner", "inner shadow", height: 80) {
            RoundedRectangle(cornerRadius: 16).fill(.blue.shadow(.inner(color: .black.opacity(0.6), radius: 6, x: 3, y: 3))).padding(6)
          },
          SUISample("ShadowStyle#drop-style", "drop ShadowStyle", height: 80) {
            Text("Shadow").font(.title2.bold()).foregroundStyle(.green.shadow(.drop(color: .black.opacity(0.5), radius: 2, x: 2, y: 2)))
          },
          SUISample("blur#r4", "blur 4", height: 80) { Image.sbPhoto.resizable().scaledToFill().blur(radius: 4).clipped() },
          SUISample("blur#opaque", "blur opaque", height: 80) { Image.sbPhoto.resizable().scaledToFill().blur(radius: 8, opaque: true).clipped() },
          SUISample("mask#gradient", "mask gradient", height: 80) {
            Image.sbPhoto.resizable().scaledToFill().clipped()
              .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
          },
          SUISample("mask#text", "mask text", height: 80) {
            LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing)
              .mask { Text("MASK").font(.system(size: 36, weight: .black)) }
          },
          SUISample("clipShape#circle", "clipShape circle", height: 80) { Image.sbPhoto.resizable().scaledToFill().frame(width: 80, height: 80).clipShape(.circle) },
          SUISample("clipShape#even-odd", "clipShape eoFill", height: 80) {
            Color.purple.clipShape(SBRing(), style: FillStyle(eoFill: true))
          },
          SUISample("clipped#overflow", "clipped", height: 80) {
            Text("Overflowing text that is clipped at the frame").font(.title).fixedSize().frame(width: 100, height: 40).clipped().border(.gray)
          },
          SUISample("border#red", "border 3", height: 80) { Text("Border").padding().border(.red, width: 3) },
          SUISample("shadow#text", "text shadow", height: 80) { Text("Aa").font(.system(size: 40, weight: .bold)).shadow(color: .blue, radius: 0, x: 3, y: 3) },
          SUISample("blur#text", "blurred text", height: 80) { Text("Blurred").font(.title2.bold()).blur(radius: 2) },
          SUISample("clipShape#rounded-dark", "clip on dark", height: 80) {
            Color.black.overlay(Image.sbPhoto.resizable().scaledToFill().frame(width: 70, height: 60).clipShape(.rect(cornerRadius: 14)))
          },
        ]))
      },
      CoverageScreen(id: "swiftui.graphics.composite-redaction",
                     components: ["compositingGroup", "drawingGroup", "opacity", "hidden", "redacted", "unredacted", "privacySensitive"]) {
        hosting(SBTiles("Compositing and redaction", columns: 3, [
          SUISample("opacity#no-group", "opacity, no group", height: 84) { SBOverlapping().opacity(0.5) },
          SUISample("compositingGroup#opacity", "compositingGroup", height: 84) { SBOverlapping().compositingGroup().opacity(0.5) },
          SUISample("drawingGroup#offscreen", "drawingGroup", height: 84) {
            ZStack { ForEach(0 ..< 8, id: \.self) { Circle().stroke(Color(hue: Double($0) / 8, saturation: 0.8, brightness: 0.9), lineWidth: 3).padding(CGFloat($0) * 4) } }
              .drawingGroup()
          },
          SUISample("opacity#40", "opacity 0.4", height: 84) { RoundedRectangle(cornerRadius: 12).fill(.blue).opacity(0.4) },
          SUISample("opacity#text", "opacity text", height: 84) { Text("Faded").font(.title.bold()).opacity(0.3) },
          SUISample("hidden#middle", "hidden()", height: 84) {
            HStack { Circle().fill(.red); Circle().fill(.green).hidden(); Circle().fill(.blue) }
          },
          SUISample("redacted#placeholder", "redacted placeholder", height: 84) {
            SBCard().redacted(reason: .placeholder)
          },
          SUISample("unredacted#title", "unredacted inside", height: 84) {
            VStack(alignment: .leading) {
              Text("Always visible").font(.headline).unredacted()
              Text("This line is a placeholder")
              Text("And so is this one")
            }
            .redacted(reason: .placeholder)
          },
          SUISample("privacySensitive#card", "privacySensitive", height: 84) {
            VStack(alignment: .leading) {
              Text("Card").font(.headline)
              Text("4111 1111 1111 1234").privacySensitive()
            }
            .redacted(reason: .privacy)
          },
          SUISample("redacted#image", "redacted symbol", height: 84) {
            Label("Photos", systemImage: "photo.fill").font(.title3).redacted(reason: .placeholder)
          },
          SUISample("compositingGroup#shadow", "group + shadow", height: 84) {
            SBOverlapping().compositingGroup().shadow(color: .black.opacity(0.5), radius: 4, x: 3, y: 3)
          },
          SUISample("drawingGroup#gradient-text", "drawingGroup text", height: 84) {
            Text("Metal").font(.system(size: 32, weight: .heavy)).foregroundStyle(.orange.gradient).drawingGroup()
          },
        ]))
      },
      CoverageScreen(id: "swiftui.graphics.blend-modes", components: ["blendMode"]) {
        hosting(SBTiles("blendMode", columns: 4, SBBlend.all.map { name, mode in
          SUISample("blendMode#\(name)", name, height: 62) {
            ZStack {
              Image.sbPhoto.resizable().scaledToFill().frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).clipped()
              LinearGradient(colors: [.blue, .yellow, .red], startPoint: .leading, endPoint: .trailing).blendMode(mode)
            }
            .compositingGroup()
          }
        }))
      },
      CoverageScreen(id: "swiftui.graphics.color-controls",
                     components: ["brightness", "contrast", "saturation", "hueRotation", "grayscale", "colorInvert", "colorMultiply", "luminanceToAlpha"]) {
        hosting(SBTiles("Color controls", columns: 3, [
          SUISample("Image#original", "original", height: 90) { SBPhotoTile() },
          SUISample("brightness#0.3", "brightness 0.3", height: 90) { SBPhotoTile().brightness(0.3) },
          SUISample("brightness#-0.3", "brightness -0.3", height: 90) { SBPhotoTile().brightness(-0.3) },
          SUISample("contrast#1.8", "contrast 1.8", height: 90) { SBPhotoTile().contrast(1.8) },
          SUISample("contrast#0.4", "contrast 0.4", height: 90) { SBPhotoTile().contrast(0.4) },
          SUISample("saturation#0", "saturation 0", height: 90) { SBPhotoTile().saturation(0) },
          SUISample("saturation#2", "saturation 2", height: 90) { SBPhotoTile().saturation(2) },
          SUISample("hueRotation#120", "hueRotation 120°", height: 90) { SBPhotoTile().hueRotation(.degrees(120)) },
          SUISample("grayscale#1", "grayscale 1", height: 90) { SBPhotoTile().grayscale(1) },
          SUISample("colorInvert#photo", "colorInvert", height: 90) { SBPhotoTile().colorInvert() },
          SUISample("colorMultiply#orange", "colorMultiply", height: 90) { SBPhotoTile().colorMultiply(.orange) },
          SUISample("luminanceToAlpha#gradient", "luminanceToAlpha", height: 90) {
            ZStack {
              Color.red
              LinearGradient(colors: [.white, .black], startPoint: .leading, endPoint: .trailing).luminanceToAlpha()
            }
          },
          SUISample("grayscale#symbols", "grayscale symbol", height: 90) {
            Image(systemName: "cloud.sun.rain.fill").symbolRenderingMode(.multicolor).font(.system(size: 50)).grayscale(1)
          },
          SUISample("hueRotation#gradient", "hue on gradient", height: 90) {
            LinearGradient(colors: [.red, .yellow], startPoint: .leading, endPoint: .trailing).hueRotation(.degrees(200))
          },
          SUISample("colorInvert#text", "inverted text", height: 90) {
            Text("Invert").font(.title.bold()).frame(maxWidth: .infinity, maxHeight: .infinity).background(.yellow).colorInvert()
          },
        ]))
      },
      CoverageScreen(id: "swiftui.graphics.transforms",
                     components: ["rotationEffect", "scaleEffect", "offset", "rotation3DEffect", "projectionEffect", "transformEffect", "visualEffect",
                                  "aspectRatio", "scaledToFit", "scaledToFill"]) {
        hosting(SBTiles("Transforms", columns: 3, [
          SUISample("rotationEffect#30", "rotation 30°", height: 90) { SBLabelTile("Rotate").rotationEffect(.degrees(30)) },
          SUISample("rotationEffect#anchor", "rotation anchor", height: 90) { SBLabelTile("Anchor").rotationEffect(.degrees(-20), anchor: .bottomLeading) },
          SUISample("scaleEffect#xy", "scale x1.3 y0.6", height: 90) { SBLabelTile("Scale").scaleEffect(x: 1.3, y: 0.6) },
          SUISample("scaleEffect#mirror", "scale x -1", height: 90) { SBLabelTile("Mirror").scaleEffect(x: -1, y: 1) },
          SUISample("offset#xy", "offset 14,10", height: 90) { SBLabelTile("Offset").offset(x: 14, y: 10) },
          SUISample("rotation3DEffect#y45", "3D y 45°", height: 90) { SBPhotoTile().rotation3DEffect(.degrees(45), axis: (x: 0, y: 1, z: 0)) },
          SUISample("rotation3DEffect#x60", "3D x 60°", height: 90) {
            SBLabelTile("3D").rotation3DEffect(.degrees(60), axis: (x: 1, y: 0, z: 0), anchor: .center, perspective: 0.8)
          },
          SUISample("projectionEffect#perspective", "projection", height: 90) {
            SBPhotoTile().projectionEffect(ProjectionTransform(CATransform3D(m11: 1, m12: 0, m13: 0, m14: 0.004, m21: 0, m22: 1, m23: 0, m24: 0,
                                                                              m31: 0, m32: 0, m33: 1, m34: 0, m41: 0, m42: 0, m43: 0, m44: 1)))
          },
          SUISample("transformEffect#skew", "transformEffect", height: 90) {
            SBLabelTile("Skew").transformEffect(CGAffineTransform(a: 1, b: 0.2, c: -0.3, d: 1, tx: 10, ty: 0))
          },
          SUISample("visualEffect#position-hue", "visualEffect", height: 90) {
            SBPhotoTile().visualEffect { content, proxy in
              content.hueRotation(.degrees(proxy.frame(in: .global).minY)).scaleEffect(0.85)
            }
          },
          SUISample("aspectRatio#fit-16-9", "aspectRatio 16:9 fit", height: 90) {
            Image.sbPhoto.resizable().aspectRatio(16 / 9, contentMode: .fit).border(.gray)
          },
          SUISample("aspectRatio#fill", "aspectRatio fill", height: 90) {
            Image.sbPhoto.resizable().aspectRatio(contentMode: .fill).frame(width: 80, height: 80).clipped()
          },
          SUISample("scaledToFit#photo", "scaledToFit", height: 90) { Image.sbPhoto.resizable().scaledToFit().background(.gray.opacity(0.2)) },
          SUISample("scaledToFill#photo", "scaledToFill clipped", height: 90) {
            Image.sbPhoto.resizable().scaledToFill().frame(width: 100, height: 90).clipped()
          },
          SUISample("scaledToFit#symbol", "symbol scaledToFit", height: 90) {
            Image(systemName: "airplane").resizable().scaledToFit().foregroundStyle(.blue).padding(8)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.graphics.shaders", components: ["colorEffect", "distortionEffect", "layerEffect", "Shader"]) {
        hosting(SampleGrid("Metal shader effects", [
          SUISample("colorEffect#stripes", "colorEffect stripes", height: 150) {
            SBPhotoTile().colorEffect(ShaderLibrary.sbStripes(.float(8)))
          },
          SUISample("distortionEffect#wave", "distortionEffect wave", height: 150) {
            SBPhotoTile().distortionEffect(ShaderLibrary.sbWave(.float(8)), maxSampleOffset: CGSize(width: 0, height: 8))
          },
          SUISample("layerEffect#pixelate", "layerEffect pixelate", height: 150) {
            SBPhotoTile().layerEffect(ShaderLibrary.sbPixelate(.float(10)), maxSampleOffset: .zero)
          },
          SUISample("Shader#fill", "Shader as ShapeStyle", height: 150) {
            RoundedRectangle(cornerRadius: 18).fill(ShaderLibrary.sbChecker(.color(.blue), .color(.yellow), .float(14)))
          },
          SUISample("colorEffect#text", "colorEffect on text", height: 150) {
            Text("Shader").font(.system(size: 44, weight: .black)).foregroundStyle(.orange).colorEffect(ShaderLibrary.sbStripes(.float(4)))
          },
          SUISample("distortionEffect#symbol", "distortion on symbol", height: 150) {
            Image(systemName: "flag.fill").font(.system(size: 70)).foregroundStyle(.red)
              .padding(10)
              .distortionEffect(ShaderLibrary.sbWave(.float(6)), maxSampleOffset: CGSize(width: 0, height: 6))
          },
        ]))
      },
    ]
  }
}

private enum SBBlend {
  static let all: [(String, BlendMode)] = [
    ("normal", .normal), ("multiply", .multiply), ("screen", .screen), ("overlay", .overlay), ("darken", .darken), ("lighten", .lighten),
    ("colorDodge", .colorDodge), ("colorBurn", .colorBurn), ("softLight", .softLight), ("hardLight", .hardLight), ("difference", .difference),
    ("exclusion", .exclusion), ("hue", .hue), ("saturation", .saturation), ("color", .color), ("luminosity", .luminosity),
    ("sourceAtop", .sourceAtop), ("destinationOver", .destinationOver), ("destinationOut", .destinationOut), ("plusDarker", .plusDarker),
    ("plusLighter", .plusLighter),
  ]
}

private struct SBRing: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path(ellipseIn: rect.insetBy(dx: 4, dy: 4))
    path.addEllipse(in: rect.insetBy(dx: rect.width * 0.3, dy: rect.height * 0.3))
    return path
  }
}

private struct SBOverlapping: View {
  var body: some View {
    ZStack {
      Circle().fill(.red).frame(width: 56, height: 56).offset(x: -16)
      Circle().fill(.blue).frame(width: 56, height: 56).offset(x: 16)
    }
  }
}

private struct SBCard: View {
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "person.crop.circle.fill").font(.largeTitle).foregroundStyle(.blue)
      VStack(alignment: .leading) {
        Text("Jane Appleseed").font(.headline)
        Text("Online").font(.caption)
      }
    }
  }
}

struct SBPhotoTile: View {
  var body: some View {
    Image.sbPhoto.resizable().scaledToFill().frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).clipped()
      .clipShape(.rect(cornerRadius: 10))
  }
}

struct SBLabelTile: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View {
    Text(text).font(.headline).foregroundStyle(.white).frame(width: 90, height: 56).background(.orange.gradient, in: .rect(cornerRadius: 12))
  }
}
