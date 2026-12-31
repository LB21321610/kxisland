import Foundation

public struct CodexHookInstallerManifest: Equatable, Codable, Sendable {
    public static let fileName = "open-island-install.json"
    public static let legacyFileName = "vibe-island-install.json"

    public var hookCommand: String
    public var enabledCodexHooksFeature: Bool
    /// kxisland: what the user had set before the installer turned the feature
    /// on; `nil` when it was not set, and in older records.
    public var previousCodexHooksFeature: Bool?
    public var installedAt: Date

    public init(
        hookCommand: String,
        enabledCodexHooksFeature: Bool,
        previousCodexHooksFeature: Bool? = nil,
        installedAt: Date = .now
    ) {
        self.hookCommand = hookCommand
        self.enabledCodexHooksFeature = enabledCodexHooksFeature
        self.previousCodexHooksFeature = previousCodexHooksFeature
        self.installedAt = installedAt
    }
}

public struct CodexFeatureMutation: Equatable, Sendable {
    public var contents: String
    public var changed: Bool
    public var featureEnabledByInstaller: Bool
    /// kxisland: the flag before the installer turned it on; `nil` when it was not set.
    public var previousValue: Bool?

    public init(contents: String, changed: Bool, featureEnabledByInstaller: Bool, previousValue: Bool? = nil) {
        self.contents = contents
        self.changed = changed
        self.featureEnabledByInstaller = featureEnabledByInstaller
        self.previousValue = previousValue
    }
}

public struct CodexHookFileMutation: Equatable, Sendable {
    public var contents: Data?
    public var changed: Bool
    public var hasRemainingHooks: Bool

    public init(contents: Data?, changed: Bool, hasRemainingHooks: Bool) {
        self.contents = contents
        self.changed = changed
        self.hasRemainingHooks = hasRemainingHooks
    }
}

public enum CodexHooksFeatureFlagKey: String, Equatable, Sendable {
    case current = "hooks"
    case legacy = "codex_hooks"

    var alternate: CodexHooksFeatureFlagKey {
        switch self {
        case .current:
            return .legacy
        case .legacy:
            return .current
        }
    }
}

public enum CodexHookInstallerError: Error, LocalizedError {
    case invalidHooksJSON
    /// kxisland: config.toml writes `features` in a way the installer cannot change safely.
    case unsupportedConfig

    public var errorDescription: String? {
        switch self {
        case .invalidHooksJSON:
            "The existing Codex hooks file is not valid JSON."
        case .unsupportedConfig:
            "Codex's config.toml could not be understood, so nothing was changed. Check that it is valid and that its features are set in one place."
        }
    }
}

public enum CodexHookInstaller {
    // Keep matching the legacy status message so uninstall/status still recognize older installs.
    public static let managedStatusMessage = "Managed by Open Island"
    public static let legacyManagedStatusMessage = "Managed by Vibe Island"
    public static let managedTimeout = 45
    public static let managedInteractiveTimeout = 60 * 60
    private static let currentFeatureKey = CodexHooksFeatureFlagKey.current.rawValue
    private static let legacyFeatureKey = CodexHooksFeatureFlagKey.legacy.rawValue

    // Keep the managed Codex install aligned with the original app's low-noise footprint.
    // The bridge still understands richer hook events, but we do not install them by default
    // because per-command Bash hooks produce a large amount of terminal log spam.
    private static let eventSpecs: [(name: String, matcher: String?, timeout: Int)] = [
        ("SessionStart", "startup|resume", managedTimeout),
        ("UserPromptSubmit", nil, managedTimeout),
        ("PermissionRequest", nil, managedInteractiveTimeout),
        ("Stop", nil, managedTimeout),
    ]

    public static func hookCommand(for binaryPath: String) -> String {
        shellQuote(binaryPath)
    }

    public static func installHooksJSON(
        existingData: Data?,
        hookCommand: String
    ) throws -> CodexHookFileMutation {
        var rootObject = try loadRootObject(from: existingData)
        let existingHooksObject = rootObject["hooks"] as? [String: Any] ?? [:]
        var hooksObject: [String: Any] = [:]

        for (eventName, value) in existingHooksObject {
            let existingGroups = value as? [Any] ?? []
            let cleanedGroups = sanitizeForInstall(groups: existingGroups, replacingCommand: hookCommand)

            if !cleanedGroups.isEmpty {
                hooksObject[eventName] = cleanedGroups
            }
        }

        for spec in eventSpecs {
            let existingGroups = hooksObject[spec.name] as? [Any] ?? []
            let cleanedGroups = sanitizeForInstall(groups: existingGroups, replacingCommand: hookCommand)
            hooksObject[spec.name] = cleanedGroups + [
                managedGroup(matcher: spec.matcher, hookCommand: hookCommand, timeout: spec.timeout)
            ]
        }

        rootObject["hooks"] = hooksObject
        let data = try serialize(rootObject)
        let changed = data != existingData
        return CodexHookFileMutation(contents: data, changed: changed, hasRemainingHooks: true)
    }

    public static func uninstallHooksJSON(
        existingData: Data?,
        managedCommand: String?
    ) throws -> CodexHookFileMutation {
        guard let existingData else {
            return CodexHookFileMutation(contents: nil, changed: false, hasRemainingHooks: false)
        }

        var rootObject = try loadRootObject(from: existingData)
        var hooksObject = rootObject["hooks"] as? [String: Any] ?? [:]
        var mutated = false

        // Every event: PreToolUse and PostToolUse can be added by hand (docs/hooks.md).
        for (eventName, value) in hooksObject {
            guard let existingGroups = value as? [Any],
                  containsManagedHook(in: existingGroups, managedCommand: managedCommand) else {
                continue
            }
            mutated = true

            let cleanedGroups = sanitize(groups: existingGroups, managedCommand: managedCommand)
            if cleanedGroups.isEmpty {
                hooksObject.removeValue(forKey: eventName)
            } else {
                hooksObject[eventName] = cleanedGroups
            }
        }

        if hooksObject.isEmpty {
            rootObject.removeValue(forKey: "hooks")
        } else {
            rootObject["hooks"] = hooksObject
        }

        let contents = rootObject.isEmpty ? nil : try serialize(rootObject)
        return CodexHookFileMutation(
            contents: contents,
            changed: mutated || contents != existingData,
            hasRemainingHooks: !hooksObject.isEmpty
        )
    }

    /// kxisland: whether hooks.json has a managed hook. (`changed` of an
    /// uninstall is also true for a file that would only be reformatted.)
    public static func containsManagedHooks(in data: Data?, managedCommand: String?) -> Bool {
        guard let data, let hooksObject = (try? loadRootObject(from: data))?["hooks"] as? [String: Any] else {
            return false
        }
        return hooksObject.values.contains { groups in
            containsManagedHook(in: groups as? [Any] ?? [], managedCommand: managedCommand)
        }
    }

    /// Enables the current Codex hooks feature flag and migrates the legacy flag when present.
    public static func enableCodexHooksFeature(
        in contents: String,
        preferredKey: CodexHooksFeatureFlagKey = .current
    ) throws -> CodexFeatureMutation {
        var config = try CodexConfigTOML(contents)
        let alternateKey = preferredKey.alternate
        let wasEnabled = config.flag(preferredKey) == true || config.flag(alternateKey) == true
        let previousValue = config.flag(preferredKey) ?? config.flag(alternateKey)

        if config.flag(preferredKey) == nil {
            try config.rename(alternateKey, to: preferredKey)
        } else {
            try config.remove(alternateKey)
        }
        if config.flag(preferredKey) != true {
            try config.set(preferredKey)
        }

        return CodexFeatureMutation(
            contents: config.contents,
            changed: config.contents != contents,
            featureEnabledByInstaller: !wasEnabled,
            previousValue: wasEnabled ? nil : previousValue
        )
    }

    /// Undoes `enableCodexHooksFeature`: puts back a `false` it replaced, and
    /// otherwise removes the flag. One that is no longer on is the user's.
    public static func disableCodexHooksFeatureIfManaged(
        in contents: String,
        previousValue: Bool? = nil
    ) throws -> CodexFeatureMutation {
        var config = try CodexConfigTOML(contents)
        let enabledKeys = [CodexHooksFeatureFlagKey.current, .legacy].filter { config.flag($0) == true }
        guard !enabledKeys.isEmpty else {
            return CodexFeatureMutation(contents: contents, changed: false, featureEnabledByInstaller: false)
        }

        if previousValue == false {
            for key in enabledKeys { try config.set(key, to: false) }
        } else {
            try config.remove(.current)
            try config.remove(.legacy)
            try config.removeEmptyTable()
        }

        return CodexFeatureMutation(contents: config.contents, changed: true, featureEnabledByInstaller: false)
    }

    /// Returns whether the config enables Codex hooks using either the current or legacy flag.
    public static func isCodexHooksFeatureEnabled(in contents: String) -> Bool {
        guard let config = try? CodexConfigTOML(contents) else { return false }
        return config.flag(.current) == true || config.flag(.legacy) == true
    }

    /// Detects the Codex hook feature flag supported by the installed CLI.
    public static func preferredCodexHooksFeatureKey() -> CodexHooksFeatureFlagKey {
        if let featureKey = commandOutput(arguments: ["features", "list"])
            .flatMap(preferredCodexHooksFeatureKey(fromFeatureList:)) {
            return featureKey
        }

        if let featureKey = commandOutput(arguments: ["--version"])
            .flatMap(preferredCodexHooksFeatureKey(fromVersionOutput:)) {
            return featureKey
        }

        return .current
    }

    private static func loadRootObject(from data: Data?) throws -> [String: Any] {
        guard let data else {
            return [:]
        }

        let object = try JSONSerialization.jsonObject(with: data)
        guard let rootObject = object as? [String: Any] else {
            throw CodexHookInstallerError.invalidHooksJSON
        }

        return rootObject
    }

    private static func serialize(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    private static func sanitize(groups: [Any], managedCommand: String?) -> [[String: Any]] {
        groups.compactMap { item in
            guard var group = item as? [String: Any] else {
                return nil
            }

            let existingHooks = group["hooks"] as? [Any] ?? []
            let filteredHooks = existingHooks.compactMap { hook -> [String: Any]? in
                guard let hook = hook as? [String: Any] else {
                    return nil
                }

                return isManagedHook(hook, managedCommand: managedCommand) ? nil : hook
            }

            guard !filteredHooks.isEmpty else {
                return nil
            }

            group["hooks"] = filteredHooks
            return group
        }
    }

    private static func sanitizeForInstall(groups: [Any], replacingCommand: String) -> [[String: Any]] {
        groups.compactMap { item in
            guard var group = item as? [String: Any] else {
                return nil
            }

            let existingHooks = group["hooks"] as? [Any] ?? []
            let filteredHooks = existingHooks.compactMap { hook -> [String: Any]? in
                guard let hook = hook as? [String: Any] else {
                    return nil
                }

                return isManagedHookForInstall(hook, replacingCommand: replacingCommand) ? nil : hook
            }

            guard !filteredHooks.isEmpty else {
                return nil
            }

            group["hooks"] = filteredHooks
            return group
        }
    }

    private static func containsManagedHook(in groups: [Any], managedCommand: String?) -> Bool {
        groups.contains { item in
            guard let group = item as? [String: Any],
                  let hooks = group["hooks"] as? [Any] else {
                return false
            }

            return hooks.contains { hook in
                guard let hook = hook as? [String: Any] else {
                    return false
                }

                return isManagedHook(hook, managedCommand: managedCommand)
            }
        }
    }

    private static func managedGroup(matcher: String?, hookCommand: String, timeout: Int) -> [String: Any] {
        var group: [String: Any] = [
            "hooks": [[
                "type": "command",
                "command": hookCommand,
                "timeout": timeout,
            ]]
        ]

        if let matcher {
            group["matcher"] = matcher
        }

        return group
    }

    private static func isManagedHook(_ hook: [String: Any], managedCommand: String?) -> Bool {
        if let statusMessage = hook["statusMessage"] as? String,
           statusMessage == managedStatusMessage || statusMessage == legacyManagedStatusMessage {
            return true
        }

        guard let managedCommand else {
            return false
        }

        return hook["command"] as? String == managedCommand
    }

    private static func isManagedHookForInstall(_ hook: [String: Any], replacingCommand: String) -> Bool {
        if isManagedHook(hook, managedCommand: replacingCommand) {
            return true
        }

        guard let command = hook["command"] as? String else {
            return false
        }

        return isLegacyOpenIslandHookCommand(command)
    }

    private static func isLegacyOpenIslandHookCommand(_ command: String) -> Bool {
        let normalized = command.lowercased()
        if normalized.contains("openislandhooks") || normalized.contains("vibeislandhooks") {
            return true
        }

        return normalized.contains("open-island-bridge") || normalized.contains("vibe-island-bridge")
    }

    /// Parses `codex features list` output to find the supported hook feature flag.
    static func preferredCodexHooksFeatureKey(fromFeatureList output: String) -> CodexHooksFeatureFlagKey? {
        let featureNames = Set(output.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            line.split(whereSeparator: \.isWhitespace).first.map(String.init)
        })

        if featureNames.contains(currentFeatureKey) {
            return .current
        }
        if featureNames.contains(legacyFeatureKey) {
            return .legacy
        }
        return nil
    }

    /// Infers the hook feature flag from `codex --version` when feature listing is unavailable.
    static func preferredCodexHooksFeatureKey(fromVersionOutput output: String) -> CodexHooksFeatureFlagKey? {
        guard let versionToken = output.split(whereSeparator: \.isWhitespace).first(where: { token in
            token.first?.isNumber == true
        }) else {
            return nil
        }

        let components = versionToken.split(separator: ".").compactMap { Int($0) }
        guard components.count >= 2 else {
            return nil
        }

        let major = components[0]
        let minor = components[1]
        return major > 0 || minor >= 130 ? .current : .legacy
    }

    /// kxisland: a Codex that does not answer within `timeout` is stopped and
    /// the next one is asked.
    static func commandOutput(
        arguments: [String],
        candidates: [(executableURL: URL, prefixArguments: [String])] = codexCommandCandidates(),
        timeout: TimeInterval = 5
    ) -> String? {
        for command in candidates {
            if let output = SubprocessRunner.output(
                executablePath: command.executableURL.path,
                arguments: command.prefixArguments + arguments,
                timeout: timeout
            ) {
                return output
            }
        }

        return nil
    }

    /// Returns Codex CLI locations to probe, including app-bundled and shell-installed builds.
    static func codexCommandCandidates() -> [(executableURL: URL, prefixArguments: [String])] {
        var candidates: [(executableURL: URL, prefixArguments: [String])] = [
            (URL(fileURLWithPath: "/usr/bin/env"), ["codex"]),
        ]

        for path in [
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
        ] {
            if FileManager.default.isExecutableFile(atPath: path) {
                candidates.append((URL(fileURLWithPath: path), []))
            }
        }

        return candidates
    }

    private static func shellQuote(_ string: String) -> String {
        guard !string.isEmpty else {
            return "''"
        }

        return "'\(string.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
