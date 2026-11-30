import Foundation

public struct AppScanner: Sendable {
    public let searchDirectories: [URL]
    public let maxSubdirectoryDepth: Int
    public let excludedBundleIdentifiers: Set<String>

    public static var defaultDirectories: [URL] {
        let homeApps = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
        return [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            homeApps
        ]
    }

    public init(
        searchDirectories: [URL] = AppScanner.defaultDirectories,
        maxSubdirectoryDepth: Int = 1,
        excludedBundleIdentifiers: Set<String> = []
    ) {
        self.searchDirectories = searchDirectories
        self.maxSubdirectoryDepth = max(0, maxSubdirectoryDepth)
        self.excludedBundleIdentifiers = excludedBundleIdentifiers
    }

    public func scan() -> [AppItem] {
        let fm = FileManager.default
        var resultsByKey: [String: AppItem] = [:]
        var visitedDirs: Set<String> = []

        for root in searchDirectories {
            scanDirectory(
                root,
                currentDepth: 0,
                fileManager: fm,
                visitedDirs: &visitedDirs,
                resultsByKey: &resultsByKey
            )
        }

        return resultsByKey.values.sorted { lhs, rhs in
            let order = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if order != .orderedSame {
                return order == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }

    private func scanDirectory(
        _ directory: URL,
        currentDepth: Int,
        fileManager fm: FileManager,
        visitedDirs: inout Set<String>,
        resultsByKey: inout [String: AppItem]
    ) {
        let canonicalDir = directory.resolvingSymlinksInPath().standardizedFileURL.path
        guard !visitedDirs.contains(canonicalDir) else { return }

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: canonicalDir, isDirectory: &isDir), isDir.boolValue else {
            return
        }
        visitedDirs.insert(canonicalDir)

        let resourceKeys: [URLResourceKey] = [
            .isDirectoryKey,
            .isPackageKey,
            .isSymbolicLinkKey,
            .isAliasFileKey,
            .isHiddenKey
        ]

        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for entry in entries {
            let name = entry.lastPathComponent
            if name.hasPrefix(".") { continue }

            if entry.pathExtension.lowercased() == "app" {
                if let item = loadAppItem(at: entry, fileManager: fm) {
                    if let bundleID = item.bundleIdentifier,
                       excludedBundleIdentifiers.contains(bundleID) {
                        continue
                    }
                    if resultsByKey[item.id] == nil {
                        resultsByKey[item.id] = item
                    }
                }
                continue
            }

            guard currentDepth < maxSubdirectoryDepth else { continue }

            let values = try? entry.resourceValues(forKeys: Set(resourceKeys))
            let isPackage = values?.isPackage ?? false
            guard !isPackage else { continue }

            let resolved = entry.resolvingSymlinksInPath()
            var entryIsDir: ObjCBool = false
            if fm.fileExists(atPath: resolved.path, isDirectory: &entryIsDir), entryIsDir.boolValue {
                scanDirectory(
                    resolved,
                    currentDepth: currentDepth + 1,
                    fileManager: fm,
                    visitedDirs: &visitedDirs,
                    resultsByKey: &resultsByKey
                )
            }
        }
    }

    private func loadAppItem(at entryURL: URL, fileManager fm: FileManager) -> AppItem? {
        let targetURL = resolveBundleURL(entryURL, fileManager: fm)
        guard let targetURL else { return nil }

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: targetURL.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }

        // Validate it looks like an actual app bundle (macOS Contents/Info.plist or iOS WrappedBundle/Info.plist)
        let macOSInfoPlist = targetURL.appendingPathComponent("Contents/Info.plist")
        let directInfoPlist = targetURL.appendingPathComponent("Info.plist")
        let wrappedInfoPlist = targetURL.appendingPathComponent("WrappedBundle/Info.plist")
        let infoPlistURL: URL?
        if fm.fileExists(atPath: macOSInfoPlist.path) {
            infoPlistURL = macOSInfoPlist
        } else if fm.fileExists(atPath: directInfoPlist.path) {
            infoPlistURL = directInfoPlist
        } else if fm.fileExists(atPath: wrappedInfoPlist.path) {
            infoPlistURL = wrappedInfoPlist
        } else {
            infoPlistURL = nil
        }

        guard let infoPlistURL else { return nil }

        let infoDict = (NSDictionary(contentsOf: infoPlistURL) as? [String: Any]) ?? [:]
        let bundle = Bundle(url: targetURL)
        let bundleID = (infoDict["CFBundleIdentifier"] as? String) ?? bundle?.bundleIdentifier

        let fileName = stripAppSuffix(entryURL.lastPathComponent)
        let plistEnglishName =
            (infoDict["CFBundleDisplayName"] as? String).flatMap(nonEmpty) ??
            (infoDict["CFBundleName"] as? String).flatMap(nonEmpty) ??
            fileName

        let localizedDisplay = resolveDisplayName(
            entryURL: entryURL,
            targetURL: targetURL,
            bundle: bundle,
            fallback: plistEnglishName,
            fileManager: fm
        )

        let id = AppItem.makeKey(bundleIdentifier: bundleID, url: targetURL)
        let pinyin = PinyinConverter.convert(localizedDisplay)

        return AppItem(
            id: id,
            bundleIdentifier: bundleID,
            url: targetURL,
            displayName: localizedDisplay,
            englishName: stripAppSuffix(plistEnglishName),
            fileName: fileName,
            pinyinFull: pinyin.full,
            pinyinInitials: pinyin.initials,
            pinyinSyllables: pinyin.syllables
        )
    }

    private func resolveBundleURL(_ entryURL: URL, fileManager fm: FileManager) -> URL? {
        let values = try? entryURL.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey])
        if values?.isAliasFile == true && values?.isSymbolicLink != true {
            if let resolvedAlias = try? URL(resolvingAliasFileAt: entryURL, options: [.withoutUI, .withoutMounting]) {
                return resolvedAlias.resolvingSymlinksInPath().standardizedFileURL
            }
            return nil
        }
        let resolved = entryURL.resolvingSymlinksInPath().standardizedFileURL
        guard fm.fileExists(atPath: resolved.path) else { return nil }
        return resolved
    }

    private func resolveDisplayName(
        entryURL: URL,
        targetURL: URL,
        bundle: Bundle?,
        fallback: String,
        fileManager fm: FileManager
    ) -> String {
        if let localizedInfo = bundle?.localizedInfoDictionary {
            if let name = (localizedInfo["CFBundleDisplayName"] as? String).flatMap(nonEmpty) {
                return stripAppSuffix(name)
            }
            if let name = (localizedInfo["CFBundleName"] as? String).flatMap(nonEmpty) {
                return stripAppSuffix(name)
            }
        }
        let fmName = stripAppSuffix(fm.displayName(atPath: targetURL.path))
        if !fmName.isEmpty {
            return fmName
        }
        let entryName = stripAppSuffix(fm.displayName(atPath: entryURL.path))
        if !entryName.isEmpty {
            return entryName
        }
        return stripAppSuffix(fallback)
    }

    private func stripAppSuffix(_ name: String) -> String {
        if name.lowercased().hasSuffix(".app") {
            return String(name.dropLast(4))
        }
        return name
    }

    private func nonEmpty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
