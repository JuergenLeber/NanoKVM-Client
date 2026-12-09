import CommonCrypto
import CryptoKit
import Foundation
import Security

/// Verschlüsselt das Passwort genau so wie das NanoKVM-Web-UI:
/// `encodeURIComponent(CryptoJS.AES.encrypt(password, "nanokvm-sipeed-2024").toString())`.
///
/// CryptoJS mit Passphrase = OpenSSL-Format: "Salted__" + 8 Byte Salt + AES-256-CBC (PKCS#7),
/// Key und IV per EVP_BytesToKey (MD5). Der Server entschlüsselt mit aes-everywhere (gleiches Format).
/// Das ist nur Verschleierung, keine echte Sicherheit – für ernsthaften Betrieb HTTPS nutzen.
enum NanoKVMCrypto {
    static let secretKey = "nanokvm-sipeed-2024"

    enum CryptoError: Error {
        case random
        case cipher(CCCryptorStatus)
    }

    static func encryptPassword(_ plain: String) throws -> String {
        var salt = [UInt8](repeating: 0, count: 8)
        guard SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt) == errSecSuccess else {
            throw CryptoError.random
        }
        let (key, iv) = evpBytesToKey(password: Array(secretKey.utf8), salt: salt, keyLength: 32, ivLength: 16)
        let cipher = try aes256CBCEncrypt(Array(plain.utf8), key: key, iv: iv)
        let blob = Array("Salted__".utf8) + salt + cipher
        return encodeURIComponent(Data(blob).base64EncodedString())
    }

    static func evpBytesToKey(password: [UInt8], salt: [UInt8], keyLength: Int, ivLength: Int) -> ([UInt8], [UInt8]) {
        var derived: [UInt8] = []
        var previous: [UInt8] = []
        while derived.count < keyLength + ivLength {
            var md5 = Insecure.MD5()
            md5.update(data: previous + password + salt)
            previous = Array(md5.finalize())
            derived += previous
        }
        return (Array(derived[0..<keyLength]), Array(derived[keyLength..<(keyLength + ivLength)]))
    }

    static func aes256CBCEncrypt(_ data: [UInt8], key: [UInt8], iv: [UInt8]) throws -> [UInt8] {
        let capacity = data.count + kCCBlockSizeAES128
        var out = [UInt8](repeating: 0, count: capacity)
        var outLength = 0
        let status = CCCrypt(
            CCOperation(kCCEncrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionPKCS7Padding),
            key, key.count,
            iv,
            data, data.count,
            &out, capacity,
            &outLength
        )
        guard status == CCCryptorStatus(kCCSuccess) else { throw CryptoError.cipher(status) }
        return Array(out.prefix(outLength))
    }

    /// Entspricht JavaScripts encodeURIComponent.
    static func encodeURIComponent(_ string: String) -> String {
        let unreserved = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return string.addingPercentEncoding(withAllowedCharacters: unreserved) ?? string
    }
}
