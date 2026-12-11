//
//  UpdateNotificationManager.swift
//  Feather
//
//  Fork addition: background update checks with local notifications.
//  Runs the existing UpdateManager on a BGAppRefreshTask schedule and
//  notifies once per newly found update. Tapping a notification sets
//  pendingUpdateUUID, which FeatherApp presents as an update sheet
//  for that specific app and version.
//

import BackgroundTasks
import CoreData
import Foundation
import UserNotifications

@MainActor
final class UpdateNotificationManager: NSObject, ObservableObject {
	static let shared = UpdateNotificationManager()

	static let backgroundTaskIdentifier = "\(Bundle.main.bundleIdentifier ?? "thewonderofyou.Feather").updateCheck"

	/// Set when the user taps an update notification. FeatherApp
	/// observes this and presents the update sheet for the app.
	@Published var pendingUpdateUUID: String?

	private let _notifiedDefaultsKey = "feather.updateNotifications.notified"
	private let _checkInterval: TimeInterval = 6 * 60 * 60

	private override init() {
		super.init()
	}

	// MARK: - Setup

	func registerBackgroundTask() {
		UNUserNotificationCenter.current().delegate = self
		BGTaskScheduler.shared.register(
			forTaskWithIdentifier: Self.backgroundTaskIdentifier,
			using: nil
		) { task in
			guard let refreshTask = task as? BGAppRefreshTask else {
				task.setTaskCompleted(success: false)
				return
			}
			Task { @MainActor in
				UpdateNotificationManager.shared.scheduleBackgroundCheck()
				let work = Task { @MainActor in
					await UpdateNotificationManager.shared.performCheck(notify: true)
					refreshTask.setTaskCompleted(success: true)
				}
				refreshTask.expirationHandler = {
					work.cancel()
					refreshTask.setTaskCompleted(success: false)
				}
			}
		}
		scheduleBackgroundCheck()
	}

	func scheduleBackgroundCheck() {
		let request = BGAppRefreshTaskRequest(identifier: Self.backgroundTaskIdentifier)
		request.earliestBeginDate = Date(timeIntervalSinceNow: _checkInterval)
		try? BGTaskScheduler.shared.submit(request)
	}

	func requestNotificationPermission() {
		UNUserNotificationCenter.current().requestAuthorization(
			options: [.alert, .badge, .sound]
		) { _, _ in }
	}

	/// Check on launch when the last check is stale, so opening the
	/// app also surfaces updates without tapping the Library button.
	func checkOnLaunchIfStale() {
		if let last = UpdateManager.shared.lastCheckedDate,
		   Date().timeIntervalSince(last) < _checkInterval {
			return
		}
		Task { await performCheck(notify: true) }
	}

	// MARK: - Checking

	func performCheck(notify: Bool) async {
		let context = Storage.shared.context
		let sources = Storage.shared.getSources()
		guard !sources.isEmpty else { return }

		let signed = (try? context.fetch(Signed.fetchRequest())) ?? []
		let imported = (try? context.fetch(Imported.fetchRequest())) ?? []
		let localApps = signed.map { $0 as AppInfoPresentable }
			+ imported.map { $0 as AppInfoPresentable }
		guard !localApps.isEmpty else { return }

		await UpdateManager.shared.checkForUpdates(
			sources: sources,
			localApps: localApps
		)

		guard notify else { return }
		_notifyForNewUpdates(Array(UpdateManager.shared.updates.values))
		_notifyForExpiringCertificates()
	}

	private func _notifyForNewUpdates(_ updates: [AppUpdate]) {
		var notified = Set(
			UserDefaults.standard.stringArray(forKey: _notifiedDefaultsKey) ?? []
		)
		// Forget entries that are no longer updates, so a future
		// version of the same app notifies again.
		let currentKeys = Set(updates.map { "\($0.localUUID)|\($0.remoteVersion)" })
		notified.formIntersection(currentKeys)

		for update in updates {
			let key = "\(update.localUUID)|\(update.remoteVersion)"
			guard !notified.contains(key) else { continue }
			notified.insert(key)
			_sendNotification(for: update)
		}

		UserDefaults.standard.set(Array(notified), forKey: _notifiedDefaultsKey)
	}

	/// Fork addition: warn before the signing certificate expires,
	/// at 30 days and again at 7 days, once each.
	private func _notifyForExpiringCertificates() {
		let request = CertificatePair.fetchRequest()
		let certificates = (try? Storage.shared.context.fetch(request)) ?? []
		var notified = Set(
			UserDefaults.standard.stringArray(forKey: "feather.certExpiry.notified") ?? []
		)
		for certificate in certificates {
			guard let expiration = certificate.expiration else { continue }
			let days = Calendar.current.dateComponents([.day], from: Date(), to: expiration).day ?? 999
			for threshold in [30, 7] where days <= threshold && days >= 0 {
				let key = "\(certificate.uuid)|\(threshold)"
				guard !notified.contains(key) else { continue }
				notified.insert(key)
				let content = UNMutableNotificationContent()
				content.title = "Certificate Expiring"
				content.body = "Your signing certificate expires in \(days) day\(days == 1 ? "" : "s"). Renew it before your apps stop opening."
				content.sound = .default
				let request = UNNotificationRequest(
					identifier: "feather-cert-expiry-\(key)",
					content: content,
					trigger: nil
				)
				UNUserNotificationCenter.current().add(request)
			}
		}
		UserDefaults.standard.set(Array(notified), forKey: "feather.certExpiry.notified")
	}

	private func _sendNotification(for update: AppUpdate) {
		let content = UNMutableNotificationContent()
		content.title = "Update Available"
		if let localVersion = update.localVersion {
			content.body = "\(update.appName) \(localVersion) → \(update.remoteVersion)"
		} else {
			content.body = "\(update.appName) \(update.remoteVersion)"
		}
		content.sound = .default
		content.userInfo = ["localUUID": update.localUUID]

		let request = UNNotificationRequest(
			identifier: "feather-update-\(update.localUUID)-\(update.remoteVersion)",
			content: content,
			trigger: nil
		)
		UNUserNotificationCenter.current().add(request)
	}
}

// MARK: - Notification responses

extension UpdateNotificationManager: UNUserNotificationCenterDelegate {
	nonisolated func userNotificationCenter(
		_ center: UNUserNotificationCenter,
		didReceive response: UNNotificationResponse,
		withCompletionHandler completionHandler: @escaping () -> Void
	) {
		let localUUID = response.notification.request.content.userInfo["localUUID"] as? String
		Task { @MainActor in
			if let localUUID {
				UpdateNotificationManager.shared.pendingUpdateUUID = localUUID
			}
			completionHandler()
		}
	}

	nonisolated func userNotificationCenter(
		_ center: UNUserNotificationCenter,
		willPresent notification: UNNotification,
		withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
	) {
		completionHandler([.banner, .sound])
	}
}
