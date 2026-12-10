/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import SwiftUI
import UIKit

enum SwiftUIAnimationFamily: CoverageFamily {
  static let name = "SwiftUIAnimation"

  @MainActor static var screens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.animation.implicit", components: ["animation"], hold: 5) {
        hosting(SBImplicitScreen())
      },
      CoverageScreen(id: "swiftui.animation.explicit",
                     components: ["withAnimation", "transaction", "withTransaction", "geometryGroup"],
                     states: [SB.state("start", 0), SB.state("moved", 1, hold: 4.5), SB.state("back", 2, hold: 4.5)]) {
        stepped { SBExplicitScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.animation.transitions", components: ["transition"],
                     states: [SB.state("shown", 0), SB.state("removing", 1, hold: 4.5), SB.state("inserting", 2, hold: 4.5)]) {
        stepped { SBTransitionScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.animation.matched-geometry", components: ["matchedGeometryEffect", "geometryGroup"],
                     states: [SB.state("compact", 0), SB.state("expanded", 1, hold: 4.5), SB.state("compact-again", 2, hold: 4.5)]) {
        stepped { SBMatchedScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.animation.zoom-transition", components: ["navigationTransition", "matchedTransitionSource"],
                     states: [SB.state("grid", 0), SB.state("zoomed", 1, hold: 4.5), SB.state("closed", 0, hold: 4),
                              SB.state("zoomed-configured", 2, hold: 4.5)]) {
        stepped { SBZoomScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.animation.content-transition", components: ["contentTransition"],
                     states: [SB.state("first", 0), SB.state("second", 1, hold: 4), SB.state("third", 2, hold: 4), SB.state("fourth", 3, hold: 4)]) {
        stepped { SBContentTransitionScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.animation.phase-keyframe",
                     components: ["phaseAnimator", "PhaseAnimator", "keyframeAnimator", "KeyframeAnimator"],
                     states: [SB.state("looping", 0), SB.state("triggered", 1), SB.state("triggered-again", 2)], hold: 5) {
        stepped { SBPhaseKeyframeScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.animation.timeline", components: ["TimelineView"], hold: 5) {
        hosting(SBTimelineScreen())
      },
    ]
  }
}

private struct SBImplicitScreen: View {
  @State private var on = false

  var body: some View {
    SBTiles("Implicit animation (repeatForever)", columns: 3, [
      SUISample("animation#repeat-scale", "scale easeInOut", height: 100) {
        Circle().fill(.orange).frame(width: 70, height: 70).scaleEffect(on ? 1 : 0.4)
          .animation(.easeInOut(duration: 1.2).repeatForever(), value: on)
      },
      SUISample("animation#repeat-offset", "offset", height: 100) {
        Capsule().fill(.blue).frame(width: 40, height: 24).offset(x: on ? 30 : -30)
          .animation(.easeInOut(duration: 1).repeatForever(), value: on)
      },
      SUISample("animation#color", "color", height: 100) {
        RoundedRectangle(cornerRadius: 14).fill(on ? Color.purple : Color.yellow).frame(width: 80, height: 70)
          .animation(.linear(duration: 1.5).repeatForever(), value: on)
      },
      SUISample("animation#rotation-linear", "rotation linear", height: 100) {
        Image(systemName: "gear").font(.system(size: 54)).rotationEffect(.degrees(on ? 360 : 0))
          .animation(.linear(duration: 2).repeatForever(autoreverses: false), value: on)
      },
      SUISample("animation#spring", "spring bounce", height: 100) {
        Circle().fill(.green).frame(width: 40, height: 40).offset(y: on ? 30 : -30)
          .animation(.spring(duration: 1, bounce: 0.6).repeatForever(), value: on)
      },
      SUISample("animation#body", "animation(_:body:)", height: 100) {
        RoundedRectangle(cornerRadius: 10).fill(.pink).frame(width: 60, height: 60)
          .animation(.easeInOut(duration: 1.4).repeatForever()) { $0.rotationEffect(.degrees(on ? 45 : 0)).opacity(on ? 0.4 : 1) }
      },
      SUISample("animation#corner-radius", "shape morph", height: 100) {
        RoundedRectangle(cornerRadius: on ? 40 : 4).fill(.teal).frame(width: 80, height: 80)
          .animation(.smooth(duration: 1.3).repeatForever(), value: on)
      },
      SUISample("animation#trim", "trim progress", height: 100) {
        Circle().trim(from: 0, to: on ? 0.95 : 0.05).stroke(.indigo, style: StrokeStyle(lineWidth: 8, lineCap: .round)).frame(width: 64, height: 64)
          .rotationEffect(.degrees(-90))
          .animation(.easeInOut(duration: 1.6).repeatForever(), value: on)
      },
      SUISample("animation#blur", "blur + opacity", height: 100) {
        Text("Focus").font(.title.bold()).blur(radius: on ? 0 : 6).opacity(on ? 1 : 0.3)
          .animation(.easeInOut(duration: 1.2).repeatForever(), value: on)
      },
      SUISample("animation#text-size", "text scale", full: true, height: 80) {
        Text("Animated text").font(.system(size: 28, weight: .bold)).scaleEffect(on ? 1.2 : 0.8)
          .animation(.easeInOut(duration: 1.5).repeatForever(), value: on)
      },
    ])
    .onAppear { on = true }
  }
}

private struct SBExplicitScreen: View {
  @ObservedObject var step: SBStep
  @State private var moved = false
  @State private var done = false
  @State private var jumped = false
  @State private var keyJumped = false
  @State private var grown = false

  var body: some View {
    SBTiles("Explicit animation and transactions", columns: 2, [
      SUISample("withAnimation#spring", "withAnimation spring", height: 90) {
        RoundedRectangle(cornerRadius: 12).fill(.orange).frame(width: 50, height: 50)
          .frame(maxWidth: .infinity, alignment: moved ? .trailing : .leading)
      },
      SUISample("withAnimation#completion", "completion criteria", height: 90) {
        Circle().fill(done ? Color.green : Color.gray).frame(width: 50, height: 50)
          .offset(x: moved ? 50 : -50)
      },
      SUISample("transaction#override", "transaction(_:) linear 3s", height: 90) {
        Capsule().fill(.blue).frame(width: moved ? 160 : 40, height: 30)
          .transaction { $0.animation = .linear(duration: 3) }
      },
      SUISample("transaction#value", "transaction(value:)", height: 90) {
        Image(systemName: "arrow.up").font(.largeTitle).rotationEffect(.degrees(moved ? 180 : 0))
          .transaction(value: moved) { $0.animation = .bouncy(duration: 2) }
      },
      SUISample("transaction#body", "transaction(_:body:)", height: 90) {
        Text("Body").font(.title2.bold())
          .transaction { $0.animation = .easeIn(duration: 2.5) } body: { $0.scaleEffect(moved ? 1.6 : 0.8) }
      },
      SUISample("withTransaction#no-animation", "withTransaction nil", height: 90) {
        Rectangle().fill(.purple).frame(width: 50, height: 50)
          .frame(maxWidth: .infinity, alignment: jumped ? .trailing : .leading)
      },
      SUISample("withTransaction#keypath", "withTransaction keypath", height: 90) {
        Rectangle().fill(.pink).frame(width: 50, height: 50)
          .frame(maxWidth: .infinity, alignment: keyJumped ? .trailing : .leading)
      },
      SUISample("geometryGroup#grow", "geometryGroup", height: 90) {
        VStack(spacing: 4) {
          if grown { Text("Inserted").font(.caption).padding(4).background(.yellow) }
          Text("Group").padding(6).background(.mint)
        }
        .geometryGroup()
        .frame(height: grown ? 80 : 40)
        .border(.gray)
      },
    ])
    .onChange(of: step.value) { _, value in
      let target = value == 1
      withAnimation(.spring(duration: 2, bounce: 0.3)) { moved = target; grown = target }
      withAnimation(.easeInOut(duration: 1.5), completionCriteria: .logicallyComplete) { done = false } completion: { done = target }
      withTransaction(Transaction(animation: nil)) { jumped = target }
      withTransaction(\.disablesAnimations, true) { keyJumped = target }
    }
  }
}

private struct SBTransitionScreen: View {
  @ObservedObject var step: SBStep

  private func slot<V: View>(_ transition: AnyTransition, @ViewBuilder _ content: () -> V) -> some View {
    ZStack {
      if step.value != 1 { content().transition(transition) }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
    .animation(.easeInOut(duration: 1.8), value: step.value)
  }

  private func tile(_ color: Color, _ text: String) -> some View {
    Text(text).font(.headline).foregroundStyle(.white).frame(width: 96, height: 64).background(color.gradient, in: .rect(cornerRadius: 12))
  }

  var body: some View {
    SBTiles("Transitions (1.8 s)", columns: 3, [
      SUISample("transition#opacity", "opacity", height: 90) { slot(.opacity) { tile(.orange, "Opacity") } },
      SUISample("transition#scale", "scale", height: 90) { slot(.scale) { tile(.blue, "Scale") } },
      SUISample("transition#slide", "slide", height: 90) { slot(.slide) { tile(.green, "Slide") } },
      SUISample("transition#move-bottom", "move bottom", height: 90) { slot(.move(edge: .bottom)) { tile(.purple, "Move") } },
      SUISample("transition#push", "push leading", height: 90) { slot(.push(from: .leading)) { tile(.pink, "Push") } },
      SUISample("transition#blur-replace", "blurReplace", height: 90) { slot(AnyTransition(.blurReplace)) { tile(.teal, "Blur") } },
      SUISample("transition#asymmetric", "asymmetric", height: 90) {
        slot(.asymmetric(insertion: .scale(scale: 0.1, anchor: .topLeading), removal: .opacity)) { tile(.indigo, "Asym") }
      },
      SUISample("transition#combined", "offset + opacity", height: 90) {
        slot(.offset(x: 0, y: -40).combined(with: .opacity)) { tile(.brown, "Combo") }
      },
      SUISample("transition#symbol", "symbolEffect transition", height: 90) {
        ZStack {
          if step.value != 1 {
            Image(systemName: "star.fill").font(.system(size: 48)).foregroundStyle(.yellow).transition(.symbolEffect(.appear))
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 1.8), value: step.value)
      },
    ])
  }
}

private struct SBMatchedScreen: View {
  @ObservedObject var step: SBStep
  @Namespace private var space

  var body: some View {
    let expanded = step.value == 1
    VStack(alignment: .leading, spacing: 24) {
      Text("matchedGeometryEffect").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
      ZStack(alignment: .topLeading) {
        if expanded {
          VStack(alignment: .leading, spacing: 12) {
            Image.sbPhoto.resizable().scaledToFill().frame(height: 220).clipShape(.rect(cornerRadius: 24))
              .matchedGeometryEffect(id: "photo", in: space)
            Text("Sample photo").font(.title.bold()).matchedGeometryEffect(id: "title", in: space)
            Text("Expanded card with details").foregroundStyle(.secondary)
          }
        } else {
          HStack(spacing: 12) {
            Image.sbPhoto.resizable().scaledToFill().frame(width: 80, height: 80).clipShape(.rect(cornerRadius: 12))
              .matchedGeometryEffect(id: "photo", in: space)
            Text("Sample photo").font(.headline).matchedGeometryEffect(id: "title", in: space)
          }
        }
      }
      .frame(height: 320, alignment: .topLeading)
      .coverage("matchedGeometryEffect#card")
      HStack(spacing: 0) {
        ForEach(0 ..< 3, id: \.self) { index in
          Text(["Day", "Week", "Month"][index]).frame(maxWidth: .infinity).padding(.vertical, 10)
            .background {
              if index == step.value { Capsule().fill(.orange.opacity(0.3)).matchedGeometryEffect(id: "selection", in: space) }
            }
        }
      }
      .background(Capsule().stroke(.quaternary))
      .coverage("matchedGeometryEffect#selection")
      HStack {
        Text("Header").font(.headline)
        Spacer()
        if expanded { Text("Extra badge").font(.caption).padding(6).background(.yellow, in: .capsule).transition(.scale) }
      }
      .padding()
      .frame(height: expanded ? 120 : 60, alignment: .top)
      .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 12))
      .geometryGroup()
      .coverage("geometryGroup#header")
      Spacer()
    }
    .padding(.horizontal, 28)
    .padding(.top, 8)
    .animation(.spring(duration: 1.6, bounce: 0.25), value: step.value)
  }
}

private struct SBZoomScreen: View {
  @ObservedObject var step: SBStep
  @Namespace private var zoom

  private var path: Binding<[Int]> {
    Binding(get: { step.value == 0 ? [] : [step.value == 1 ? 0 : 3] }, set: { if $0.isEmpty { step.value = 0 } })
  }

  var body: some View {
    NavigationStack(path: path) {
      ScrollView {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
          ForEach(0 ..< 6, id: \.self) { index in
            NavigationLink(value: index) {
              RoundedRectangle(cornerRadius: 18).fill([Color.orange, .blue, .green, .purple, .pink, .teal][index].gradient)
                .frame(height: 140)
                .overlay(Text("Item \(index + 1)").font(.headline).foregroundStyle(.white))
            }
            .modifier(SBZoomSource(index: index, namespace: zoom))
          }
        }
        .padding(.horizontal, 28)
      }
      .navigationTitle("Zoom")
      .navigationDestination(for: Int.self) { index in
        VStack {
          RoundedRectangle(cornerRadius: 30).fill([Color.orange, .blue, .green, .purple, .pink, .teal][index].gradient)
            .frame(height: 420)
            .overlay(Text("Item \(index + 1)").font(.largeTitle.bold()).foregroundStyle(.white))
          Spacer()
        }
        .padding()
        .navigationTransition(.zoom(sourceID: index, in: zoom))
        .coverage("navigationTransition#zoom")
      }
    }
    .coverage("navigationTransition#stack")
  }
}

private struct SBZoomSource: ViewModifier {
  let index: Int
  let namespace: Namespace.ID

  @ViewBuilder
  func body(content: Content) -> some View {
    if index == 3 {
      content
        .matchedTransitionSource(id: index, in: namespace) { $0.background(.black).clipShape(.rect(cornerRadius: 30)).shadow(radius: 10) }
        .coverage("matchedTransitionSource#configured")
    } else {
      content.matchedTransitionSource(id: index, in: namespace).modifier(SBMarkIf(id: index == 0 ? "matchedTransitionSource#plain" : nil))
    }
  }
}

private struct SBContentTransitionScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    let value = [128, 1_024, 87, 4_096][min(step.value, 3)]
    SBTiles("contentTransition", columns: 2, [
      SUISample("contentTransition#numeric-text", "numericText(value:)", height: 90) {
        Text(value, format: .number).font(.system(size: 44, weight: .bold).monospacedDigit()).contentTransition(.numericText(value: Double(value)))
      },
      SUISample("contentTransition#numeric-countdown", "numericText(countsDown:)", height: 90) {
        Text("\(10 - step.value)").font(.system(size: 44, weight: .bold)).contentTransition(.numericText(countsDown: true))
      },
      SUISample("contentTransition#interpolate", "interpolate", height: 90) {
        Text("Weight").font(.system(size: 34, weight: step.value.isMultiple(of: 2) ? .ultraLight : .black))
          .foregroundStyle(step.value.isMultiple(of: 2) ? Color.blue : Color.orange)
          .contentTransition(.interpolate)
      },
      SUISample("contentTransition#opacity", "opacity", height: 90) {
        Text(["Hello", "Bonjour", "Hola", "Ciao"][min(step.value, 3)]).font(.largeTitle.bold()).contentTransition(.opacity)
      },
      SUISample("contentTransition#identity", "identity", height: 90) {
        Text(["One", "Two", "Three", "Four"][min(step.value, 3)]).font(.largeTitle.bold()).contentTransition(.identity)
      },
      SUISample("contentTransition#symbol-replace", "symbolEffect replace", height: 90) {
        Image(systemName: ["play.fill", "pause.fill", "stop.fill", "forward.fill"][min(step.value, 3)])
          .font(.system(size: 48)).contentTransition(.symbolEffect(.replace))
      },
      SUISample("contentTransition#symbol-magic", "replace magic", height: 90) {
        Image(systemName: step.value.isMultiple(of: 2) ? "bell" : "bell.slash")
          .font(.system(size: 48)).contentTransition(.symbolEffect(.replace.magic(fallback: .downUp.byLayer)))
      },
    ])
    .animation(.smooth(duration: 1.4), value: step.value)
  }
}

private enum SBPhase: CaseIterable { case small, large, tilted }

private struct SBKeyframes {
  var scale = 1.0
  var offset = 0.0
  var angle = Angle.zero
}

private struct SBPhaseKeyframeScreen: View {
  @ObservedObject var step: SBStep

  var body: some View {
    SBTiles("Phase and keyframe animators", columns: 2, [
      SUISample("phaseAnimator#looping", "phaseAnimator looping", height: 120) {
        Image(systemName: "heart.fill").font(.system(size: 50)).foregroundStyle(.red)
          .phaseAnimator(SBPhase.allCases) { content, phase in
            content.scaleEffect(phase == .large ? 1.5 : 1).rotationEffect(.degrees(phase == .tilted ? 20 : 0))
          } animation: { _ in .easeInOut(duration: 0.8) }
      },
      SUISample("phaseAnimator#trigger", "phaseAnimator(trigger:)", height: 120) {
        RoundedRectangle(cornerRadius: 14).fill(.blue).frame(width: 70, height: 70)
          .phaseAnimator(SBPhase.allCases, trigger: step.value) { content, phase in
            content.offset(y: phase == .large ? -30 : 0).rotationEffect(.degrees(phase == .tilted ? -30 : 0))
          } animation: { _ in .spring(duration: 0.9) }
      },
      SUISample("PhaseAnimator#view", "PhaseAnimator view", height: 120) {
        PhaseAnimator([0.3, 1.0, 0.6]) { value in
          Circle().fill(.green).frame(width: 80 * value, height: 80 * value).opacity(value)
        } animation: { _ in .easeInOut(duration: 0.9) }
      },
      SUISample("keyframeAnimator#repeating", "keyframeAnimator repeating", height: 120) {
        Image(systemName: "bell.fill").font(.system(size: 44)).foregroundStyle(.orange)
          .keyframeAnimator(initialValue: SBKeyframes(), repeating: true) { content, value in
            content.rotationEffect(value.angle).scaleEffect(value.scale)
          } keyframes: { _ in
            KeyframeTrack(\.angle) {
              CubicKeyframe(.degrees(25), duration: 0.25)
              CubicKeyframe(.degrees(-25), duration: 0.5)
              CubicKeyframe(.zero, duration: 0.25)
              LinearKeyframe(.zero, duration: 0.6)
            }
            KeyframeTrack(\.scale) {
              SpringKeyframe(1.3, duration: 0.5)
              SpringKeyframe(1.0, duration: 1.1)
            }
          }
      },
      SUISample("keyframeAnimator#trigger", "keyframeAnimator(trigger:)", height: 120) {
        Capsule().fill(.purple).frame(width: 60, height: 30)
          .keyframeAnimator(initialValue: SBKeyframes(), trigger: step.value) { content, value in
            content.offset(x: value.offset).scaleEffect(value.scale)
          } keyframes: { _ in
            KeyframeTrack(\.offset) {
              LinearKeyframe(60, duration: 0.8)
              SpringKeyframe(-60, duration: 1.2)
              CubicKeyframe(0, duration: 1)
            }
            KeyframeTrack(\.scale) {
              CubicKeyframe(1.5, duration: 1.5)
              CubicKeyframe(1, duration: 1.5)
            }
          }
      },
      SUISample("KeyframeAnimator#view", "KeyframeAnimator view", height: 120) {
        KeyframeAnimator(initialValue: SBKeyframes(), repeating: true) { value in
          Image(systemName: "airplane").font(.system(size: 40)).foregroundStyle(.teal)
            .offset(x: value.offset).rotationEffect(value.angle)
        } keyframes: { _ in
          KeyframeTrack(\.offset) {
            CubicKeyframe(50, duration: 1)
            CubicKeyframe(-50, duration: 2)
            CubicKeyframe(0, duration: 1)
          }
          KeyframeTrack(\.angle) {
            CubicKeyframe(.degrees(15), duration: 1)
            CubicKeyframe(.degrees(-15), duration: 2)
            CubicKeyframe(.zero, duration: 1)
          }
        }
      },
    ])
  }
}

private struct SBTimelineScreen: View {
  var body: some View {
    SBTiles("TimelineView", columns: 2, [
      SUISample("TimelineView#animation", "schedule .animation", height: 130) {
        TimelineView(.animation) { context in
          let t = context.date.timeIntervalSinceReferenceDate
          Image(systemName: "gearshape.fill").font(.system(size: 60)).foregroundStyle(.gray)
            .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 4) * 90))
        }
      },
      SUISample("TimelineView#periodic", "schedule .periodic 0.5 s", height: 130) {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
          let on = Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
          Circle().fill(on ? Color.red : Color.red.opacity(0.15)).frame(width: 50, height: 50)
        }
      },
      SUISample("TimelineView#canvas", "with Canvas", height: 130) {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
          Canvas { ctx, size in
            let t = context.date.timeIntervalSinceReferenceDate
            for index in 0 ..< 12 {
              let x = size.width * CGFloat(index) / 12 + 6
              let h = (sin(t * 3 + Double(index) / 2) + 1) / 2 * size.height * 0.8 + 6
              ctx.fill(Path(CGRect(x: x, y: size.height - h, width: 8, height: h)), with: .color(.blue))
            }
          }
        }
      },
      SUISample("TimelineView#explicit", "explicit schedule", height: 130) {
        TimelineView(.explicit((0 ..< 40).map { Date.now.addingTimeInterval(Double($0) * 0.4) })) { context in
          let phase = Int(context.date.timeIntervalSinceReferenceDate / 0.4) % 4
          HStack(spacing: 8) {
            ForEach(0 ..< 4, id: \.self) { index in
              Capsule().fill(index == phase ? Color.orange : Color.gray.opacity(0.3)).frame(width: 12, height: 36)
            }
          }
        }
      },
    ])
  }
}
