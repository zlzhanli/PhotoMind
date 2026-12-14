import Foundation

public enum PhotoAccessState: Equatable, Sendable {
    case notDetermined
    case limited
    case authorized
    case denied
    case restricted
}

public enum PhotoAccessCopy {
    public static let purpose = "PhotoMind 只在这台设备上读取照片，用来找出可以清理的内容。照片不会上传。"
    public static let livePhotoNote = "iPhone 和 Mac 都会整理 Live Photo。连拍、RAW、动图和普通视频会标成暂不支持，不会被当成废片。"
    public static let limitedNote = "你现在只授权了一部分照片。PhotoMind 只会整理这部分。"

    public static func statusLine(_ state: PhotoAccessState) -> String {
        switch state {
        case .notDetermined:
            "还没有请求照片权限"
        case .limited:
            "已授权部分照片"
        case .authorized:
            "已授权全部可访问照片"
        case .denied:
            "照片权限已关闭"
        case .restricted:
            "这台设备限制了照片权限"
        }
    }
}
