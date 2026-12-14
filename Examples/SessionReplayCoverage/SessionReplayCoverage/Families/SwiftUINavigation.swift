/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI
import UIKit

enum SwiftUINavigationFamily: CoverageFamily {
  static let name = "SwiftUINavigation"

  @MainActor static var screens: [CoverageScreen] {
    let bar = SB.kind(UINavigationBar.self)
    let tabBar = SB.kind(UITabBar.self)
    return [
      CoverageScreen(id: "swiftui.navigation.stack",
                     components: ["NavigationStack", "NavigationLink", "navigationTitle", "navigationBarTitleDisplayMode", "navigationSubtitle",
                                  "navigationDestination", "navigationBarBackButtonHidden", "toolbarTitleDisplayMode", "toolbar", "EditButton"],
                     states: [
                       SB.state("root", 0, marks: [("navigationTitle#large", bar), ("navigationBarTitleDisplayMode#large", bar)]),
                       SB.state("pushed", 1, hold: 4, marks: [("navigationSubtitle#inline", bar), ("navigationDestination#for-value", bar)], hides: ["NavigationLink#value", "NavigationLink#destination-view", "NavigationLink#disabled", "NavigationLink#long-title"]),
                       SB.state("deeper", 2, hold: 4, marks: [("navigationBarBackButtonHidden#custom-leading", bar), ("toolbarTitleDisplayMode#inline-large", bar)],
                                hides: ["NavigationLink#value", "NavigationLink#destination-view", "NavigationLink#disabled", "NavigationLink#long-title", "NavigationStack#pushed"]),
                       SB.state("is-presented", 3, hold: 4, animated: false, marks: [("navigationDestination#is-presented", bar)], hides: ["NavigationLink#value", "NavigationLink#destination-view", "NavigationLink#disabled", "NavigationLink#long-title"]),
                       SB.state("item", 4, hold: 4, animated: false, marks: [("navigationDestination#item", bar)], hides: ["NavigationLink#value", "NavigationLink#destination-view", "NavigationLink#disabled", "NavigationLink#long-title"]),
                       SB.state("editing", 5, animated: false, marks: [("toolbar#edit-button", bar)]),
                     ]) {
        stepped { SBNavStackScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.navigation.navigation-view", components: ["NavigationView", "StackNavigationViewStyle", "NavigationLink"],
                     states: [
                       SB.state("root", 0, marks: [("NavigationView#large-title", bar)]),
                       SB.state("pushed", 1, hold: 4, marks: [("NavigationView#pushed-inline", bar)], hides: ["NavigationLink#is-active"]),
                       SB.state("popped", 0, hold: 4),
                     ]) {
        stepped { SBNavigationViewScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.navigation.toolbar",
                     components: ["toolbar", "toolbarBackground", "toolbarBackgroundVisibility", "toolbarColorScheme", "toolbarTitleMenu",
                                  "navigationDocument", "toolbarVisibility", "toolbarOverflowMenu", "toolbarMinimizationBehavior",
                                  "toolbarMinimizationRestoration", "toolbarMinimizationSafeAreaAdjustment"],
                     states: [
                       SB.state("items", 0, marks: [("toolbar#nav-items", bar), ("toolbar#bottom-bar", SB.kind(UIToolbar.self))]),
                       SB.state("background", 1, marks: [("toolbarBackground#orange", bar), ("toolbarBackgroundVisibility#visible", bar),
                                                         ("toolbarColorScheme#dark", bar)]),
                       SB.state("title-menu", 2, hold: 4.5, gesture: .tap(x: 145, y: 85),
                                marks: [("toolbarTitleMenu#title", bar), ("navigationDocument#title", bar)]),
                       SB.state("hidden", 3, marks: [("toolbar#hidden", SB.kind(UIScrollView.self)), ("toolbarVisibility#hidden", SB.kind(UIScrollView.self))]),
                       SB.state("overflow", 4, marks: [("toolbarOverflowMenu#items", bar)]),
                       SB.state("minimized", 5, hold: 4.5, marks: [("toolbarMinimizationBehavior#scrolled", bar),
                                                                  ("toolbarMinimizationRestoration#scrolled", bar),
                                                                  ("toolbarMinimizationSafeAreaAdjustment#scrolled", bar)]),
                     ]) {
        stepped { SBToolbarScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.navigation.search",
                     components: ["searchable", "searchSuggestions", "searchCompletion", "searchScopes", "searchPresentationToolbarBehavior"],
                     states: [
                       SB.state("idle", 0, marks: [("searchable#idle", SB.kind(UISearchBar.self))]),
                       SB.state("active", 1, hold: 4.5, marks: [("searchable#active", SB.kind(UISearchBar.self))]),
                       SB.state("typed", 2, hold: 4.5, marks: [("searchable#typed", SB.kind(UISearchBar.self)),
                                                              ("searchScopes#segments", SB.kind(UISegmentedControl.self)),
                                                              ("searchPresentationToolbarBehavior#avoid-hiding", bar)]),
                       SB.state("token", 3, hold: 4.5, marks: [("searchable#token", SB.kind(UISearchBar.self))]),
                       SB.state("dismissed", 0),
                     ]) {
        stepped { SBSearchScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.navigation.find", components: ["findNavigator", "findDisabled", "replaceDisabled"],
                     states: [
                       SB.state("editor", 0),
                       SB.state("find-replace", 1, hold: 4.5, marks: [("findNavigator#replace", SB.named("FindNavigator"))]),
                       SB.state("find-only", 2, hold: 4.5, present: true, marks: [("replaceDisabled#find-only", SB.named("FindNavigator"))]),
                       SB.state("closed", 0),
                     ]) {
        stepped { SBFindScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.navigation.split", components: ["NavigationSplitView"],
                     states: [SB.state("sidebar", 0, hides: ["NavigationSplitView#content", "NavigationSplitView#detail"]),
                              SB.state("content", 1, hold: 4, hides: ["NavigationSplitView#sidebar", "NavigationSplitView#detail"]),
                              SB.state("detail", 2, hold: 4, hides: ["NavigationSplitView#sidebar", "NavigationSplitView#content"])]) {
        stepped { SBSplitScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.navigation.tabview",
                     components: ["TabView", "Tab", "tabBarMinimizeBehavior", "tabViewBottomAccessory"],
                     states: [
                       SB.state("first", 0, marks: [("TabView#tab-bar", tabBar)]),
                       SB.state("second", 1, marks: [("TabView#tab-bar", tabBar)]),
                       SB.state("search-tab", 2, hold: 4, marks: [("Tab#search-role", tabBar)]),
                       SB.state("minimized", 3, hold: 4.5, after: 1.0, marks: [("tabBarMinimizeBehavior#scrolled", tabBar)]),
                     ]) {
        stepped { SBTabScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.navigation.tabview-page", components: ["TabView", "PageTabViewStyle"],
                     states: [SB.state("page-1", 0), SB.state("page-2", 1, hold: 4), SB.state("page-3", 2, hold: 4)]) {
        stepped { SBPageScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.navigation.tabview-adaptable",
                     components: ["TabView", "TabSection", "SidebarAdaptableTabViewStyle", "defaultTabBarPlacement"],
                     states: [SB.state("tabs", 0, marks: [("TabView#adaptable-bar", tabBar), ("defaultTabBarPlacement#tab-bar", tabBar)]),
                              SB.state("section-tab", 1, marks: [("TabSection#selected", tabBar)])]) {
        stepped { SBAdaptableScreen(step: $0) }
      },
    ]
  }
}

private let sbMailboxes = ["Inbox", "Drafts", "Sent", "Archive", "Junk"]

private struct SBNavStackScreen: View {
  @ObservedObject var step: SBStep

  private var path: Binding<[String]> {
    Binding(get: {
      switch step.value {
      case 1: ["Inbox"]
      case 2: ["Inbox", "Message"]
      default: []
      }
    }, set: { step.value = min($0.count, 2) })
  }

  var body: some View {
    NavigationStack(path: path) {
      List {
        Section("Mailboxes") {
          ForEach(sbMailboxes, id: \.self) { name in
            NavigationLink(value: name) { Label(name, systemImage: name == "Inbox" ? "tray" : "folder") }
              .badge(name == "Inbox" ? 12 : 0)
              .modifier(SBMarkIf(id: name == "Inbox" ? "NavigationLink#value" : nil))
          }
          .onDelete { _ in }
        }
        Section("Other") {
          NavigationLink { Text("Settings") } label: { Label("Settings", systemImage: "gear") }
            .coverage("NavigationLink#destination-view")
          NavigationLink("Disabled link", value: "Disabled").disabled(true).coverage("NavigationLink#disabled")
          NavigationLink(value: "Long") {
            Text("A navigation link with a long title that wraps onto a second line in the list row")
          }
          .coverage("NavigationLink#long-title")
        }
      }
      .navigationTitle("Mail")
      .navigationBarTitleDisplayMode(.large)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) { EditButton().coverage("EditButton#toolbar") }
        ToolbarItem(placement: .topBarLeading) { Button("Filter", systemImage: "line.3.horizontal.decrease") {} }
      }
      .environment(\.editMode, .constant(step.value == 5 ? .active : .inactive))
      .navigationDestination(for: String.self) { name in
        if name == "Message" { SBMessageView() } else { SBMailboxView(name: name) }
      }
      .navigationDestination(isPresented: step.binding(3)) {
        Form {
          Toggle("Fetch new data", isOn: .constant(true))
          LabeledContent("Account", value: "iCloud")
        }
        .navigationTitle("Settings")
        .coverage("navigationDestination#is-presented-content")
      }
      .navigationDestination(item: step.item(4, "Draft")) { item in
        Text("Editing \(item)").font(.title2).frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Color.yellow.opacity(0.2))
          .navigationTitle(item)
          .coverage("navigationDestination#item-content")
      }
    }
    .coverage("NavigationStack#root")
  }
}

private struct SBMailboxView: View {
  let name: String
  var body: some View {
    List(0 ..< 12, id: \.self) { index in
      NavigationLink(value: "Message") {
        VStack(alignment: .leading, spacing: 2) {
          Text(["Ana", "Ben", "Chloe", "Dev"][index % 4]).font(.headline)
          Text("Lunch on Friday? Let me know if noon works.").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
      }
    }
    .navigationTitle(name)
    .navigationSubtitle("12 unread")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItemGroup(placement: .bottomBar) {
        Button("Filter", systemImage: "line.3.horizontal.decrease.circle") {}
        Spacer()
        Button("Compose", systemImage: "square.and.pencil") {}
      }
    }
    .coverage("NavigationStack#pushed")
  }
}

private struct SBMessageView: View {
  var body: some View {
    ScrollView {
      Text(String(repeating: "Lunch on Friday? I found a new place near the office. ", count: 8))
        .padding()
    }
    .navigationTitle("Lunch on Friday?")
    .toolbarTitleDisplayMode(.inlineLarge)
    .navigationBarBackButtonHidden(true)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark") {} }
      ToolbarItemGroup(placement: .topBarTrailing) {
        Button("Reply", systemImage: "arrowshape.turn.up.left") {}
        Button("Flag", systemImage: "flag.fill") {}.tint(.orange)
      }
    }
    .coverage("NavigationStack#message")
  }
}

private struct SBToolbarScreen: View {
  @ObservedObject var step: SBStep
  @State private var position = ScrollPosition(edge: .top)

  var body: some View {
    NavigationStack {
      ScrollView {
        LazyVStack(spacing: 12) {
          ForEach(0 ..< 30, id: \.self) { index in
            RoundedRectangle(cornerRadius: 14)
              .fill([Color.orange, .blue, .green, .purple, .pink][index % 5].gradient)
              .frame(height: 90)
              .overlay(alignment: .bottomLeading) { Text("Album \(index + 1)").font(.headline).foregroundStyle(.white).padding(10) }
          }
        }
        .padding(.horizontal, 28)
      }
      .scrollPosition($position)
      .navigationTitle("Albums")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) { Button("Select") {} }
        ToolbarItemGroup(placement: .topBarTrailing) {
          Button("Add", systemImage: "plus") {}
          Button("More", systemImage: "ellipsis") {}
        }
        ToolbarItemGroup(placement: .bottomBar) {
          Button("Share", systemImage: "square.and.arrow.up") {}
          Spacer()
          Button("Favorite", systemImage: "heart") {}
          Button("Delete", systemImage: "trash") {}.tint(.red)
        }
      }
      .modifier(SBToolbarVariant(step: step.value))
    }
    .coverage("toolbar#stack")
    .onChange(of: step.value) { _, value in
      withAnimation(.easeInOut(duration: 1)) {
        if value == 5 { position.scrollTo(edge: .bottom) } else { position.scrollTo(edge: .top) }
      }
    }
  }
}

private struct SBToolbarVariant: ViewModifier {
  let step: Int

  @ViewBuilder
  func body(content: Content) -> some View {
    switch step {
    case 1:
      content
        .toolbarBackground(Color.orange, for: .navigationBar, .bottomBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar, .bottomBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    case 2:
      content
        .toolbarRole(.editor)
        .navigationDocument(URL(string: "https://example.com/albums.pdf")!)
        .toolbarTitleMenu {
          Button("Rename", systemImage: "pencil") {}
          Button("Duplicate", systemImage: "plus.square.on.square") {}
          Button("Delete", systemImage: "trash", role: .destructive) {}
        }
    case 3:
      content
        .toolbar(.hidden, for: .navigationBar)
        .toolbarVisibility(.hidden, for: .bottomBar)
    case 4, 5:
      if #available(iOS 27.0, *) {
        content
          .toolbarOverflowMenu {
            Button("Archive", systemImage: "archivebox") {}
            Button("Print", systemImage: "printer") {}
          }
          .toolbarMinimizationBehavior(.onScrollDown, for: .navigationBar, .bottomBar)
          .toolbarMinimizationRestoration(.atScrollEdge, for: .navigationBar, .bottomBar)
          .toolbarMinimizationSafeAreaAdjustment(.enabled, for: .navigationBar, .bottomBar)
      } else {
        content
      }
    default:
      content
    }
  }
}

private struct SBFruitToken: Identifiable, Hashable {
  let name: String
  let symbol: String
  var id: String { name }
  static let all = [SBFruitToken(name: "Citrus", symbol: "leaf"), SBFruitToken(name: "Berries", symbol: "circle.grid.3x3.fill")]
}

private struct SBSearchScreen: View {
  @ObservedObject var step: SBStep
  @State private var text = ""
  @State private var tokens: [SBFruitToken] = []
  @State private var scope = "All"
  private let fruits = ["Apple", "Apricot", "Avocado", "Banana", "Blackberry", "Blueberry", "Cherry", "Grape", "Grapefruit",
                        "Lemon", "Lime", "Mango", "Orange", "Papaya", "Peach", "Pear", "Raspberry", "Strawberry"]

  var body: some View {
    NavigationStack {
      List(fruits.filter { text.isEmpty || $0.localizedCaseInsensitiveContains(text) }, id: \.self) { fruit in
        Label(fruit, systemImage: "leaf.fill")
      }
      .navigationTitle("Fruit")
      .searchable(text: $text, tokens: $tokens, isPresented: step.binding([1, 2, 3]),
                  placement: .navigationBarDrawer(displayMode: .always), prompt: "Search fruit") { token in
        Label(token.name, systemImage: token.symbol)
      }
      .searchSuggestions {
        if text.isEmpty && tokens.isEmpty {
          Label("Apple", systemImage: "magnifyingglass").searchCompletion("Apple").coverage("searchSuggestions#first")
          Label("Banana", systemImage: "magnifyingglass").searchCompletion("Banana").coverage("searchCompletion#banana")
          Label("Cherry", systemImage: "magnifyingglass").searchCompletion("Cherry")
        }
      }
      .searchScopes($scope, activation: .onSearchPresentation) {
        Text("All").tag("All")
        Text("Citrus").tag("Citrus")
        Text("Berries").tag("Berries")
      }
      .searchPresentationToolbarBehavior(.avoidHidingContent)
    }
    .coverage("searchable#stack")
    .onChange(of: step.value) { _, value in
      text = value == 2 ? "ap" : ""
      tokens = value == 3 ? [SBFruitToken.all[0]] : []
    }
  }
}

private struct SBFindScreen: View {
  @ObservedObject var step: SBStep
  @State private var text = String(repeating: "Session replay records the screen as wireframes. Find the word replay in this text. ", count: 6)

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("findNavigator").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
      TextEditor(text: $text)
        .findNavigator(isPresented: step.binding([1, 2]))
        .replaceDisabled(step.value == 2)
        .findDisabled(false)
        .frame(height: 300)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
        .coverage("findNavigator#editor")
      Text("findDisabled(true)").font(.caption).foregroundStyle(.secondary)
      TextEditor(text: .constant("Find is disabled in this editor."))
        .findDisabled(true)
        .frame(height: 80)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
        .coverage("findDisabled#editor")
      Spacer()
    }
    .padding(.horizontal, 28)
    .padding(.top, 8)
  }
}

private struct SBSplitScreen: View {
  @ObservedObject var step: SBStep

  private var column: Binding<NavigationSplitViewColumn> {
    Binding(get: { [.sidebar, .content, .detail][min(step.value, 2)] }, set: { _ in })
  }

  var body: some View {
    NavigationSplitView(columnVisibility: .constant(.all), preferredCompactColumn: column) {
      List(["Favorites", "Recents", "Shared", "Trash"], id: \.self) { Label($0, systemImage: "folder") }
        .navigationTitle("Folders")
        .coverage("NavigationSplitView#sidebar")
    } content: {
      List(1 ... 10, id: \.self) { Text("Note \($0)") }
        .navigationTitle("Favorites")
        .coverage("NavigationSplitView#content")
    } detail: {
      Text("Note 1 body text").font(.title3).frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Note 1")
        .coverage("NavigationSplitView#detail")
    }
  }
}

private struct SBTabScreen: View {
  @ObservedObject var step: SBStep
  @State private var position = ScrollPosition(edge: .top)

  private var selection: Binding<Int> {
    Binding(get: { [0, 1, 3, 0][min(step.value, 3)] }, set: { _ in })
  }

  var body: some View {
    TabView(selection: selection) {
      Tab("Listen Now", systemImage: "play.circle.fill", value: 0) {
        NavigationStack {
          ScrollView {
            LazyVStack(spacing: 14) {
              ForEach(0 ..< 24, id: \.self) { index in
                RoundedRectangle(cornerRadius: 16).fill([Color.pink, .indigo, .teal][index % 3].gradient).frame(height: 120)
              }
            }
            .padding(.horizontal, 28)
          }
          .scrollPosition($position)
          .navigationTitle("Listen Now")
        }
        .coverage("TabView#first-content")
      }
      .badge(3)
      Tab("Library", systemImage: "square.stack.fill", value: 1) {
        NavigationStack {
          List(["Playlists", "Artists", "Albums", "Songs", "Downloaded"], id: \.self) { Label($0, systemImage: "music.note.list") }
            .navigationTitle("Library")
        }
        .coverage("TabView#second-content")
      }
      .badge("New")
      Tab("Radio", systemImage: "dot.radiowaves.left.and.right", value: 2) {
        Text("Radio")
      }
      Tab(value: 3, role: .search) {
        NavigationStack {
          List(["Pop", "Jazz", "Classical"], id: \.self) { Text($0) }
            .navigationTitle("Search")
        }
        .coverage("Tab#search-content")
      }
    }
    .tabBarMinimizeBehavior(.onScrollDown)
    .tabViewBottomAccessory {
      HStack(spacing: 10) {
        RoundedRectangle(cornerRadius: 4).fill(.orange).frame(width: 28, height: 28)
        Text("Sample Song").font(.subheadline.weight(.medium))
        Spacer()
        Image(systemName: "play.fill")
        Image(systemName: "forward.fill")
      }
      .padding(.horizontal, 14)
      .coverage("tabViewBottomAccessory#player")
    }
    .onChange(of: step.value) { _, value in
      withAnimation(.easeInOut(duration: 1)) {
        if value == 3 { position.scrollTo(edge: .bottom) } else { position.scrollTo(edge: .top) }
      }
    }
  }
}

private struct SBPageScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("TabView .page").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
      TabView(selection: Binding(get: { step.value }, set: { step.value = $0 })) {
        ForEach(0 ..< 4, id: \.self) { index in
          RoundedRectangle(cornerRadius: 20)
            .fill([Color.orange, .blue, .green, .purple][index].gradient)
            .overlay(Text("Page \(index + 1)").font(.largeTitle.bold()).foregroundStyle(.white))
            .padding(.horizontal, 8)
            .tag(index)
        }
      }
      .tabViewStyle(.page(indexDisplayMode: .always))
      .indexViewStyle(.page(backgroundDisplayMode: .always))
      .frame(height: 340)
      .coverage("TabView#page-dots")
      .coverage("PageTabViewStyle#always")
      Text("indexDisplayMode .never").font(.caption).foregroundStyle(.secondary)
      TabView(selection: Binding(get: { step.value }, set: { step.value = $0 })) {
        ForEach(0 ..< 4, id: \.self) { index in
          Image(systemName: ["sun.max.fill", "cloud.fill", "cloud.rain.fill", "snowflake"][index])
            .font(.system(size: 64)).symbolRenderingMode(.multicolor).tag(index)
        }
      }
      .tabViewStyle(.page(indexDisplayMode: .never))
      .frame(height: 160)
      .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 16))
      .coverage("TabView#page-no-dots")
      Spacer()
    }
    .padding(.horizontal, 28)
    .padding(.top, 8)
    .animation(.easeInOut(duration: 0.6), value: step.value)
  }
}

private struct SBAdaptableScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    let tabs = TabView(selection: Binding(get: { step.value == 1 ? "albums" : "home" }, set: { _ in })) {
      Tab("Home", systemImage: "house.fill", value: "home") {
        NavigationStack { Text("Home").navigationTitle("Home") }.coverage("TabView#adaptable-content")
      }
      Tab("Browse", systemImage: "square.grid.2x2.fill", value: "browse") { Text("Browse") }
      TabSection("Library") {
        Tab("Albums", systemImage: "square.stack", value: "albums") {
          NavigationStack { Text("Albums").navigationTitle("Albums") }.coverage("TabSection#albums-content")
        }
        Tab("Artists", systemImage: "music.mic", value: "artists") { Text("Artists") }
      }
    }
    .tabViewStyle(.sidebarAdaptable)
    if #available(iOS 27.0, *) {
      tabs.defaultTabBarPlacement(.tabBar)
    } else {
      tabs
    }
  }
}

private struct SBNavigationViewScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    NavigationView {
      List {
        Section("Legacy NavigationView") {
          ForEach(["General", "Privacy", "Display"], id: \.self) { name in
            NavigationLink(destination: Text(name).navigationTitle(name)) { Label(name, systemImage: "gear") }
          }
        }
        Section {
          NavigationLink("Programmatic link", destination: SBLegacyDetail(), isActive: step.binding(1))
            .coverage("NavigationLink#is-active")
        }
      }
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.large)
      .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Help", systemImage: "questionmark.circle") {} } }
    }
    .navigationViewStyle(.stack)
    .coverage("NavigationView#stack")
  }
}

private struct SBLegacyDetail: View {
  var body: some View {
    Form {
      Toggle("Bold text", isOn: .constant(true))
      LabeledContent("Text size", value: "Large")
      Text("Pushed with NavigationLink(destination:isActive:) inside a stack-style NavigationView.").foregroundStyle(.secondary)
    }
    .navigationTitle("Detail")
    .navigationBarTitleDisplayMode(.inline)
    .coverage("NavigationView#detail")
  }
}
