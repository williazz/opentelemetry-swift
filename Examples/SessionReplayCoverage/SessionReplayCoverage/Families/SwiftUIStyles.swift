/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import AuthenticationServices
import SwiftUI

enum SwiftUIStylesFamily: CoverageFamily {
  static let name = "SwiftUIStyles"

  static var screens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.styles.button",
                     components: ["buttonStyle(_:)", "DefaultButtonStyle", "BorderedButtonStyle", "BorderedProminentButtonStyle",
                                  "BorderlessButtonStyle", "PlainButtonStyle", "GlassButtonStyle", "GlassProminentButtonStyle", "ButtonStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Button styles", [
          SUISample("DefaultButtonStyle#default", "automatic", height: 44) { Button("Automatic") {}.buttonStyle(.automatic) },
          SUISample("BorderlessButtonStyle#default", "borderless", height: 44) { Button("Borderless") {}.buttonStyle(.borderless) },
          SUISample("BorderedButtonStyle#default", "bordered", height: 44) { Button("Bordered") {}.buttonStyle(.bordered).suiaCoverage("buttonStyle#bordered") },
          SUISample("BorderedButtonStyle#tint", "bordered, tint red", height: 44) { Button("Bordered") {}.buttonStyle(.bordered).tint(.red) },
          SUISample("BorderedProminentButtonStyle#default", "borderedProminent", height: 44) { Button("Prominent") {}.buttonStyle(.borderedProminent) },
          SUISample("BorderedProminentButtonStyle#disabled", "borderedProminent, disabled", height: 44) {
            Button("Prominent") {}.buttonStyle(.borderedProminent).disabled(true)
          },
          SUISample("PlainButtonStyle#default", "plain", height: 44) { Button("Plain") {}.buttonStyle(.plain) },
          SUISample("ButtonStyle#custom", "custom ButtonStyle", height: 44) { Button("Custom") {}.buttonStyle(SUIAPillButtonStyle()) },
          SUISample("GlassButtonStyle#default", "glass over backdrop", height: 70) {
            ZStack { SUIABackdrop(); Button("Glass") {}.buttonStyle(.glass) }
          },
          SUISample("GlassProminentButtonStyle#default", "glassProminent over backdrop", height: 70) {
            ZStack { SUIABackdrop(); Button("Prominent") {}.buttonStyle(.glassProminent) }
          },
          SUISample("GlassButtonStyle#tint", "glass, tint, symbol", height: 70) {
            ZStack { SUIABackdrop(); Button {} label: { Image(systemName: "heart.fill") }.buttonStyle(.glass).tint(.red).controlSize(.large) }
          },
          SUISample("GlassProminentButtonStyle#plainBackground", "glassProminent, plain background", height: 70) {
            Button("Continue") {}.buttonStyle(.glassProminent).tint(.green)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.button-sizing", components: ["buttonSizing(_:)"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Button sizing", [
          SUISample("buttonSizing#flexible", "flexible, bordered", full: true, height: 50) {
            HStack { Button("Cancel") {}; Button("Save changes") {} }.buttonStyle(.bordered).buttonSizing(.flexible)
          },
          SUISample("buttonSizing#fitted", "fitted, bordered", full: true, height: 50) {
            HStack { Button("Cancel") {}; Button("Save changes") {} }.buttonStyle(.bordered).buttonSizing(.fitted)
          },
          SUISample("buttonSizing#automatic", "automatic, glassProminent", full: true, height: 50) {
            Button("Automatic sizing") {}.buttonStyle(.glassProminent).buttonSizing(.automatic)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.toggle",
                     components: ["toggleStyle(_:)", "DefaultToggleStyle", "SwitchToggleStyle", "ButtonToggleStyle", "ToggleStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Toggle styles", [
          SUISample("DefaultToggleStyle#on", "automatic", height: 40) { Toggle("Automatic", isOn: .constant(true)).toggleStyle(.automatic) },
          SUISample("SwitchToggleStyle#on", "switch", height: 40) { Toggle("Switch", isOn: .constant(true)).toggleStyle(.switch).suiaCoverage("toggleStyle#switch") },
          SUISample("SwitchToggleStyle#tint", "switch, tint orange", height: 40) { Toggle("Tint", isOn: .constant(true)).toggleStyle(.switch).tint(.orange) },
          SUISample("SwitchToggleStyle#off", "switch off", height: 40) { Toggle("Off", isOn: .constant(false)).toggleStyle(.switch) },
          SUISample("ButtonToggleStyle#on", "button on", height: 40) { Toggle("Bold", isOn: .constant(true)).toggleStyle(.button) },
          SUISample("ButtonToggleStyle#off", "button off", height: 40) { Toggle("Italic", isOn: .constant(false)).toggleStyle(.button) },
          SUISample("ButtonToggleStyle#symbol", "button, symbol label", height: 40) {
            Toggle(isOn: .constant(true)) { Image(systemName: "bookmark") }.toggleStyle(.button).tint(.purple)
          },
          SUISample("ToggleStyle#checkbox", "custom checkbox ToggleStyle", height: 40) {
            Toggle("Accept terms", isOn: .constant(true)).toggleStyle(SUIACheckboxToggleStyle())
          },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.picker",
                     components: ["pickerStyle(_:)", "DefaultPickerStyle", "MenuPickerStyle", "SegmentedPickerStyle", "WheelPickerStyle",
                                  "InlinePickerStyle", "PalettePickerStyle", "NavigationLinkPickerStyle", "TabsPickerStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Picker styles", [
          SUISample("DefaultPickerStyle#default", "automatic", height: 36) { Picker("Flavor", selection: .constant(1)) { ControlSamples.flavors }.pickerStyle(.automatic) },
          SUISample("MenuPickerStyle#default", "menu", height: 36) {
            Picker("Flavor", selection: .constant(0)) { ControlSamples.flavors }.pickerStyle(.menu).suiaCoverage("pickerStyle#menu")
          },
          SUISample("SegmentedPickerStyle#three", "segmented", full: true, height: 36) {
            Picker("Flavor", selection: .constant(1)) { ControlSamples.flavors }.pickerStyle(.segmented)
          },
          SUISample("PalettePickerStyle#symbols", "palette", height: 44) {
            Picker("Tag", selection: .constant(1)) {
              Image(systemName: "star").tag(0)
              Image(systemName: "heart").tag(1)
              Image(systemName: "bookmark").tag(2)
            }
            .pickerStyle(.palette)
          },
          SUISample("TabsPickerStyle#default", "tabs (iOS 27)", height: 44) {
            if #available(iOS 27.0, *) {
              Picker("Flavor", selection: .constant(1)) { ControlSamples.flavors }.pickerStyle(.tabs)
            } else {
              Text("Needs iOS 27")
            }
          },
          SUISample("WheelPickerStyle#default", "wheel", height: 150) { Picker("Flavor", selection: .constant(1)) { ControlSamples.flavors }.pickerStyle(.wheel) },
          SUISample("InlinePickerStyle#form", "inline in a Form", height: 150) {
            Form { Picker("Flavor", selection: .constant(2)) { ControlSamples.flavors }.pickerStyle(.inline) }
          },
          SUISample("NavigationLinkPickerStyle#form", "navigationLink in a Form", full: true, height: 110) {
            NavigationStack {
              Form { Picker("Flavor", selection: .constant(0)) { ControlSamples.flavors }.pickerStyle(.navigationLink) }
            }
          },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.datepicker",
                     components: ["datePickerStyle(_:)", "DefaultDatePickerStyle", "CompactDatePickerStyle", "WheelDatePickerStyle",
                                  "GraphicalDatePickerStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("DatePicker styles", [
          SUISample("DefaultDatePickerStyle#default", "automatic", height: 40) {
            DatePicker("Date", selection: .constant(suiaDate), displayedComponents: .date).datePickerStyle(.automatic).labelsHidden()
          },
          SUISample("CompactDatePickerStyle#default", "compact", height: 40) {
            DatePicker("Time", selection: .constant(suiaDate), displayedComponents: .hourAndMinute).datePickerStyle(.compact).labelsHidden()
              .suiaCoverage("datePickerStyle#compact")
          },
          SUISample("WheelDatePickerStyle#default", "wheel", full: true, height: 200) {
            DatePicker("Date", selection: .constant(suiaDate)).datePickerStyle(.wheel).labelsHidden()
          },
          SUISample("GraphicalDatePickerStyle#default", "graphical", full: true, height: 380) {
            DatePicker("Date", selection: .constant(suiaDate), displayedComponents: .date).datePickerStyle(.graphical)
          },
        ])
        .suiaFixedDates())
      },
      CoverageScreen(id: "swiftui.styles.progress",
                     components: ["progressViewStyle(_:)", "DefaultProgressViewStyle", "CircularProgressViewStyle", "LinearProgressViewStyle",
                                  "ProgressViewStyle"],
                     states: [CoverageState("initial"), suiaDark()], hold: 4) {
        hosting(SampleGrid("ProgressView styles", [
          SUISample("DefaultProgressViewStyle#determinate", "automatic, 0.5", height: 40) { ProgressView(value: 0.5).progressViewStyle(.automatic) },
          SUISample("LinearProgressViewStyle#default", "linear, 0.3", height: 40) {
            ProgressView(value: 0.3).progressViewStyle(.linear).suiaCoverage("progressViewStyle#linear")
          },
          SUISample("CircularProgressViewStyle#indeterminate", "circular, spinning", height: 60) { ProgressView().progressViewStyle(.circular) },
          SUISample("CircularProgressViewStyle#determinate", "circular, 0.7", height: 60) { ProgressView(value: 0.7).progressViewStyle(.circular) },
          SUISample("LinearProgressViewStyle#tint", "linear, tint, label", full: true, height: 60) {
            ProgressView("Uploading", value: 0.8).progressViewStyle(.linear).tint(.pink)
          },
          SUISample("ProgressViewStyle#ring", "custom ProgressViewStyle", height: 80) {
            ProgressView(value: 0.65).progressViewStyle(SUIARingProgressStyle())
          },
          SUISample("CircularProgressViewStyle#large", "circular, large, tint", height: 80) {
            ProgressView().progressViewStyle(.circular).controlSize(.large).tint(.orange)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.gauge",
                     components: ["gaugeStyle(_:)", "DefaultGaugeStyle", "LinearCapacityGaugeStyle", "AccessoryCircularGaugeStyle",
                                  "AccessoryCircularCapacityGaugeStyle", "AccessoryLinearGaugeStyle", "AccessoryLinearCapacityGaugeStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Gauge styles", [
          SUISample("DefaultGaugeStyle#default", "automatic", height: 90) { StyleSamples.gauge.gaugeStyle(.automatic) },
          SUISample("LinearCapacityGaugeStyle#default", "linearCapacity", height: 90) {
            StyleSamples.gauge.gaugeStyle(.linearCapacity).suiaCoverage("gaugeStyle#linearCapacity")
          },
          SUISample("AccessoryCircularGaugeStyle#default", "accessoryCircular", height: 80) { StyleSamples.gauge.gaugeStyle(.accessoryCircular) },
          SUISample("AccessoryCircularCapacityGaugeStyle#default", "accessoryCircularCapacity", height: 80) {
            StyleSamples.gauge.gaugeStyle(.accessoryCircularCapacity).tint(.green)
          },
          SUISample("AccessoryLinearGaugeStyle#default", "accessoryLinear", height: 70) { StyleSamples.gauge.gaugeStyle(.accessoryLinear) },
          SUISample("AccessoryLinearCapacityGaugeStyle#default", "accessoryLinearCapacity", height: 70) {
            StyleSamples.gauge.gaugeStyle(.accessoryLinearCapacity)
          },
          SUISample("AccessoryCircularGaugeStyle#gradient", "accessoryCircular, gradient", height: 80) {
            Gauge(value: 0.8) { Image(systemName: "thermometer.medium") } currentValueLabel: { Text("80") }
              .gaugeStyle(.accessoryCircular).tint(Gradient(colors: [.blue, .green, .red]))
          },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.label",
                     components: ["labelStyle(_:)", "DefaultLabelStyle", "IconOnlyLabelStyle", "TitleOnlyLabelStyle", "TitleAndIconLabelStyle",
                                  "LabelStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Label styles", [
          SUISample("DefaultLabelStyle#default", "automatic", height: 40) { Label("Automatic", systemImage: "star.fill").labelStyle(.automatic) },
          SUISample("TitleAndIconLabelStyle#default", "titleAndIcon", height: 40) {
            Label("Title and icon", systemImage: "star.fill").labelStyle(.titleAndIcon).suiaCoverage("labelStyle#titleAndIcon")
          },
          SUISample("IconOnlyLabelStyle#default", "iconOnly", height: 40) { Label("Icon only", systemImage: "star.fill").labelStyle(.iconOnly) },
          SUISample("TitleOnlyLabelStyle#default", "titleOnly", height: 40) { Label("Title only", systemImage: "star.fill").labelStyle(.titleOnly) },
          SUISample("IconOnlyLabelStyle#button", "iconOnly in a bordered button", height: 50) {
            Button {} label: { Label("Share", systemImage: "square.and.arrow.up") }.labelStyle(.iconOnly).buttonStyle(.bordered)
          },
          SUISample("LabelStyle#vertical", "custom vertical LabelStyle", height: 70) {
            Label("Photos", systemImage: "photo.on.rectangle").labelStyle(SUIAVerticalLabelStyle())
          },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.menu-controlgroup",
                     components: ["menuStyle(_:)", "DefaultMenuStyle", "ButtonMenuStyle", "BorderlessButtonMenuStyle", "controlGroupStyle(_:)",
                                  "AutomaticControlGroupStyle", "NavigationControlGroupStyle", "MenuControlGroupStyle",
                                  "CompactMenuControlGroupStyle", "PaletteControlGroupStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Menu and ControlGroup styles", [
          SUISample("DefaultMenuStyle#default", "menu automatic", height: 40) { Menu("Automatic") { ControlSamples.menuItems }.menuStyle(.automatic) },
          SUISample("ButtonMenuStyle#default", "menu button", height: 40) {
            Menu("Button") { ControlSamples.menuItems }.menuStyle(.button).buttonStyle(.bordered).suiaCoverage("menuStyle#button")
          },
          SUISample("BorderlessButtonMenuStyle#default", "menu borderlessButton", height: 40) {
            Menu("Borderless") { ControlSamples.menuItems }.menuStyle(BorderlessButtonMenuStyle())
          },
          SUISample("AutomaticControlGroupStyle#default", "group automatic", height: 50) {
            StyleSamples.controlGroup.controlGroupStyle(.automatic)
          },
          SUISample("NavigationControlGroupStyle#default", "group navigation", height: 50) {
            StyleSamples.controlGroup.controlGroupStyle(.navigation).suiaCoverage("controlGroupStyle#navigation")
          },
          SUISample("MenuControlGroupStyle#default", "group menu", height: 50) { StyleSamples.controlGroup.controlGroupStyle(.menu) },
          SUISample("CompactMenuControlGroupStyle#default", "group compactMenu", height: 50) {
            StyleSamples.controlGroup.controlGroupStyle(.compactMenu)
          },
          SUISample("PaletteControlGroupStyle#default", "group palette", height: 50) { StyleSamples.controlGroup.controlGroupStyle(.palette) },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.text-input",
                     components: ["textFieldStyle(_:)", "DefaultTextFieldStyle", "PlainTextFieldStyle", "RoundedBorderTextFieldStyle",
                                  "BorderedTextFieldStyle", "textEditorStyle(_:)", "AutomaticTextEditorStyle", "PlainTextEditorStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("TextField and TextEditor styles", [
          SUISample("DefaultTextFieldStyle#filled", "automatic", height: 40) { TextField("Name", text: .constant("Automatic")).textFieldStyle(.automatic) },
          SUISample("PlainTextFieldStyle#filled", "plain", height: 40) { TextField("Name", text: .constant("Plain")).textFieldStyle(.plain) },
          SUISample("RoundedBorderTextFieldStyle#filled", "roundedBorder", height: 40) {
            TextField("Name", text: .constant("Rounded")).textFieldStyle(.roundedBorder).suiaCoverage("textFieldStyle#roundedBorder")
          },
          SUISample("RoundedBorderTextFieldStyle#placeholder", "roundedBorder placeholder", height: 40) {
            TextField("Placeholder", text: .constant("")).textFieldStyle(.roundedBorder)
          },
          SUISample("BorderedTextFieldStyle#filled", "bordered (iOS 27)", height: 40) {
            if #available(iOS 27.0, *) {
              TextField("Name", text: .constant("Bordered")).textFieldStyle(.bordered)
            } else {
              Text("Needs iOS 27")
            }
          },
          SUISample("BorderedTextFieldStyle#placeholder", "bordered placeholder (iOS 27)", height: 40) {
            if #available(iOS 27.0, *) {
              TextField("Placeholder", text: .constant("")).textFieldStyle(.bordered)
            } else {
              Text("Needs iOS 27")
            }
          },
          SUISample("AutomaticTextEditorStyle#default", "editor automatic", height: 110) {
            TextEditor(text: .constant(StyleSamples.editorText)).textEditorStyle(.automatic).border(.gray.opacity(0.4))
          },
          SUISample("PlainTextEditorStyle#default", "editor plain", height: 110) {
            TextEditor(text: .constant(StyleSamples.editorText)).textEditorStyle(.plain).border(.gray.opacity(0.4))
              .suiaCoverage("textEditorStyle#plain")
          },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.list",
                     components: ["listStyle(_:)", "DefaultListStyle", "PlainListStyle", "InsetListStyle", "GroupedListStyle",
                                  "InsetGroupedListStyle", "SidebarListStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("List styles", [
          SUISample("DefaultListStyle#default", "automatic", height: 220) { StyleSamples.list.listStyle(.automatic) },
          SUISample("PlainListStyle#default", "plain", height: 220) { StyleSamples.list.listStyle(.plain).suiaCoverage("listStyle#plain") },
          SUISample("InsetListStyle#default", "inset", height: 220) { StyleSamples.list.listStyle(.inset) },
          SUISample("GroupedListStyle#default", "grouped", height: 220) { StyleSamples.list.listStyle(.grouped) },
          SUISample("InsetGroupedListStyle#default", "insetGrouped", height: 220) { StyleSamples.list.listStyle(.insetGrouped) },
          SUISample("SidebarListStyle#default", "sidebar", height: 220) { StyleSamples.list.listStyle(.sidebar) },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.form-groupbox",
                     components: ["formStyle(_:)", "AutomaticFormStyle", "GroupedFormStyle", "ColumnsFormStyle", "groupBoxStyle(_:)",
                                  "DefaultGroupBoxStyle", "GroupBoxStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Form and GroupBox styles", [
          SUISample("AutomaticFormStyle#default", "form automatic", height: 200) { StyleSamples.form.formStyle(.automatic) },
          SUISample("GroupedFormStyle#default", "form grouped", height: 200) { StyleSamples.form.formStyle(.grouped).suiaCoverage("formStyle#grouped") },
          SUISample("ColumnsFormStyle#default", "form columns", full: true, height: 200) { StyleSamples.form.formStyle(.columns) },
          SUISample("DefaultGroupBoxStyle#default", "groupBox automatic", height: 100) {
            GroupBox("Storage") { Text("42 GB used") }.groupBoxStyle(.automatic)
          },
          SUISample("GroupBoxStyle#card", "custom GroupBoxStyle", height: 100) {
            GroupBox("Storage") { Text("42 GB used") }.groupBoxStyle(SUIACardGroupBoxStyle()).suiaCoverage("groupBoxStyle#card")
          },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.disclosure-labeledcontent",
                     components: ["disclosureGroupStyle(_:)", "AutomaticDisclosureGroupStyle", "DisclosureGroupStyle", "labeledContentStyle(_:)",
                                  "AutomaticLabeledContentStyle", "LabeledContentStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("DisclosureGroup and LabeledContent styles", [
          SUISample("AutomaticDisclosureGroupStyle#expanded", "disclosure automatic", height: 90) {
            DisclosureGroup("Details", isExpanded: .constant(true)) { Text("Shown content") }.disclosureGroupStyle(.automatic)
          },
          SUISample("DisclosureGroupStyle#custom", "custom DisclosureGroupStyle", height: 90) {
            DisclosureGroup("Details", isExpanded: .constant(true)) { Text("Shown content") }
              .disclosureGroupStyle(SUIAPlusDisclosureStyle())
              .suiaCoverage("disclosureGroupStyle#custom")
          },
          SUISample("AutomaticLabeledContentStyle#default", "labeled automatic", height: 40) {
            LabeledContent("Version", value: "2.4.1").labeledContentStyle(.automatic)
          },
          SUISample("LabeledContentStyle#stacked", "custom LabeledContentStyle", height: 50) {
            LabeledContent("Version", value: "2.4.1").labeledContentStyle(SUIAStackedLabeledContentStyle())
              .suiaCoverage("labeledContentStyle#stacked")
          },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.table", components: ["tableStyle(_:)", "AutomaticTableStyle", "InsetTableStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Table styles", [
          SUISample("AutomaticTableStyle#default", "automatic", full: true, height: 280) { CollectionSamples.table.tableStyle(.automatic) },
          SUISample("InsetTableStyle#default", "inset", full: true, height: 280) {
            CollectionSamples.table.tableStyle(.inset).suiaCoverage("tableStyle#inset")
          },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.glass",
                     components: ["glassEffect(_:in:)", "interactive(_:)", "glassEffectUnion(id:namespace:)", "glassEffectID(_:in:)",
                                  "glassEffectTransition(_:)"],
                     states: [CoverageState("initial"), suiaStep(1, "morph", hold: 4.5), suiaStep(0, "unmorph", hold: 4.5), suiaDark()]) {
        suiaHosting { step in GlassScreen(step: step) }
      },
      CoverageScreen(id: "swiftui.styles.arrangement",
                     components: ["ArrangementView", "AutomaticArrangementViewStyle", "OverlayArrangementViewStyle", "SplitArrangementViewStyle"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("ArrangementView styles (iOS 27.1)", [
          SUISample("AutomaticArrangementViewStyle#default", "automatic", full: true, height: 130) {
            StyleSamples.arrangement(.automatic).suiaCoverage("ArrangementView#automatic")
          },
          SUISample("OverlayArrangementViewStyle#default", "overlay", full: true, height: 130) { StyleSamples.arrangement(.overlay) },
          SUISample("SplitArrangementViewStyle#default", "split", full: true, height: 130) { StyleSamples.arrangement(.split) },
          SUISample("SplitArrangementViewStyle#vertical", "split, vertical axis", full: true, height: 170) { StyleSamples.arrangement(.splitVertical) },
        ]))
      },
      CoverageScreen(id: "swiftui.styles.sign-in-with-apple", components: ["signInWithAppleButtonStyle(_:)"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Sign in with Apple styles", [
          SUISample("signInWithAppleButtonStyle#black", "black", full: true, height: 50) { StyleSamples.appleButton.signInWithAppleButtonStyle(.black) },
          SUISample("signInWithAppleButtonStyle#white", "white on grey", full: true, height: 70) {
            StyleSamples.appleButton.signInWithAppleButtonStyle(.white).padding(10).background(.gray)
          },
          SUISample("signInWithAppleButtonStyle#whiteOutline", "whiteOutline", full: true, height: 50) {
            StyleSamples.appleButton.signInWithAppleButtonStyle(.whiteOutline)
          },
        ]))
      },
    ]
  }
}

enum StyleSamples {
  static let editorText = "Styles change the editor's chrome, not its text."

  static var gauge: some View {
    Gauge(value: 0.62) { Text("Fuel") } currentValueLabel: { Text("62") } minimumValueLabel: { Text("E") } maximumValueLabel: { Text("F") }
  }

  static var controlGroup: some View {
    ControlGroup {
      Button("Bold", systemImage: "bold") {}
      Button("Italic", systemImage: "italic") {}
      Button("Underline", systemImage: "underline") {}
    } label: {
      Label("Format", systemImage: "textformat")
    }
  }

  static var list: some View {
    List {
      Section("Fruit") {
        Label("Apple", systemImage: "apple.logo")
        Label("Pear", systemImage: "leaf")
      }
      Section("Veg") {
        Label("Carrot", systemImage: "carrot")
      }
    }
  }

  static var form: some View {
    Form {
      Section("Profile") {
        TextField("Name", text: .constant("Jane"))
        Toggle("Public", isOn: .constant(true))
      }
      Section {
        LabeledContent("Plan", value: "Pro")
      }
    }
  }

  static var appleButton: some View {
    SignInWithAppleButton(.signIn) { _ in } onCompletion: { _ in }.frame(height: 44)
  }

  enum Arrangement { case automatic, overlay, split, splitVertical }

  @ViewBuilder
  static func arrangement(_ style: Arrangement) -> some View {
    if #available(iOS 27.1, *) {
      let view = ArrangementView {
        RoundedRectangle(cornerRadius: 12).fill(.blue.gradient).overlay { Text("Primary").foregroundStyle(.white).bold() }
      } secondary: {
        RoundedRectangle(cornerRadius: 12).fill(.orange.gradient).overlay { Text("Secondary").foregroundStyle(.white).bold() }
      }
      switch style {
      case .automatic: view.arrangementViewStyle(.automatic)
      case .overlay: view.arrangementViewStyle(.overlay)
      case .split: view.arrangementViewStyle(.split)
      case .splitVertical: view.arrangementViewStyle(.split.axes(.vertical))
      }
    } else {
      Text("Needs iOS 27.1")
    }
  }
}

struct SUIAPillButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.headline)
      .foregroundStyle(.white)
      .padding(.horizontal, 18)
      .padding(.vertical, 8)
      .background(LinearGradient(colors: [.purple, .pink], startPoint: .leading, endPoint: .trailing), in: .capsule)
      .opacity(configuration.isPressed ? 0.6 : 1)
  }
}

struct SUIACheckboxToggleStyle: ToggleStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack {
      Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square").foregroundStyle(.blue).font(.title2)
      configuration.label
    }
  }
}

struct SUIARingProgressStyle: ProgressViewStyle {
  func makeBody(configuration: Configuration) -> some View {
    ZStack {
      Circle().stroke(.gray.opacity(0.25), lineWidth: 8)
      Circle().trim(from: 0, to: configuration.fractionCompleted ?? 0).stroke(.mint, style: StrokeStyle(lineWidth: 8, lineCap: .round))
        .rotationEffect(.degrees(-90))
      Text("\(Int((configuration.fractionCompleted ?? 0) * 100))%").font(.caption.bold())
    }
    .frame(width: 64, height: 64)
  }
}

struct SUIAVerticalLabelStyle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(spacing: 4) {
      configuration.icon.font(.title)
      configuration.title.font(.caption)
    }
  }
}

struct SUIACardGroupBoxStyle: GroupBoxStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      configuration.label.font(.headline).foregroundStyle(.white)
      configuration.content.foregroundStyle(.white.opacity(0.9))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(.indigo.gradient, in: .rect(cornerRadius: 14))
  }
}

struct SUIAPlusDisclosureStyle: DisclosureGroupStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Image(systemName: configuration.isExpanded ? "minus.circle.fill" : "plus.circle.fill").foregroundStyle(.green)
        configuration.label.bold()
      }
      if configuration.isExpanded { configuration.content.padding(.leading, 26) }
    }
  }
}

struct SUIAStackedLabeledContentStyle: LabeledContentStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      configuration.label.font(.caption).foregroundStyle(.secondary)
      configuration.content.font(.title3.monospacedDigit())
    }
  }
}

private struct GlassScreen: View {
  let step: Int
  @Namespace private var glass

  var body: some View {
    SampleGrid("Liquid Glass", [
      SUISample("glassEffect#regular", "regular capsule", height: 90) {
        ZStack { SUIABackdrop(); Text("Regular").padding(12).glassEffect() }
      },
      SUISample("glassEffect#clear", "clear", height: 90) {
        ZStack { SUIABackdrop(); Text("Clear").padding(12).glassEffect(.clear) }
      },
      SUISample("glassEffect#tint", "tinted, rounded rect", height: 90) {
        ZStack { SUIABackdrop(); Text("Tinted").padding(12).glassEffect(.regular.tint(.green.opacity(0.6)), in: .rect(cornerRadius: 10)) }
      },
      SUISample("interactive#on", "regular.interactive(), circle", height: 90) {
        ZStack { SUIABackdrop(); Image(systemName: "hand.tap.fill").font(.title).frame(width: 60, height: 60).glassEffect(.regular.interactive(), in: .circle) }
      },
      SUISample("glassEffectUnion#pair", "two shapes in one union", full: true, height: 100) {
        ZStack {
          SUIABackdrop()
          GlassEffectContainer(spacing: 20) {
            HStack(spacing: 8) {
              Image(systemName: "pencil").frame(width: 50, height: 50).glassEffect().glassEffectUnion(id: "tools", namespace: glass)
              Image(systemName: "eraser").frame(width: 50, height: 50).glassEffect().glassEffectUnion(id: "tools", namespace: glass)
              Image(systemName: "lasso").frame(width: 50, height: 50).glassEffect()
            }
          }
        }
      },
      SUISample("glassEffectID#morph", "morphs in on the next state", full: true, height: 110) {
        ZStack {
          SUIABackdrop()
          GlassEffectContainer(spacing: 30) {
            HStack(spacing: 30) {
              Image(systemName: "plus").font(.title2).frame(width: 56, height: 56).glassEffect().glassEffectID("plus", in: glass)
              if step >= 1 {
                Image(systemName: "camera").font(.title2).frame(width: 56, height: 56).glassEffect().glassEffectID("camera", in: glass)
                Image(systemName: "photo").font(.title2).frame(width: 56, height: 56).glassEffect().glassEffectID("photo", in: glass)
                  .glassEffectTransition(.materialize)
              }
            }
          }
        }
        .suiaCoverage("glassEffectTransition#materialize")
      },
    ])
  }
}
