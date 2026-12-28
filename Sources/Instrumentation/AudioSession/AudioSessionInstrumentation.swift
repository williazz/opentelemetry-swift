/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(AVFAudio) && !os(macOS)

  import AVFAudio
  import Foundation
  import OpenTelemetryApi

  /// Emits an event when the app's audio is interrupted, when its audio route changes and when the media services
  /// are lost or reset, from `AVAudioSession`'s notifications.
  ///
  /// It only listens: it never creates, configures or activates the audio session, and an app that plays no audio
  /// gets no events.
  ///
  /// ```swift
  /// AudioSessionInstrumentation.install()
  /// ```
  public final class AudioSessionInstrumentation: @unchecked Sendable {
    public static let instrumentationScopeName = "io.opentelemetry.audio-session"
    public static let interruptionEventName = "ios.audio.interruption"
    public static let routeChangeEventName = "ios.audio.route_change"
    public static let mediaServicesLostEventName = "ios.audio.media_services.lost"
    public static let mediaServicesResetEventName = "ios.audio.media_services.reset"

    public static let interruptionPhase = "ios.audio.interruption.phase"
    public static let interruptionReason = "ios.audio.interruption.reason"
    public static let interruptionShouldResume = "ios.audio.interruption.should_resume"
    public static let routeChangeReason = "ios.audio.route_change.reason"
    public static let outputPort = "ios.audio.output.port"
    public static let previousOutputPort = "ios.audio.output.previous_port"
    public static let inputPort = "ios.audio.input.port"
    public static let category = "ios.audio.session.category"
    public static let sampleRate = "ios.audio.sample_rate"
    public static let ioBufferDuration = "ios.audio.io_buffer_duration"
    public static let outputLatency = "ios.audio.output_latency"

    private static let installLock = NSLock()
    private nonisolated(unsafe) static var installed: AudioSessionInstrumentation?

    /// Whether `install` has run.
    package static var hasInstalled: Bool {
      installLock.withLock { installed != nil }
    }

    private let loggerProvider: LoggerProvider?
    private var observers: [NSObjectProtocol] = []

    /// Starts emitting audio session events, once per process; later calls do nothing.
    ///
    /// - Parameter loggerProvider: The provider to emit with. Defaults to the global one, read at each event.
    @discardableResult
    public static func install(loggerProvider: LoggerProvider? = nil) -> AudioSessionInstrumentation {
      installLock.withLock {
        if let installed {
          return installed
        }
        let instrumentation = AudioSessionInstrumentation(loggerProvider: loggerProvider)
        instrumentation.observe()
        installed = instrumentation
        return instrumentation
      }
    }

    init(loggerProvider: LoggerProvider?) {
      self.loggerProvider = loggerProvider
    }

    private func observe() {
      let center = NotificationCenter.default
      let handlers: [(Notification.Name, (Notification) -> Void)] = [
        (AVAudioSession.interruptionNotification, { [weak self] in self?.interruption($0) }),
        (AVAudioSession.routeChangeNotification, { [weak self] in self?.routeChange($0) }),
        (AVAudioSession.mediaServicesWereLostNotification, { [weak self] _ in
          self?.emit(Self.mediaServicesLostEventName, [:])
        }),
        (AVAudioSession.mediaServicesWereResetNotification, { [weak self] _ in
          self?.emit(Self.mediaServicesResetEventName, [:])
        })
      ]
      observers = handlers.map { name, handler in
        center.addObserver(forName: name, object: nil, queue: nil, using: handler)
      }
    }

    func interruption(_ notification: Notification) {
      let info = notification.userInfo ?? [:]
      guard let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
      var attributes: [String: AttributeValue] = [:]
      switch type {
      case .began:
        attributes[Self.interruptionPhase] = .string("begin")
        #if !os(tvOS)
          if let rawReason = info[AVAudioSessionInterruptionReasonKey] as? UInt {
            attributes[Self.interruptionReason] = .string(Self.interruptionReasonName(rawReason))
          }
        #endif
      case .ended:
        attributes[Self.interruptionPhase] = .string("end")
        if let rawOptions = info[AVAudioSessionInterruptionOptionKey] as? UInt {
          let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
          attributes[Self.interruptionShouldResume] = .bool(options.contains(.shouldResume))
        }
      @unknown default:
        attributes[Self.interruptionPhase] = .string("unknown")
      }
      emit(Self.interruptionEventName, attributes.merging(sessionAttributes()) { current, _ in current })
    }

    func routeChange(_ notification: Notification) {
      let info = notification.userInfo ?? [:]
      var attributes = sessionAttributes()
      if let rawReason = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
         let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) {
        attributes[Self.routeChangeReason] = .string(Self.name(of: reason))
      }
      if let previous = info[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription,
         let port = previous.outputs.first?.portType.rawValue {
        attributes[Self.previousOutputPort] = .string(port)
      }
      emit(Self.routeChangeEventName, attributes)
    }

    /// The session's route and I/O configuration now. Read only from a notification, which the system posts only
    /// once the app uses audio.
    private func sessionAttributes() -> [String: AttributeValue] {
      let session = AVAudioSession.sharedInstance()
      var attributes: [String: AttributeValue] = [
        Self.category: .string(session.category.rawValue),
        Self.sampleRate: .double(session.sampleRate),
        Self.ioBufferDuration: .double(session.ioBufferDuration),
        Self.outputLatency: .double(session.outputLatency)
      ]
      let route = session.currentRoute
      if let output = route.outputs.first?.portType.rawValue {
        attributes[Self.outputPort] = .string(output)
      }
      if let input = route.inputs.first?.portType.rawValue {
        attributes[Self.inputPort] = .string(input)
      }
      return attributes
    }

    private func emit(_ eventName: String, _ attributes: [String: AttributeValue]) {
      (loggerProvider ?? OpenTelemetry.instance.loggerProvider)
        .get(instrumentationScopeName: Self.instrumentationScopeName)
        .logRecordBuilder()
        .setEventName(eventName)
        .setTimestamp(Date())
        .setAttributes(attributes)
        .emit()
    }

    static func name(of reason: AVAudioSession.RouteChangeReason) -> String {
      switch reason {
      case .newDeviceAvailable: return "new_device_available"
      case .oldDeviceUnavailable: return "old_device_unavailable"
      case .categoryChange: return "category_change"
      case .override: return "override"
      case .wakeFromSleep: return "wake_from_sleep"
      case .noSuitableRouteForCategory: return "no_suitable_route_for_category"
      case .routeConfigurationChange: return "route_configuration_change"
      case .unknown: return "unknown"
      @unknown default: return "unknown"
      }
    }

    /// By raw value, because the cases differ by platform and OS version.
    static func interruptionReasonName(_ rawValue: UInt) -> String {
      switch rawValue {
      case 0: return "default"
      case 1: return "app_was_suspended"
      case 2: return "built_in_mic_muted"
      case 3: return "scene_was_backgrounded"
      case 4: return "route_disconnected"
      case 5: return "device_unauthenticated"
      default: return "unknown"
      }
    }
  }

#endif
