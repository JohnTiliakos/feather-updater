//
//  UpdatePipelineManager.swift
//  Feather
//
//  Fork addition: one-tap update pipeline. Downloads an update,
//  signs it with the selected certificate and default options,
//  deletes the old library entries, and queues the install prompt.
//  Supports single updates and batch update-all.
//

import CoreData
import Foundation
import SwiftUI
import NimbleExtensions

@MainActor
final class UpdatePipelineManager: ObservableObject {
	static let shared = UpdatePipelineManager()

	/// localUUID -> stage description, for progress display.
	@Published private(set) var activeStages: [String: String] = [:]
	/// Next app waiting for its install prompt.
	@Published var pendingInstall: AnyApp?
	private var _installQueue: [AnyApp] = []
	private var _isProcessingBatch = false

	private init() {}

	var isBusy: Bool { !activeStages.isEmpty }

	// MARK: - Public entry points

	func downloadOnly(_ update: AppUpdate) {
		_ = DownloadManager.shared.startDownload(
			from: update.downloadURL,
			id: "FeatherManualDownload_Update_\(update.localUUID)",
			sourceProvenance: update.sourceProvenance
		)
	}

	func downloadSignInstall(_ update: AppUpdate) {
		Task { await _process(update, install: true) }
	}

	func downloadAll(_ updates: [AppUpdate]) {
		for update in updates {
			downloadOnly(update)
		}
	}

	func updateAll(_ updates: [AppUpdate]) {
		guard !_isProcessingBatch else { return }
		_isProcessingBatch = true
		Task {
			for update in updates {
				await _process(update, install: true)
			}
			_isProcessingBatch = false
		}
	}

	/// Called by LibraryView when an install sheet is dismissed.
	func installSheetDismissed() {
		pendingInstall = nil
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
			guard let self, self.pendingInstall == nil else { return }
			if !self._installQueue.isEmpty {
				self.pendingInstall = self._installQueue.removeFirst()
			}
		}
	}

	// MARK: - Pipeline

	private func _process(_ update: AppUpdate, install: Bool) async {
		guard activeStages[update.localUUID] == nil else { return }
		activeStages[update.localUUID] = "Downloading"
		defer { activeStages[update.localUUID] = nil }

		// 1. Download and import.
		let downloadID = "FeatherManualDownload_Update_\(update.localUUID)"
		let importError: Error? = await withCheckedContinuation { continuation in
			var resumed = false
			let finish: (Error?) -> Void = { error in
				guard !resumed else { return }
				resumed = true
				continuation.resume(returning: error)
			}
			DownloadManager.shared.importCompletions[downloadID] = finish
			let download = DownloadManager.shared.startDownload(
				from: update.downloadURL,
				id: downloadID,
				sourceProvenance: update.sourceProvenance
			)
			// Fork fix: startDownload returns an existing download
			// for the same URL under its original id. Rekey the
			// completion or it never fires.
			if download.id != downloadID {
				DownloadManager.shared.importCompletions.removeValue(forKey: downloadID)
				DownloadManager.shared.importCompletions[download.id] = finish
			}
			// Fork fix: never wait forever on a stuck download.
			DispatchQueue.main.asyncAfter(deadline: .now() + 900) {
				DownloadManager.shared.importCompletions.removeValue(forKey: download.id)
				finish(NSError(domain: "FeatherUpdatePipeline", code: 1, userInfo: [
					NSLocalizedDescriptionKey: "Download timed out"
				]))
			}
		}
		guard importError == nil,
		      let imported = _newestImported(identifier: update.bundleIdentifier)
		else {
			_notifyFailure(update, stage: "download")
			return
		}

		// 2. Sign with the selected certificate and default options.
		activeStages[update.localUUID] = "Signing"
		var options = OptionsManager.shared.options
		options.post_installAppAfterSigned = false
		options.post_deleteAppAfterSigned = false
		let signError: Error? = await withCheckedContinuation { continuation in
			FR.signPackageFile(
				imported,
				using: options,
				icon: nil,
				certificate: _selectedCertificate()
			) { error in
				continuation.resume(returning: error)
			}
		}
		guard signError == nil,
		      let signed = _newestSigned(identifier: update.bundleIdentifier)
		else {
			_notifyFailure(update, stage: "signing")
			return
		}

		// 3. Delete the old entries so the library stays clean:
		// the imported download and the previous app entry.
		activeStages[update.localUUID] = "Cleaning up"
		if imported.uuid != signed.uuid {
			Storage.shared.deleteApp(for: imported)
		}
		if let old = _app(withUUID: update.localUUID), old.uuid != signed.uuid {
			Storage.shared.deleteApp(for: old)
		}
		// The update is handled; clear it from the update list.
		UpdateManager.shared.clearUpdate(forLocalUUID: update.localUUID)

		// 4. Queue the install prompt.
		if install {
			_queueInstall(AnyApp(base: signed))
		}
	}

	private func _queueInstall(_ app: AnyApp) {
		if pendingInstall == nil {
			pendingInstall = app
		} else {
			_installQueue.append(app)
		}
	}

	private func _notifyFailure(_ update: AppUpdate, stage: String) {
		UIAlertController.showAlertWithOk(
			title: "Update Failed",
			message: "\(update.appName) failed during \(stage). The downloaded entry, if any, is still in your library."
		)
	}

	// MARK: - Lookups

	private func _selectedCertificate() -> CertificatePair? {
		let request = CertificatePair.fetchRequest()
		request.sortDescriptors = [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)]
		let certificates = (try? Storage.shared.context.fetch(request)) ?? []
		let index = UserDefaults.standard.integer(forKey: "feather.selectedCert")
		guard certificates.indices.contains(index) else {
			return certificates.first
		}
		return certificates[index]
	}

	private func _newestImported(identifier: String) -> Imported? {
		let request = Imported.fetchRequest()
		request.sortDescriptors = [NSSortDescriptor(keyPath: \Imported.date, ascending: false)]
		let apps = (try? Storage.shared.context.fetch(request)) ?? []
		return apps.first { $0.identifier == identifier }
	}

	private func _newestSigned(identifier: String) -> Signed? {
		let request = Signed.fetchRequest()
		request.sortDescriptors = [NSSortDescriptor(keyPath: \Signed.date, ascending: false)]
		let apps = (try? Storage.shared.context.fetch(request)) ?? []
		return apps.first { $0.identifier == identifier }
	}

	private func _app(withUUID uuid: String) -> AppInfoPresentable? {
		if let signed = (try? Storage.shared.context.fetch(Signed.fetchRequest()))?
			.first(where: { $0.uuid == uuid }) {
			return signed
		}
		return (try? Storage.shared.context.fetch(Imported.fetchRequest()))?
			.first(where: { $0.uuid == uuid })
	}
}
