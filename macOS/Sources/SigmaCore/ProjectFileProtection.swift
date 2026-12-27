import CommonCrypto
import CryptoKit
import Foundation
import Security

public struct ProjectFileProtection: Sendable {
    public enum AccessError: LocalizedError {
        case passwordRequired
        case invalidPasswordOrFile

        public var errorDescription: String? {
            switch self {
            case .passwordRequired: "Для открытия проекта требуется пароль."
            case .invalidPasswordOrFile: "Неверный пароль или файл повреждён."
            }
        }
    }

    private static let marker = Data("SIGMATAB-SECURE\0".utf8)
    private static let version: UInt8 = 1
    private static let saltSize = 16
    private static let headerSize = marker.count + 1 + saltSize
    static let overhead = headerSize + 28 // GCM nonce and tag

    private let salt: Data
    private let key: SymmetricKey

    public init(password: String) throws {
        var salt = Data(count: Self.saltSize)
        let status = salt.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw SigmaError.invalid("Не удалось создать ключ защиты проекта.")
        }
        try self.init(password: password, salt: salt)
    }

    private init(password: String, salt: Data) throws {
        guard (1...1024).contains(password.utf8.prefix(1025).count),
              (1...15).contains(password.count) else {
            throw SigmaError.invalid("Введите пароль длиной от 1 до 15 символов.")
        }

        // Version 1 uses PBKDF2-HMAC-SHA256 with 600,000 iterations and a 256-bit key.
        var output = Data(count: 32)
        defer { output.resetBytes(in: 0..<output.count) }
        let status = password.withCString { text in
            salt.withUnsafeBytes { saltBuffer in
                output.withUnsafeMutableBytes { keyBuffer in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), text, password.utf8.count,
                                         saltBuffer.bindMemory(to: UInt8.self).baseAddress, saltBuffer.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000,
                                         keyBuffer.bindMemory(to: UInt8.self).baseAddress, keyBuffer.count)
                }
            }
        }
        guard status == kCCSuccess else {
            throw SigmaError.invalid("Не удалось создать ключ защиты проекта.")
        }
        self.salt = salt
        key = SymmetricKey(data: output)
    }

    public static func isProtected(_ data: Data) -> Bool {
        data.starts(with: marker)
    }

    public func encode(_ project: SigmaProject) throws -> Data {
        try project.fileContents(protection: self).data
    }

    func seal(_ data: Data) throws -> Data {
        var header = Self.marker
        header.append(Self.version)
        header.append(salt)
        let sealed = try AES.GCM.seal(data, using: key, authenticating: header)
        guard let ciphertext = sealed.combined else {
            throw SigmaError.invalid("Не удалось зашифровать проект.")
        }
        guard header.count + ciphertext.count <= WorkbookReading.maxFile else {
            throw SigmaError.invalid("Защищённый проект превышает 32 МиБ.")
        }
        header.append(ciphertext)
        return header
    }

    public static func open(_ data: Data, password: String? = nil) throws -> (project: SigmaProject, protection: Self?) {
        guard isProtected(data) else { return (try SigmaProject.decode(data), nil) }
        guard data.count >= overhead, data.count <= WorkbookReading.maxFile,
              data.dropFirst(marker.count).first == version else {
            throw SigmaError.invalid("Неизвестный формат или повреждённый заголовок защищённого проекта.")
        }
        guard let password else { throw AccessError.passwordRequired }
        let header = data.prefix(headerSize)
        let protection = try Self(password: password, salt: Data(header.suffix(saltSize)))
        let decoded: Data
        do {
            let sealed = try AES.GCM.SealedBox(combined: data.dropFirst(headerSize))
            decoded = try AES.GCM.open(sealed, using: protection.key, authenticating: header)
        } catch {
            throw AccessError.invalidPasswordOrFile
        }
        return (try SigmaProject.decode(decoded), protection)
    }

    public func verifies(_ password: String) throws -> Bool {
        let candidate = try Self(password: password, salt: salt)
        let check = HMAC<SHA256>.authenticationCode(for: Self.marker, using: key)
        return HMAC<SHA256>.isValidAuthenticationCode(check, authenticating: Self.marker, using: candidate.key)
    }
}
