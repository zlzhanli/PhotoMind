import Foundation

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

public enum OpenInPhotosError: Error, Equatable {
    case cannotFormURL
    case openFailed
}

public enum OpenInPhotosApp {
    @MainActor
    public static func open() async -> Result<Void, OpenInPhotosError> {
        #if os(iOS)
        let url = PhotosLaunchURL.iOSLaunchURL()
        let opened = await UIApplication.shared.open(url)
        return opened ? .success(()) : .failure(.openFailed)
        #elseif os(macOS)
        let url = PhotosLaunchURL.macOSApplicationURL()
        if NSWorkspace.shared.open(url) { return .success(()) }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos") {
            return NSWorkspace.shared.open(appURL) ? .success(()) : .failure(.openFailed)
        }
        return .failure(.openFailed)
        #else
        return .failure(.cannotFormURL)
        #endif
    }
}
