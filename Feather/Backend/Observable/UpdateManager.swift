//
//  UpdateManager.swift
//  Feather
//
//  Created by Dominic on 24.05.2026.
//

import AltSourceKit
import CoreData
import Foundation
import NimbleJSON

struct AppUpdate: Identifiable, Equatable {
	let id: String
	let localUUID: String
	let localVersion: String?
	let remoteVersion: String
	let appName: String
	let bundleIdentifier: String
	let downloadURL: URL
	let sourceURL: URL
	let sourceProvenance: SourceAppProvenance
	var changelog: String? = nil
	/// Fork addition: when a source-less app matches several
	/// variants (same bundle ID and name, different developers),
	/// the choices are listed here and the user picks once. The
	/// choice is remembered for future checks.
	var variants: [AppVariant] = []

	var isAmbiguous: Bool { variants.count > 1 }

	func update(for variant: AppVariant) -> AppUpdate {
		AppUpdate(
			id: id,
			localUUID: localUUID,
			localVersion: localVersion,
			remoteVersion: variant.version,
			appName: appName,
			bundleIdentifier: bundleIdentifier,
			downloadURL: variant.downloadURL,
			sourceURL: sourceURL,
			sourceProvenance: variant.sourceProvenance,
			changelog: variant.changelog,
			variants: []
		)
	}
}

struct AppVariant: Identifiable, Equatable {
	let developer: String
	let subtitle: String?
	let version: String
	let downloadURL: URL
	let changelog: String?
	let sourceProvenance: SourceAppProvenance

	var id: String { "\(developer)|\(subtitle ?? "")|\(version)" }
}

@MainActor
final class UpdateManager: ObservableObject {
	static let shared = UpdateManager()
	
	typealias RepositoryDataHandler = Result<ASRepository, Error>
	
	@Published private(set) var updates: [String: AppUpdate] = [:]
	@Published private(set) var isChecking = false
	@Published private(set) var lastCheckedDate: Date?
	
	private let _dataService = NBFetchService()
	
	private init() {
		// Fork fix: persist the last check time so reopening the
		// app does not refetch every source on every launch.
		if let stored = UserDefaults.standard.object(forKey: "feather.updateNotifications.lastChecked") as? Date {
			lastCheckedDate = stored
		}
	}
	
	func update(for app: AppInfoPresentable) -> AppUpdate? {
		guard let uuid = app.uuid else { return nil }
		return updates[uuid]
	}

	// Fork additions: clear a handled update, and skip a version.
	func clearUpdate(forLocalUUID uuid: String) {
		updates[uuid] = nil
	}

	private let _skippedDefaultsKey = "feather.updateNotifications.skipped"

	func skipUpdate(_ update: AppUpdate) {
		var skipped = Set(UserDefaults.standard.stringArray(forKey: _skippedDefaultsKey) ?? [])
		skipped.insert("\(update.localUUID)|\(update.remoteVersion)")
		UserDefaults.standard.set(Array(skipped), forKey: _skippedDefaultsKey)
		updates[update.localUUID] = nil
	}

	private let _variantDefaultsKey = "feather.updateNotifications.variantDeveloper"

	func rememberVariant(localUUID: String, developer: String) {
		var remembered = UserDefaults.standard.dictionary(forKey: _variantDefaultsKey) as? [String: String] ?? [:]
		remembered[localUUID] = developer
		UserDefaults.standard.set(remembered, forKey: _variantDefaultsKey)
	}

	func rememberedVariantDeveloper(localUUID: String) -> String? {
		let remembered = UserDefaults.standard.dictionary(forKey: _variantDefaultsKey) as? [String: String] ?? [:]
		return remembered[localUUID]
	}

	func isSkipped(localUUID: String, remoteVersion: String) -> Bool {
		let skipped = Set(UserDefaults.standard.stringArray(forKey: _skippedDefaultsKey) ?? [])
		return skipped.contains("\(localUUID)|\(remoteVersion)")
	}
	
	func checkForUpdates(
		sources: [AltSource],
		localApps: [AppInfoPresentable]
	) async {
		guard !isChecking else { return }
		
		isChecking = true
		defer {
			isChecking = false
			lastCheckedDate = Date()
			UserDefaults.standard.set(lastCheckedDate, forKey: "feather.updateNotifications.lastChecked")
		}
		
		let repositories = await _fetchRepositories(from: sources)
		updates = _findUpdates(repositories: repositories, localApps: localApps)
	}
	
	// Fork change: fetch sources in parallel with a hard timeout.
	// Sequential fetching meant one slow or dead source (or a very
	// large repo) left the check spinning forever with no updates.
	private func _fetchRepositories(from sources: [AltSource]) async -> [(AltSource, ASRepository)] {
		await withTaskGroup(of: (AltSource, ASRepository)?.self) { group in
			for source in sources {
				guard let url = source.sourceURL else { continue }
				group.addTask {
					guard let repository = await Self._fetchRepository(from: url) else {
						return nil
					}
					return (source, repository)
				}
			}
			var repositories: [(AltSource, ASRepository)] = []
			for await result in group {
				if let result {
					repositories.append(result)
				}
			}
			return repositories
		}
	}

	private nonisolated static func _fetchRepository(from url: URL) async -> ASRepository? {
		var request = URLRequest(url: url)
		request.timeoutInterval = 30
		do {
			let (data, response) = try await URLSession.shared.data(for: request)
			if let http = response as? HTTPURLResponse, http.statusCode != 200 {
				return nil
			}
			return try JSONDecoder().decode(ASRepository.self, from: data)
		} catch {
			return nil
		}
	}
	
	private func _findUpdates(
		repositories: [(AltSource, ASRepository)],
		localApps: [AppInfoPresentable]
	) -> [String: AppUpdate] {
		var foundUpdates: [String: AppUpdate] = [:]
		let metadataByUUID = Storage.shared.getSourceMetadata().reduce(into: [String: AppSourceMetadata]()) {
			$0[$1.appUUID] = $1
		}
		let metadataCandidates = localApps.compactMap { app -> SourceMetadataCandidate? in
			guard
				let uuid = app.uuid,
				let metadata = metadataByUUID[uuid]
			else {
				return nil
			}
			return SourceMetadataCandidate(appUUID: uuid, app: app, metadata: metadata)
		}
		
		for localApp in localApps {
			guard let localUUID = localApp.uuid else {
				continue
			}
			
			let sourceAppIdentifier: String
			let sourceAppVersion: String?
			let storedSourceURL: URL?
			var isFallbackMatch = false
			let storedAppName: String?
			let storedDownloadURL: URL?
			let storedVersionDate: Date?
			if let directMetadata = metadataByUUID[localUUID] {
				guard
					let metadataSourceAppIdentifier = directMetadata.sourceAppIdentifier,
					let metadataSourceURL = directMetadata.sourceRepositoryURL
				else {
					continue
				}
				
				sourceAppIdentifier = metadataSourceAppIdentifier
				sourceAppVersion = directMetadata.sourceAppVersion
				storedSourceURL = metadataSourceURL
				storedAppName = directMetadata.sourceAppName
				storedDownloadURL = directMetadata.sourceAppDownloadURL
				storedVersionDate = directMetadata.sourceAppVersionDate
			} else if let fallback = _fallbackMetadataCandidate(
				for: localApp,
				localUUID: localUUID,
				candidates: metadataCandidates
			) {
				guard
					let metadataSourceAppIdentifier = fallback.metadata.sourceAppIdentifier,
					let metadataSourceURL = fallback.metadata.sourceRepositoryURL
				else {
					continue
				}
				
				sourceAppIdentifier = metadataSourceAppIdentifier
				sourceAppVersion = fallback.metadata.sourceAppVersion
				storedSourceURL = metadataSourceURL
				storedAppName = fallback.metadata.sourceAppName
				storedDownloadURL = fallback.metadata.sourceAppDownloadURL
				storedVersionDate = fallback.metadata.sourceAppVersionDate
				Storage.shared.copySourceMetadata(
					from: fallback.appUUID,
					to: localUUID,
					kind: localApp.isSigned ? .signed : .imported
				)
			} else if
				let localSourceURL = localApp.source,
				let localIdentifier = localApp.identifier
			{
				sourceAppIdentifier = localIdentifier
				sourceAppVersion = localApp.version
				storedSourceURL = localSourceURL
				storedAppName = localApp.name
				storedDownloadURL = nil
				storedVersionDate = nil
			} else if let localIdentifier = localApp.identifier {
				// Fork change: apps signed before source metadata
				// existed (or from imported IPAs) have nothing stored
				// to match against. Fall back to bundle identifier
				// plus name across all sources, and only flag an
				// update when the remote version is strictly newer.
				sourceAppIdentifier = localIdentifier
				sourceAppVersion = localApp.version
				storedSourceURL = nil
				storedAppName = localApp.name
				storedDownloadURL = nil
				storedVersionDate = nil
				isFallbackMatch = true
			} else {
				continue
			}

			for (source, repository) in repositories {
				guard let sourceURL = source.sourceURL else {
					continue
				}

				if let storedSourceURL,
				   !_matchesStoredRepository(storedSourceURL: storedSourceURL, sourceURL: sourceURL) {
					continue
				}
				
				// Fork change: large repos hold many entries with the
				// same bundle identifier and plain name (for example
				// 180 YouTube variants). Match the exact variant that
				// was installed instead of taking the first entry.
				guard let remoteApp = _bestMatch(
					in: repository,
					identifier: sourceAppIdentifier,
					storedName: storedAppName,
					storedDownloadURL: storedDownloadURL
				) else {
					continue
				}
				
				guard let remoteVersion = remoteApp.currentVersion, !remoteVersion.isEmpty else {
					continue
				}
				
				guard remoteVersion != sourceAppVersion else {
					continue
				}

				// Fork change: when both versions parse as dotted
				// numbers, require the remote one to be newer. This
				// stops a different variant with an older version
				// from being offered as an update, and it is the
				// only guard on the no-metadata fallback path.
				if let sourceAppVersion,
				   let ordering = _compareVersions(remoteVersion, sourceAppVersion),
				   ordering != .orderedDescending {
					continue
				}

				// Fork change: a different variant can carry a
				// different version string without being newer.
				// When both dates are known, require the remote
				// entry to be newer than the installed one.
				if let storedVersionDate,
				   let remoteDate = remoteApp.currentDate?.date,
				   remoteDate <= storedVersionDate {
					continue
				}
				
				if isFallbackMatch, let storedAppName,
				   remoteApp.currentName != storedAppName {
					continue
				}

				guard let downloadURL = remoteApp.currentDownloadUrl else {
					continue
				}
				
				guard let provenance = SourceAppProvenance(
					sourceURL: sourceURL,
					repository: repository,
					app: remoteApp
				) else {
					continue
				}
				
				if isSkipped(localUUID: localUUID, remoteVersion: remoteVersion) {
					continue
				}

				// Fork addition: for source-less apps, collect every
				// same-name variant with a newer version. If several
				// developers offer one and the user has not picked
				// before, the update is ambiguous and must not be
				// installed by version number alone.
				var variants: [AppVariant] = []
				if isFallbackMatch, let storedAppName, let sourceAppVersion {
					var seen: Set<String> = []
					let remembered = rememberedVariantDeveloper(localUUID: localUUID)
					let candidates = repository.apps
						.filter {
							// Fork fix: variants often carry a longer
							// name than the installed app (for example
							// a cracked build named after the tweak).
							// Match names starting with the stored
							// name, not only exact matches.
							$0.id == sourceAppIdentifier
								&& ($0.currentName == storedAppName
									|| $0.currentName.hasPrefix(storedAppName))
								&& (remembered == nil || $0.developer == remembered)
						}
						.sorted {
							($0.currentDate?.date ?? .distantPast) > ($1.currentDate?.date ?? .distantPast)
						}
					for candidate in candidates {
						// Fork fix: list variants even when their
						// version number is not newer. Cracked
						// builds often lag the stock version, and
						// the user still needs to pick theirs.
						guard
							let version = candidate.currentVersion,
							let candidateURL = candidate.currentDownloadUrl,
							let candidateProvenance = SourceAppProvenance(
								sourceURL: sourceURL,
								repository: repository,
								app: candidate
							)
						else { continue }
						let developer = candidate.developer ?? "Unknown"
						let key = "\(developer)|\(candidate.subtitle ?? "")"
						guard !seen.contains(key) else { continue }
						seen.insert(key)
						variants.append(AppVariant(
							developer: developer,
							subtitle: candidate.subtitle,
							version: version,
							downloadURL: candidateURL,
							changelog: candidate.versionDescription ?? candidate.localizedDescription,
							sourceProvenance: candidateProvenance
						))
					}
					if variants.count <= 1 {
						variants = []
					}
				}

				// Fork fix: for source-less apps keep scanning the
				// remaining sources so the variant picker lists
				// every developer offering a newer build, not just
				// the first source that matched.
				if let existing = foundUpdates[localUUID] {
					var merged = existing.variants
					for variant in variants
					where !merged.contains(where: {
						$0.developer == variant.developer && $0.subtitle == variant.subtitle
					}) {
						merged.append(variant)
					}
					if merged.count > 1 {
						var updated = existing
						updated.variants = merged
						foundUpdates[localUUID] = updated
					}
				} else {
					foundUpdates[localUUID] = AppUpdate(
						id: localUUID,
						localUUID: localUUID,
						localVersion: sourceAppVersion ?? localApp.version,
						remoteVersion: remoteVersion,
						appName: remoteApp.currentName,
						bundleIdentifier: sourceAppIdentifier,
						downloadURL: downloadURL,
						sourceURL: sourceURL,
						sourceProvenance: provenance,
						changelog: remoteApp.versionDescription ?? remoteApp.localizedDescription,
						variants: variants
					)
				}
				if !isFallbackMatch {
					break
				}
			}
		}
		
		return foundUpdates
	}
	
	/// Compares dotted numeric versions. Returns nil when either
	/// side does not parse, so non-numeric version schemes are
	/// never blocked by this check.
	private func _compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult? {
		func parts(_ version: String) -> [Int]? {
			let pieces = version.split(separator: ".")
			guard !pieces.isEmpty else { return nil }
			var numbers: [Int] = []
			for piece in pieces {
				guard let number = Int(piece) else { return nil }
				numbers.append(number)
			}
			return numbers
		}
		guard let lhsParts = parts(lhs), let rhsParts = parts(rhs) else {
			return nil
		}
		for index in 0..<max(lhsParts.count, rhsParts.count) {
			let lhsValue = index < lhsParts.count ? lhsParts[index] : 0
			let rhsValue = index < rhsParts.count ? rhsParts[index] : 0
			if lhsValue != rhsValue {
				return lhsValue > rhsValue ? .orderedDescending : .orderedAscending
			}
		}
		return .orderedSame
	}

	/// Picks the repository entry that matches the installed variant.
	/// Candidates share the bundle identifier; scoring uses the stored
	/// app name and the stored download URL, which together identify
	/// one variant among many duplicates. Ties go to the newest entry.
	private func _bestMatch(
		in repository: ASRepository,
		identifier: String,
		storedName: String?,
		storedDownloadURL: URL?
	) -> ASRepository.App? {
		let candidates = repository.apps.filter { $0.id == identifier }
		guard !candidates.isEmpty else { return nil }
		guard candidates.count > 1 else { return candidates.first }

		func score(_ app: ASRepository.App) -> Int {
			var value = 0
			if let storedName, app.currentName == storedName {
				value += 4
			}
			if let storedDownloadURL, let remoteURL = app.currentDownloadUrl {
				if remoteURL == storedDownloadURL {
					value += 8
				}
				if remoteURL.host == storedDownloadURL.host {
					value += 2
				}
				if remoteURL.deletingLastPathComponent() == storedDownloadURL.deletingLastPathComponent() {
					value += 4
				}
			}
			return value
		}

		return candidates.max { lhs, rhs in
			let lhsScore = score(lhs)
			let rhsScore = score(rhs)
			if lhsScore != rhsScore { return lhsScore < rhsScore }
			let lhsDate = lhs.currentDate?.date ?? .distantPast
			let rhsDate = rhs.currentDate?.date ?? .distantPast
			return lhsDate < rhsDate
		}
	}

	private func _matchesStoredRepository(
		storedSourceURL: URL,
		sourceURL: URL
	) -> Bool {
		_normalizedSourceURL(storedSourceURL) == _normalizedSourceURL(sourceURL)
	}
	
	private func _normalizedSourceURL(_ url: URL) -> String {
		var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
		let scheme = components?.scheme?.lowercased()
		let host = components?.host?.lowercased()
		components?.scheme = scheme
		components?.host = host
		components?.fragment = nil
		
		let normalized = components?.url ?? url
		let absoluteString = normalized.absoluteString
		return absoluteString.hasSuffix("/") ? String(absoluteString.dropLast()) : absoluteString
	}
	
	private func _fallbackMetadataCandidate(
		for localApp: AppInfoPresentable,
		localUUID: String,
		candidates: [SourceMetadataCandidate]
	) -> SourceMetadataCandidate? {
		guard
			localApp.isSigned,
			let localIdentifier = localApp.identifier,
			let localVersion = localApp.version
		else {
			return nil
		}
		
		return candidates.first {
			$0.appUUID != localUUID &&
			!$0.app.isSigned &&
			$0.app.identifier == localIdentifier &&
			$0.app.version == localVersion
		}
	}
}

private struct SourceMetadataCandidate {
	let appUUID: String
	let app: AppInfoPresentable
	let metadata: AppSourceMetadata
}
