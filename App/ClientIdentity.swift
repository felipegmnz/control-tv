import Foundation
import Security

/// Certificado propio del iPhone. La tele lo recuerda al emparejar y después
/// reconoce al teléfono por él. La clave privada vive en el llavero.
enum ClientIdentity {
    private static let commonName = "Control TV iPhone"
    private static let tag = Data("com.felipegimenez.controltv.key".utf8)

    static func loadOrCreate() throws -> SecIdentity {
        if let found = find() { return found }
        SecItemDelete([kSecClass: kSecClassKey, kSecAttrApplicationTag: tag] as CFDictionary)

        var error: Unmanaged<CFError>?
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048,
            kSecPrivateKeyAttrs: [
                kSecAttrIsPermanent: true,
                kSecAttrApplicationTag: tag,
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
            ] as [CFString: Any],
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            if let error = error?.takeRetainedValue() {
                DiagnosticLog.shared.record(.keychainFailed(OSStatus(truncatingIfNeeded: CFErrorGetCode(error))))
            }
            throw TVError.identity("clave")
        }
        guard let certificate = SecCertificateCreateWithData(nil, Data(try selfSigned(key)) as CFData) else {
            throw TVError.identity("certificado")
        }
        let status = SecItemAdd([
            kSecClass: kSecClassCertificate,
            kSecValueRef: certificate,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
        ] as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem, let identity = find() else {
            DiagnosticLog.shared.record(.keychainFailed(status))
            throw TVError.identity("llavero \(status)")
        }
        DiagnosticLog.shared.record(.identityCreated)
        return identity
    }

    static func certificate(of identity: SecIdentity) -> SecCertificate? {
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        return certificate
    }

    /// Módulo y exponente RSA, sin ceros a la izquierda.
    static func rsaNumbers(_ certificate: SecCertificate) -> (modulus: [UInt8], exponent: [UInt8])? {
        guard let key = SecCertificateCopyKey(certificate),
              let data = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return nil }
        // PKCS#1: SEQUENCE { INTEGER módulo, INTEGER exponente }
        let der = [UInt8](data)
        var i = 0
        guard let body = readTLV(der, &i, tag: 0x30) else { return nil }
        var j = 0
        guard let n = readTLV(body, &j, tag: 0x02), let e = readTLV(body, &j, tag: 0x02) else { return nil }
        return (Array(n.drop { $0 == 0 }), Array(e.drop { $0 == 0 }))
    }

    private static func find() -> SecIdentity? {
        var result: CFTypeRef?
        let query: [CFString: Any] = [
            kSecClass: kSecClassIdentity, kSecReturnRef: true, kSecMatchLimit: kSecMatchLimitAll,
        ]
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let identities = result as? [SecIdentity] else { return nil }
        return identities.first {
            certificate(of: $0).flatMap { SecCertificateCopySubjectSummary($0) as String? } == commonName
        }
    }

    // MARK: DER

    private static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        let n = content.count
        let length: [UInt8] = n < 128 ? [UInt8(n)]
            : n < 256 ? [0x81, UInt8(n)]
            : [0x82, UInt8(n >> 8), UInt8(n & 0xFF)]
        return [tag] + length + content
    }

    private static func seq(_ parts: [UInt8]...) -> [UInt8] { tlv(0x30, parts.flatMap { $0 }) }

    private static func readTLV(_ bytes: [UInt8], _ i: inout Int, tag: UInt8) -> [UInt8]? {
        guard i + 2 <= bytes.count, bytes[i] == tag else { return nil }
        var length = Int(bytes[i + 1])
        i += 2
        if length > 127 {
            let count = length & 0x7F
            guard count <= 3, i + count <= bytes.count else { return nil }
            length = bytes[i..<(i + count)].reduce(0) { $0 << 8 | Int($1) }
            i += count
        }
        guard i + length <= bytes.count else { return nil }
        defer { i += length }
        return Array(bytes[i..<(i + length)])
    }

    private static func selfSigned(_ key: SecKey) throws -> [UInt8] {
        guard let publicKey = SecKeyCopyPublicKey(key),
              let pkcs1 = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else {
            throw TVError.identity("clave pública")
        }
        let null: [UInt8] = [0x05, 0x00]
        let rsaEncryption: [UInt8] = [0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]
        let sha256WithRSA: [UInt8] = [0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B]
        let cnOID: [UInt8] = [0x06, 0x03, 0x55, 0x04, 0x03]
        let basicConstraints: [UInt8] = [0x06, 0x03, 0x55, 0x1D, 0x13]

        let algorithm = seq(sha256WithRSA, null)
        let name = seq(tlv(0x31, seq(cnOID, tlv(0x0C, Array(commonName.utf8)))))
        let validity = seq(tlv(0x17, Array("250101000000Z".utf8)), tlv(0x17, Array("450101000000Z".utf8)))
        let spki = seq(seq(rsaEncryption, null), tlv(0x03, [0] + [UInt8](pkcs1)))
        let constraints = seq(basicConstraints, tlv(0x04, seq(tlv(0x01, [0xFF]))))
        let serial = tlv(0x02, [0x01] + (0..<8).map { _ in UInt8.random(in: 0...255) })

        let tbs = seq(tlv(0xA0, tlv(0x02, [2])), serial, algorithm, name, validity, name, spki,
                      tlv(0xA3, seq(constraints)))
        guard let signature = SecKeyCreateSignature(
            key, .rsaSignatureMessagePKCS1v15SHA256, Data(tbs) as CFData, nil) as Data? else {
            throw TVError.identity("firma")
        }
        return seq(tbs, algorithm, tlv(0x03, [0] + [UInt8](signature)))
    }
}
