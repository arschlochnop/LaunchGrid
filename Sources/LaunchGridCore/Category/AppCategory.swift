import Foundation

/// Single source of truth for application categories across LaunchGridCore and LaunchGrid UI.
/// Stable `rawValue` is used for disk persistence; `displayName` is used exclusively for UI display.
public enum AppCategory: String, CaseIterable, Codable, Hashable, Sendable {
    case aiTools = "ai-tools"
    case development = "development"
    case office = "office"
    case communication = "communication"
    case browser = "browser"
    case network = "network"
    case media = "media"
    case systemUtilities = "system-utilities"
    case productivity = "productivity"
    case games = "games"
    case other = "other"

    public var displayName: String {
        switch self {
        case .aiTools: return "AI 工具"
        case .development: return "开发"
        case .office: return "办公与文档"
        case .communication: return "通讯协作"
        case .browser: return "浏览器"
        case .network: return "网络与远程"
        case .media: return "影音与创作"
        case .systemUtilities: return "系统工具"
        case .productivity: return "效率工具"
        case .games: return "游戏与娱乐"
        case .other: return "其他"
        }
    }

    public var symbolName: String {
        switch self {
        case .aiTools: return "sparkles"
        case .development: return "chevron.left.forwardslash.chevron.right"
        case .office: return "doc.text"
        case .communication: return "bubble.left.and.bubble.right"
        case .browser: return "globe"
        case .network: return "network"
        case .media: return "play.rectangle"
        case .systemUtilities: return "wrench.and.screwdriver"
        case .productivity: return "bolt"
        case .games: return "gamecontroller"
        case .other: return "square.grid.2x2"
        }
    }
}
