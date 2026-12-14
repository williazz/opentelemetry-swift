/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI
import UIKit

enum SwiftUIPresentationFamily: CoverageFamily {
  static let name = "SwiftUIPresentation"

  @MainActor static var screens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.presentation.sheet",
                     components: ["sheet", "presentationDetents", "presentationDragIndicator", "presentationBackground", "presentationCornerRadius",
                                  "presentationBackgroundInteraction", "presentationContentInteraction", "presentationSizing",
                                  "presentationPlacement", "dismissalConfirmationDialog"],
                     states: [
                       SB.state("base", 0),
                       SB.state("medium", 1, hold: 4.5, present: true),
                       SB.state("custom", 2, hold: 4.5, present: true),
                       SB.state("background-view", 3, hold: 4.5, present: true),
                       SB.state("item-form", 4, hold: 4.5, present: true, keepsPresented: true),
                       SB.state("dismiss-attempt", 4, hold: 5, gesture: .swipe(x: 220, y: 400, direction: "down"), after: 0.3,
                                presented: "dismissalConfirmationDialog#sheet"),
                       SB.state("dismissed", 0, present: true),
                     ]) {
        stepped { SBSheetScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.presentation.full-screen-cover", components: ["fullScreenCover"],
                     states: [SB.state("base", 0), SB.state("cover", 1, hold: 4.5, present: true), SB.state("cover-item", 2, hold: 4.5, present: true)]) {
        stepped { SBCoverScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.presentation.popover", components: ["popover", "presentationCompactAdaptation"],
                     states: [
                       SB.state("base", 0),
                       SB.state("popover-top", 1, hold: 4.5, present: true, presented: "popover#controller-top"),
                       SB.state("popover-item", 2, hold: 4.5, present: true, presented: "popover#controller-bottom"),
                       SB.state("popover-as-sheet", 3, hold: 4.5, present: true),
                     ]) {
        stepped { SBPopoverScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.presentation.alert", components: ["alert"],
                     states: [
                       SB.state("base", 0),
                       SB.state("title-only", 1, hold: 4, present: true, after: 1.0, presented: "alert#title-only"),
                       SB.state("message", 2, hold: 4, present: true, after: 1.0, presented: "alert#message"),
                       SB.state("presenting", 3, hold: 4, present: true, after: 1.0, presented: "alert#presenting"),
                       SB.state("text-field", 4, hold: 4.5, present: true, after: 1.0, presented: "alert#text-field"),
                       SB.state("error", 5, hold: 4, present: true, after: 1.0, presented: "alert#error"),
                       SB.state("many-actions", 6, hold: 4, present: true, after: 1.0, presented: "alert#many-actions"),
                       SB.state("dismissed", 0, present: true),
                     ]) {
        stepped { SBAlertScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.presentation.confirmation-dialog", components: ["confirmationDialog", "dialogIcon", "dialogSuppressionToggle"],
                     states: [
                       SB.state("base", 0),
                       SB.state("title-message", 1, hold: 4, present: true, after: 1.0, presented: "confirmationDialog#title-message"),
                       SB.state("no-title", 2, hold: 4, present: true, after: 1.0, presented: "confirmationDialog#no-title"),
                       SB.state("presenting-icon", 3, hold: 4, present: true, after: 1.0, presented: "confirmationDialog#presenting-icon"),
                       SB.state("suppression", 4, hold: 4, present: true, after: 1.0, presented: "confirmationDialog#suppression-toggle"),
                       SB.state("dismissed", 0, present: true),
                     ]) {
        stepped { SBDialogScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.presentation.context-menu", components: ["contextMenu"],
                     states: [
                       SB.state("base", 0),
                       SB.state("menu-items", 1, hold: 5, gesture: .longPress(x: 220, y: 300, seconds: 1.2)),
                       SB.state("preview", 2, hold: 5, gesture: .longPress(x: 220, y: 560, seconds: 1.2)),
                       SB.state("selection", 3, hold: 5, gesture: .longPress(x: 220, y: 755, seconds: 1.2)),
                     ]) {
        stepped { SBContextMenuScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.presentation.inspector", components: ["inspector"],
                     states: [SB.state("base", 0), SB.state("inspector", 1, hold: 4.5, present: true)]) {
        stepped { SBInspectorScreen(step: $0) }
      },
    ]
  }
}

/// A screen behind presentations: a title and a few rows, so dimming and sheet edges have content.
private struct SBPresenter: View {
  let title: String
  var rows = 6
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
      ForEach(0 ..< rows, id: \.self) { index in
        HStack(spacing: 12) {
          Image(systemName: ["photo", "doc.text", "music.note", "map", "calendar", "envelope"][index])
            .font(.title2).foregroundStyle(.tint).frame(width: 36)
          VStack(alignment: .leading) {
            Text(["Photos", "Documents", "Music", "Maps", "Calendar", "Mail"][index]).font(.headline)
            Text("Background content row").font(.subheadline).foregroundStyle(.secondary)
          }
          Spacer()
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 12))
      }
      Spacer()
    }
    .padding(.horizontal, 28)
    .padding(.top, 8)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct SBSheetBody: View {
  let title: String
  var dark = false
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title).font(.title2.bold())
      Text("Sheet content with a paragraph of text that wraps across lines, a toggle and a button.")
        .foregroundStyle(.secondary)
      Toggle("Notifications", isOn: .constant(true))
      Button("Continue") {}.buttonStyle(.borderedProminent)
      Spacer(minLength: 0)
    }
    .padding(24)
    .foregroundStyle(dark ? .white : .primary)
  }
}

private struct SBSheetItem: Identifiable { let id: String }

private struct SBSheetScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    ZStack {
      SBPresenter(title: "sheet")
      Color.clear.sheet(isPresented: step.binding(1)) {
        SBSheetBody(title: "Medium detent")
          .presentationDetents([.medium, .large])
          .presentationDragIndicator(.visible)
          .coverage("sheet#medium")
          .coverage("presentationDetents#medium")
          .coverage("presentationDragIndicator#visible")
      }
      Color.clear.sheet(isPresented: step.binding(2)) {
        SBSheetBody(title: "Custom background", dark: true)
          .presentationDetents([.height(320)])
          .presentationBackground(Color.orange.gradient)
          .presentationCornerRadius(44)
          .presentationBackgroundInteraction(.enabled(upThrough: .height(320)))
          .presentationContentInteraction(.scrolls)
          .coverage("presentationBackground#gradient")
          .coverage("presentationCornerRadius#44")
          .coverage("presentationBackgroundInteraction#enabled")
          .coverage("presentationContentInteraction#scrolls")
      }
      Color.clear.sheet(isPresented: step.binding(3)) {
        SBSheetBody(title: "Background view", dark: true)
          .presentationDetents([.fraction(0.6)])
          .presentationDragIndicator(.hidden)
          .presentationBackground(alignment: .bottom) {
            Image.sbPhoto.resizable().scaledToFill().overlay(Color.black.opacity(0.35))
          }
          .coverage("presentationBackground#view")
      }
      Color.clear.sheet(item: step.item(4, SBSheetItem(id: "form"))) { item in
        SBSheetBody(title: "Form sizing (\(item.id))")
          .modifier(SBSheetPlacement())
          .presentationSizing(.form)
          .coverage("presentationSizing#form")
          .coverage("sheet#item")
      }
    }
  }
}

private struct SBSheetPlacement: ViewModifier {
  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 27.0, *) {
      content
        .presentationPlacement(.center)
        .dismissalConfirmationDialog("Discard changes?", shouldPresent: true) {
          Button("Discard", role: .destructive) {}
        }
        .coverage("presentationPlacement#center")
    } else {
      content
    }
  }
}

private struct SBCoverScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    ZStack {
      SBPresenter(title: "fullScreenCover")
      Color.clear.fullScreenCover(isPresented: step.binding(1)) {
        ZStack(alignment: .topTrailing) {
          LinearGradient(colors: [.indigo, .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
          SBSheetBody(title: "Full screen cover", dark: true).padding(.top, 60)
          Image(systemName: "xmark.circle.fill").font(.largeTitle).foregroundStyle(.white.opacity(0.8)).padding(28)
        }
        .coverage("fullScreenCover#gradient")
      }
      Color.clear.fullScreenCover(item: step.item(2, SBSheetItem(id: "photo"))) { _ in
        ZStack(alignment: .bottomLeading) {
          Image.sbPhoto.resizable().scaledToFill().ignoresSafeArea()
          Text("Photo cover").font(.largeTitle.bold()).foregroundStyle(.white).shadow(radius: 6).padding(32)
        }
        .coverage("fullScreenCover#item-photo")
      }
    }
  }
}

private struct SBPopoverScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Text("popover").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
      Button("Info", systemImage: "info.circle") {}
        .buttonStyle(.bordered)
        .coverage("popover#anchor-top")
        .popover(isPresented: step.binding(1), arrowEdge: .top) {
          VStack(alignment: .leading, spacing: 8) {
            Text("Popover").font(.headline)
            Text("Compact adaptation keeps it a popover on iPhone.").font(.subheadline).foregroundStyle(.secondary)
          }
          .padding()
          .frame(width: 260)
          .presentationCompactAdaptation(.popover)
          .coverage("presentationCompactAdaptation#popover")
        }
      SBPresenter(title: "Background", rows: 4).frame(height: 400)
      Button("Details", systemImage: "list.bullet.rectangle") {}
        .buttonStyle(.borderedProminent)
        .popover(item: step.item(2, SBSheetItem(id: "details")), attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) { item in
          VStack(spacing: 10) {
            Image(systemName: "star.fill").font(.largeTitle).foregroundStyle(.yellow)
            Text("Popover for \(item.id)").font(.headline)
          }
          .padding(24)
          .presentationCompactAdaptation(horizontal: .popover, vertical: .sheet)
          .coverage("popover#item")
        }
      Button("Adapts to sheet", systemImage: "rectangle.bottomhalf.filled") {}
        .popover(isPresented: step.binding(3)) {
          SBSheetBody(title: "Popover as sheet").coverage("popover#as-sheet")
        }
      Spacer()
    }
    .padding(.horizontal, 28)
    .padding(.top, 8)
  }
}

private struct SBError: LocalizedError {
  var errorDescription: String? { "Upload failed" }
  var recoverySuggestion: String? { "Check your connection and try again." }
}

private struct SBAlertScreen: View {
  @ObservedObject var step: SBStep
  @State private var name = "Sample"
  @State private var password = ""

  var body: some View {
    ZStack {
      SBPresenter(title: "alert")
      Color.clear.alert("Delete photo?", isPresented: step.binding(1)) {
        Button("Delete", role: .destructive) {}
        Button("Cancel", role: .cancel) {}
      }
      Color.clear.alert("Turn on notifications?", isPresented: step.binding(2)) {
        Button("Allow") {}
        Button("Don't Allow", role: .cancel) {}
      } message: {
        Text("Notifications may include alerts, sounds and icon badges. A longer message wraps across several lines.")
      }
      Color.clear.alert("Rename file", isPresented: step.binding(3), presenting: "Report.pdf") { file in
        Button("Rename \(file)") {}
        Button("Cancel", role: .cancel) {}
      } message: { file in
        Text("\(file) will be renamed.")
      }
      Color.clear.alert("Sign in", isPresented: step.binding(4)) {
        TextField("Name", text: $name)
        SecureField("Password", text: $password)
        Button("Sign In") {}
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("Enter your account details.")
      }
      Color.clear.alert(isPresented: step.binding(5), error: SBError()) { _ in
        Button("Retry") {}
        Button("Cancel", role: .cancel) {}
      } message: { error in
        Text(error.recoverySuggestion ?? "")
      }
      Color.clear.alert("Save changes?", isPresented: step.binding(6)) {
        Button("Save") {}
        Button("Save as Copy") {}
        Button("Discard", role: .destructive) {}
        Button("Cancel", role: .cancel) {}
      }
    }
  }
}

private struct SBDialogScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      SBPresenter(title: "confirmationDialog", rows: 5).frame(height: 480)
      HStack(spacing: 12) {
        Button("Share", systemImage: "square.and.arrow.up") {}
          .buttonStyle(.bordered)
          .confirmationDialog("Share photo", isPresented: step.binding(1), titleVisibility: .visible) {
            Button("Messages") {}
            Button("Mail") {}
            Button("Delete", role: .destructive) {}
          } message: {
            Text("Choose how to share this photo.")
          }
        Button("Sort", systemImage: "arrow.up.arrow.down") {}
          .buttonStyle(.bordered)
          .confirmationDialog("Sort by", isPresented: step.binding(2), titleVisibility: .hidden) {
            Button("Name") {}
            Button("Date") {}
            Button("Size") {}
          }
      }
      HStack(spacing: 12) {
        Button("Remove", systemImage: "trash") {}
          .buttonStyle(.bordered)
          .tint(.red)
          .confirmationDialog("Remove download?", isPresented: step.binding(3), titleVisibility: .visible, presenting: "Sample.mov") { file in
            Button("Remove \(file)", role: .destructive) {}
          } message: { file in
            Text("\(file) stays in the cloud.")
          }
          .dialogIcon(Image(systemName: "icloud.and.arrow.down"))
        Button("Erase", systemImage: "eraser") {}
          .buttonStyle(.bordered)
          .confirmationDialog("Erase all content?", isPresented: step.binding(4), titleVisibility: .visible) {
            Button("Erase", role: .destructive) {}
          } message: {
            Text("This can't be undone.")
          }
          .dialogSuppressionToggle(isSuppressed: .constant(false))
      }
      Spacer()
    }
    .padding(.horizontal, 28)
    .padding(.top, 8)
  }
}

private struct SBContextMenuScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    ZStack(alignment: .topLeading) {
      Color(uiColor: .systemBackground)
      Text("contextMenu").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
        .position(x: 120, y: 90)
      RoundedRectangle(cornerRadius: 18).fill(Color.blue.gradient)
        .overlay(Label("Hold for menu", systemImage: "hand.tap").foregroundStyle(.white).font(.headline))
        .frame(width: 240, height: 130)
        .contextMenu {
          Button("Copy", systemImage: "doc.on.doc") {}
          Button("Share", systemImage: "square.and.arrow.up") {}
          Divider()
          Button("Delete", systemImage: "trash", role: .destructive) {}
        }
        .coverage("contextMenu#menu-items")
        .position(x: 220, y: 300)
      Image.sbPhoto.resizable().scaledToFill()
        .frame(width: 240, height: 150)
        .clipShape(.rect(cornerRadius: 18))
        .contextMenu {
          Button("Favorite", systemImage: "heart") {}
          Button("Copy", systemImage: "doc.on.doc") {}
        } preview: {
          Image.sbPhoto.resizable().scaledToFit().frame(width: 320)
        }
        .coverage("contextMenu#preview")
        .position(x: 220, y: 560)
      List(selection: .constant(Set<String>())) {
        ForEach(["Report.pdf", "Notes.txt"], id: \.self) { file in
          Label(file, systemImage: "doc").tag(file).modifier(SBMarkIf(id: file == "Report.pdf" ? "contextMenu#selection-row" : nil))
        }
      }
      .contextMenu(forSelectionType: String.self) { items in
        Button("Open \(items.first ?? "")", systemImage: "arrow.up.forward.app") {}
        Button("Rename", systemImage: "pencil") {}
      }
      .listStyle(.plain)
      .scrollDisabled(true)
      .frame(width: 384, height: 120)
      .position(x: 220, y: 790)
    }
    .ignoresSafeArea()
  }
}

private struct SBInspectorScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    SBPresenter(title: "inspector")
      .inspector(isPresented: step.binding(1)) {
        Form {
          Section("Appearance") {
            Toggle("Show grid", isOn: .constant(true))
            Picker("Theme", selection: .constant(1)) { Text("Light").tag(0); Text("Dark").tag(1) }
          }
          Section("Size") { LabeledContent("Width", value: "320 pt") }
        }
        .inspectorColumnWidth(min: 200, ideal: 280, max: 360)
        .coverage("inspector#sheet")
      }
  }
}
