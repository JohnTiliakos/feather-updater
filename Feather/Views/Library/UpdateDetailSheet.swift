//
//  UpdateDetailSheet.swift
//  Feather
//
//  Fork addition: presented when an update notification is tapped.
//  Shows the specific app and new version, with a download button
//  that uses the same path as the Library update button.
//

import SwiftUI

struct UpdateDetailSheet: View {
	let localUUID: String

	@Environment(\.dismiss) private var _dismiss
	@ObservedObject private var _updateManager = UpdateManager.shared
	@State private var _hasChecked = false

	private var _update: AppUpdate? {
		_updateManager.updates[localUUID]
	}

	var body: some View {
		NavigationStack {
			VStack(spacing: 16) {
				if let update = _update {
					Image(systemName: "arrow.down.circle.fill")
						.font(.system(size: 52))
						.foregroundStyle(.tint)
					Text(update.appName)
						.font(.title2.bold())
						.multilineTextAlignment(.center)
					if let localVersion = update.localVersion {
						Text(verbatim: "\(localVersion) → \(update.remoteVersion)")
							.font(.headline)
							.foregroundStyle(.secondary)
					} else {
						Text(verbatim: update.remoteVersion)
							.font(.headline)
							.foregroundStyle(.secondary)
					}
					Button {
						_ = DownloadManager.shared.startDownload(
							from: update.downloadURL,
							id: "FeatherManualDownload_Update_\(update.localUUID)",
							sourceProvenance: update.sourceProvenance
						)
						_dismiss()
					} label: {
						Label("Download Update", systemImage: "arrow.down.circle")
							.frame(maxWidth: .infinity)
					}
					.buttonStyle(.borderedProminent)
					.controlSize(.large)
					Text("The download appears in your library. Sign and install it from there as usual.")
						.font(.caption)
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.center)
				} else if !_hasChecked || _updateManager.isChecking {
					ProgressView()
					Text("Checking for the update…")
						.foregroundStyle(.secondary)
				} else {
					Image(systemName: "checkmark.circle.fill")
						.font(.system(size: 52))
						.foregroundStyle(.green)
					Text("No update found")
						.font(.title2.bold())
					Text("This app is already on the newest version in its source, or the source could not be reached.")
						.font(.subheadline)
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.center)
				}
			}
			.padding(24)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.navigationTitle("Update Available")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button("Done") { _dismiss() }
				}
			}
			.task {
				if _update == nil {
					await UpdateNotificationManager.shared.performCheck(notify: false)
				}
				_hasChecked = true
			}
		}
		.presentationDetents([.medium])
	}
}
