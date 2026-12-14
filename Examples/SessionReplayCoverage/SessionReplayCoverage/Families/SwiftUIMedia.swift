/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import AuthenticationServices
import CoreLocationUI
import PassKit
import PhotosUI
import SpriteKit
import SwiftUI
import UIKit

enum SwiftUIMediaFamily: CoverageFamily {
  static let name = "SwiftUIMedia"

  @MainActor static var screens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.media.image", components: ["Image", "resizable", "interpolation", "renderingMode", "antialiased"]) {
        hosting(SBTiles("Image", columns: 3, [
          SUISample("Image#natural", "natural size, clipped", height: 90) { Image.sbPhoto.frame(width: 100, height: 90).clipped() },
          SUISample("resizable#stretch", "resizable stretch", height: 90) { Image.sbPhoto.resizable() },
          SUISample("Image#fit", "aspect fit", height: 90) { Image.sbPhoto.resizable().scaledToFit() },
          SUISample("Image#fill", "aspect fill", height: 90) { Image.sbPhoto.resizable().scaledToFill().frame(width: 110, height: 90).clipped() },
          SUISample("resizable#tile", "resizingMode tile", height: 90) {
            Image(uiImage: SBTinyImage.make(size: 24)).resizable(resizingMode: .tile)
          },
          SUISample("resizable#cap-insets", "capInsets stretch", height: 90) {
            Image(uiImage: SBTinyImage.make(size: 30)).resizable(capInsets: EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
          },
          SUISample("interpolation#none", "interpolation none", height: 90) {
            Image(uiImage: SBTinyImage.make(size: 8)).resizable().interpolation(.none).scaledToFit()
          },
          SUISample("interpolation#high", "interpolation high", height: 90) {
            Image(uiImage: SBTinyImage.make(size: 8)).resizable().interpolation(.high).scaledToFit()
          },
          SUISample("renderingMode#template", "template tinted", height: 90) {
            Image(uiImage: SBTinyImage.make(size: 40)).renderingMode(.template).resizable().scaledToFit().foregroundStyle(.orange)
          },
          SUISample("antialiased#off", "antialiased false", height: 90) {
            Image.sbPhoto.resizable().antialiased(false).scaledToFit().rotationEffect(.degrees(12))
          },
          SUISample("Image#rounded-shadow", "rounded + shadow", height: 90) {
            Image.sbPhoto.resizable().scaledToFill().frame(width: 90, height: 70).clipShape(.rect(cornerRadius: 14)).shadow(radius: 5)
          },
          SUISample("Image#dark-background", "photo on black", height: 90) {
            Color.black.overlay(Image.sbPhoto.resizable().scaledToFit().padding(10))
          },
          SUISample("Image#avatar", "circle avatar", height: 90) {
            Image.sbPhoto.resizable().scaledToFill().frame(width: 76, height: 76).clipShape(.circle).overlay(Circle().stroke(.white, lineWidth: 3)).shadow(radius: 3)
          },
          SUISample("Image#cgimage", "Image(decorative: CGImage)", height: 90) {
            Image(decorative: SBResource.photo.cgImage!, scale: 1).resizable().scaledToFit()
          },
          SUISample("Image#opacity-overlay", "overlay text", height: 90) {
            Image.sbPhoto.resizable().scaledToFill().frame(width: 110, height: 90).clipped()
              .overlay(alignment: .bottomLeading) { Text("Caption").font(.caption.bold()).foregroundStyle(.white).padding(6) }
          },
        ]))
      },
      CoverageScreen(id: "swiftui.media.symbols", components: ["Image", "symbolRenderingMode", "symbolVariant", "imageScale"]) {
        hosting(SBTiles("SF Symbols", columns: 4, [
          SUISample("symbolRenderingMode#monochrome", "monochrome", height: 70) { SBSymbol("cloud.sun.rain.fill").symbolRenderingMode(.monochrome) },
          SUISample("symbolRenderingMode#hierarchical", "hierarchical", height: 70) {
            SBSymbol("cloud.sun.rain.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.blue)
          },
          SUISample("symbolRenderingMode#palette", "palette", height: 70) {
            SBSymbol("cloud.sun.rain.fill").symbolRenderingMode(.palette).foregroundStyle(.gray, .yellow, .blue)
          },
          SUISample("symbolRenderingMode#multicolor", "multicolor", height: 70) { SBSymbol("cloud.sun.rain.fill").symbolRenderingMode(.multicolor) },
          SUISample("symbolVariant#none", "variant none", height: 70) { SBSymbol("heart").symbolVariant(.none) },
          SUISample("symbolVariant#fill", "fill", height: 70) { SBSymbol("heart").symbolVariant(.fill).foregroundStyle(.red) },
          SUISample("symbolVariant#circle-fill", "circle.fill", height: 70) { SBSymbol("heart").symbolVariant(.circle.fill).foregroundStyle(.pink) },
          SUISample("symbolVariant#slash", "slash", height: 70) { SBSymbol("bell").symbolVariant(.slash) },
          SUISample("imageScale#small", "imageScale small", height: 70) { Image(systemName: "star.fill").imageScale(.small) },
          SUISample("imageScale#medium", "medium", height: 70) { Image(systemName: "star.fill").imageScale(.medium) },
          SUISample("imageScale#large", "large", height: 70) { Image(systemName: "star.fill").imageScale(.large) },
          SUISample("Image#variable-value", "variableValue 0.6", height: 70) { Image(systemName: "wifi", variableValue: 0.6).font(.system(size: 36)) },
          SUISample("Image#weight-ultralight", "ultraLight", height: 70) { SBSymbol("gearshape").fontWeight(.ultraLight) },
          SUISample("Image#weight-black", "black", height: 70) { SBSymbol("gearshape").fontWeight(.black) },
          SUISample("Image#tinted-dark", "on dark", height: 70) { Color.black.overlay(SBSymbol("moon.stars.fill").foregroundStyle(.yellow)) },
          SUISample("Image#in-text", "symbol in Text", height: 70) { Text("Rate \(Image(systemName: "star.fill")) 4.5").font(.headline) },
        ]))
      },
      CoverageScreen(id: "swiftui.media.symbol-effects", components: ["symbolEffect", "symbolEffectsRemoved"],
                     states: [SB.state("continuous", 0), SB.state("triggered", 1), SB.state("triggered-again", 2)], hold: 5) {
        stepped { SBSymbolEffectsScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.media.async-image", components: ["AsyncImage"]) {
        hosting(SampleGrid("AsyncImage", [
          SUISample("AsyncImage#default", "file URL, default", height: 140) {
            AsyncImage(url: SBResource.photoURL, scale: 8)
          },
          SUISample("AsyncImage#content-placeholder", "content + placeholder", height: 140) {
            AsyncImage(url: SBResource.photoURL) { image in
              image.resizable().scaledToFill()
            } placeholder: {
              ProgressView()
            }
            .frame(width: 160, height: 140).clipShape(.rect(cornerRadius: 16))
          },
          SUISample("AsyncImage#placeholder", "nil URL placeholder", height: 140) {
            AsyncImage(url: nil) { image in image.resizable() } placeholder: {
              RoundedRectangle(cornerRadius: 16).fill(.gray.opacity(0.25)).overlay(Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary))
            }
          },
          SUISample("AsyncImage#failure", "failure phase", height: 140) {
            AsyncImage(url: URL(fileURLWithPath: "/nonexistent/missing.jpg")) { phase in
              switch phase {
              case let .success(image): image.resizable().scaledToFit()
              case .failure: Label("Failed to load", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
              default: ProgressView()
              }
            }
          },
          SUISample("AsyncImage#transaction", "phase + transaction", full: true, height: 160) {
            AsyncImage(url: SBResource.photoURL, transaction: Transaction(animation: .easeInOut(duration: 1))) { phase in
              if let image = phase.image {
                image.resizable().scaledToFill().transition(.opacity)
              } else {
                Color.gray.opacity(0.2)
              }
            }
            .frame(height: 160).clipShape(.rect(cornerRadius: 16))
          },
        ]))
      },
      CoverageScreen(id: "swiftui.media.system-buttons",
                     components: ["SignInWithAppleButton", "LocationButton", "PhotosPicker", "PayWithApplePayButton", "AddPassToWalletButton",
                                  "VerifyIdentityWithWalletButton"]) {
        hosting(SampleGrid("System buttons", [
          SUISample("SignInWithAppleButton#black", "sign in, black", height: 50) {
            SignInWithAppleButton(.signIn) { _ in } onCompletion: { _ in }.signInWithAppleButtonStyle(.black)
          },
          SUISample("SignInWithAppleButton#white-outline", "continue, whiteOutline", height: 50) {
            SignInWithAppleButton(.continue) { _ in } onCompletion: { _ in }.signInWithAppleButtonStyle(.whiteOutline)
          },
          SUISample("SignInWithAppleButton#white-on-dark", "sign up, white on dark", full: true, height: 70) {
            SignInWithAppleButton(.signUp) { _ in } onCompletion: { _ in }.signInWithAppleButtonStyle(.white)
              .frame(height: 50).padding(10).background(.black)
          },
          SUISample("LocationButton#current", "currentLocation", height: 50) { LocationButton(.currentLocation) {} },
          SUISample("LocationButton#icon-tinted", "icon only, tinted", height: 50) {
            LocationButton {}.labelStyle(.iconOnly).symbolVariant(.fill).tint(.orange).foregroundStyle(.white).clipShape(.circle)
          },
          SUISample("LocationButton#share", "shareMyCurrentLocation", full: true, height: 50) {
            LocationButton(.shareMyCurrentLocation) {}.cornerRadius(25)
          },
          SUISample("PhotosPicker#label", "PhotosPicker label", height: 50) {
            PhotosPicker(selection: .constant(nil), matching: .images) { Label("Choose photo", systemImage: "photo.on.rectangle") }
              .buttonStyle(.bordered)
          },
          SUISample("PhotosPicker#symbol", "PhotosPicker symbol", height: 50) {
            PhotosPicker(selection: .constant([]), maxSelectionCount: 3, matching: .images) { Image(systemName: "plus.circle.fill").font(.largeTitle) }
          },
          SUISample("PayWithApplePayButton#buy", "Apple Pay buy", height: 50) { PayWithApplePayButton(.buy) {} },
          SUISample("PayWithApplePayButton#plain", "Apple Pay plain", height: 50) { PayWithApplePayButton(.plain) {}.payWithApplePayButtonStyle(.whiteOutline) },
          SUISample("AddPassToWalletButton#default", "Add to Wallet", height: 50) { AddPassToWalletButton {} },
          SUISample("VerifyIdentityWithWalletButton#default", "Verify identity", height: 50) { VerifyIdentityWithWalletButton {} },
        ]))
      },
      CoverageScreen(id: "swiftui.media.content-unavailable", components: ["ContentUnavailableView"]) {
        hosting(SampleGrid("ContentUnavailableView", [
          SUISample("ContentUnavailableView#search", ".search", height: 200) { ContentUnavailableView.search },
          SUISample("ContentUnavailableView#search-text", ".search(text:)", height: 200) { ContentUnavailableView.search(text: "Mango") },
          SUISample("ContentUnavailableView#custom-actions", "label, description, actions", full: true, height: 260) {
            ContentUnavailableView {
              Label("No Mail", systemImage: "tray.fill")
            } description: {
              Text("New mail you receive appears here. A longer description wraps onto a second line.")
            } actions: {
              Button("Refresh") {}.buttonStyle(.borderedProminent)
            }
          },
          SUISample("ContentUnavailableView#dark", "on dark background", full: true, height: 150) {
            ContentUnavailableView("Offline", systemImage: "wifi.slash", description: Text("Check your connection."))
              .background(.black).environment(\.colorScheme, .dark)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.media.sprite", components: ["SpriteView"], hold: 4.5) {
        hosting(SampleGrid("SpriteView", [
          SUISample("SpriteView#scene", "SKScene spinning nodes", full: true, height: 300) { SpriteView(scene: SBSpriteScene.make(transparent: false)) },
          SUISample("SpriteView#transparent", "allowsTransparency", full: true, height: 200) {
            SpriteView(scene: SBSpriteScene.make(transparent: true), options: [.allowsTransparency])
              .background(LinearGradient(colors: [.orange, .pink], startPoint: .top, endPoint: .bottom))
          },
        ]))
      },
    ]
      + SwiftUIMediaFamily.chartScreens + SwiftUIMediaFamily.mapWebScreens + SwiftUIMediaFamily.chart3DScreens
  }
}

private struct SBSymbol: View {
  let name: String
  init(_ name: String) { self.name = name }
  var body: some View { Image(systemName: name).font(.system(size: 36)) }
}

private enum SBTinyImage {
  @MainActor static func make(size: CGFloat) -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
      UIColor.systemBlue.setFill()
      context.fill(CGRect(x: 0, y: 0, width: size, height: size))
      UIColor.systemYellow.setFill()
      context.fill(CGRect(x: 0, y: 0, width: size / 2, height: size / 2))
      context.fill(CGRect(x: size / 2, y: size / 2, width: size / 2, height: size / 2))
      UIColor.white.setFill()
      UIBezierPath(ovalIn: CGRect(x: size * 0.3, y: size * 0.3, width: size * 0.4, height: size * 0.4)).fill()
    }
  }
}

private struct SBSymbolEffectsScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    SBTiles("symbolEffect", columns: 3, [
      SUISample("symbolEffect#bounce", "bounce (value)", height: 90) {
        SBSymbol("arrow.down.circle.fill").foregroundStyle(.blue).symbolEffect(.bounce, options: .repeat(3), value: step.value)
      },
      SUISample("symbolEffect#pulse", "pulse continuous", height: 90) {
        SBSymbol("heart.fill").foregroundStyle(.red).symbolEffect(.pulse, options: .repeat(.continuous), isActive: true)
      },
      SUISample("symbolEffect#variable-color", "variableColor iterative", height: 90) {
        SBSymbol("wifi").symbolEffect(.variableColor.iterative.reversing, options: .repeat(.continuous), isActive: true)
      },
      SUISample("symbolEffect#rotate", "rotate", height: 90) {
        SBSymbol("arrow.trianglehead.2.clockwise").symbolEffect(.rotate, options: .repeat(.continuous), isActive: true)
      },
      SUISample("symbolEffect#breathe", "breathe", height: 90) {
        SBSymbol("brain.head.profile").foregroundStyle(.pink).symbolEffect(.breathe, options: .repeat(.continuous), isActive: true)
      },
      SUISample("symbolEffect#wiggle", "wiggle", height: 90) {
        SBSymbol("bell.fill").foregroundStyle(.orange).symbolEffect(.wiggle, options: .repeat(.continuous), isActive: true)
      },
      SUISample("symbolEffect#scale-up", "scale.up active", height: 90) {
        SBSymbol("star.fill").foregroundStyle(.yellow).symbolEffect(.scale.up, isActive: step.value == 1)
      },
      SUISample("symbolEffect#disappear", "disappear", height: 90) {
        SBSymbol("cloud.fill").foregroundStyle(.gray).symbolEffect(.disappear, isActive: step.value == 1)
      },
      SUISample("symbolEffect#replace", "replace", height: 90) {
        SBSymbol(["play.fill", "pause.fill", "stop.fill"][min(step.value, 2)]).contentTransition(.symbolEffect(.replace.downUp))
      },
      SUISample("symbolEffect#draw-on", "drawOn", height: 90) {
        SBSymbol("signature").symbolEffect(.drawOn, isActive: step.value != 1)
      },
      SUISample("symbolEffectsRemoved#pulse", "symbolEffectsRemoved", height: 90) {
        SBSymbol("heart.fill").foregroundStyle(.red).symbolEffect(.pulse, options: .repeat(.continuous), isActive: true).symbolEffectsRemoved()
      },
      SUISample("symbolEffect#by-layer", "variableColor cumulative", height: 90) {
        SBSymbol("speaker.wave.3.fill").symbolEffect(.variableColor.cumulative, options: .repeat(.continuous), isActive: true)
      },
    ])
    .animation(.default, value: step.value)
  }
}

private enum SBSpriteScene {
  @MainActor static func make(transparent: Bool) -> SKScene {
    let scene = SKScene(size: CGSize(width: 384, height: 300))
    scene.scaleMode = .resizeFill
    scene.backgroundColor = transparent ? .clear : UIColor(red: 0.1, green: 0.12, blue: 0.25, alpha: 1)
    let square = SKShapeNode(rectOf: CGSize(width: 70, height: 70), cornerRadius: 12)
    square.fillColor = .systemOrange
    square.strokeColor = .white
    square.lineWidth = 3
    square.position = CGPoint(x: 120, y: 140)
    square.run(.repeatForever(.rotate(byAngle: .pi, duration: 1.5)))
    scene.addChild(square)
    let ball = SKShapeNode(circleOfRadius: 26)
    ball.fillColor = .systemTeal
    ball.position = CGPoint(x: 270, y: 80)
    ball.run(.repeatForever(.sequence([.moveBy(x: 0, y: 120, duration: 0.8), .moveBy(x: 0, y: -120, duration: 0.8)])))
    scene.addChild(ball)
    let label = SKLabelNode(text: "SpriteKit")
    label.fontName = "Helvetica-Bold"
    label.fontSize = 28
    label.fontColor = .white
    label.position = CGPoint(x: 192, y: 30)
    scene.addChild(label)
    return scene
  }
}
