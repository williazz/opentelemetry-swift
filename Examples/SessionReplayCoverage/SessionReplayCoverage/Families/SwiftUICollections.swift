/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI
import UIKit

enum SwiftUICollectionsFamily: CoverageFamily {
  static let name = "SwiftUICollections"

  static var screens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.collections.stacks", components: ["HStack", "VStack", "ZStack", "LazyVStack", "LazyHStack", "zIndex(_:)"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Stacks", [
          SUISample("HStack#spacing", "spacing 8", height: 60) {
            HStack(spacing: 8) { ForEach(CollectionSamples.colors.prefix(4), id: \.self) { RoundedRectangle(cornerRadius: 6).fill($0) } }
          },
          SUISample("HStack#bottom", "alignment bottom", height: 60) {
            HStack(alignment: .bottom) {
              ForEach(Array(CollectionSamples.colors.prefix(4).enumerated()), id: \.offset) { index, color in
                color.frame(width: 24, height: CGFloat(20 + index * 12))
              }
            }
          },
          SUISample("VStack#leading", "alignment leading", height: 80) {
            VStack(alignment: .leading, spacing: 4) {
              Text("Title").font(.headline)
              Text("Subtitle line").font(.subheadline).foregroundStyle(.secondary)
              Capsule().fill(.blue).frame(width: 60, height: 8)
            }
          },
          SUISample("ZStack#layers", "three layers", height: 80) {
            ZStack {
              RoundedRectangle(cornerRadius: 12).fill(.indigo)
              Circle().fill(.yellow).frame(width: 50)
              Text("Z").font(.title.bold())
            }
          },
          SUISample("zIndex#raised", "middle circle raised", height: 60) {
            HStack(spacing: -18) {
              Circle().fill(.red).frame(width: 44)
              Circle().fill(.blue).frame(width: 44).zIndex(1)
              Circle().fill(.green).frame(width: 44)
            }
          },
          SUISample("LazyVStack#rows", "in a ScrollView", height: 100) {
            ScrollView {
              LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(0 ..< 30) { Text("Lazy row \($0)").frame(maxWidth: .infinity, alignment: .leading).padding(4).background(.blue.opacity(0.1)) }
              }
            }
          },
          SUISample("LazyHStack#cards", "horizontal cards", full: true, height: 80) {
            ScrollView(.horizontal) {
              LazyHStack(spacing: 10) {
                ForEach(0 ..< 12) { index in
                  RoundedRectangle(cornerRadius: 10).fill(CollectionSamples.colors[index % CollectionSamples.colors.count].gradient)
                    .frame(width: 90).overlay { Text("\(index)").foregroundStyle(.white).bold() }
                }
              }
            }
          },
        ]))
      },
      CoverageScreen(id: "swiftui.collections.grids", components: ["Grid", "GridRow", "LazyVGrid", "LazyHGrid"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Grids", [
          SUISample("Grid#table", "Grid with spanning cell", full: true, height: 130) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
              GridRow {
                Text("Item").bold()
                Text("Qty").bold()
                Text("Price").bold().gridColumnAlignment(.trailing)
              }
              .coverage("GridRow#header")
              Divider().gridCellUnsizedAxes(.horizontal)
              GridRow { Text("Apples"); Text("3"); Text("$2.40") }
              GridRow { Text("Pears"); Text("12"); Text("$7.20") }
              GridRow {
                Text("Total: 15 items").gridCellColumns(2)
                Text("$9.60").bold()
              }
            }
          },
          SUISample("LazyVGrid#adaptive", "adaptive minimum 40", full: true, height: 130) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))], spacing: 8) {
              ForEach(0 ..< 24) { index in
                RoundedRectangle(cornerRadius: 6).fill(CollectionSamples.colors[index % CollectionSamples.colors.count]).frame(height: 32)
              }
            }
          },
          SUISample("LazyVGrid#flexible", "3 flexible columns", height: 130) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3)) {
              ForEach(CollectionSamples.symbols, id: \.self) { Image(systemName: $0).font(.title2).frame(height: 36) }
            }
          },
          SUISample("LazyHGrid#rows", "2 rows, horizontal", height: 130) {
            ScrollView(.horizontal) {
              LazyHGrid(rows: [GridItem(.fixed(50)), GridItem(.fixed(50))], spacing: 8) {
                ForEach(0 ..< 16) { index in
                  Text("\(index)").frame(width: 50, height: 50).background(CollectionSamples.colors[index % 6].opacity(0.4), in: .rect(cornerRadius: 8))
                }
              }
            }
          },
        ]))
      },
      CoverageScreen(id: "swiftui.collections.layering",
                     components: ["background(_:ignoresSafeAreaEdges:)", "background(_:in:fillStyle:)", "background(alignment:content:)",
                                  "background(ignoresSafeAreaEdges:)", "background(in:fillStyle:)", "overlay(_:ignoresSafeAreaEdges:)",
                                  "overlay(_:in:fillStyle:)", "overlay(alignment:content:)", "containerBackground(_:for:)",
                                  "containerBackground(for:alignment:content:)"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Backgrounds and overlays", [
          SUISample("background#style", "background(.yellow)", height: 50) { Text("Highlighted").padding(8).background(.yellow) },
          SUISample("background#inShape", "background(.blue, in: capsule)", height: 50) {
            Text("Capsule").foregroundStyle(.white).padding(10).background(.blue, in: .capsule)
          },
          SUISample("background#content", "background { image }", height: 50) {
            Text("Over a symbol").bold().padding(10).background(alignment: .trailing) {
              Image(systemName: "cloud.fill").font(.system(size: 40)).foregroundStyle(.cyan.opacity(0.5))
            }
          },
          SUISample("background#default", "background() default style", height: 50) {
            Text("Default background").padding(10).background().border(.gray)
          },
          SUISample("background#material", "material in rounded rect", height: 70) {
            ZStack {
              SUIABackdrop()
              Text("Material").padding(10).background(in: .rect(cornerRadius: 10)).backgroundStyle(.ultraThinMaterial)
            }
          },
          SUISample("background#gradient", "gradient in rounded rect", height: 70) {
            Text("Gradient").foregroundStyle(.white).bold().padding(14)
              .background(LinearGradient(colors: [.green, .teal], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 12))
          },
          SUISample("overlay#style", "overlay(.black 30%)", height: 70) {
            Image(systemName: "photo.fill").font(.system(size: 50)).foregroundStyle(.orange).overlay(.black.opacity(0.3))
          },
          SUISample("overlay#inShape", "overlay(.red, in: circle)", height: 70) {
            Image(systemName: "bell.fill").font(.system(size: 40)).overlay(alignment: .topTrailing) {
              Color.clear.frame(width: 16, height: 16).overlay(.red, in: .circle)
            }
          },
          SUISample("overlay#content", "overlay(alignment:) badge", height: 70) {
            RoundedRectangle(cornerRadius: 12).fill(.mint).frame(width: 90, height: 56).overlay(alignment: .bottomLeading) {
              Text("NEW").font(.caption2.bold()).padding(4).background(.white, in: .capsule).padding(6)
            }
          },
          SUISample("containerBackground#navigation", "containerBackground for navigation", height: 120) {
            NavigationStack {
              Text("Navigation content").containerBackground(.orange.gradient, for: .navigation)
            }
          },
          SUISample("containerBackground#content", "containerBackground content builder", height: 120) {
            NavigationStack {
              Text("Pattern background").containerBackground(for: .navigation, alignment: .topTrailing) {
                Image(systemName: "sparkles").font(.system(size: 60)).foregroundStyle(.purple.opacity(0.4))
              }
            }
          },
        ]))
      },
      CoverageScreen(id: "swiftui.collections.safe-area",
                     components: ["safeAreaInset(edge:alignment:spacing:content:)", "safeAreaBar(edge:alignment:spacing:content:)",
                                  "safeAreaPadding(_:)", "safeAreaPadding(_:_:)", "ignoresSafeArea(_:edges:)",
                                  "ignoresSafeArea(_:edges:alignment:)"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SafeAreaScreen())
      },
      CoverageScreen(id: "swiftui.collections.list-rows",
                     components: ["List", "Section", "badge(_:)", "badgeProminence(_:)", "listRowBackground(_:)", "listRowInsets(_:)",
                                  "listRowInsets(_:_:)", "listRowSeparator(_:edges:)", "listRowSeparatorTint(_:edges:)", "listItemTint(_:)",
                                  "swipeActions(edge:allowsFullSwipe:content:)", "EditMode", "contentMargins(_:_:for:)"],
                     states: [CoverageState("initial"),
                              CoverageState("swipe", gesture: .swipe(x: 300, y: CollectionSamples.swipeRowY, direction: "left"), hold: 4.5),
                              suiaStep(1, "edit", hold: 4),
                              suiaStep(0, "done"),
                              suiaDark()]) {
        suiaHosting { step in ListRowsScreen(step: step) }
      },
      CoverageScreen(id: "swiftui.collections.list-sections",
                     components: ["Section", "headerProminence(_:)", "listSectionSeparator(_:edges:)", "listSectionSeparatorTint(_:edges:)",
                                  "listRowSpacing(_:)", "listSectionSpacing(_:)", "listSectionMargins(_:_:)"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(ListSectionsScreen())
      },
      CoverageScreen(id: "swiftui.collections.list-index",
                     components: ["listSectionIndexVisibility(_:)", "sectionIndexLabel(_:)", "refreshable(action:)"],
                     states: [CoverageState("initial"),
                              CoverageState("pull", gesture: .swipe(x: 220, y: 300, direction: "down"), hold: 4.5),
                              suiaDark()]) {
        hosting(SUIAPage("Section index and refreshable") {
          List {
            ForEach(CollectionSamples.letters, id: \.self) { letter in
              Section {
                ForEach(1 ... 3, id: \.self) { Text("\(letter) item \($0)") }
              } header: {
                Text(letter)
              }
              .sectionIndexLabel(letter)
            }
          }
          .listStyle(.plain)
          .listSectionIndexVisibility(.visible)
          .refreshable { try? await Task.sleep(for: .seconds(3)) }
          .contentMargins(.leading, 28, for: .scrollContent)
          .suiaCoverage("listSectionIndexVisibility#visible", "sectionIndexLabel#letters", "refreshable#list")
        })
      },
      CoverageScreen(id: "swiftui.collections.form", components: ["Form", "LabeledContent", "ScrollViewReader", "Section"],
                     states: [CoverageState("initial"), suiaStep(1, "scrolled", hold: 4), suiaDark()]) {
        suiaHosting { step in FormScreen(step: step) }
      },
      CoverageScreen(id: "swiftui.collections.disclosure", components: ["DisclosureGroup", "OutlineGroup"],
                     states: [CoverageState("initial"), suiaStep(1, "expand", hold: 4), suiaDark()]) {
        suiaHosting { step in
          SampleGrid("DisclosureGroup and OutlineGroup", [
            SUISample("DisclosureGroup#collapsed", "collapsed", height: 40) {
              DisclosureGroup("Advanced") { Text("Hidden content") }
            },
            SUISample("DisclosureGroup#toggled", "expands on the next state", height: 110) {
              DisclosureGroup("Shipping", isExpanded: .constant(step >= 1)) {
                Text("Standard: 3-5 days")
                Text("Express: 1 day")
              }
            },
            SUISample("DisclosureGroup#expanded", "expanded, nested", full: true, height: 130) {
              DisclosureGroup("Account", isExpanded: .constant(true)) {
                Text("Email: jane@example.com")
                DisclosureGroup("Security", isExpanded: .constant(true)) {
                  Toggle("Two-factor", isOn: .constant(true))
                }
              }
            },
            SUISample("OutlineGroup#tree", "OutlineGroup outside a list", full: true, height: 110) {
              VStack(alignment: .leading) {
                OutlineGroup(CollectionSamples.tree, children: \.children) { Text($0.name) }
              }
            },
            SUISample("OutlineGroup#list", "List with children", full: true, height: 230) {
              List(CollectionSamples.tree, children: \.children) { node in
                Label(node.name, systemImage: node.children == nil ? "doc" : "folder")
              }
            },
          ])
        }
      },
      CoverageScreen(id: "swiftui.collections.containers", components: ["GroupBox", "LabeledContent", "ViewThatFits"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("GroupBox, LabeledContent, ViewThatFits", [
          SUISample("GroupBox#title", "title", height: 90) { GroupBox("Storage") { Text("42 GB of 128 GB used") } },
          SUISample("GroupBox#label", "Label and content", height: 90) {
            GroupBox { ProgressView(value: 0.33) } label: { Label("Battery", systemImage: "battery.50percent") }
          },
          SUISample("LabeledContent#value", "value", height: 40) { LabeledContent("Version", value: "2.4.1") },
          SUISample("LabeledContent#custom", "custom content", height: 40) {
            LabeledContent { Text("Synced").foregroundStyle(.green) } label: { Label("iCloud", systemImage: "icloud") }
          },
          SUISample("LabeledContent#multiline", "title and description", full: true, height: 50) {
            LabeledContent {
              Text("$12.99")
            } label: {
              Text("Premium")
              Text("Billed monthly")
            }
          },
          SUISample("ViewThatFits#wide", "wide: horizontal fits", full: true, height: 50) {
            ViewThatFits { CollectionSamples.wideChoice; CollectionSamples.narrowChoice }
          },
          SUISample("ViewThatFits#narrow", "narrow: falls back", height: 70) {
            ViewThatFits { CollectionSamples.wideChoice; CollectionSamples.narrowChoice }
          },
        ]))
      },
      CoverageScreen(id: "swiftui.collections.scroll",
                     components: ["ScrollView", "scrollIndicators(_:axes:)", "scrollIndicatorsFlash(onAppear:)", "scrollIndicatorsFlash(trigger:)",
                                  "scrollDisabled(_:)", "scrollBounceBehavior(_:axes:)", "scrollClipDisabled(_:)", "defaultScrollAnchor(_:)",
                                  "defaultScrollAnchor(_:for:)"],
                     states: [CoverageState("initial"), suiaStep(1, "flash", hold: 4), suiaDark()]) {
        suiaHosting { step in
          SampleGrid("ScrollView", [
            SUISample("ScrollView#vertical", "rows", height: 110) { CollectionSamples.scrollRows },
            SUISample("scrollIndicatorsFlash#onAppear", "flash on appear", height: 110) { CollectionSamples.scrollRows.scrollIndicatorsFlash(onAppear: true) },
            SUISample("scrollIndicators#hidden", "indicators hidden", height: 110) { CollectionSamples.scrollRows.scrollIndicators(.hidden) },
            SUISample("scrollIndicatorsFlash#trigger", "flashes on the next state", height: 110) {
              CollectionSamples.scrollRows.scrollIndicatorsFlash(trigger: step)
            },
            SUISample("scrollDisabled#on", "scrollDisabled", height: 110) { CollectionSamples.scrollRows.scrollDisabled(true).opacity(0.6) },
            SUISample("scrollBounceBehavior#basedOnSize", "bounce basedOnSize", height: 110) {
              ScrollView { Text("Short content") }.scrollBounceBehavior(.basedOnSize).border(.gray.opacity(0.4))
            },
            SUISample("defaultScrollAnchor#bottom", "anchored to the bottom", height: 110) { CollectionSamples.scrollRows.defaultScrollAnchor(.bottom) },
            SUISample("defaultScrollAnchor#initialOffset", "center, initialOffset", height: 110) {
              CollectionSamples.scrollRows.defaultScrollAnchor(.center, for: .initialOffset)
            },
            SUISample("scrollClipDisabled#on", "shadows overflow the clip", full: true, height: 70) {
              ScrollView(.horizontal) {
                HStack(spacing: 14) {
                  ForEach(0 ..< 8) { index in
                    RoundedRectangle(cornerRadius: 10).fill(.white).frame(width: 90, height: 50)
                      .shadow(color: .black.opacity(0.35), radius: 8, y: 6).overlay { Text("Card \(index)") }
                  }
                }
              }
              .scrollClipDisabled()
            },
          ])
        }
      },
      CoverageScreen(id: "swiftui.collections.scroll-position",
                     components: ["scrollPosition(id:anchor:)", "scrollPosition(_:anchor:)", "ScrollViewReader", "scrollTargetLayout(isEnabled:)"],
                     states: [CoverageState("initial"), suiaStep(1, "scroll-1", hold: 4), suiaStep(2, "scroll-2", hold: 4)]) {
        suiaHosting { step in ScrollPositionScreen(step: step) }
      },
      CoverageScreen(id: "swiftui.collections.paging",
                     components: ["scrollTargetBehavior(_:)", "scrollTargetLayout(isEnabled:)", "scrollTransition(_:axis:transition:)",
                                  "scrollTransition(topLeading:bottomTrailing:axis:transition:)", "contentMargins(_:_:for:)"],
                     states: [CoverageState("initial"), suiaStep(1, "page-2", hold: 4), suiaStep(3, "page-4", hold: 4)]) {
        suiaHosting { step in PagingScreen(step: step) }
      },
      CoverageScreen(id: "swiftui.collections.scroll-edge",
                     components: ["scrollEdgeEffectStyle(_:for:)", "scrollEdgeEffectHidden(_:for:)", "scrollContentBackground(_:)"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Scroll edge effects", [
          SUISample("scrollEdgeEffectStyle#hard", "hard, under a top bar", height: 220) {
            CollectionSamples.edgeScroll.scrollEdgeEffectStyle(.hard, for: .top)
          },
          SUISample("scrollEdgeEffectStyle#soft", "soft, under a top bar", height: 220) {
            CollectionSamples.edgeScroll.scrollEdgeEffectStyle(.soft, for: .top)
          },
          SUISample("scrollEdgeEffectHidden#top", "edge effect hidden", height: 220) {
            CollectionSamples.edgeScroll.scrollEdgeEffectHidden(true, for: .top)
          },
          SUISample("scrollContentBackground#hidden", "List over a gradient", height: 220) {
            List { ForEach(1 ... 6, id: \.self) { Text("Row \($0)") } }
              .scrollContentBackground(.hidden)
              .background(LinearGradient(colors: [.mint, .blue], startPoint: .top, endPoint: .bottom))
          },
        ]))
      },
      CoverageScreen(id: "swiftui.collections.table", components: ["Table", "tableColumnHeaders(_:)"],
                     states: [CoverageState("initial"), suiaDark()]) {
        hosting(SampleGrid("Table (compact on iPhone)", [
          SUISample("Table#compact", "three columns", full: true, height: 300) { CollectionSamples.table },
          SUISample("tableColumnHeaders#hidden", "column headers hidden", full: true, height: 300) {
            CollectionSamples.table.tableColumnHeaders(.hidden)
          },
        ]))
      },
      CoverageScreen(id: "swiftui.collections.hosting", components: ["UIHostingController"],
                     states: [CoverageState("initial"), suiaDark()]) {
        SUIAEmbeddedHostingViewController()
      },
    ]
  }
}

enum CollectionSamples {
  static let colors: [Color] = [.red, .orange, .yellow, .green, .blue, .purple]
  static let symbols = ["house", "star", "heart", "bell", "gear", "person", "cloud", "bolt", "leaf"]
  static let letters = ["A", "B", "C", "D", "E", "F", "G", "H"]
  static let swipeRowY: Double = 806

  struct Node: Identifiable {
    let name: String
    var children: [Node]?
    var id: String { name }
  }

  static let tree = [
    Node(name: "Documents", children: [Node(name: "Report.pdf"), Node(name: "Photos", children: [Node(name: "Beach.jpg")])]),
    Node(name: "Music", children: [Node(name: "Song.m4a")]),
    Node(name: "Notes.txt"),
  ]

  struct Fruit: Identifiable {
    let name: String
    let color: String
    let price: String
    var id: String { name }
  }

  static let fruits = [Fruit(name: "Apple", color: "Red", price: "$0.80"), Fruit(name: "Banana", color: "Yellow", price: "$0.25"),
                       Fruit(name: "Cherry", color: "Dark red", price: "$4.00"), Fruit(name: "Kiwi", color: "Green", price: "$0.50")]

  static var table: some View {
    Table(fruits) {
      TableColumn("Name", value: \.name)
      TableColumn("Color", value: \.color)
      TableColumn("Price", value: \.price)
    }
  }

  static var scrollRows: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        ForEach(0 ..< 30) { Text("Row \($0)").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6) }
      }
    }
    .border(.gray.opacity(0.4))
  }

  static var edgeScroll: some View {
    ScrollView {
      VStack(spacing: 8) {
        ForEach(0 ..< 20) { index in
          RoundedRectangle(cornerRadius: 8).fill(colors[index % colors.count].gradient).frame(height: 36).overlay { Text("Item \(index)").foregroundStyle(.white) }
        }
      }
      .padding(.horizontal, 8)
    }
    .defaultScrollAnchor(.center)
    .safeAreaBar(edge: .top) { Text("Top bar").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8) }
  }

  @ViewBuilder static var wideChoice: some View {
    HStack {
      Button("Save draft") {}.buttonStyle(.bordered)
      Button("Publish now") {}.buttonStyle(.borderedProminent)
    }
    .fixedSize()
  }

  @ViewBuilder static var narrowChoice: some View {
    VStack {
      Button("Save") {}.buttonStyle(.bordered)
      Button("Publish") {}.buttonStyle(.borderedProminent)
    }
  }
}

private struct SafeAreaScreen: View {
  var body: some View {
    VStack(spacing: 0) {
      Color.orange.frame(height: 40).ignoresSafeArea(edges: .top).overlay { Text("ignoresSafeArea top").font(.caption.bold()) }
        .coverage("ignoresSafeArea#top")
      SampleGrid("Safe area", [
        SUISample("safeAreaInset#bottom", "safeAreaInset bottom bar", height: 220) {
          rows.safeAreaInset(edge: .bottom) {
            Text("Checkout · $24").bold().frame(maxWidth: .infinity).padding(10).background(.bar)
          }
        },
        SUISample("safeAreaBar#bottom", "safeAreaBar with glass button", height: 220) {
          rows.safeAreaBar(edge: .bottom) { Button("Checkout") {}.buttonStyle(.glassProminent).padding(.bottom, 6) }
        },
        SUISample("safeAreaPadding#all", "safeAreaPadding 20", height: 180) {
          rows.safeAreaPadding(20).background(.gray.opacity(0.15))
        },
        SUISample("safeAreaPadding#horizontal", "safeAreaPadding horizontal 36", height: 180) {
          rows.safeAreaPadding(.horizontal, 36).background(.gray.opacity(0.15))
        },
      ])
      if #available(iOS 27.0, *) {
        Color.teal.frame(height: 30)
          .overlay { Text("ignoresSafeArea bottom, aligned").font(.caption.bold()) }
          .ignoresSafeArea(.all, edges: .bottom, alignment: .top)
          .coverage("ignoresSafeArea#bottomAligned")
      } else {
        Color.teal.frame(height: 30).ignoresSafeArea(edges: .bottom).coverage("ignoresSafeArea#bottom")
      }
    }
  }

  private var rows: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(0 ..< 20) { Text("Cart item \($0)").frame(maxWidth: .infinity, alignment: .leading).padding(6).background(.blue.opacity(0.1)) }
      }
    }
    .border(.gray.opacity(0.4))
  }
}

private struct ListRowsScreen: View {
  let step: Int
  @State private var items = ["Swipe me", "Edit me", "Reorder me"]

  var body: some View {
    SUIAPage("List rows") {
      List {
        Section("Rows and badges") {
          Text("Plain row").coverage("List#row")
          Label("Inbox", systemImage: "tray").badge(12).coverage("badge#count")
          Label("Drafts", systemImage: "doc").badge("New").coverage("badge#text")
          Label("Flagged", systemImage: "flag").badge(3).badgeProminence(.increased).coverage("badgeProminence#increased")
          Text("Orange row background").listRowBackground(Color.orange.opacity(0.3)).coverage("listRowBackground#orange")
        }
        Section("Insets and separators") {
          Text("Leading inset 60").listRowInsets(EdgeInsets(top: 0, leading: 60, bottom: 0, trailing: 0)).coverage("listRowInsets#leading60")
          Text("Vertical insets 20").listRowInsets(.vertical, 20).coverage("listRowInsets#vertical20")
          Text("Hidden separator").listRowSeparator(.hidden).coverage("listRowSeparator#hidden")
          Text("Orange separator").listRowSeparatorTint(.orange).coverage("listRowSeparatorTint#orange")
          Label("Purple item tint", systemImage: "paintbrush").listItemTint(.purple).coverage("listItemTint#purple")
        }
        Section("Swipe and edit") {
          ForEach(items, id: \.self) { item in
            Text(item)
              .frame(maxWidth: .infinity, alignment: .leading)
              .coverage(item == "Swipe me" ? "swipeActions#trailing" : "EditMode#\(item.split(separator: " ")[0].lowercased())")
              .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) {}
                Button("Flag", systemImage: "flag") {}.tint(.orange)
              }
              .swipeActions(edge: .leading) { Button("Pin", systemImage: "pin") {}.tint(.yellow) }
          }
          .onDelete { _ in }
          .onMove { _, _ in }
        }
      }
      .contentMargins(.horizontal, 28, for: .scrollContent)
      .environment(\.editMode, .constant(step == 1 ? .active : .inactive))
      .coverage("contentMargins#horizontal28")
    }
  }
}

private struct ListSectionsScreen: View {
  var body: some View {
    SUIAPage("List sections") {
      List {
        Section {
          Text("Prominent header section")
        } header: {
          Text("Increased prominence").coverage("headerProminence#increased")
        }
        .headerProminence(.increased)
        Section("Hidden section separators") {
          Text("Row one")
          Text("Row two")
        }
        .listSectionSeparator(.hidden)
        Section("Orange section separators") {
          Text("Row one")
          Text("Row two")
        }
        .listSectionSeparatorTint(.orange)
      }
      .listStyle(.plain)
      .frame(height: 330)
      .padding(.horizontal, 24)
      .suiaCoverage("listSectionSeparator#hidden", "listSectionSeparatorTint#orange")
      List {
        Section("Row spacing 10") {
          Text("Spaced row one")
          Text("Spaced row two")
        }
        Section("Narrow margins") {
          Text("Section margins 4")
        }
        .listSectionMargins(.horizontal, 4)
        .coverage("listSectionMargins#horizontal4")
      }
      .listRowSpacing(10)
      .listSectionSpacing(36)
      .frame(height: 380)
      .padding(.leading, 24)
      .suiaCoverage("listRowSpacing#10", "listSectionSpacing#36", "Section#insetGrouped")
    }
  }
}

private struct FormScreen: View {
  let step: Int
  @State private var name = "Jane Appleseed"
  @State private var notifications = true
  @State private var theme = 1
  @State private var count = 2
  @State private var volume = 0.6

  var body: some View {
    SUIAPage("Form with every control") {
      ScrollViewReader { proxy in
        Form {
          Section {
            TextField("Name", text: $name)
            SecureField("Password", text: .constant("secret12"))
          } header: {
            Text("Account").coverage("Section#header")
          } footer: {
            Text("Your name appears on shared documents.")
          }
          Section("Preferences") {
            Toggle("Notifications", isOn: $notifications)
            Picker("Theme", selection: $theme) { Text("Light").tag(0); Text("Dark").tag(1); Text("Auto").tag(2) }
            Stepper("Copies: \(count)", value: $count)
            Slider(value: $volume) { Text("Volume") }
            DatePicker("Reminder", selection: .constant(suiaDate))
            Picker("Size", selection: .constant(1)) { Text("S").tag(0); Text("M").tag(1); Text("L").tag(2) }.pickerStyle(.segmented)
          }
          Section("About") {
            LabeledContent("Version", value: "2.4.1").coverage("LabeledContent#form")
            LabeledContent("Storage") { ProgressView(value: 0.4).frame(width: 120) }
            Button("Contact support") {}
          }
          Section {
            Button("Sign out", role: .destructive) {}.coverage("ScrollViewReader#target")
          }
          .id("bottom")
        }
        .contentMargins(.horizontal, 28, for: .scrollContent)
        .coverage("Form#controls")
        .onChange(of: step) { _, value in
          withAnimation { proxy.scrollTo(value == 1 ? "bottom" : "top", anchor: .bottom) }
        }
      }
    }
    .suiaFixedDates()
  }
}

private struct ScrollPositionScreen: View {
  let step: Int
  @State private var rowID: Int?
  @State private var position = ScrollPosition(edge: .top)

  var body: some View {
    SampleGrid("Scroll position", [
      SUISample("scrollPosition#id", "scrollPosition(id:) row 0, 12, 24", full: true, height: 160) {
        ScrollView {
          LazyVStack(spacing: 6) {
            ForEach(0 ..< 40) { index in
              Text("Row \(index)").frame(maxWidth: .infinity, minHeight: 30).background(CollectionSamples.colors[index % 6].opacity(0.3)).id(index)
            }
          }
          .scrollTargetLayout()
        }
        .scrollPosition(id: $rowID, anchor: .top)
      },
      SUISample("scrollPosition#position", "ScrollPosition y 0, 300, 600", full: true, height: 160) {
        ScrollView {
          VStack(spacing: 6) {
            ForEach(0 ..< 40) { index in
              Text("Item \(index)").frame(maxWidth: .infinity, minHeight: 30).background(.purple.opacity(index.isMultiple(of: 2) ? 0.15 : 0.3))
            }
          }
        }
        .scrollPosition($position)
      },
      SUISample("ScrollViewReader#proxy", "proxy.scrollTo 0, 20, 35", full: true, height: 160) {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(spacing: 6) {
              ForEach(0 ..< 40) { index in
                Text("Entry \(index)").frame(maxWidth: .infinity, minHeight: 30).background(.green.opacity(0.2)).id(index)
              }
            }
          }
          .onChange(of: step) { _, value in
            withAnimation { proxy.scrollTo([0, 20, 35][min(value, 2)], anchor: .top) }
          }
        }
      },
    ])
    .onChange(of: step) { _, value in
      withAnimation {
        rowID = [0, 12, 24][min(value, 2)]
        position.scrollTo(y: [0, 300, 600][min(value, 2)])
      }
    }
  }
}

private struct PagingScreen: View {
  let step: Int
  @State private var page: Int?
  @State private var card: Int?

  var body: some View {
    SampleGrid("Paging and scroll transitions", [
      SUISample("scrollTargetBehavior#paging", "paging, full-width pages", full: true, height: 130) {
        ScrollView(.horizontal) {
          LazyHStack(spacing: 0) {
            ForEach(0 ..< 6) { index in
              RoundedRectangle(cornerRadius: 14).fill(CollectionSamples.colors[index].gradient).padding(.horizontal, 6)
                .overlay { Text("Page \(index + 1)").font(.title.bold()).foregroundStyle(.white) }
                .containerRelativeFrame(.horizontal)
                .id(index)
            }
          }
          .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
        .scrollIndicators(.hidden)
      },
      SUISample("scrollTargetBehavior#viewAligned", "viewAligned, contentMargins 40", full: true, height: 130) {
        ScrollView(.horizontal) {
          LazyHStack(spacing: 12) {
            ForEach(0 ..< 8) { index in
              RoundedRectangle(cornerRadius: 12).fill(CollectionSamples.colors[index % 6].opacity(0.6)).frame(width: 240)
                .overlay { Text("Card \(index + 1)").font(.title2.bold()) }
                .id(index)
            }
          }
          .scrollTargetLayout()
          .coverage("scrollTargetLayout#cards")
        }
        .contentMargins(.horizontal, 40, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $card)
        .scrollIndicators(.hidden)
        .coverage("contentMargins#cards")
      },
      SUISample("scrollTransition#scaleFade", "scale and fade off-centre", full: true, height: 130) {
        ScrollView(.horizontal) {
          LazyHStack(spacing: 12) {
            ForEach(0 ..< 8) { index in
              RoundedRectangle(cornerRadius: 12).fill(.indigo.gradient).frame(width: 150)
                .overlay { Text("\(index + 1)").font(.largeTitle.bold()).foregroundStyle(.white) }
                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                  content.scaleEffect(phase.isIdentity ? 1 : 0.75).opacity(phase.isIdentity ? 1 : 0.4)
                }
                .id(index)
            }
          }
          .scrollTargetLayout()
        }
        .scrollPosition(id: $card)
        .scrollIndicators(.hidden)
      },
      SUISample("scrollTransition#edges", "rotate at leading, fade at trailing", full: true, height: 130) {
        ScrollView(.horizontal) {
          LazyHStack(spacing: 12) {
            ForEach(0 ..< 8) { index in
              RoundedRectangle(cornerRadius: 12).fill(.teal.gradient).frame(width: 150)
                .overlay { Text("\(index + 1)").font(.largeTitle.bold()).foregroundStyle(.white) }
                .scrollTransition(topLeading: .interactive, bottomTrailing: .animated, axis: .horizontal) { content, phase in
                  content.rotationEffect(.degrees(phase.value * 12)).opacity(phase.value > 0 ? 0.4 : 1)
                }
                .id(index)
            }
          }
          .scrollTargetLayout()
        }
        .scrollPosition(id: $card)
        .scrollIndicators(.hidden)
      },
    ])
    .onChange(of: step) { _, value in
      withAnimation {
        page = value
        card = value
      }
    }
  }
}

/// A UIKit screen that embeds SwiftUI through child `UIHostingController`s.
final class SUIAEmbeddedHostingViewController: UIViewController {
  private let titleLabel = UILabel()
  private let banner = UIView()
  private let opaque = UIHostingController(rootView: SUIAHostedCard(title: "Hosted SwiftUI card", tint: .blue))
  private let transparent = UIHostingController(rootView: SUIAHostedCard(title: "Transparent host over UIKit", tint: .orange))

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemGroupedBackground
    titleLabel.text = "UIHostingController in UIKit"
    titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
    titleLabel.textColor = .secondaryLabel
    view.addSubview(titleLabel)
    banner.backgroundColor = .systemTeal
    banner.layer.cornerRadius = 16
    view.addSubview(banner)
    for host in [opaque, transparent] {
      addChild(host)
      view.addSubview(host.view)
      host.didMove(toParent: self)
    }
    transparent.view.backgroundColor = .clear
    opaque.view.coverage("UIHostingController#child")
    transparent.view.coverage("UIHostingController#transparent")
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let inset = view.safeAreaInsets
    let width = view.bounds.width - 48
    titleLabel.frame = CGRect(x: 24, y: inset.top + 8, width: width, height: 20)
    opaque.view.frame = CGRect(x: 24, y: inset.top + 48, width: width, height: 180)
    banner.frame = CGRect(x: 24, y: inset.top + 260, width: width, height: 220)
    transparent.view.frame = banner.frame.insetBy(dx: 20, dy: 20)
  }
}

private struct SUIAHostedCard: View {
  let title: String
  let tint: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label(title, systemImage: "swift").font(.headline).foregroundStyle(tint)
      Text("SwiftUI content inside a UIKit view controller hierarchy.").font(.subheadline)
      HStack {
        Toggle("Enabled", isOn: .constant(true)).labelsHidden()
        Spacer()
        Button("Action") {}.buttonStyle(.borderedProminent).tint(tint)
      }
    }
    .padding()
  }
}
