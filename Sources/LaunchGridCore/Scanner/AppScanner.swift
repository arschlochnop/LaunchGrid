import Foundation

public struct AppScanner: Sendable {
    public let searchDirectories: [URL]
    public let maxSubdirectoryDepth: Int
    public let excludedBundleIdentifiers: Set<String>
    public let categorizer: AppCategorizer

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
        excludedBundleIdentifiers: Set<String> = [],
        categorizer: AppCategorizer = AppCategorizer()
    ) {
        self.searchDirectories = searchDirectories
        self.maxSubdirectoryDepth = max(0, maxSubdirectoryDepth)
        self.excludedBundleIdentifiers = excludedBundleIdentifiers
        self.categorizer = categorizer
    }

    public func scan() -> [AppItem] {
        let fm = FileManager.default
        var results: [AppItem] = []
        var usedKeys: Set<String> = []
        var visitedDirs: Set<String> = []
        var visitedAppPaths: Set<String> = []

        for root in searchDirectories {
            scanDirectory(
                root,
                currentDepth: 0,
                fileManager: fm,
                visitedDirs: &visitedDirs,
                visitedAppPaths: &visitedAppPaths,
                usedKeys: &usedKeys,
                results: &results
            )
        }

        return results.sorted { lhs, rhs in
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
        visitedAppPaths: inout Set<String>,
        usedKeys: inout Set<String>,
        results: inout [AppItem]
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
            options: []
        ) else {
            return
        }

        // Deterministic traversal order so disambiguated duplicate bundleIDs get stable keys across scans
        let sortedEntries = entries.sorted { $0.lastPathComponent < $1.lastPathComponent }

        for entry in sortedEntries {
            let name = entry.lastPathComponent
            if name.hasPrefix(".") { continue }

            let values = try? entry.resourceValues(forKeys: Set(resourceKeys))

            if entry.pathExtension.lowercased() == "app" {
                if values?.isHidden == true {
                    // Allow hidden symlinks whose resolved target is a normal non-hidden app bundle
                    // (e.g. macOS 26 /Applications/Safari.app -> Cryptexes Safari.app).
                    guard values?.isSymbolicLink == true else { continue }
                    let targetValues = try? entry.resolvingSymlinksInPath().resourceValues(forKeys: [.isHiddenKey])
                    guard targetValues?.isHidden != true else { continue }
                }
                if let item = loadAppItem(
                    at: entry,
                    fileManager: fm,
                    visitedAppPaths: &visitedAppPaths,
                    usedKeys: &usedKeys
                ) {
                    if let bundleID = item.bundleIdentifier,
                       excludedBundleIdentifiers.contains(bundleID) {
                        continue
                    }
                    usedKeys.insert(item.id)
                    results.append(item)
                }
                continue
            }

            guard currentDepth < maxSubdirectoryDepth else { continue }
            guard values?.isHidden != true else { continue }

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
                    visitedAppPaths: &visitedAppPaths,
                    usedKeys: &usedKeys,
                    results: &results
                )
            }
        }
    }

    private func loadAppItem(
        at entryURL: URL,
        fileManager fm: FileManager,
        visitedAppPaths: inout Set<String>,
        usedKeys: inout Set<String>
    ) -> AppItem? {
        let targetURL = resolveBundleURL(entryURL, fileManager: fm)
        guard let targetURL else { return nil }

        let canonicalPath = targetURL.standardizedFileURL.path
        // Deduplicate exact same bundle reached via symlink/alias
        guard visitedAppPaths.insert(canonicalPath).inserted else { return nil }

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: canonicalPath, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }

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

        let id = AppItem.makeKey(
            bundleIdentifier: bundleID,
            url: targetURL,
            existingKeys: usedKeys
        )
        let pinyin = PinyinConverter.convert(localizedDisplay)
        let cacheToken = buildIconCacheToken(
            bundleURL: targetURL,
            infoPlistURL: infoPlistURL,
            infoDict: infoDict,
            fileManager: fm
        )
        let categoryInput = extractClassificationInput(
            appKey: id,
            bundleIdentifier: bundleID,
            targetURL: targetURL,
            displayName: localizedDisplay,
            fileName: fileName,
            infoDict: infoDict
        )
        let category = categorizer.categorize(categoryInput)

        return AppItem(
            id: id,
            bundleIdentifier: bundleID,
            url: targetURL,
            displayName: localizedDisplay,
            englishName: stripAppSuffix(plistEnglishName),
            fileName: fileName,
            pinyinFull: pinyin.full,
            pinyinInitials: pinyin.initials,
            pinyinSyllables: pinyin.syllables,
            iconCacheToken: cacheToken,
            category: category
        )
    }

    private func extractClassificationInput(
        appKey: String,
        bundleIdentifier: String?,
        targetURL: URL,
        displayName: String,
        fileName: String,
        infoDict: [String: Any]
    ) -> AppClassificationInput {
        let systemCategory = (infoDict["LSApplicationCategoryType"] as? String).flatMap(nonEmpty)

        var schemes: [String] = []
        if let urlTypes = infoDict["CFBundleURLTypes"] as? [[String: Any]] {
            for entry in urlTypes {
                if let list = entry["CFBundleURLSchemes"] as? [String] {
                    schemes.append(contentsOf: list)
                }
            }
        }

        var docExtensions: [String] = []
        var docUTIs: [String] = []
        if let docTypes = infoDict["CFBundleDocumentTypes"] as? [[String: Any]] {
            for entry in docTypes {
                if let exts = entry["CFBundleTypeExtensions"] as? [String] {
                    docExtensions.append(contentsOf: exts)
                }
                if let utis = entry["LSItemContentTypes"] as? [String] {
                    docUTIs.append(contentsOf: utis)
                }
            }
        }

        return AppClassificationInput(
            appKey: appKey,
            bundleIdentifier: bundleIdentifier,
            path: targetURL.path,
            displayName: displayName,
            fileName: fileName,
            systemCategoryUTI: systemCategory,
            urlSchemes: schemes,
            documentExtensions: docExtensions,
            documentUTIs: docUTIs
        )
    }

    private func buildIconCacheToken(
        bundleURL: URL,
        infoPlistURL: URL,
        infoDict: [String: Any],
        fileManager fm: FileManager
    ) -> String {
        let version = (infoDict["CFBundleVersion"] as? String)
            ?? (infoDict["CFBundleShortVersionString"] as? String)
            ?? "0"
        let plistMtime = ((try? fm.attributesOfItem(atPath: infoPlistURL.path)[.modificationDate]) as? Date)?
            .timeIntervalSince1970 ?? 0
        let bundleMtime = ((try? fm.attributesOfItem(atPath: bundleURL.path)[.modificationDate]) as? Date)?
            .timeIntervalSince1970 ?? 0
        return "\(version):\(Int64(plistMtime)):\(Int64(bundleMtime))"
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
