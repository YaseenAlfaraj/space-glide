import Foundation

enum AppInfo {
    /// From Info.plist, which scripts/build.sh fills in from the VERSION file.
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    static let menuTitle = "Glide \(version)"
    static let logSubsystem = "local.spaceglide.editor"
}
