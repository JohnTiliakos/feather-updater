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
					if let changelog = update.changelog, !changelog.isEmpty {
						ScrollView {
							Text(changelog)
								.font(.caption)
								.foregroundStyle(.secondary)
								.frame(maxWidth: .infinity, alignment: .leading)
						}
						.frame(maxHeight: 120)
					}
					if update.isAmbiguous {
						ForEach(update.variants) { variant in
							Button {
								UpdateManager.shared.rememberVariant(
									localUUID: update.localUUID,
									developer: variant.developer
								)
								UpdatePipelineManager.shared.downloadSignInstall(update.update(for: variant))
								_dismiss()
							} label: {
								HStack {
									VStack(alignment: .leading) {
										Text(variant.developer)
										if let subtitle = variant.subtitle, !subtitle.isEmpty {
											Text(subtitle)
												.font(.caption)
												.foregroundStyle(.secondary)
										}
									}
									Spacer()
									Text(variant.version)
										.foregroundStyle(.secondary)
								}
								.frame(maxWidth: .infinity)
							}
							.buttonStyle(.bordered)
							.controlSize(.large)
						}
						Text("Several builds exist. Pick yours once and Feather remembers it.")
							.font(.caption)
							.foregroundStyle(.secondary)
					} else {
						Button {
							UpdatePipelineManager.shared.downloadSignInstall(update)
							_dismiss()
						} label: {
							Label("Download, Sign and Install", systemImage: "arrow.down.app")
								.frame(maxWidth: .infinity)
						}
						.buttonStyle(.borderedProminent)
						.controlSize(.large)
					}
					Button {
						UpdatePipelineManager.shared.downloadOnly(update)
						_dismiss()
					} label: {
						Label("Download Only", systemImage: "arrow.down.circle")
							.frame(maxWidth: .infinity)
					}
					.buttonStyle(.bordered)
					.controlSize(.large)
					Button("Skip This Version") {
						UpdateManager.shared.skipUpdate(update)
						_dismiss()
					}
					.font(.subheadline)
					Text("Download, sign and install replaces the old entry automatically. You only confirm the system install prompt.")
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

/// Fork addition: read the changelog for a specific app update
/// before deciding to install it.
struct ChangelogSheet: View {
	@Environment(\.dismiss) private var _dismiss
	@State private var _isVariantPickerPresented = false
	let update: AppUpdate

	var body: some View {
		NavigationView {
			ScrollView {
				VStack(alignment: .leading, spacing: 12) {
					Text("\(update.appName) \(update.remoteVersion)")
						.font(.headline)
					if let localVersion = update.localVersion {
						Text("You have \(localVersion)")
							.font(.subheadline)
							.foregroundStyle(.secondary)
					}
					Divider()
					if let changelog = update.changelog, !changelog.isEmpty {
						Text(changelog)
							.font(.body)
							.textSelection(.enabled)
					} else {
						Text("The source did not provide a changelog for this version.")
							.foregroundStyle(.secondary)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding()
			}
			.navigationTitle("What's New")
			.navigationBarTitleDisplayMode(.inline)
			.sheet(isPresented: $_isVariantPickerPresented) {
				VariantPickerSheet(update: update)
			}
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Close") { _dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(update.isAmbiguous ? "Choose Variant" : "Install Update") {
						if update.isAmbiguous {
							_isVariantPickerPresented = true
						} else {
							UpdatePipelineManager.shared.downloadSignInstall(update)
							_dismiss()
						}
					}
				}
			}
		}
	}
}

/// Fork addition: pick which variant of an app to update to when
/// several same-name builds exist. The choice is remembered.
struct VariantPickerSheet: View {
	@Environment(\.dismiss) private var _dismiss
	let update: AppUpdate

	var body: some View {
		NavigationView {
			List {
				Section {
					Text("Several builds of \(update.appName) exist in your sources. Pick the one you actually use. Feather remembers your choice for future updates.")
						.font(.subheadline)
						.foregroundStyle(.secondary)
				}
				Section("Variants") {
					ForEach(update.variants) { variant in
						Button {
							UpdateManager.shared.rememberVariant(
								localUUID: update.localUUID,
								developer: variant.developer
							)
							UpdatePipelineManager.shared.downloadSignInstall(update.update(for: variant))
							_dismiss()
						} label: {
							VStack(alignment: .leading, spacing: 4) {
								HStack {
									Text(variant.developer)
										.font(.headline)
										.foregroundStyle(.primary)
									Spacer()
									Text(variant.version)
										.font(.subheadline)
										.foregroundStyle(.secondary)
								}
								if let subtitle = variant.subtitle, !subtitle.isEmpty {
									Text(subtitle)
										.font(.caption)
										.foregroundStyle(.secondary)
								}
								if let changelog = variant.changelog, !changelog.isEmpty {
									Text(changelog)
										.font(.caption)
										.foregroundStyle(.secondary)
										.lineLimit(3)
								}
							}
							.padding(.vertical, 4)
						}
					}
				}
			}
			.navigationTitle("Choose Variant")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { _dismiss() }
				}
			}
		}
	}
}
