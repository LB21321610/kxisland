import Foundation

public struct CodexHookInstallationStatus: Equatable, Sendable {
    public var codexDirectory: URL
    public var configURL: URL
    public var hooksURL: URL
    public var manifestURL: URL
    public var hooksBinaryURL: URL?
    public var featureFlagEnabled: Bool
    public var managedHooksPresent: Bool
    public var manifest: CodexHookInstallerManifest?

    public init(
        codexDirectory: URL,
        configURL: URL,
        hooksURL: URL,
        manifestURL: URL,
        hooksBinaryURL: URL?,
        featureFlagEnabled: Bool,
        managedHooksPresent: Bool,
        manifest: CodexHookInstallerManifest?
    ) {
        self.codexDirectory = codexDirectory
        self.configURL = configURL
        self.hooksURL = hooksURL
        self.manifestURL = manifestURL
        self.hooksBinaryURL = hooksBinaryURL
        self.featureFlagEnabled = featureFlagEnabled
        self.managedHooksPresent = managedHooksPresent
        self.manifest = manifest
    }
}

public final class CodexHookInstallationManager: @unchecked Sendable {
    public let codexDirectory: URL
    public let managedHooksBinaryURL: URL
    private let fileManager: FileManager
    private let featureKeyProvider: @Sendable () -> CodexHooksFeatureFlagKey

    public init(
        codexDirectory: URL = CodexConfigDirectory.resolved(),
        managedHooksBinaryURL: URL = ManagedHooksBinary.defaultURL(),
        fileManager: FileManager = .default,
        featureKeyProvider: @escaping @Sendable () -> CodexHooksFeatureFlagKey = CodexHookInstaller.preferredCodexHooksFeatureKey
    ) {
        self.codexDirectory = codexDirectory
        self.managedHooksBinaryURL = managedHooksBinaryURL.standardizedFileURL
        self.fileManager = fileManager
        self.featureKeyProvider = featureKeyProvider
    }

    public func status(hooksBinaryURL: URL? = nil) throws -> CodexHookInstallationStatus {
        let configURL = codexDirectory.appendingPathComponent("config.toml")
        let hooksURL = codexDirectory.appendingPathComponent("hooks.json")
        let manifestURL = resolvedManifestURL()
        let resolvedHooksBinaryURL = resolvedHooksBinaryURL(explicitURL: hooksBinaryURL)

        let configContents = try HookConfigFile.text(at: configURL) ?? ""
        let hooksData = try HookConfigFile.data(at: hooksURL)
        let manifest = try loadManifest(at: manifestURL)
        let managedHooksPresent = CodexHookInstaller.containsManagedHooks(
            in: hooksData,
            managedCommand: managedCommand(manifest: manifest, hooksBinaryURL: resolvedHooksBinaryURL)
        )

        return CodexHookInstallationStatus(
            codexDirectory: codexDirectory,
            configURL: configURL,
            hooksURL: hooksURL,
            manifestURL: manifestURL,
            hooksBinaryURL: resolvedHooksBinaryURL,
            featureFlagEnabled: CodexHookInstaller.isCodexHooksFeatureEnabled(in: configContents),
            managedHooksPresent: managedHooksPresent,
            manifest: manifest
        )
    }

    @discardableResult
    public func install(hooksBinaryURL: URL) throws -> CodexHookInstallationStatus {
        try fileManager.createDirectory(at: codexDirectory, withIntermediateDirectories: true)

        let configURL = codexDirectory.appendingPathComponent("config.toml")
        let hooksURL = codexDirectory.appendingPathComponent("hooks.json")
        let manifestURL = codexDirectory.appendingPathComponent(CodexHookInstallerManifest.fileName)
        let legacyManifestURL = codexDirectory.appendingPathComponent(CodexHookInstallerManifest.legacyFileName)

        let existingConfig = try HookConfigFile.text(at: configURL) ?? ""
        let existingHooks = try HookConfigFile.data(at: hooksURL)
        // One that cannot be read is replaced below.
        let previousManifest = try? loadManifest(at: resolvedManifestURL())
        let featureMutation = try CodexHookInstaller.enableCodexHooksFeature(
            in: existingConfig,
            preferredKey: featureKeyProvider()
        )
        let installedHooksBinaryURL = try ManagedHooksBinary.install(
            from: hooksBinaryURL,
            to: managedHooksBinaryURL,
            fileManager: fileManager
        )

        let command = CodexHookInstaller.hookCommand(for: installedHooksBinaryURL.path)
        let hooksMutation = try CodexHookInstaller.installHooksJSON(existingData: existingHooks, hookCommand: command)

        if featureMutation.changed, fileManager.fileExists(atPath: configURL.path) {
            try HookConfigFile.backUp(configURL)
        }
        if hooksMutation.changed, fileManager.fileExists(atPath: hooksURL.path) {
            try HookConfigFile.backUp(hooksURL)
        }

        try HookConfigFile.write(Data(featureMutation.contents.utf8), to: configURL)
        if let hooksData = hooksMutation.contents {
            try HookConfigFile.write(hooksData, to: hooksURL)
        }

        // Installing again finds the feature on: what an earlier installation did still counts.
        let enabledNow = featureMutation.featureEnabledByInstaller
        let manifest = CodexHookInstallerManifest(
            hookCommand: command,
            enabledCodexHooksFeature: enabledNow || previousManifest?.enabledCodexHooksFeature == true,
            previousCodexHooksFeature: enabledNow ? featureMutation.previousValue : previousManifest?.previousCodexHooksFeature
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)
        if fileManager.fileExists(atPath: legacyManifestURL.path) {
            try fileManager.removeItem(at: legacyManifestURL)
        }

        return try status(hooksBinaryURL: installedHooksBinaryURL)
    }

    @discardableResult
    public func uninstall() throws -> CodexHookInstallationStatus {
        let configURL = codexDirectory.appendingPathComponent("config.toml")
        let hooksURL = codexDirectory.appendingPathComponent("hooks.json")
        let manifestURL = resolvedManifestURL()
        let primaryManifestURL = codexDirectory.appendingPathComponent(CodexHookInstallerManifest.fileName)
        let legacyManifestURL = codexDirectory.appendingPathComponent(CodexHookInstallerManifest.legacyFileName)

        let manifest = try loadManifest(at: manifestURL)
        let existingHooks = try HookConfigFile.data(at: hooksURL)
        let hooksMutation = try CodexHookInstaller.uninstallHooksJSON(
            existingData: existingHooks,
            managedCommand: managedCommand(manifest: manifest, hooksBinaryURL: resolvedHooksBinaryURL(explicitURL: nil))
        )
        // Settled before anything is written: a config.toml that cannot be
        // changed must not leave the uninstall half done.
        let existingConfig = try HookConfigFile.text(at: configURL) ?? ""
        // Other hooks keep the feature on, unless the user had turned it off:
        // then they were not running before, either.
        let previousValue = manifest?.previousCodexHooksFeature
        let featureMutation = manifest?.enabledCodexHooksFeature == true
            && (!hooksMutation.hasRemainingHooks || previousValue == false)
            ? try CodexHookInstaller.disableCodexHooksFeatureIfManaged(in: existingConfig, previousValue: previousValue)
            : nil

        if hooksMutation.changed, fileManager.fileExists(atPath: hooksURL.path) {
            try HookConfigFile.backUp(hooksURL)
        }

        if let hooksData = hooksMutation.contents {
            try HookConfigFile.write(hooksData, to: hooksURL)
        } else if fileManager.fileExists(atPath: hooksURL.path) {
            try HookConfigFile.removeEmptied(hooksURL)
        }

        if let featureMutation, featureMutation.changed {
            if fileManager.fileExists(atPath: configURL.path) {
                try HookConfigFile.backUp(configURL)
            }
            try HookConfigFile.write(Data(featureMutation.contents.utf8), to: configURL)
        }

        for candidate in [primaryManifestURL, legacyManifestURL] where fileManager.fileExists(atPath: candidate.path) {
            try fileManager.removeItem(at: candidate)
        }

        return try status()
    }

    /// Without a manifest: the command an installation would write now.
    private func managedCommand(manifest: CodexHookInstallerManifest?, hooksBinaryURL: URL?) -> String? {
        manifest?.hookCommand ?? hooksBinaryURL.map { CodexHookInstaller.hookCommand(for: $0.path) }
    }

    private func loadManifest(at url: URL) throws -> CodexHookInstallerManifest? {
        guard fileManager.fileExists(atPath: url.path) else {
            return nil
        }

        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CodexHookInstallerManifest.self, from: data)
    }

    private func resolvedManifestURL() -> URL {
        let primaryURL = codexDirectory.appendingPathComponent(CodexHookInstallerManifest.fileName)
        if fileManager.fileExists(atPath: primaryURL.path) {
            return primaryURL
        }

        let legacyURL = codexDirectory.appendingPathComponent(CodexHookInstallerManifest.legacyFileName)
        return fileManager.fileExists(atPath: legacyURL.path) ? legacyURL : primaryURL
    }

    private func resolvedHooksBinaryURL(explicitURL: URL?) -> URL? {
        if let explicitURL {
            return explicitURL.standardizedFileURL
        }

        guard fileManager.isExecutableFile(atPath: managedHooksBinaryURL.path) else {
            return nil
        }

        return managedHooksBinaryURL
    }
}
