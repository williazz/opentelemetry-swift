/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI

enum SwiftUITextFamily: CoverageFamily {
  static let name = "SwiftUIText"

  static var screens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.text.text", components: ["Text", "LocalizedStringKey", "AttributedString", "Text.DateStyle"],
                     states: [CoverageState("initial"), suiaDark(), suiaLargeType()]) {
        hosting(SampleGrid("Text", [
          SUISample("Text#plain", "plain", height: 40) { Text("Hello, world") },
          SUISample("Text#dark", "white on black", height: 40) {
            Text("Night mode").foregroundStyle(.white).padding(8).frame(maxWidth: .infinity).background(.black)
          },
          SUISample("Text#long", "wrapping paragraph", full: true, height: 80) {
            Text("Session replay rebuilds each frame from the view tree, so a paragraph that wraps across several lines must keep its breaks, its line height and its colour.")
              .frame(maxWidth: .infinity, alignment: .leading)
          },
          SUISample("LocalizedStringKey#markdown", "markdown", full: true, height: 40) {
            Text("**Bold**, *italic*, `code`, ~~struck~~ and [a link](https://example.com)")
              .frame(maxWidth: .infinity, alignment: .leading)
          },
          SUISample("AttributedString#runs", "AttributedString runs", height: 60) { Text(TextSamples.attributed) },
          SUISample("Text#interpolated", "Text in Text", height: 60) {
            Text("\(Text("Red").foregroundStyle(.red)) \(Text("bold").bold()) \(Text("blue").foregroundStyle(.blue).italic())")
          },
          SUISample("Text#verbatim", "verbatim", height: 40) { Text(verbatim: "**not** _markdown_ %@") },
          SUISample("Text.DateStyle#date", "date style, fixed", height: 40) { Text(suiaDate, style: .date).suiaFixedDates() },
          SUISample("Text#symbol", "SF Symbol inline", height: 40) {
            Text("Rated \(Image(systemName: "star.fill")) 4.8").foregroundStyle(.orange)
          },
          SUISample("Text#gradient", "gradient fill", height: 40) {
            Text("Gradient").font(.title.bold())
              .foregroundStyle(LinearGradient(colors: [.purple, .orange], startPoint: .leading, endPoint: .trailing))
          },
          SUISample("Text#scripts", "emoji, CJK, Arabic", height: 40) { Text("🎉🚀 日本語 مرحبا") },
          SUISample("Text#formatted", "number and currency", height: 40) {
            Text(1234.5, format: .currency(code: "USD").locale(suiaLocale))
          },
        ]))
      },
      CoverageScreen(id: "swiftui.text.fonts",
                     components: ["font(_:)", "fontDesign(_:)", "fontWeight(_:)", "fontWidth(_:)", "bold(_:)", "italic(_:)",
                                  "monospaced(_:)", "monospacedDigit()", "dynamicTypeSize(_:)"],
                     states: [CoverageState("initial"), suiaLargeType()]) {
        hosting(SampleGrid("Fonts", [
          SUISample("font#largeTitle", "largeTitle", height: 44) { Text("Large").font(.largeTitle) },
          SUISample("font#caption", "caption2", height: 44) { Text("Caption two").font(.caption2) },
          SUISample("font#system", "system 26 black", height: 44) { Text("Heavy").font(.system(size: 26, weight: .black)) },
          SUISample("font#custom", "custom Georgia", height: 44) { Text("Georgia").font(.custom("Georgia", size: 22)) },
          SUISample("fontDesign#serif", "design serif", height: 44) { Text("Serif text").font(.title2).fontDesign(.serif) },
          SUISample("fontDesign#rounded", "design rounded", height: 44) { Text("Rounded text").font(.title2).fontDesign(.rounded) },
          SUISample("fontWeight#heavy", "weight heavy", height: 44) { Text("Heavy weight").font(.title3).fontWeight(.heavy) },
          SUISample("fontWeight#ultraLight", "weight ultraLight", height: 44) { Text("Ultra light").font(.title3).fontWeight(.ultraLight) },
          SUISample("fontWidth#compressed", "width compressed", height: 44) { Text("Compressed width").font(.title3).fontWidth(.compressed) },
          SUISample("fontWidth#expanded", "width expanded", height: 44) { Text("Expanded").font(.title3).fontWidth(.expanded) },
          SUISample("bold#on", "bold()", height: 44) { Text("Bold body").bold() },
          SUISample("italic#on", "italic()", height: 44) { Text("Italic body").italic() },
          SUISample("monospaced#on", "monospaced()", height: 44) { Text("let x = 42").monospaced() },
          SUISample("monospacedDigit#on", "monospacedDigit()", height: 44) {
            VStack(alignment: .leading, spacing: 0) { Text("1111.11"); Text("8888.88") }.monospacedDigit()
          },
          SUISample("dynamicTypeSize#xSmall", "dynamicTypeSize xSmall", height: 44) { Text("Small type").dynamicTypeSize(.xSmall) },
          SUISample("dynamicTypeSize#accessibility3", "dynamicTypeSize AX3", height: 44) {
            Text("Big type").dynamicTypeSize(.accessibility3)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.text.decoration",
                     components: ["underline(_:pattern:color:)", "strikethrough(_:pattern:color:)", "kerning(_:)", "tracking(_:)",
                                  "baselineOffset(_:)", "textCase(_:)", "textScale(_:isEnabled:)", "allowsTightening(_:)"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Decoration", [
          SUISample("underline#single", "underline", height: 40) { Text("Underlined").underline() },
          SUISample("underline#dash", "dash, orange", height: 40) { Text("Dashed line").underline(pattern: .dash, color: .orange) },
          SUISample("strikethrough#single", "strikethrough", height: 40) { Text("$49.99").strikethrough() },
          SUISample("strikethrough#dot", "dot, red", height: 40) { Text("Dotted strike").strikethrough(pattern: .dot, color: .red) },
          SUISample("kerning#4", "kerning 4", height: 40) { Text("KERNING").kerning(4) },
          SUISample("tracking#-1", "tracking -1", height: 40) { Text("Tight tracking").tracking(-1) },
          SUISample("tracking#6", "tracking 6", height: 40) { Text("WIDE").tracking(6) },
          SUISample("baselineOffset#up", "baselineOffset 8", height: 40) {
            Text("x\(Text("2").baselineOffset(8).font(.caption)) + y")
          },
          SUISample("textCase#upper", "textCase uppercase", height: 40) { Text("Section header").textCase(.uppercase) },
          SUISample("textCase#lower", "textCase lowercase", height: 40) { Text("MIXED Case").textCase(.lowercase) },
          SUISample("textScale#secondary", "textScale secondary", height: 40) {
            Text("Main \(Text("secondary").textScale(.secondary))")
          },
          SUISample("allowsTightening#on", "allowsTightening, narrow", height: 40) {
            Text("Tightened to fit width").allowsTightening(true).lineLimit(1).frame(width: 150)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.text.layout",
                     components: ["lineLimit(_:)", "lineLimit(_:reservesSpace:)", "lineSpacing(_:)", "truncationMode(_:)",
                                  "multilineTextAlignment(_:)", "minimumScaleFactor(_:)", "flipsForRightToLeftLayoutDirection(_:)",
                                  "textRenderer(_:)"],
                     states: [CoverageState("initial"), suiaLargeType()]) {
        hosting(SampleGrid("Text layout", [
          SUISample("lineLimit#2", "lineLimit 2", height: 60) { Text(TextSamples.long).lineLimit(2) },
          SUISample("lineLimit#reservesSpace", "lineLimit 3, reservesSpace", height: 80) {
            Text("Short").lineLimit(3, reservesSpace: true).border(.orange)
          },
          SUISample("lineSpacing#12", "lineSpacing 12", height: 80) { Text("One\nTwo\nThree").lineSpacing(12) },
          SUISample("multilineTextAlignment#center", "alignment center", height: 80) {
            Text("Centred lines\nof unequal\nlength").multilineTextAlignment(.center)
          },
          SUISample("truncationMode#head", "truncation head", height: 30) { Text(TextSamples.long).lineLimit(1).truncationMode(.head) },
          SUISample("truncationMode#middle", "truncation middle", height: 30) { Text(TextSamples.long).lineLimit(1).truncationMode(.middle) },
          SUISample("truncationMode#tail", "truncation tail", height: 30) { Text(TextSamples.long).lineLimit(1).truncationMode(.tail) },
          SUISample("multilineTextAlignment#trailing", "alignment trailing", height: 30) {
            Text("Right\naligned").multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
          },
          SUISample("minimumScaleFactor#half", "minimumScaleFactor 0.4", height: 40) {
            Text("This sentence shrinks to fit one line").font(.title).lineLimit(1).minimumScaleFactor(0.4)
          },
          SUISample("flipsForRightToLeftLayoutDirection#rtl", "RTL flipped arrow", height: 40) {
            HStack {
              Image(systemName: "arrow.right").flipsForRightToLeftLayoutDirection(true)
              Text("Next")
            }
            .font(.title2)
            .environment(\.layoutDirection, .rightToLeft)
          },
          SUISample("textRenderer#wave", "custom TextRenderer", full: true, height: 50) {
            Text("Rendered by a TextRenderer").font(.title2.bold()).textRenderer(SUIAWaveRenderer())
          },
        ]))
      },
      CoverageScreen(id: "swiftui.text.label-link", components: ["Label", "Link"],
                     states: [CoverageState("initial"), suiaDark(), suiaLargeType()]) {
        hosting(SampleGrid("Label and Link", [
          SUISample("Label#default", "default", height: 40) { Label("Favorites", systemImage: "star") },
          SUISample("Label#tint", "orange icon", height: 40) {
            Label { Text("Alerts") } icon: { Image(systemName: "bell.fill").foregroundStyle(.orange) }
          },
          SUISample("Label#customIcon", "custom icon view", height: 40) {
            Label { Text("Online") } icon: { Circle().fill(.green).frame(width: 12, height: 12) }
          },
          SUISample("Label#title", "title font, multicolor", height: 40) {
            Label("Weather", systemImage: "cloud.sun.rain.fill").font(.title2).symbolRenderingMode(.multicolor)
          },
          SUISample("Label#long", "long title", full: true, height: 50) {
            Label("A label whose title is long enough to wrap onto a second line beside its icon", systemImage: "doc.text")
          },
          SUISample("Link#default", "Link", height: 40) { Link("Apple Developer", destination: URL(string: "https://developer.apple.com")!) },
          SUISample("Link#tint", "tint purple", height: 40) {
            Link("Privacy policy", destination: URL(string: "https://example.com/privacy")!).tint(.purple)
          },
          SUISample("Link#label", "Label content", height: 40) {
            Link(destination: URL(string: "https://example.com/docs")!) { Label("Open docs", systemImage: "safari") }
          },
          SUISample("Link#button", "borderedProminent", height: 40) {
            Link("Visit site", destination: URL(string: "https://example.com")!).buttonStyle(.borderedProminent)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.text.input", components: ["TextField", "SecureField", "TextEditor", "focused(_:equals:)"],
                     states: [
                       CoverageState("initial"),
                       CoverageState("focus-field", hold: 4.5) { controller in
                         suiaMarkKeyboard(controller, "focused#keyboard")
                         (controller as? SUIAHostingController)?.step.value = 1
                       },
                       suiaStep(2, "focus-editor", hold: 4.5, animated: false),
                       suiaStep(3, "focus-secure", hold: 4.5, animated: false),
                       suiaStep(0, "dismissed", hold: 4, animated: false),
                     ]) {
        suiaHosting { step in TextInputScreen(step: step) }
      },
    ]
  }
}

private enum TextSamples {
  static let long = "The quick brown fox jumps over the lazy dog while the replay keeps up"

  static var attributed: AttributedString {
    var string = AttributedString("Orange, highlighted and big")
    if let range = string.range(of: "Orange") { string[range].foregroundColor = .orange }
    if let range = string.range(of: "highlighted") { string[range].backgroundColor = .yellow }
    if let range = string.range(of: "big") { string[range].font = .title.bold() }
    return string
  }
}

struct SUIAWaveRenderer: TextRenderer {
  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    for line in layout {
      for run in line {
        for (index, slice) in run.enumerated() {
          var copy = context
          copy.translateBy(x: 0, y: index.isMultiple(of: 2) ? -3 : 3)
          copy.opacity = index % 3 == 0 ? 0.45 : 1
          copy.draw(slice)
        }
      }
    }
  }
}

private struct TextInputScreen: View {
  enum Field: Hashable { case name, notes, password }
  let step: Int
  @State private var name = ""
  @State private var filled = "Jane Appleseed"
  @State private var email = ""
  @State private var notes = "Multi-line field\nthat grows with its text"
  @State private var secret = ""
  @State private var password = "hunter22"
  @State private var editor = "TextEditor holds free-form text and scrolls when it overflows its frame."
  @FocusState private var focus: Field?

  var body: some View {
    SampleGrid("Text input", [
      SUISample("TextField#empty", "placeholder", height: 36) { TextField("Name", text: $name).focused($focus, equals: .name) },
      SUISample("TextField#filled", "with text", height: 36) { TextField("Name", text: $filled) },
      SUISample("TextField#prompt", "prompt, rounded border", height: 36) {
        TextField("Email", text: $email, prompt: Text("you@example.com").foregroundStyle(.orange)).textFieldStyle(.roundedBorder)
      },
      SUISample("TextField#disabled", "disabled", height: 36) { TextField("Disabled", text: $filled).disabled(true) },
      SUISample("TextField#vertical", "axis vertical, lineLimit 2...4", full: true, height: 70) {
        TextField("Notes", text: $notes, axis: .vertical).lineLimit(2 ... 4).textFieldStyle(.roundedBorder)
      },
      SUISample("SecureField#empty", "SecureField empty", height: 36) {
        SecureField("Password", text: $secret).textFieldStyle(.roundedBorder).focused($focus, equals: .password)
      },
      SUISample("SecureField#filled", "SecureField filled", height: 36) { SecureField("Password", text: $password).textFieldStyle(.roundedBorder) },
      SUISample("TextEditor#default", "TextEditor", height: 90) { TextEditor(text: $editor).focused($focus, equals: .notes) },
      SUISample("TextEditor#background", "hidden scroll background", height: 90) {
        TextEditor(text: $editor).scrollContentBackground(.hidden).background(.yellow.opacity(0.3)).font(.callout)
      },
      SUISample("focused#field", "focus follows the state", full: true, height: 30) {
        Text(focus.map { "Focused: " + String(describing: $0) } ?? "Nothing focused").foregroundStyle(.secondary)
      },
    ])
    .ignoresSafeArea(.keyboard)
    .onChange(of: step, initial: true) { _, value in
      focus = [nil, .name, .notes, .password][min(value, 3)]
    }
  }
}
