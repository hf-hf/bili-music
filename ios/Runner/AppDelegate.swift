import AVFoundation
import Flutter
import MediaPlayer
import UIKit

private enum DiagnosticNotificationCounts {
  static var values: [String: Int] = [:]
  static var lastValues: [String: Int] = [:]

  static func record(_ name: String, notification: Notification) {
    values[name, default: 0] += 1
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

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func installDiagnosticsObservers() {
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
    channel.setMethodCallHandler { call, result in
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
        "has_external_playback": MPNowPlayingInfoCenter.default().playbackState.playbackType == .external,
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
      result(snapshot)
    }
  }
}
