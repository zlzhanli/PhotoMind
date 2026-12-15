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
    public static let livePhotoNote = "Live Photo、连拍、RAW 和动图都参与静图分析。RAW 使用本机可读取的预览，动图使用代表帧。普通视频可在「视频」中手动整理。"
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
