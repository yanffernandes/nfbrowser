// Adapted from Zigzag and modified for NF Browser. Copyright 2026 Zigao Wang.
// Apache-2.0. See Vendor/Zigzag/LICENSE and Vendor/Zigzag/NOTICE.

import CommonCrypto
import CryptoKit
import Foundation

/// NSS's key4.db and logins.json, as Firefox and Zen store them.
enum FirefoxCrypto {
    enum KeyError: Error { case primaryPassword, unreadable }

    static func key(in profile: URL, primaryPassword: String) -> Swift.Result<Data, KeyError> {
        guard let db = SQLiteCopyReader(profile.appendingPathComponent("key4.db")) else { return .failure(.unreadable) }
        var globalSalt = Data()
        var check = Data()
        db.rows("SELECT item1, item2 FROM metaData WHERE id = 'password'") {
            globalSalt = $0.data(0)
            check = $0.data(1)
        }
        guard !globalSalt.isEmpty, !check.isEmpty else { return .failure(.unreadable) }
        let opens = { (password: String) in
            decryptPBE(check, globalSalt: globalSalt, password: password)?.prefix(14) == Data("password-check".utf8)
        }
        guard let password = ["", primaryPassword].first(where: opens) else { return .failure(.primaryPassword) }
        var wrapped = Data()
        db.rows("SELECT a11 FROM nssPrivate") {
            if wrapped.isEmpty {
                wrapped = $0.data(0)
            }
        }
        guard let key = decryptPBE(wrapped, globalSalt: globalSalt, password: password)
        else { return .failure(.unreadable) }
        return .success(key)
    }

    static func decryptField(_ base64: String, key: Data) -> String? {
        guard let der = Data(base64Encoded: base64),
              let root = NSSDER.parse(der),
              root.children.count == 3,
              let algorithm = root.children[1].children.first?.oid,
              let iv = root.children[1].children.dropFirst().first?.bytes,
              let ciphertext = root.children[2].bytes
        else { return nil }
        let plain: Data? = switch algorithm {
        case "1.2.840.113549.3.7":
            key.count >= 24 ? crypt(CCAlgorithm(kCCAlgorithm3DES), key: key.prefix(24), iv: iv, data: ciphertext) : nil
        case "2.16.840.1.101.3.4.1.42":
            key.count >= 32 ? crypt(CCAlgorithm(kCCAlgorithmAES), key: key.prefix(32), iv: iv, data: ciphertext) : nil
        default:
            nil
        }
        guard let plain else { return nil }
        return String(decoding: plain, as: UTF8.self)
    }

    /// PBES2: PBKDF2-HMAC-SHA256 and AES-256-CBC, as key4.db has used since Firefox 72.
    static func decryptPBE(_ der: Data, globalSalt: Data, password: String) -> Data? {
        guard let parsed = parsePBE(der) else { return nil }
        let base = Data(Insecure.SHA1.hash(data: globalSalt + Data(password.utf8)))
        let key = pbkdf2SHA256(
            password: base,
            salt: parsed.salt,
            iterations: parsed.iterations,
            length: parsed.keyLength
        )
        let iv = parsed.ivTail.count == 16 ? parsed.ivTail : Data([0x04, 0x0E]) + parsed.ivTail
        return crypt(CCAlgorithm(kCCAlgorithmAES), key: key, iv: iv, data: parsed.ciphertext)
    }

    private struct PBEParts {
        let salt: Data
        let iterations: Int
        let keyLength: Int
        let ivTail: Data
        let ciphertext: Data
    }

    private static func parsePBE(_ der: Data) -> PBEParts? {
        guard let root = NSSDER.parse(der), root.children.count == 2,
              let algorithm = root.children.first, let ciphertext = root.children.last?.bytes,
              algorithm.children.first?.oid == "1.2.840.113549.1.5.13",
              let params = algorithm.children.dropFirst().first, params.children.count == 2
        else { return nil }
        let kdf = params.children[0]
        let cipher = params.children[1]
        guard kdf.children.first?.oid == "1.2.840.113549.1.5.12",
              let kdfParams = kdf.children.dropFirst().first,
              let salt = kdfParams.children.first?.bytes,
              kdfParams.children.count >= 2,
              let iterations = kdfParams.children[1].integer,
              cipher.children.first?.oid == "2.16.840.1.101.3.4.1.42",
              let ivTail = cipher.children.dropFirst().first?.bytes
        else { return nil }
        let keyLength = kdfParams.children.count >= 3 ? (kdfParams.children[2].integer ?? 32) : 32
        guard (1 ... 10_000_000).contains(iterations), (16 ... 64).contains(keyLength) else { return nil }
        return PBEParts(
            salt: salt,
            iterations: iterations,
            keyLength: keyLength,
            ivTail: ivTail,
            ciphertext: ciphertext
        )
    }

    private static func pbkdf2SHA256(password: Data, salt: Data, iterations: Int, length: Int) -> Data {
        var out = Data(count: length)
        _ = out.withUnsafeMutableBytes { output in
            password.withUnsafeBytes { passwordBytes in
                salt.withUnsafeBytes { saltBytes in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.baseAddress?.assumingMemoryBound(to: CChar.self),
                        password.count,
                        saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        output.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        length
                    )
                }
            }
        }
        return out
    }

    private static func crypt(_ algorithm: CCAlgorithm, key: Data, iv: Data, data: Data) -> Data? {
        var out = Data(count: data.count + kCCBlockSizeAES128)
        var moved = 0
        let outCount = out.count
        let status = out.withUnsafeMutableBytes { output in
            data.withUnsafeBytes { input in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            algorithm,
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress,
                            key.count,
                            ivBytes.baseAddress,
                            input.baseAddress,
                            data.count,
                            output.baseAddress,
                            outCount,
                            &moved
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return out.prefix(moved)
    }
}

/// Enough DER to read NSS sequences, OIDs, integers and octet strings.
struct NSSDER {
    let tag: UInt8
    let value: Data
    let children: [NSSDER]

    var bytes: Data? {
        tag == 0x04 ? value : nil
    }

    var integer: Int? {
        guard tag == 0x02, value.count <= 8 else { return nil }
        return value.reduce(0) { $0 << 8 | Int($1) }
    }

    var oid: String? {
        guard tag == 0x06, let first = value.first else { return nil }
        var parts = [Int(first) / 40, Int(first) % 40]
        var current = 0
        for byte in value.dropFirst() {
            current = current << 7 | Int(byte & 0x7F)
            if byte & 0x80 == 0 {
                parts.append(current)
                current = 0
            }
        }
        return parts.map(String.init).joined(separator: ".")
    }

    static func parse(_ data: Data) -> NSSDER? {
        var index = data.startIndex
        return read(data, &index)
    }

    private static func read(_ data: Data, _ index: inout Data.Index) -> NSSDER? {
        guard index < data.endIndex else { return nil }
        let tag = data[index]
        index += 1
        guard index < data.endIndex else { return nil }
        var length = Int(data[index])
        index += 1
        if length & 0x80 != 0 {
            let count = length & 0x7F
            guard count > 0, count <= 4, data.endIndex - index >= count else { return nil }
            length = 0
            for _ in 0 ..< count {
                length = length << 8 | Int(data[index])
                index += 1
            }
        }
        guard data.endIndex - index >= length else { return nil }
        let value = data.subdata(in: index ..< (index + length))
        index += length
        var children: [NSSDER] = []
        if tag & 0x20 != 0 {
            var inner = value.startIndex
            while inner < value.endIndex, let child = read(value, &inner) {
                children.append(child)
            }
        }
        return NSSDER(tag: tag, value: value, children: children)
    }
}
