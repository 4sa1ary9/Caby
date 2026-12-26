import Foundation

extension Curriculum {
    /// 内置清单当前版本，与 curriculum.json 的 version 保持一致；已有数据库低于它时启动时升级。
    public static let bundledVersion = 3

    public static func bundled() throws -> Curriculum {
        guard let url = Bundle.module.url(forResource: "curriculum", withExtension: "json", subdirectory: "DefaultChecklists")
                ?? Bundle.module.url(forResource: "curriculum", withExtension: "json")
        else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

extension ProviderPreset {
    public static func bundled() throws -> [Self] {
        guard let url = Bundle.module.url(forResource: "providers", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([Self].self, from: Data(contentsOf: url))
    }
}
