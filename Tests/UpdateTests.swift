import CryptoKit
import Foundation

extension DetectorTests {
    static func updateTests() -> Int {
        let cases = [updateVersions, updateAssets, updateSignature]
        do { for test in cases { try test() } }
        catch { fatalError("Unexpected update error: \(error)") }
        return cases.count
    }

    private static func updateVersions() throws {
        for (version, newer) in [("1.1.0", false), ("1.1.1", false), ("1.1.10", true), ("2.0.0", true)] {
            let actual = try UpdateInstaller.newer(version, than: "1.1.1")
            check(actual == newer, "Compare numeric version components")
        }
        for invalid in ["", "1.2", "1..2", "1.1.2-beta", "1.2.3/../../", "1.02.3", "1.2.-1", "1.2.3.4"] {
            check((try? UpdateInstaller.newer(invalid, than: "1.1.1")) == nil, "Reject malformed versions")
        }
    }

    private static func updateAssets() throws {
        func release(size: Int = 1024, signature: Int = 64, draft: Bool = false, beta: Bool = false) -> Data {
            Data("""
            {"tag_name":"v1.2.0","draft":\(draft),"prerelease":\(beta),"assets":[
            {"name":"Wisp-1.2.0-arm64.zip","size":\(size),"browser_download_url":"https://example.invalid/"},
            {"name":"Wisp-1.2.0-arm64.zip.sig","size":\(signature)}]}
            """.utf8)
        }
        let next = try Update.parse(release(), current: "1.1.1", arch: "arm64")
        check(next?.version == "1.2.0" && next?.size == 1024 &&
              next?.archive.absoluteString == "https://github.com/mrlukowski/wisp/releases/download/v1.2.0/Wisp-1.2.0-arm64.zip",
              "Download only the expected release asset")
        let current = try Update.parse(release(), current: "1.2.0", arch: "arm64")
        check(current == nil, "Do not replace an up-to-date app")
        for bad in [release(size: 0), release(size: 16 * 1024 * 1024 + 1), release(signature: 63),
                    release(draft: true), release(beta: true)] {
            check((try? Update.parse(bad, current: "1.1.1", arch: "arm64")) == nil, "Reject unusable releases")
        }
        check((try? Update.parse(release(), current: "1.1.1", arch: "x86_64")) == nil, "Reject the wrong architecture")
    }

    private static func updateSignature() throws {
        // A deterministic test key, unrelated to the release key in Keychain.
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(repeating: 7, count: 32))
        let archive = Data("Wisp fixture".utf8)
        let signature = try key.signature(for: archive)
        let publicKey = key.publicKey.rawRepresentation
        try UpdateInstaller.verify(archive, signature: signature, publicKey: publicKey)
        for (bytes, signer) in [(archive + Data([1]), publicKey), (archive, Update.publicKey)] {
            do {
                try UpdateInstaller.verify(bytes, signature: signature, publicKey: signer)
                fatalError("An altered or incorrectly signed download passed validation")
            } catch {}
        }
    }
}
