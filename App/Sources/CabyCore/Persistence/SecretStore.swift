import Foundation
import Security

public enum SecretStore {
    case keychain
    case debugFile(URL)

    public static func applicationDefault(directory: URL) -> Self {
        #if DEBUG
        let adHocSignature: UInt32 = 0x0002 // Security.framework kSecCodeSignatureAdhoc.
        if let executable = Bundle.main.executableURL {
            var code: SecStaticCode?
            if SecStaticCodeCreateWithPath(executable as CFURL, [], &code) == errSecSuccess, let code {
                var details: CFDictionary?
                if SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details) == errSecSuccess,
                   let flags = (details as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32,
                   flags & adHocSignature != 0 {
                    return .debugFile(directory)
                }
            }
        }
        #endif
        return .keychain
    }

    public func key(for id: UUID) throws -> String? {
        switch self {
        case .keychain:
            var query = Self.query(id)
            query[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            try check(status)
            return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
        case let .debugFile(directory):
            return try contents(directory.appending(path: "DebugCredentials/secrets.json"))[id.uuidString]
        }
    }

    public func setKey(_ key: String?, for id: UUID) throws {
        switch self {
        case .keychain:
            let query = Self.query(id)
            guard let key, !key.isEmpty else {
                let status = SecItemDelete(query as CFDictionary)
                if status != errSecItemNotFound { try check(status) }
                return
            }
            let data = Data(key.utf8)
            let update = [kSecValueData as String: data]
            let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
            if status == errSecItemNotFound {
                var item = query
                item[kSecValueData as String] = data
                try check(SecItemAdd(item as CFDictionary, nil))
            } else {
                try check(status)
            }
        case let .debugFile(directory):
            let folder = directory.appending(path: "DebugCredentials", directoryHint: .isDirectory)
            let url = folder.appending(path: "secrets.json")
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            var keys = try contents(url)
            keys[id.uuidString] = key.flatMap { $0.isEmpty ? nil : $0 }
            let temporary = folder.appending(path: ".\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: temporary) }
            let data = try JSONEncoder().encode(keys)
            guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            if rename(temporary.path, url.path) != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
    }

    private func contents(_ url: URL) throws -> [String: String] {
        do { return try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [:] }
    }

    private static func query(_ id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.caby.app.providers",
            kSecAttrAccount as String: id.uuidString,
        ]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
