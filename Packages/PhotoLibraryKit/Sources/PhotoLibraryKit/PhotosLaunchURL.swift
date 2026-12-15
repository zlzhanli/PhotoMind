import Foundation

public enum PhotosLaunchURL {
    /// Starts Photos without identifying a particular library asset.
    public static func iOSLaunchURL() -> URL {
        URL(string: "photos-redirect://")!
    }

    public static func macOSApplicationURL() -> URL {
        URL(fileURLWithPath: "/System/Applications/Photos.app")
    }
}
