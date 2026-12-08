/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI
import UIKit

enum SwiftUIControlsFamily: CoverageFamily {
  static let name = "SwiftUIControls"

  static var screens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.controls.button", components: ["Button", "ButtonRole", "DefaultButtonLabel", "disabled(_:)"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Button", [
          SUISample("Button#default", "default", height: 40) { Button("Continue") {} },
          SUISample("Button#symbol", "Label with symbol", height: 40) { Button {} label: { Label("Add item", systemImage: "plus.circle.fill") } },
          SUISample("ButtonRole#destructive", "role destructive, bordered", height: 40) {
            Button("Delete", role: .destructive) {}.buttonStyle(.bordered)
          },
          SUISample("ButtonRole#cancel", "role cancel", height: 40) { Button("Cancel", role: .cancel) {} },
          SUISample("Button#tint", "tint pink, prominent", height: 40) { Button("Buy now") {}.buttonStyle(.borderedProminent).tint(.pink) },
          SUISample("disabled#prominent", "disabled prominent", height: 40) { Button("Submit") {}.buttonStyle(.borderedProminent).disabled(true) },
          SUISample("DefaultButtonLabel#close", "role close", height: 50) { Button(role: .close) {} },
          SUISample("DefaultButtonLabel#confirm", "role confirm", height: 50) { Button(role: .confirm) {} },
          SUISample("Button#long", "long title, bordered", full: true, height: 60) {
            Button("A button whose title is long enough to wrap onto a second line") {}.buttonStyle(.bordered)
          },
          SUISample("Button#dark", "on dark background", height: 50) {
            Button("Night") {}.buttonStyle(.bordered).tint(.white).padding(6).frame(maxWidth: .infinity).background(.black)
          },
          SUISample("Button#image", "image only", height: 50) {
            Button {} label: { Image(systemName: "heart.fill").font(.title) }.tint(.red)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.controls.button-shape", components: ["buttonBorderShape(_:)", "controlSize(_:)"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Button shape and size", [
          SUISample("buttonBorderShape#capsule", "capsule", height: 50) { Button("Capsule") {}.buttonStyle(.borderedProminent).buttonBorderShape(.capsule) },
          SUISample("buttonBorderShape#roundedRectangle", "roundedRectangle 4", height: 50) {
            Button("Rounded") {}.buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 4))
          },
          SUISample("buttonBorderShape#circle", "circle", height: 50) {
            Button {} label: { Image(systemName: "play.fill") }.buttonStyle(.bordered).buttonBorderShape(.circle)
          },
          SUISample("buttonBorderShape#automatic", "automatic", height: 50) { Button("Automatic") {}.buttonStyle(.bordered).buttonBorderShape(.automatic) },
          SUISample("controlSize#mini", "mini", height: 50) { Button("Mini") {}.buttonStyle(.bordered).controlSize(.mini) },
          SUISample("controlSize#small", "small", height: 50) { Button("Small") {}.buttonStyle(.bordered).controlSize(.small) },
          SUISample("controlSize#large", "large", height: 50) { Button("Large") {}.buttonStyle(.borderedProminent).controlSize(.large) },
          SUISample("controlSize#extraLarge", "extraLarge", height: 60) { Button("Extra large") {}.buttonStyle(.borderedProminent).controlSize(.extraLarge) },
          SUISample("controlSize#toggleSmall", "small toggle and stepper", full: true, height: 70) {
            VStack {
              Toggle("Small toggle", isOn: .constant(true))
              Stepper("Small stepper", value: .constant(2))
            }
            .controlSize(.small)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.controls.toggle", components: ["Toggle"],
                     states: [CoverageState("initial"), suiaStep(1, "flip", hold: 4), suiaDark()]) {
        suiaHosting { step in
          SampleGrid("Toggle", [
            SUISample("Toggle#off", "off", height: 40) { Toggle("Wi-Fi", isOn: .constant(false)) },
            SUISample("Toggle#on", "on", height: 40) { Toggle("Wi-Fi", isOn: .constant(true)) },
            SUISample("Toggle#tint", "tint orange", height: 40) { Toggle("Tint", isOn: .constant(true)).tint(.orange) },
            SUISample("Toggle#disabled", "disabled on", height: 40) { Toggle("Locked", isOn: .constant(true)).disabled(true) },
            SUISample("Toggle#label", "Label with symbol", height: 40) {
              Toggle(isOn: .constant(true)) { Label("Airplane", systemImage: "airplane") }
            },
            SUISample("Toggle#animated", "flips on the next state", height: 40) { Toggle("Animated", isOn: .constant(step >= 1)) },
            SUISample("Toggle#long", "long label with subtitle", full: true, height: 60) {
              Toggle(isOn: .constant(false)) {
                Text("Share analytics")
                Text("Send anonymous usage data to improve the app").font(.footnote).foregroundStyle(.secondary)
              }
            },
          ])
        }
      },
      CoverageScreen(id: "swiftui.controls.picker", components: ["Picker", "paletteSelectionEffect(_:)"],
                     states: [CoverageState("initial"),
                              CoverageState("open", gesture: .tap(x: 130, y: 760), hold: 4.5),
                              suiaDark()]) {
        hosting(ZStack {
          SampleGrid("Picker", [
            SUISample("Picker#default", "default (menu)", height: 40) { Picker("Flavor", selection: .constant(1)) { ControlSamples.flavors } },
            SUISample("Picker#labeled", "Label rows", height: 40) {
              Picker(selection: .constant(0)) {
                Label("Car", systemImage: "car").tag(0)
                Label("Walk", systemImage: "figure.walk").tag(1)
              } label: { Text("Mode") }
            },
            SUISample("Picker#disabled", "disabled", height: 40) { Picker("Flavor", selection: .constant(2)) { ControlSamples.flavors }.disabled(true) },
            SUISample("Picker#tint", "tint green", height: 40) { Picker("Flavor", selection: .constant(0)) { ControlSamples.flavors }.tint(.green) },
            SUISample("paletteSelectionEffect#symbolVariant", "palette, fill selected", full: true, height: 50) {
              Picker("Tag", selection: .constant(1)) {
                Image(systemName: "star").tag(0)
                Image(systemName: "heart").tag(1)
                Image(systemName: "bookmark").tag(2)
              }
              .pickerStyle(.palette)
              .paletteSelectionEffect(.symbolVariant(.fill))
            },
          ])
          SUIAPinned(x: 130, y: 760) {
            Picker("Open me", selection: .constant(1)) { ControlSamples.flavors }.coverage("Picker#open")
          }
          SUIAPinned(x: 320, y: 760) {
            Text("tap opens the menu").font(.system(size: 11)).foregroundStyle(.secondary)
          }
        })
      },
      CoverageScreen(id: "swiftui.controls.slider-stepper", components: ["Slider", "Stepper"],
                     states: [CoverageState("initial"), suiaStep(1, "change", hold: 4), suiaDark()]) {
        suiaHosting { step in
          SampleGrid("Slider and Stepper", [
            SUISample("Slider#default", "default 0.4", full: true, height: 40) { Slider(value: .constant(0.4)) },
            SUISample("Slider#labels", "min and max value labels", full: true, height: 40) {
              Slider(value: .constant(0.7)) { Text("Volume") } minimumValueLabel: {
                Image(systemName: "speaker.fill")
              } maximumValueLabel: { Image(systemName: "speaker.wave.3.fill") }
            },
            SUISample("Slider#step", "step 1 in 0...5", full: true, height: 40) { Slider(value: .constant(2), in: 0 ... 5, step: 1) },
            SUISample("Slider#tint", "tint orange", height: 40) { Slider(value: .constant(0.6)).tint(.orange) },
            SUISample("Slider#disabled", "disabled", height: 40) { Slider(value: .constant(0.3)).disabled(true) },
            SUISample("Slider#animated", "moves on the next state", full: true, height: 40) { Slider(value: .constant(step >= 1 ? 0.9 : 0.1)) },
            SUISample("Stepper#default", "value in label", full: true, height: 40) { Stepper("Quantity: \(step >= 1 ? 4 : 3)", value: .constant(3)) },
            SUISample("Stepper#bounds", "at upper bound", height: 40) { Stepper("Max", value: .constant(10), in: 0 ... 10) },
            SUISample("Stepper#disabled", "disabled", height: 40) { Stepper("Off", value: .constant(1)).disabled(true) },
          ])
        }
      },
      CoverageScreen(id: "swiftui.controls.datepicker", components: ["DatePicker"],
                     states: [CoverageState("initial"),
                              CoverageState("open", gesture: .tap(x: 220, y: 780), hold: 4.5),
                              suiaDark()]) {
        hosting(ZStack {
          SampleGrid("DatePicker", [
            SUISample("DatePicker#date", "date", full: true, height: 40) {
              DatePicker("Date", selection: .constant(suiaDate), displayedComponents: .date)
            },
            SUISample("DatePicker#time", "hour and minute", full: true, height: 40) {
              DatePicker("Time", selection: .constant(suiaDate), displayedComponents: .hourAndMinute)
            },
            SUISample("DatePicker#both", "date and time", full: true, height: 40) { DatePicker("Starts", selection: .constant(suiaDate)) },
            SUISample("DatePicker#disabled", "disabled", full: true, height: 40) {
              DatePicker("Ends", selection: .constant(suiaDate), displayedComponents: .date).disabled(true)
            },
            SUISample("DatePicker#range", "in a range, tint red", full: true, height: 40) {
              DatePicker("Deadline", selection: .constant(suiaDate), in: suiaDate..., displayedComponents: .date).tint(.red)
            },
          ])
          SUIAPinned(x: 220, y: 780) {
            DatePicker("Open", selection: .constant(suiaDate), displayedComponents: .date).labelsHidden().coverage("DatePicker#open")
          }
        }
        .suiaFixedDates())
      },
      CoverageScreen(id: "swiftui.controls.multidatepicker", components: ["MultiDatePicker"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("MultiDatePicker", [
          SUISample("MultiDatePicker#default", "three dates", full: true, height: 360) {
            MultiDatePicker("Trips", selection: .constant(ControlSamples.dates), in: ControlSamples.january)
          },
          SUISample("MultiDatePicker#tint", "tint orange, disabled", full: true, height: 360) {
            MultiDatePicker("Trips", selection: .constant(ControlSamples.dates), in: ControlSamples.january).tint(.orange).disabled(true)
          },
        ])
        .suiaFixedDates())
      },
      CoverageScreen(id: "swiftui.controls.progress-gauge", components: ["ProgressView", "DefaultDateProgressLabel", "Gauge"],
                     states: [CoverageState("initial"), suiaStep(1, "advance", hold: 4), suiaDark()], hold: 4) {
        suiaHosting { step in
          SampleGrid("ProgressView and Gauge", [
            SUISample("ProgressView#indeterminate", "indeterminate", height: 40) { ProgressView() },
            SUISample("ProgressView#label", "with label", height: 60) { ProgressView("Loading…") },
            SUISample("ProgressView#determinate", "determinate 0.6", height: 40) { ProgressView(value: 0.6) },
            SUISample("ProgressView#advancing", "0.2 then 0.8", height: 40) { ProgressView(value: step >= 1 ? 0.8 : 0.2) },
            SUISample("ProgressView#labels", "label and value label", full: true, height: 60) {
              ProgressView(value: 0.35) { Text("Downloading") } currentValueLabel: { Text("35%") }
            },
            SUISample("ProgressView#tint", "tint green", height: 40) { ProgressView(value: 0.75).tint(.green) },
            SUISample("DefaultDateProgressLabel#ended", "timer interval, ended", height: 60) {
              ProgressView(timerInterval: suiaDate ... suiaDate.addingTimeInterval(90), countsDown: false)
            },
            SUISample("Gauge#default", "value 0.4", height: 60) { Gauge(value: 0.4) { Text("Battery") } },
            SUISample("Gauge#labels", "current, min and max", height: 60) {
              Gauge(value: 72, in: 0 ... 100) { Text("Speed") } currentValueLabel: { Text("72") } minimumValueLabel: {
                Text("0")
              } maximumValueLabel: { Text("100") }
            },
            SUISample("Gauge#gradient", "gradient tint", full: true, height: 60) {
              Gauge(value: step >= 1 ? 0.85 : 0.3) { Text("Load") }.tint(Gradient(colors: [.green, .yellow, .red]))
            },
          ])
        }
      },
      CoverageScreen(id: "swiftui.controls.menu", components: ["Menu", "ControlGroup"],
                     states: [CoverageState("initial"),
                              CoverageState("open", gesture: .tap(x: 220, y: 780), hold: 4.5),
                              suiaDark()]) {
        hosting(ZStack {
          SampleGrid("Menu and ControlGroup", [
            SUISample("Menu#default", "title", height: 40) { Menu("Options") { ControlSamples.menuItems } },
            SUISample("Menu#symbol", "symbol label", height: 40) {
              Menu { ControlSamples.menuItems } label: { Image(systemName: "ellipsis.circle").font(.title2) }
            },
            SUISample("Menu#primaryAction", "primaryAction", height: 40) { Menu("Save") { ControlSamples.menuItems } primaryAction: {} },
            SUISample("Menu#bordered", "bordered, label", height: 40) {
              Menu { ControlSamples.menuItems } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }.buttonStyle(.bordered)
            },
            SUISample("ControlGroup#default", "two buttons", height: 50) {
              ControlGroup {
                Button {} label: { Image(systemName: "minus") }
                Button {} label: { Image(systemName: "plus") }
              }
            },
            SUISample("ControlGroup#label", "labelled buttons", height: 50) {
              ControlGroup {
                Button("Copy", systemImage: "doc.on.doc") {}
                Button("Paste", systemImage: "doc.on.clipboard") {}
              }
            },
          ])
          SUIAPinned(x: 220, y: 780) {
            Menu { ControlSamples.menuItems } label: { Label("Open menu", systemImage: "chevron.down.circle") }
              .buttonStyle(.bordered)
              .coverage("Menu#open")
          }
        })
      },
      CoverageScreen(id: "swiftui.controls.palette-menu", components: ["paletteSelectionEffect(_:)", "Menu"],
                     states: [CoverageState("initial"), CoverageState("open", gesture: .tap(x: 220, y: 300), hold: 4.5)]) {
        hosting(ZStack {
          SUIAPage("Palette picker in a Menu") { EmptyView() }
          SUIAPinned(x: 220, y: 300) {
            Menu {
              Picker("Color", selection: .constant(1)) {
                Label("Red", systemImage: "circle").tint(.red).tag(0)
                Label("Green", systemImage: "circle").tint(.green).tag(1)
                Label("Blue", systemImage: "circle").tint(.blue).tag(2)
              }
              .pickerStyle(.palette)
              .paletteSelectionEffect(.symbolVariant(.fill))
              Button("Rename", systemImage: "pencil") {}
            } label: {
              Label("Tag", systemImage: "tag")
            }
            .buttonStyle(.bordered)
            .coverage("paletteSelectionEffect#menu")
          }
        })
      },
      CoverageScreen(id: "swiftui.controls.system-buttons", components: ["ShareLink", "PasteButton", "RenameButton"],
                     states: [CoverageState("initial"),
                              CoverageState("share-sheet", hold: 5) { controller in
                                let sheet = UIActivityViewController(activityItems: [URL(string: "https://example.com")!], applicationActivities: nil)
                                controller.present(sheet, animated: true) {
                                  let presented = sheet.presentationController?.presentedView ?? sheet.view!
                                  Coverage.mark(rect: presented.convert(presented.bounds, to: nil), "ShareLink#sheet")
                                }
                              },
                              CoverageState("dismissed") { controller in
                                Coverage.mark(rect: nil, "ShareLink#sheet")
                                controller.presentedViewController?.dismiss(animated: false)
                              },
                              suiaDark()]) {
        hosting(SampleGrid("ShareLink, PasteButton, RenameButton", [
          SUISample("ShareLink#default", "url", height: 40) { ShareLink(item: URL(string: "https://example.com")!) },
          SUISample("ShareLink#label", "custom label, bordered", height: 40) {
            ShareLink(item: "Hello", subject: Text("Greeting"), message: Text("Hi")) {
              Label("Send", systemImage: "paperplane")
            }
            .buttonStyle(.bordered)
          },
          SUISample("ShareLink#iconOnly", "icon only", height: 40) {
            ShareLink(item: URL(string: "https://example.com")!).labelStyle(.iconOnly)
          },
          SUISample("PasteButton#default", "default", height: 50) { PasteButton(payloadType: String.self) { _ in } },
          SUISample("PasteButton#tint", "tint, capsule, icon only", height: 50) {
            PasteButton(payloadType: String.self) { _ in }.tint(.orange).buttonBorderShape(.capsule).labelStyle(.iconOnly)
          },
          SUISample("RenameButton#default", "with renameAction", height: 40) { RenameButton().renameAction {} },
          SUISample("RenameButton#bordered", "bordered", height: 40) { RenameButton().renameAction {}.buttonStyle(.bordered) },
        ]))
      },
    ]
  }
}

enum ControlSamples {
  @ViewBuilder static var flavors: some View {
    Text("Vanilla").tag(0)
    Text("Chocolate").tag(1)
    Text("Strawberry").tag(2)
  }

  @ViewBuilder static var menuItems: some View {
    Button("Copy", systemImage: "doc.on.doc") {}
    Button("Duplicate", systemImage: "plus.square.on.square") {}
    Menu("More") {
      Button("Archive", systemImage: "archivebox") {}
    }
    Divider()
    Button("Delete", systemImage: "trash", role: .destructive) {}
  }

  static var january: Range<Date> {
    let calendar = ControlSamples.calendar
    let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
    return start ..< calendar.date(from: DateComponents(year: 2026, month: 1, day: 31, hour: 12))!
  }

  static var dates: Set<DateComponents> {
    Set([6, 15, 23].map { DateComponents(calendar: calendar, timeZone: suiaUTC, year: 2026, month: 1, day: $0) })
  }

  static var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = suiaUTC
    return calendar
  }
}
