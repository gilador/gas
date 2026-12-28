import Foundation

/// Only a release build carries the stamp, so any other build shows itself as a dev build.
public enum BuildOrigin {
    public static let officialKey = "GASOfficialRelease"
    public static let devLabel = "Dev build"

    public static func isOfficial(info: [String: Any]?) -> Bool {
        info?[officialKey] as? Bool ?? false
    }

    public static func versionText(_ version: String, isOfficial: Bool) -> String {
        isOfficial ? version : "\(version) · \(devLabel)"
    }
}
