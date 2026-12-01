import AVFoundation
import Flutter
import MediaPlayer
import UIKit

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
