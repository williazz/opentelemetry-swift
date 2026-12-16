/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import AVFAudio
import Foundation

extension InstrumentsEvalScenario {
  /// Plays silence through AVAudioEngine and changes the audio session four times, each change bracketed by a
  /// `truth` signpost whose label names the route change reason it should cause. Interruptions cannot be injected.
  static func runAudio() {
    let session = AVAudioSession.sharedInstance()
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
      try? session.setCategory(.playback)
      try? session.setActive(true)
      engine.attach(silence)
      engine.connect(silence, to: engine.mainMixerNode, format: nil)
      try? engine.start()
    }
    Thread.sleep(forTimeInterval: 3)
    truth("kind=audio step=play-and-record expect=category_change") {
      try? session.setCategory(.playAndRecord)
    }
    Thread.sleep(forTimeInterval: 3)
    truth("kind=audio step=speaker expect=override") {
      try? session.overrideOutputAudioPort(.speaker)
    }
    Thread.sleep(forTimeInterval: 3)
    truth("kind=audio step=ambient expect=category_change") {
      try? session.setCategory(.ambient)
    }
    Thread.sleep(forTimeInterval: 3)
    truth("kind=audio step=deactivate expect=none") {
      engine.stop()
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
    Thread.sleep(forTimeInterval: 2)
  }
}
