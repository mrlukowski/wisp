import Foundation
import CryptoKit
import Security

enum UpdateInstaller {
    private enum Failure: String, LocalizedError {
        case version = "Invalid Wisp version."
        case signature = "The update archive could not be authenticated."
        case bundle = "The update or the installed copy of Wisp failed validation."
        case location = "Wisp must be in a writable location to update."

        var errorDescription: String? { rawValue }
    }

    static func newer(_ version: String, than current: String) throws -> Bool {
        func parts(_ value: String) throws -> [Int] {
            let fields = value.split(separator: ".", omittingEmptySubsequences: false)
            guard fields.count == 3 else { throw Failure.version }
            return try fields.map {
                guard let n = Int($0), n >= 0, String(n) == $0 else { throw Failure.version }
                return n
            }
        }
        return try parts(current).lexicographicallyPrecedes(parts(version))
    }

    static let maxArchiveBytes = 16 * 1024 * 1024

    static func verify(_ archive: Data, signature: Data, publicKey: Data) throws {
        guard !archive.isEmpty, archive.count <= maxArchiveBytes, signature.count == 64,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              key.isValidSignature(signature, for: archive) else { throw Failure.signature }
    }

    // Run off the main thread. Authenticate the exact download before ditto
    // sees it, even for an ad hoc signed app.
    static func install(archive: Data, signature: Data, publicKey: Data, version: String,
                        currentVersion: String, destination: URL) throws {
        guard try newer(version, than: currentVersion) else { throw Failure.version }
        try verify(archive, signature: signature, publicKey: publicKey)

        let files = FileManager.default
        guard destination.isFileURL, destination.lastPathComponent == "Wisp.app",
              files.isWritableFile(atPath: destination.path),
              files.isWritableFile(atPath: destination.deletingLastPathComponent().path)
        else { throw Failure.location }
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: work) }
        let zip = work.appendingPathComponent("Wisp.zip")
        let folder = work.appendingPathComponent("Expanded", isDirectory: true)
        try archive.write(to: zip)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, folder.path]
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0,
              try files.contentsOfDirectory(atPath: folder.path) == ["Wisp.app"]
        else { throw Failure.bundle }

        let replacement = folder.appendingPathComponent("Wisp.app", isDirectory: true)
        try validate(replacement, version: version)
        // Check the installed version again in case it changed during download.
        try validate(destination, version: currentVersion)
        _ = try files.replaceItemAt(destination, withItemAt: replacement, options: .usingNewMetadataOnly)
    }

    private static func validate(_ app: URL, version: String) throws {
        try checkFiles(app)
        // Bundle may have cached the running copy's old Info.plist.
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        #if arch(arm64)
        let architecture = NSBundleExecutableArchitectureARM64
        #else
        let architecture = NSBundleExecutableArchitectureX86_64
        #endif
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let systemVersion = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        guard let info = plist as? [String: Any],
              info["CFBundleIdentifier"] as? String == "com.mrlukowski.wisp",
              info["CFBundlePackageType"] as? String == "APPL",
              info["CFBundleExecutable"] as? String == "Wisp",
              info["CFBundleShortVersionString"] as? String == version,
              let required = info["LSMinimumSystemVersion"] as? String,
              required.compare(systemVersion, options: .numeric) != .orderedDescending,
              FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/Wisp").path),
              Bundle(url: app)?.executableArchitectures?.contains(NSNumber(value: architecture)) == true
        else { throw Failure.bundle }

        var code: SecStaticCode?
        let flags: SecCSFlags = [.noNetworkAccess, .init(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)]
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else { throw Failure.bundle }
    }

    private static func checkFiles(_ url: URL) throws {
        let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
        guard info.isSymbolicLink == false else { throw Failure.bundle }
        if info.isDirectory == true {
            for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                try checkFiles(child)
            }
        } else if info.isRegularFile != true {
            throw Failure.bundle
        }
    }
}
