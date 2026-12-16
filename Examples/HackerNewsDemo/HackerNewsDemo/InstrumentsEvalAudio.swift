/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import AVFAudio
import Foundation
import os

extension InstrumentsEvalScenario {
  /// Plays silence through AVAudioEngine and changes the audio session four times, each change bracketed by a
  /// `truth` signpost whose label names the route change reason it should cause. Interruptions cannot be injected.
  static func runAudio() {
    let session = AVAudioSession.sharedInstance()
    let log = Logger(subsystem: "io.opentelemetry.instruments-eval.audio", category: "audio")
    func attempt(_ label: String, _ body: () throws -> Void) {
      do {
        try body()
      } catch {
        log.error("audio \(label, privacy: .public) failed: \(String(describing: error), privacy: .public)")
      }
    }
    let observer = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                                          queue: nil) { note in
      let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) ?? 99
      mark("audio route-change reason=\(reason)")
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    let engine = AVAudioEngine()
    let silence = AVAudioSourceNode { isSilence, _, _, buffers in
      isSilence.pointee = true
      for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
        if let data = buffer.mData {
          memset(data, 0, Int(buffer.mDataByteSize))
        }
      }
      return noErr
    }
    truth("kind=audio step=activate expect=none") {
      attempt("playback") { try session.setCategory(.playback) }
      attempt("activate") { try session.setActive(true) }
      engine.attach(silence)
      engine.connect(silence, to: engine.mainMixerNode, format: nil)
      attempt("engine") { try engine.start() }
    }
    Thread.sleep(forTimeInterval: 3)
    truth("kind=audio step=play-and-record expect=category_change") {
      attempt("play-and-record") { try session.setCategory(.playAndRecord) }
    }
    Thread.sleep(forTimeInterval: 3)
    truth("kind=audio step=speaker expect=override") {
      attempt("speaker") { try session.overrideOutputAudioPort(.speaker) }
    }
    Thread.sleep(forTimeInterval: 3)
    truth("kind=audio step=ambient expect=category_change") {
      attempt("ambient") { try session.setCategory(.ambient) }
    }
    Thread.sleep(forTimeInterval: 3)
    truth("kind=audio step=deactivate expect=none") {
      engine.stop()
      attempt("deactivate") { try session.setActive(false, options: .notifyOthersOnDeactivation) }
    }
    Thread.sleep(forTimeInterval: 2)
  }
}
