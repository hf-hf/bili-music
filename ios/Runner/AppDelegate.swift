import AVFoundation
import Flutter
import MediaPlayer
import UIKit

private enum DiagnosticNotificationCounts {
  static var values: [String: Int] = [:]
  static var lastValues: [String: Int] = [:]
  static var eventHandler: ((String, [String: Any]) -> Void)?

  static func record(_ name: String, notification: Notification) {
    values[name, default: 0] += 1
    if name == "now_playing_info_changed" {
      eventHandler?("native_now_playing_notification", [
        "notification_name": name,
        "notification_count": values[name] ?? 0,
      ])
    }
    if name == "audio_interruption", let userInfo = notification.userInfo {
      if let type = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt {
        lastValues["interruption_type"] = Int(type)
      }
      if let options = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
        lastValues["interruption_options"] = Int(options)
      }
    }
    if name == "audio_route_change", let userInfo = notification.userInfo,
       let reason = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt {
      lastValues["route_change_reason"] = Int(reason)
    }
  }
}

private final class DiagnosticLogActivityItem: NSObject, UIActivityItemSource {
  private let url: URL

  init(url: URL) {
    self.url = url
  }

  func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
    return url
  }

  func activityViewController(
    _ activityViewController: UIActivityViewController,
    itemForActivityType activityType: UIActivity.ActivityType?
  ) -> Any? {
    return url
  }

  func activityViewController(
    _ activityViewController: UIActivityViewController,
    subjectForActivityType activityType: UIActivity.ActivityType?
  ) -> String {
    return "iOS 播放诊断日志"
  }
}

private final class NativeNowPlayingTestPlayer {
  private(set) var player: AVPlayer?
  private(set) var item: AVPlayerItem?
  private var previousNowPlayingInfo: [String: Any]?
  private var previousPlaybackState: MPNowPlayingPlaybackState = .unknown
  private var previousCategory: AVAudioSession.Category = .soloAmbient
  private var previousMode: AVAudioSession.Mode = .default
  private var previousCategoryOptions: AVAudioSession.CategoryOptions = []
  private var endObserver: NSObjectProtocol?
  private var onEvent: ((String, [String: Any]) -> Void)?
  private var playerStatusObservation: NSKeyValueObservation?
  private var timeControlObservation: NSKeyValueObservation?

  var isActive: Bool { player != nil }

  func start(onEvent: @escaping (String, [String: Any]) -> Void) throws {
    guard player == nil else { return }
    self.onEvent = onEvent
    let fileURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("bilimusic-now-playing-test.wav")
    try Self.writeSilentWaveFile(to: fileURL)

    let center = MPNowPlayingInfoCenter.default()
    let session = AVAudioSession.sharedInstance()
    previousNowPlayingInfo = center.nowPlayingInfo
    previousPlaybackState = center.playbackState
    previousCategory = session.category
    previousMode = session.mode
    previousCategoryOptions = session.categoryOptions

    try session.setCategory(.playback, mode: .default, options: [])
    try session.setActive(true)

    let item = AVPlayerItem(url: fileURL)
    let player = AVPlayer(playerItem: item)
    player.volume = 0.15
    self.item = item
    self.player = player
    playerStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
      self?.onEvent?("native_test_item_status_changed", self?.snapshotFields ?? [:])
    }
    timeControlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
      self?.onEvent?("native_test_time_control_changed", self?.snapshotFields ?? [:])
    }
    center.nowPlayingInfo = [
      MPMediaItemPropertyTitle: "BiliMusic Native Playback Test",
      MPMediaItemPropertyArtist: "Local diagnostic audio",
      MPMediaItemPropertyPlaybackDuration: 30.0,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: 0.0,
      MPNowPlayingInfoPropertyPlaybackRate: 1.0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
    ]

    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime,
      object: item,
      queue: .main
    ) { [weak player] _ in
      player?.seek(to: .zero)
      player?.play()
    }
    player.play()
    onEvent("native_test_player_play_requested", snapshotFields)
  }

  func stop() throws {
    guard let player else { return }
    if let endObserver {
      NotificationCenter.default.removeObserver(endObserver)
    }
    player.pause()
    player.replaceCurrentItem(with: nil)
    playerStatusObservation = nil
    timeControlObservation = nil
    self.player = nil
    item = nil
    self.endObserver = nil
    onEvent = nil

    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = previousNowPlayingInfo
    center.playbackState = previousPlaybackState
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(
      previousCategory,
      mode: previousMode,
      options: previousCategoryOptions
    )
    try session.setActive(false, options: .notifyOthersOnDeactivation)
    previousNowPlayingInfo = nil
  }

  var snapshotFields: [String: Any] {
    let time = player?.currentTime().seconds ?? 0
    let duration = item?.duration.seconds ?? 0
    let session = AVAudioSession.sharedInstance()
    let nowPlaying = MPNowPlayingInfoCenter.default().nowPlayingInfo
    return [
      "native_test_active": isActive,
      "media_item_tested": nowPlaying?[MPMediaItemPropertyTitle] as? String == "BiliMusic Native Playback Test",
      "native_test_player_status": playerStatus,
      "native_test_time_control_status": timeControlStatus,
      "native_test_time_ms": Int(time.isFinite ? time * 1000 : 0),
      "native_test_duration_ms": Int(duration.isFinite ? duration * 1000 : 0),
      "native_test_item_ready": item?.status == .readyToPlay,
      "native_test_session_category": session.category.rawValue,
      "native_test_session_mode": session.mode.rawValue,
      "native_test_audio_route": session.currentRoute.outputs.map { $0.portType.rawValue },
      "native_test_now_playing": nowPlaying?.isEmpty == false,
      "native_test_playback_rate": nowPlaying?[MPNowPlayingInfoPropertyPlaybackRate] as? NSNumber ?? 0,
      "native_test_playback_state": String(MPNowPlayingInfoCenter.default().playbackState.rawValue),
      "native_test_remote_play_enabled": MPRemoteCommandCenter.shared().playCommand.isEnabled,
      "native_test_remote_pause_enabled": MPRemoteCommandCenter.shared().pauseCommand.isEnabled,
      "native_test_protected_data_available": UIApplication.shared.isProtectedDataAvailable,
    ]
  }

  private var playerStatus: String {
    switch item?.status {
    case .unknown: return "unknown"
    case .readyToPlay: return "ready"
    case .failed: return "failed"
    case .none: return "none"
    @unknown default: return "other"
    }
  }

  private var timeControlStatus: String {
    switch player?.timeControlStatus {
    case .paused: return "paused"
    case .waitingToPlayAtSpecifiedRate: return "waiting"
    case .playing: return "playing"
    case .none: return "none"
    @unknown default: return "other"
    }
  }

  private static func writeSilentWaveFile(to url: URL) throws {
    let sampleRate: UInt32 = 8_000
    let durationSeconds: UInt32 = 30
    let dataSize = sampleRate * durationSeconds * 2
    var data = Data()
    data.append(contentsOf: Array("RIFF".utf8))
    data.appendLittleEndian(UInt32(36) + dataSize)
    data.append(contentsOf: Array("WAVEfmt ".utf8))
    data.appendLittleEndian(UInt32(16))
    data.appendLittleEndian(UInt16(1))
    data.appendLittleEndian(UInt16(1))
    data.appendLittleEndian(sampleRate)
    data.appendLittleEndian(sampleRate * 2)
    data.appendLittleEndian(UInt16(2))
    data.appendLittleEndian(UInt16(16))
    data.append(contentsOf: Array("data".utf8))
    data.appendLittleEndian(dataSize)
    for index in 0..<Int(sampleRate * durationSeconds) {
      let sample = Int16(sin(Double(index) * 2.0 * .pi * 440.0 / Double(sampleRate)) * 5_000)
      data.appendLittleEndian(sample)
    }
    try data.write(to: url, options: .atomic)
  }
}

private extension Data {
  mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
    var littleEndian = value.littleEndian
    Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let nativeNowPlayingTestPlayer = NativeNowPlayingTestPlayer()
  private var diagnosticsChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func recordDiagnosticEvent(_ event: String, _ details: [String: Any]) {
    guard JSONSerialization.isValidJSONObject(details),
          let data = try? JSONSerialization.data(withJSONObject: details),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      return
    }
    diagnosticsChannel?.invokeMethod(
      "nativeDiagnosticEvent",
      arguments: ["event": event, "details": json]
    )
  }

  private func installDiagnosticsObservers() {
    DiagnosticNotificationCounts.eventHandler = { [weak self] event, details in
      self?.recordDiagnosticEvent(event, details)
    }
    let center = NotificationCenter.default
    let notificationNames: [(String, Notification.Name)] = [
      ("audio_interruption", AVAudioSession.interruptionNotification),
      ("audio_route_change", AVAudioSession.routeChangeNotification),
      ("audio_media_services_reset", AVAudioSession.mediaServicesWereResetNotification),
      ("audio_silence_hint", AVAudioSession.silenceSecondaryAudioHintNotification),
      ("now_playing_info_changed", Notification.Name("MPNowPlayingInfoCenterNowPlayingInfoDidChangeNotification")),
    ]
    for (event, name) in notificationNames {
      center.addObserver(
        forName: name,
        object: nil,
        queue: .main
      ) { notification in
        DiagnosticNotificationCounts.record(event, notification: notification)
      }
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    installDiagnosticsObservers()
    let channel = FlutterMethodChannel(
      name: "bilimusic/ios_media_diagnostics",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    diagnosticsChannel = channel
    channel.setMethodCallHandler { call, result in
      if call.method == "startNativeNowPlayingTest" {
        do {
          self.recordDiagnosticEvent(
            "native_test_player_start_requested",
            self.nativeNowPlayingTestPlayer.snapshotFields
          )
          try self.nativeNowPlayingTestPlayer.start { [weak self] event, fields in
            self?.recordDiagnosticEvent(event, fields)
          }
          self.recordDiagnosticEvent(
            "native_test_player_started",
            self.nativeNowPlayingTestPlayer.snapshotFields
          )
          result(nil)
        } catch {
          self.recordDiagnosticEvent("native_test_player_start_failed", [
            "native_test_error_type": String(describing: type(of: error)),
          ])
          result(FlutterError(code: "native_test_start_failed", message: nil, details: nil))
        }
        return
      }

      if call.method == "nativeTestPlayerSnapshot" {
        result(self.nativeNowPlayingTestPlayer.snapshotFields)
        return
      }

      if call.method == "stopNativeNowPlayingTest" {
        do {
          self.recordDiagnosticEvent(
            "native_test_player_stop_requested",
            self.nativeNowPlayingTestPlayer.snapshotFields
          )
          try self.nativeNowPlayingTestPlayer.stop()
          self.recordDiagnosticEvent(
            "native_test_player_stopped",
            self.nativeNowPlayingTestPlayer.snapshotFields
          )
          result(nil)
        } catch {
          self.recordDiagnosticEvent("native_test_player_stop_failed", [
            "native_test_error_type": String(describing: type(of: error)),
          ])
          result(FlutterError(code: "native_test_stop_failed", message: nil, details: nil))
        }
        return
      }

      if call.method == "exportLog" {
        guard
          let arguments = call.arguments as? [String: Any],
          let fileName = arguments["fileName"] as? String,
          let typedData = arguments["bytes"] as? FlutterStandardTypedData
        else {
          result(FlutterError(code: "invalid_arguments", message: nil, details: nil))
          return
        }

        do {
          let exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("bilimusic-diagnostics", isDirectory: true)
          try FileManager.default.createDirectory(
            at: exportDirectory,
            withIntermediateDirectories: true
          )
          let fileURL = exportDirectory.appendingPathComponent(fileName)
          try typedData.data.write(to: fileURL, options: .atomic)

          guard
            let presenter = UIApplication.shared.connectedScenes
              .compactMap({ $0 as? UIWindowScene })
              .flatMap({ $0.windows })
              .first(where: \.isKeyWindow)?
              .rootViewController
          else {
            result(FlutterError(code: "no_presenter", message: nil, details: nil))
            return
          }

          let activityController = UIActivityViewController(
            activityItems: [DiagnosticLogActivityItem(url: fileURL)],
            applicationActivities: nil
          )
          activityController.completionWithItemsHandler = { _, completed, _, error in
            if let error {
              result(FlutterError(
                code: "share_failed",
                message: error.localizedDescription,
                details: nil
              ))
            } else if completed {
              result("shared")
            } else {
              result(nil)
            }
          }
          if let popover = activityController.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
              x: presenter.view.bounds.midX,
              y: presenter.view.bounds.midY,
              width: 0,
              height: 0
            )
            popover.permittedArrowDirections = []
          }
          presenter.present(activityController, animated: true)
        } catch {
          result(FlutterError(
            code: "export_failed",
            message: error.localizedDescription,
            details: nil
          ))
        }
        return
      }

      guard call.method == "snapshot" else {
        result(FlutterMethodNotImplemented)
        return
      }

      let info = MPNowPlayingInfoCenter.default().nowPlayingInfo
      let playbackRate = info?[MPNowPlayingInfoPropertyPlaybackRate] as? NSNumber
      let session = AVAudioSession.sharedInstance()
      let commands = MPRemoteCommandCenter.shared()
      var snapshot: [String: Any] = [
        "platform_version": UIDevice.current.systemVersion,
        "app_state": UIApplication.shared.applicationState.rawValue,
        "has_now_playing_info": info?.isEmpty == false,
        "system_playback_state": MPNowPlayingInfoCenter.default().playbackState.rawValue,
        "now_playing_info_key_count": info?.count ?? 0,
        "has_title": (info?[MPMediaItemPropertyTitle] as? String)?.isEmpty == false,
        "has_artist": (info?[MPMediaItemPropertyArtist] as? String)?.isEmpty == false,
        "has_artwork": info?[MPMediaItemPropertyArtwork] is MPMediaItemArtwork,
        "has_duration": info?[MPMediaItemPropertyPlaybackDuration] is NSNumber,
        "native_playing": (playbackRate?.doubleValue ?? 0) > 0,
        "category": session.category.rawValue,
        "mode": session.mode.rawValue,
        "mix_with_others": session.categoryOptions.contains(.mixWithOthers),
        "other_audio_playing": session.isOtherAudioPlaying,
        "audio_route": session.currentRoute.outputs.map { $0.portType.rawValue },
        "has_play_command": commands.playCommand.isEnabled,
        "has_pause_command": commands.pauseCommand.isEnabled,
        "has_toggle_command": commands.togglePlayPauseCommand.isEnabled,
        "protected_data_available": UIApplication.shared.isProtectedDataAvailable,
        "audio_interruption_count": DiagnosticNotificationCounts.values["audio_interruption"] ?? 0,
        "audio_route_change_count": DiagnosticNotificationCounts.values["audio_route_change"] ?? 0,
        "audio_media_services_reset_count": DiagnosticNotificationCounts.values["audio_media_services_reset"] ?? 0,
        "audio_silence_hint_count": DiagnosticNotificationCounts.values["audio_silence_hint"] ?? 0,
        "now_playing_change_count": DiagnosticNotificationCounts.values["now_playing_info_changed"] ?? 0,
        "last_interruption_type": DiagnosticNotificationCounts.lastValues["interruption_type"] ?? -1,
        "last_interruption_options": DiagnosticNotificationCounts.lastValues["interruption_options"] ?? -1,
        "last_route_change_reason": DiagnosticNotificationCounts.lastValues["route_change_reason"] ?? -1,
        "app_audio_session_active": session.isOtherAudioPlaying || session.category == .playback,
      ]
      snapshot["playback_rate"] = playbackRate
      snapshot["elapsed_seconds"] = info?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? NSNumber
      snapshot.merge(self.nativeNowPlayingTestPlayer.snapshotFields) { _, new in new }
      snapshot["notification_counts"] = DiagnosticNotificationCounts.values
      snapshot["last_notification_values"] = DiagnosticNotificationCounts.lastValues
      result(snapshot)
    }
  }
}
