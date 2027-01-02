// Maintainer tool. Pin the public key in Wisp before building the release ZIP.
import CryptoKit
import Foundation
import Security

typealias SigningKey = Curve25519.Signing.PrivateKey

struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func keychainItem() -> [String: Any] {
    [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.mrlukowski.wisp.release",
        kSecAttrAccount as String: "ed25519-v1"
    ]
}

func generate() throws -> SigningKey {
    let key = SigningKey()
    var attributes = keychainItem()
    attributes[kSecValueData as String] = key.rawRepresentation
    // Add only. A second invocation must never replace a key pinned in existing builds.
    let status = SecItemAdd(attributes as CFDictionary, nil)
    if status == errSecDuplicateItem {
        throw Failure(message: "The Wisp release key already exists. Use public-key to display its public key.")
    }
    guard status == errSecSuccess else {
        throw Failure(message: "Could not save the release key in Keychain (\(status)).")
    }
    return key
}

func loadKey() throws -> SigningKey {
    var query = keychainItem()
    query[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    guard status == errSecSuccess, let data = result as? Data else {
        throw Failure(message: "Could not read the Wisp release key from Keychain (\(status)).")
    }
    return try SigningKey(rawRepresentation: data)
}

func sign(_ archive: URL) throws {
    let bytes = try Data(contentsOf: archive)
    let key = try loadKey()
    let signature = try key.signature(for: bytes)
    guard signature.count == 64, key.publicKey.isValidSignature(signature, for: bytes) else {
        throw Failure(message: "Local signature verification failed.")
    }
    try signature.write(to: archive.appendingPathExtension("sig"), options: .atomic)
}

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    switch (arguments.first, arguments.count) {
    case ("generate", 1):
        print(try generate().publicKey.rawRepresentation.base64EncodedString())
    case ("public-key", 1):
        print(try loadKey().publicKey.rawRepresentation.base64EncodedString())
    case ("sign", 2) where arguments[1].lowercased().hasSuffix(".zip"):
        try sign(URL(fileURLWithPath: arguments[1]))
    default:
        throw Failure(message: "Usage: swift Tools/SignUpdate.swift generate | public-key | sign <archive.zip>")
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
