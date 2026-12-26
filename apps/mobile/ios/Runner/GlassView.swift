import Flutter
import UIKit

final class GlassFactory: NSObject, FlutterPlatformViewFactory {
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?
  ) -> FlutterPlatformView {
    GlassView(frame: frame, options: args as? [String: Any] ?? [:])
  }
}

/// Only the material lives in UIKit. Flutter draws the controls and handles actions above it.
private final class GlassView: NSObject, FlutterPlatformView {
  private let surface: UIVisualEffectView

  init(frame: CGRect, options: [String: Any]) {
    let sheet = options["sheet"] as? Bool == true
    let tint = (options["tint"] as? Int).map { rgb in
      UIColor(
        red: CGFloat((rgb >> 16) & 255) / 255,
        green: CGFloat((rgb >> 8) & 255) / 255,
        blue: CGFloat(rgb & 255) / 255,
        alpha: 1
      )
    }
    if #available(iOS 26.0, *) {
      let glass = UIGlassEffect(style: .regular)
      glass.tintColor = tint
      glass.isInteractive = options["interactive"] as? Bool == true
      surface = UIVisualEffectView(effect: glass)
      surface.cornerConfiguration = sheet ? .uniformEdges(topRadius: 32, bottomRadius: 0) : .capsule()
    } else {
      surface = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
      surface.contentView.backgroundColor = tint
      // Flutter clips the material to the control's bounds on older systems.
    }
    surface.frame = frame
    surface.overrideUserInterfaceStyle = options["dark"] as? Bool == true ? .dark : .light
    super.init()
  }

  func view() -> UIView { surface }
}
