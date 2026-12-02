import AVFoundation
import Flutter
import MediaPlayer
import UIKit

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

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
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
      ]
      snapshot["playback_rate"] = playbackRate
      snapshot["elapsed_seconds"] = info?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? NSNumber
      result(snapshot)
    }
  }
}
