import Foundation
import T3Models

/// Small JSON files in the app's own container. Losing one only costs a refresh, except the outbox,
/// which is why writes are atomic.
public struct FileCache: Sendable {
    private let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// The app group shared by the watch app and its complication. It comes from the installed app's own
    /// identifier, because sideloading tools add the team ID to that and to the group when they sign.
    public static func appGroup(bundleIdentifier: String) -> String {
        let main = bundleIdentifier.range(of: ".watchkitapp").map { bundleIdentifier[..<$0.lowerBound] } ?? bundleIdentifier[...]
        return "group." + main
    }

    /// The app group's container when there is one, so the complication can read the attention count.
    public static func standard() -> FileCache {
        #if canImport(Darwin)
            if let id = Bundle.main.bundleIdentifier,
                let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup(bundleIdentifier: id))
            {
                return FileCache(directory: shared.appending(path: "Wrist"))
            }
        #endif
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return FileCache(directory: support.appending(path: "Wrist"))
    }

    private func url(_ name: String) -> URL {
        let safe = name.map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : "_" }.joined()
        return directory.appending(path: safe + ".json")
    }

    public func load<Value: Decodable>(_ name: String, as type: Value.Type = Value.self) -> Value? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? T3JSON.decoder().decode(Value.self, from: data)
    }

    public func save<Value: Encodable>(_ value: Value, as name: String) {
        guard let data = try? T3JSON.encoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if canImport(Darwin)
            try? data.write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
            try? data.write(to: url(name), options: .atomic)
        #endif
    }

    public func remove(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }

    public func removeAll(prefix: String) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(prefix) { try? FileManager.default.removeItem(at: file) }
    }
}
