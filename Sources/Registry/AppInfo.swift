import Foundation

/// The one place the product's name and identifiers live. `Scripts/build-app.sh` reads these lines too.
public enum AppInfo {
    public static let name = "Pocketknife"
    public static let bundleID = "com.emnetu.pocketknife"
    public static let urlScheme = "pocketknife"
    public static let version = "0.1.0"

    public static let finderExtensionID = bundleID + ".finder"
}
