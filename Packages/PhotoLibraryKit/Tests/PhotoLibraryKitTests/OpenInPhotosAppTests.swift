import Testing
@testable import PhotoLibraryKit
import Foundation

@Test func iOSLaunchURLHasNoAssetParameters() {
    let url = PhotosLaunchURL.iOSLaunchURL()
    #expect(url.scheme == "photos-redirect")
    #expect(url.host == nil || url.host?.isEmpty == true)
    #expect(url.path.isEmpty || url.path == "/")
    #expect(url.query == nil)
    #expect(!url.absoluteString.lowercased().contains("localidentifier"))
}

@Test func macOSApplicationURLPointsAtPhotosApp() {
    let url = PhotosLaunchURL.macOSApplicationURL()
    #expect(url.isFileURL)
    #expect(url.path.contains("Photos.app"))
}
