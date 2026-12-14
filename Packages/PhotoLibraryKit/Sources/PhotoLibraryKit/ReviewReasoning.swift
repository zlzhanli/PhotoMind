import Foundation

public struct ReviewReasonContext: Equatable, Sendable {
    public var isKeeper: Bool
    public var isDeleteCandidate: Bool
    public var isSkipped: Bool
    public var groupReason: String?
    public var protections: DeleteProtection
    public var differences: [String]
    public var isCloseCall: Bool
    public var isSystemFavorite: Bool
    public var isEdited: Bool

    public init(
        isKeeper: Bool,
        isDeleteCandidate: Bool = false,
        isSkipped: Bool = false,
        groupReason: String? = nil,
        protections: DeleteProtection = [],
        differences: [String] = [],
        isCloseCall: Bool = false,
        isEdited: Bool = false,
        isSystemFavorite: Bool = false
    ) {
        self.isKeeper = isKeeper
        self.isDeleteCandidate = isDeleteCandidate
        self.isSkipped = isSkipped
        self.groupReason = groupReason
        self.protections = protections
        self.differences = Array(differences.prefix(3))
        self.isCloseCall = isCloseCall
        self.isEdited = isEdited
        self.isSystemFavorite = isSystemFavorite
    }

    public init(isKeeper: Bool, protections: DeleteProtection = [], sharpness: Double? = nil, referenceSharpness: Double? = nil, pixelCount: Int, referencePixelCount: Int, isEdited: Bool = false, referenceIsEdited: Bool = false, isSystemFavorite: Bool = false) {
        var differences: [String] = []
        if let sharpness, let referenceSharpness, sharpness < referenceSharpness * 0.8 { differences.append("主体细节更弱") }
        if pixelCount > 0, referencePixelCount > 0, pixelCount < referencePixelCount { differences.append("像素更少") }
        if referenceIsEdited && !isEdited { differences.append("相对未编辑") }
        self.init(isKeeper: isKeeper, protections: protections, differences: differences, isEdited: isEdited, isSystemFavorite: isSystemFavorite)
    }
}

public func reviewShortLabel(_ context: ReviewReasonContext) -> String {
    if context.isSkipped { return "已跳过" }
    if context.protections.contains(.userKept) { return "已保留" }
    if context.isKeeper { return "建议保留" }
    if context.isDeleteCandidate { return "可删除" }
    if !context.protections.isEmpty { return "受保护" }
    if context.isCloseCall { return "接近" }
    if let first = context.differences.first {
        if first.contains("闭着眼睛") { return "闭眼" }
        if first.contains("面部更糊") { return "脸糊" }
        if first.contains("过曝") { return "过曝" }
        if first.contains("欠曝") { return "欠曝" }
        if first.contains("主体细节") || first.contains("清晰度") { return "更糊" }
        if first.contains("对比") { return "更闷" }
        if first.contains("像素") { return "更小" }
        if first.contains("编辑") { return "未编辑" }
    }
    return "待比较"
}

/// Concrete comparison bullets for the focus reason panel (max 3).
public func reviewComparisonLines(_ context: ReviewReasonContext) -> [String] {
    context.differences
}

public func reviewFocusReason(_ context: ReviewReasonContext) -> String {
    let protectionNote = context.protections.isEmpty
        ? nil
        : "受保护（\(context.protections.reasons.joined(separator: "、"))）。系统不会自动放进待删除，你仍可手动加入。"
    func withProtection(_ message: String) -> String {
        guard let protectionNote else { return message }
        return "\(message)。\(protectionNote)"
    }

    if context.isSkipped { return "你已跳过这张照片。" }
    if context.protections.contains(.userKept) {
        return "你已标记这张照片为保留，或已在 PhotoMind 收藏。"
    }
    if context.isKeeper {
        if context.differences.contains("留下的这张睁眼更清楚") {
            return withProtection("这张照片里的人物睁眼更清楚")
        }
        if context.differences.contains("留下的这张面部更清楚") {
            return withProtection("这张照片里的人脸细节更清楚")
        }
        if context.isCloseCall {
            return withProtection("这张和同组照片质量接近，可以按偏好选择保留项")
        }
        var reasons: [String] = []
        if context.isSystemFavorite { reasons.append("已在照片 App 收藏") }
        if context.isEdited { reasons.append("已编辑") }
        let base = reasons.isEmpty ? "系统按综合质量、分辨率等信息推荐保留这张" : reasons.joined(separator: "，")
        return withProtection(base)
    }
    if context.isDeleteCandidate {
        let header = context.groupReason.map { "\($0)。" } ?? ""
        if context.differences.isEmpty {
            return header + "相对建议留下的那张，现有评分没有给出更具体的画质差距，建议放大后肉眼确认。"
        }
        let details = context.differences.enumerated()
            .map { "\($0.offset + 1) \($0.element)" }
            .joined(separator: "；")
        return header + "相对建议留下的那张：\(details)。"
    }
    if context.isCloseCall {
        if context.differences.isEmpty {
            return withProtection("这两张质量很接近，可以按偏好选择保留项")
        }
        return withProtection("质量接近，但仍可参考：\(context.differences.joined(separator: "，"))")
    }
    if context.differences.isEmpty {
        return withProtection("这张和留下的很像；差异不明显，不确定就先留着")
    }
    return withProtection("和留下的那张相比，\(context.differences.joined(separator: "，"))")
}
