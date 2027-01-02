import Foundation

// Only explicit menu actions create a network session. Never send local
// readings, preferences or the installed version to the release server.
struct Update {
    let version: String
    let archive: URL
    let size: Int
    static let publicKey = Data(base64Encoded: "AIY+tTjf0xdWouuhBCfVTRvYRcJHpt7kLf0RmWTnet8=")!
    static let releases = URL(string: "https://github.com/mrlukowski/wisp/releases/latest")!
    private static let endpoint = URL(string: "https://api.github.com/repos/mrlukowski/wisp/releases/latest")!
    #if arch(arm64)
    static let architecture = "arm64"
    #else
    static let architecture = "x86_64"
    #endif

    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
        struct Asset: Decodable {
            let name: String
            let size: Int
        }
    }

    enum Failure: Error { case invalid, noBuild }

    static func parse(_ data: Data, current: String, arch: String = architecture) throws -> Update? {
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.draft, !release.prerelease, release.tag_name.hasPrefix("v") else { throw Failure.invalid }
        let version = String(release.tag_name.dropFirst())
        guard try UpdateInstaller.newer(version, than: current) else { return nil }
        let name = "Wisp-\(version)-\(arch).zip"
        guard let asset = release.assets.first(where: { $0.name == name }),
              release.assets.contains(where: { $0.name == name + ".sig" && $0.size == 64 })
        else { throw Failure.noBuild }
        // Build the URL from a fixed repository and a validated numeric tag.
        guard (1...UpdateInstaller.maxArchiveBytes).contains(asset.size),
              let url = URL(string: "https://github.com/mrlukowski/wisp/releases/download/v\(version)/\(name)")
        else { throw Failure.invalid }
        return Update(version: version, archive: url, size: asset.size)
    }

    static func check(current: String) async throws -> Update? {
        let data = try await fetch(endpoint, limit: 512 * 1024)
        return try parse(data, current: current)
    }

    func install(current: String, destination: URL) async throws {
        let signature = try await Self.fetch(archive.appendingPathExtension("sig"), limit: 64)
        guard signature.count == 64 else { throw Failure.invalid }
        let data = try await Self.fetch(archive, limit: size)
        guard data.count == size else { throw Failure.invalid }
        try UpdateInstaller.install(archive: data, signature: signature, publicKey: Self.publicKey,
                                    version: version, currentVersion: current, destination: destination)
    }

    private static func fetch(_ url: URL, limit: Int) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 60
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("Wisp-macOS", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.expectedContentLength <= limit else { throw Failure.invalid }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw Failure.invalid }
            data.append(byte)
        }
        return data
    }
}
