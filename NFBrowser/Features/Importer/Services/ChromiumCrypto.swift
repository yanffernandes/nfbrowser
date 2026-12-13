// Adapted from Zigzag and modified for NF Browser. Copyright 2026 Zigao Wang.
// Apache-2.0. See Vendor/Zigzag/LICENSE and Vendor/Zigzag/NOTICE.

import CommonCrypto
import Foundation
import os
import Security

/// Chromium's "Safe Storage" key and the `v10` AES scheme shared by passwords and cookies.
enum ChromiumCrypto {
    enum KeyError: Error { case denied, missing }

    private static let unlocked = OSAllocatedUnfairLock(initialState: [String: (key: Data, at: Date)]())

    static func safeStorageKey(service: String, account: String) -> Swift.Result<Data, KeyError> {
        if let kept = unlocked.withLock({ $0[service] }), Date().timeIntervalSince(kept.at) < 600 {
            return .success(kept.key)
        }
        let result = ask(service: service, account: account)
        if case let .success(key) = result {
            unlocked.withLock { $0[service] = (key, Date()) }
        }
        return result
    }

    private static func ask(service: String, account: String) -> Swift.Result<Data, KeyError> {
        #if DEBUG
            if BrowserDataFolders.fake != nil {
                switch ProcessInfo.processInfo.environment["NFBROWSER_FAKE_SAFE_STORAGE"] {
                case nil, "": return .failure(.missing)
                case "deny": return .failure(.denied)
                case let secret?: return .success(deriveKey(Data(secret.utf8)))
                }
            }
        #endif
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess:
            guard let secret = result as? Data else { return .failure(.missing) }
            return .success(deriveKey(secret))
        case errSecItemNotFound:
            return .failure(.missing)
        default:
            return .failure(.denied)
        }
    }

    /// PBKDF2-HMAC-SHA1, salt "saltysalt", 1003 rounds, 16 bytes.
    static func deriveKey(_ secret: Data) -> Data {
        var key = Data(count: kCCKeySizeAES128)
        let salt = Data("saltysalt".utf8)
        let keyCount = key.count
        _ = key.withUnsafeMutableBytes { keyBytes in
            secret.withUnsafeBytes { secretBytes in
                salt.withUnsafeBytes { saltBytes in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        secretBytes.baseAddress?.assumingMemoryBound(to: CChar.self),
                        secret.count,
                        saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                        1003,
                        keyBytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        keyCount
                    )
                }
            }
        }
        return key
    }

    static func decryptText(_ value: Data, key: Data) -> String? {
        guard var plain = decryptBytes(value, key: key) else { return nil }
        defer { plain.resetBytes(in: 0 ..< plain.count) }
        guard isText(plain) else { return nil }
        return String(decoding: plain, as: UTF8.self)
    }

    /// AES-128-CBC, IV of sixteen spaces, PKCS#7. The caller clears the returned bytes.
    static func decryptBytes(_ value: Data, key: Data) -> Data? {
        guard value.count > 3, value.prefix(3) == Data("v10".utf8) else { return nil }
        let ciphertext = value.dropFirst(3)
        let iv = Data(repeating: 0x20, count: kCCBlockSizeAES128)
        var output = Data(count: ciphertext.count + kCCBlockSizeAES128)
        var moved = 0
        let outputCount = output.count
        let status = output.withUnsafeMutableBytes { out in
            ciphertext.withUnsafeBytes { input in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress,
                            key.count,
                            ivBytes.baseAddress,
                            input.baseAddress,
                            ciphertext.count,
                            out.baseAddress,
                            outputCount,
                            &moved
                        )
                    }
                }
            }
        }
        defer { output.resetBytes(in: 0 ..< output.count) }
        guard status == kCCSuccess else { return nil }
        return Data(output.prefix(moved))
    }

    static func isText(_ bytes: Data) -> Bool {
        var iterator = bytes.makeIterator()
        var decoder = UTF8()
        while true {
            switch decoder.decode(&iterator) {
            case let .scalarValue(scalar):
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    return false
                }
            case .emptyInput:
                return true
            case .error:
                return false
            }
        }
    }

    /// Microseconds since 1601-01-01.
    static func date(_ micros: Int64) -> Date? {
        micros > 0 ? Date(timeIntervalSince1970: Double(micros) / 1_000_000 - 11_644_473_600) : nil
    }
}
