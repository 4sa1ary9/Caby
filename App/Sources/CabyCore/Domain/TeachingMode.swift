public enum TeachingSection: String, Codable, CaseIterable, Sendable {
    case overview = "OVERVIEW"
    case syntax = "SYNTAX"
    case topics = "TOPICS"
    case followup = "FOLLOWUP"
    case warnings = "WARNINGS"
}

public enum TeachingMode: String, Codable, CaseIterable, Sendable {
    case logicOnly
    case logicAndSyntax
    case syntaxOnly

    public var partitions: [TeachingPartition] {
        switch self {
        case .logicOnly: [.overview]
        case .logicAndSyntax: [.overview, .syntax]
        case .syntaxOnly: [.syntax]
        }
    }

    public var sections: Set<TeachingSection> { Set(partitions.flatMap(\.sections)) }
    package var showsSyntax: Bool { partitions.contains(.syntax) }
    package var showsOverview: Bool { partitions.contains(.overview) }
}

/// 语法与知识点匹配一起请求、补齐和缓存。警告可选，不单独请求。
public enum TeachingPartition: String, Codable, CaseIterable, Sendable {
    case overview, syntax, followup

    public var sections: Set<TeachingSection> {
        switch self {
        case .overview: [.overview]
        case .syntax: [.syntax, .topics]
        case .followup: [.followup]
        }
    }
}
