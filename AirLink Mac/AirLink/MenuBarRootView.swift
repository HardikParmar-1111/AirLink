//
//  MenuBarRootView.swift
//  AirLink
//

import SwiftUI
import UniformTypeIdentifiers

struct MenuBarRootView: View {
	@EnvironmentObject private var model: AirLinkModel
	@AppStorage("AirLinkHasCompletedWelcome") private var hasCompletedWelcome = false
	@State private var hasAccount = AirLinkAccountManager.shared.hasAccount
	@State private var isUnlocked = false
	@State private var authMode: String? = nil // "create" or "signin"
	@State private var welcomeDisplayName = Host.current().localizedName ?? "My Mac"
	@State private var welcomeUsername = ""
	@State private var welcomePassword = ""
	@State private var welcomeError: String? = nil
	@State private var showAccountPanel = false
	@State private var accountFingerprint = AirLinkAccountManager.shared.accountFingerprint
	@State private var accountDisplayName = AirLinkAccountManager.shared.accountName
	@State private var showSecurityLog = false
	@State private var accountUsername = AirLinkAccountManager.shared.accountUsername
	@State private var accountStatus: String? = nil
	@State private var isOpen60s = AirLinkWebSocketServer.shared.isOpenForDiscovery
	@State private var trustedDevices = AirLinkPairingManager.shared.trustedDevices()

	var body: some View {
		if !hasCompletedWelcome || !hasAccount {
			welcomeView
		} else if !isUnlocked && model.connectedDeviceName == nil {
			biometricLockView
		} else {
			mainMenuBarView
		}
	}

	private var biometricLockView: some View {
		VStack(spacing: 16) {
			Image(systemName: "lock.shield.fill")
				.font(.system(size: 42, weight: .semibold))
				.foregroundStyle(.tint)

			VStack(spacing: 4) {
				Text("AirLink Locked")
					.font(.title3.bold())
				Text("\(accountDisplayName) (\(accountUsername))")
					.font(.caption)
					.foregroundStyle(.secondary)
			}

			Button {
				AirLinkAccountManager.shared.authenticateWithBiometrics(reason: "Unlock AirLink") { ok in
					if ok {
						withAnimation(.easeInOut(duration: 0.2)) {
							isUnlocked = true
						}
					}
				}
			} label: {
				Label("Unlock with Touch ID", systemImage: "touchid")
					.font(.subheadline.weight(.semibold))
					.frame(maxWidth: .infinity)
			}
			.buttonStyle(.borderedProminent)
			.controlSize(.large)

			Button("Quit AirLink") {
				NSApplication.shared.terminate(nil)
			}
			.buttonStyle(.plain)
			.font(.caption)
			.foregroundStyle(.secondary)
		}
		.padding(20)
		.frame(width: 320)
	}

	private var welcomeView: some View {
		VStack(spacing: 14) {
			Image(systemName: authMode == nil ? "lock.shield.fill" : (authMode == "create" ? "person.crop.circle.badge.plus" : "person.crop.circle.badge.checkmark"))
				.font(.system(size: 42, weight: .semibold))
				.foregroundStyle(.tint)

			VStack(spacing: 4) {
				Text(authMode == nil ? "Welcome to AirLink" : (authMode == "create" ? "Create AirLink Account" : "Sign In to AirLink"))
					.font(.title3.bold())
				Text("Seamless, private continuity between Mac & Android.")
					.font(.caption)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
			}

			if authMode == nil {
				VStack(alignment: .leading, spacing: 10) {
					welcomeRow(
						icon: "lock.shield.fill",
						color: .blue,
						title: "Private AirLink Account",
						subtitle: "Same Username & Password on Mac & Android — zero third-party servers."
					)
					welcomeRow(
						icon: "touchid",
						color: .pink,
						title: "Biometric Protection",
						subtitle: "Touch ID / Password required on open and pairing."
					)
					welcomeRow(
						icon: "sparkles",
						color: .purple,
						title: "Instant Continuity",
						subtitle: "OTP auto-copy, Portal Drop, Image Clipboard & Now Playing."
					)
				}
				.padding(.vertical, 4)

				VStack(spacing: 8) {
					Button {
						withAnimation(.easeInOut(duration: 0.2)) { authMode = "create" }
					} label: {
						Label("Create Account", systemImage: "person.badge.plus")
							.font(.subheadline.weight(.semibold))
							.frame(maxWidth: .infinity)
					}
					.buttonStyle(.borderedProminent)
					.controlSize(.large)

					Button {
						withAnimation(.easeInOut(duration: 0.2)) { authMode = "signin" }
					} label: {
						Label("Sign In", systemImage: "person.crop.circle")
							.font(.subheadline.weight(.semibold))
							.frame(maxWidth: .infinity)
					}
					.buttonStyle(.bordered)
					.controlSize(.large)
				}
			} else {
				VStack(spacing: 8) {
					TextField("Display Name (e.g. Hardik's Mac)", text: $welcomeDisplayName)
						.textFieldStyle(.roundedBorder)
						.font(.caption)
					TextField("Username or Email (must match Android)", text: $welcomeUsername)
						.textFieldStyle(.roundedBorder)
						.font(.caption)
					SecureField("Password", text: $welcomePassword)
						.textFieldStyle(.roundedBorder)
						.font(.caption)
				}

				if let welcomeError {
					Text(welcomeError)
						.font(.caption2)
						.foregroundColor(.red)
				}

				Button {
					AirLinkAccountManager.shared.signInOrCreateAccount(
						displayName: welcomeDisplayName,
						username: welcomeUsername,
						password: welcomePassword
					) { ok in
						if ok {
							accountFingerprint = AirLinkAccountManager.shared.accountFingerprint
							accountDisplayName = AirLinkAccountManager.shared.accountName
							accountUsername = AirLinkAccountManager.shared.accountUsername
							welcomePassword = ""
							welcomeError = nil
							hasAccount = true
							isUnlocked = true
							withAnimation(.easeInOut(duration: 0.25)) {
								hasCompletedWelcome = true
							}
						} else {
							welcomeError = "Enter username, password & approve Touch ID"
						}
					}
				} label: {
					Label(authMode == "create" ? "Create with Touch ID" : "Sign In with Touch ID", systemImage: "touchid")
						.font(.subheadline.weight(.semibold))
						.frame(maxWidth: .infinity)
				}
				.buttonStyle(.borderedProminent)
				.controlSize(.large)

				Button("Back") {
					welcomeError = nil
					withAnimation(.easeInOut(duration: 0.2)) { authMode = nil }
				}
				.buttonStyle(.plain)
				.font(.caption)
				.foregroundStyle(.secondary)
			}
		}
		.padding(18)
		.frame(width: 320)
	}

	private func welcomeRow(icon: String, color: Color, title: String, subtitle: String) -> some View {
		HStack(alignment: .top, spacing: 10) {
			Image(systemName: icon)
				.font(.system(size: 16, weight: .semibold))
				.foregroundColor(color)
				.frame(width: 24, height: 24)
			VStack(alignment: .leading, spacing: 1) {
				Text(title)
					.font(.caption.weight(.semibold))
				Text(subtitle)
					.font(.caption2)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
	}

	private var mainMenuBarView: some View {
		VStack(alignment: .leading, spacing: 14) {
			HStack {
				VStack(alignment: .leading, spacing: 2) {
					Text("AirLink")
						.font(.headline)
					Text(Host.current().localizedName ?? "Mac")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				Spacer()
				if let deviceName = model.connectedDeviceName {
					HStack(spacing: 6) {
						Circle()
							.fill(Color.green)
							.frame(width: 7, height: 7)
						Text("Connected: \(deviceName)")
							.font(.caption.weight(.medium))
							.foregroundColor(.green)
						if let battery = model.batteryLevel {
							HStack(spacing: 2) {
								Image(systemName: model.batteryIconName)
									.font(.system(size: 10, weight: .semibold))
									.foregroundColor(model.batteryColor)
								Text("\(battery)%")
									.font(.system(size: 9, weight: .bold, design: .rounded))
									.foregroundColor(.secondary)
							}
						}
					}
					.padding(.horizontal, 8)
					.padding(.vertical, 4)
					.background(Color.green.opacity(0.12), in: Capsule())
				} else {
					HStack(spacing: 5) {
						Circle()
							.fill(Color.orange)
							.frame(width: 7, height: 7)
						Text("Waiting for connection...")
							.font(.caption)
							.foregroundColor(.secondary)
					}
					.padding(.horizontal, 8)
					.padding(.vertical, 4)
					.background(Color.secondary.opacity(0.1), in: Capsule())
				}
			}

			Toggle("Discoverable", isOn: $model.isDiscoverable)
				.toggleStyle(.switch)

			// Compact AirLink Account Row (Zero-Knowledge E2EE)
			VStack(alignment: .leading, spacing: 8) {
				Button {
					withAnimation(.easeInOut(duration: 0.18)) {
						showAccountPanel.toggle()
					}
				} label: {
					HStack(spacing: 8) {
						Image(systemName: "lock.shield.fill")
							.font(.system(size: 13, weight: .semibold))
							.foregroundColor(.accentColor)
						Text("AirLink Account")
							.font(.caption.weight(.semibold))
							.foregroundColor(.primary)
						Text(accountFingerprint)
							.font(.system(size: 10, weight: .medium, design: .monospaced))
							.foregroundColor(.secondary)
						Spacer()
						Image(systemName: showAccountPanel ? "chevron.up" : "chevron.down")
							.font(.caption2)
							.foregroundColor(.secondary)
					}
					.padding(.horizontal, 10)
					.padding(.vertical, 7)
					.background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
				}
				.buttonStyle(.plain)

				if showAccountPanel {
					VStack(alignment: .leading, spacing: 8) {
						HStack(spacing: 6) {
							Image(systemName: "person.crop.circle.badge.checkmark")
								.foregroundColor(.green)
							Text("\(accountDisplayName) (\(accountUsername))")
								.font(.caption2.weight(.semibold))
						}

						Button {
							if AirLinkWebSocketServer.shared.isOpenForDiscovery {
								AirLinkWebSocketServer.shared.closeDiscoveryWindow()
								isOpen60s = false
							} else {
								isOpen60s = true
								AirLinkWebSocketServer.shared.openDiscoveryWindowFor60s {
									isOpen60s = false
								}
							}
						} label: {
							HStack {
								Image(systemName: isOpen60s ? "antenna.radiowaves.left.and.right" : "person.badge.plus")
								Text(isOpen60s ? "Visible to Guests (60s) — Tap to Stop" : "Share Mac for 60s (Guest / New Device)")
									.font(.caption2.weight(.semibold))
							}
							.frame(maxWidth: .infinity)
						}
						.buttonStyle(.borderedProminent)
						.tint(isOpen60s ? .orange : .accentColor)
						.controlSize(.small)

						Button("Sign Out / Switch Account") {
							AirLinkAccountManager.shared.signOut()
							hasAccount = false
							isUnlocked = false
							authMode = nil
						}
						.buttonStyle(.bordered)
						.controlSize(.small)

						if !trustedDevices.isEmpty {
							Divider()
							Text("Trusted Devices")
								.font(.caption2.weight(.semibold))
								.foregroundStyle(.secondary)
							ForEach(trustedDevices, id: \.id) { dev in
								HStack {
									Text(dev.name)
										.font(.caption2)
										.lineLimit(1)
									Spacer()
									Button("Revoke") {
										AirLinkPairingManager.shared.removeTrustedDevice(id: dev.id)
										trustedDevices = AirLinkPairingManager.shared.trustedDevices()
									}
									.font(.caption2)
									.buttonStyle(.borderless)
									.foregroundColor(.red)
								}
							}
						}

						if let accountStatus {
							Text(accountStatus)
								.font(.caption2)
								.foregroundColor(.secondary)
						}
					}
					.padding(10)
					.background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
					.onAppear {
						trustedDevices = AirLinkPairingManager.shared.trustedDevices()
						isOpen60s = AirLinkWebSocketServer.shared.isOpenForDiscovery
					}
				}
			}

			if let status = model.activeTransferStatus {
				HStack(spacing: 8) {
					Image(systemName: "arrow.triangle.2.circlepath")
						.font(.subheadline)
						.foregroundStyle(.tint)
					Text(status)
						.font(.caption.weight(.medium))
				}
				.padding(8)
				.frame(maxWidth: .infinity, alignment: .leading)
				.background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
			}

			// MARK: - Phone Controls (Only visible when connected)
			let isConnected = (model.connectedDeviceName != nil && !(model.connectedDeviceName?.isEmpty ?? true))
			if isConnected {
				VStack(spacing: 8) {
					// Mirror Phone Button
					Button {
						PhoneMirroringWindowController.shared.showMirroringWindow()
					} label: {
						HStack(spacing: 10) {
							ZStack {
								Circle()
									.fill(Color.accentColor.opacity(0.15))
									.frame(width: 28, height: 28)
								Image(systemName: "iphone.gen3")
									.font(.system(size: 13, weight: .semibold))
									.foregroundColor(.accentColor)
							}
							VStack(alignment: .leading, spacing: 1) {
								Text("Mirror Phone")
									.font(.subheadline.weight(.semibold))
									.foregroundColor(.primary)
								Text("Live view & remote touch control")
									.font(.caption2)
									.foregroundColor(.secondary)
							}
							Spacer()
							Image(systemName: "arrow.up.right.square")
								.font(.footnote)
								.foregroundColor(.secondary)
						}
						.padding(.horizontal, 10)
						.padding(.vertical, 8)
						.background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
					}
					.buttonStyle(.plain)

					// Continuity Camera Button
					Button {
						ContinuityCameraWindowController.shared.showCameraWindow()
					} label: {
						HStack(spacing: 10) {
							ZStack {
								Circle()
									.fill(Color.purple.opacity(0.15))
									.frame(width: 28, height: 28)
								Image(systemName: "video.fill")
									.font(.system(size: 12, weight: .semibold))
									.foregroundColor(.purple)
							}
							VStack(alignment: .leading, spacing: 1) {
								Text("Continuity Camera")
									.font(.subheadline.weight(.semibold))
									.foregroundColor(.primary)
								Text("Use phone camera wirelessly")
									.font(.caption2)
									.foregroundColor(.secondary)
							}
							Spacer()
							Image(systemName: "arrow.up.right.square")
								.font(.footnote)
								.foregroundColor(.secondary)
						}
						.padding(.horizontal, 10)
						.padding(.vertical, 8)
						.background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
					}
					.buttonStyle(.plain)

					// Universal Control (Edge Cursor) Button
					Button {
						UniversalControlManager.shared.activateRemoteNow()
					} label: {
						HStack(spacing: 10) {
							ZStack {
								Circle()
									.fill((model.isUniversalControlTrusted ? Color.blue : Color.red).opacity(0.15))
									.frame(width: 28, height: 28)
								Image(systemName: "cursorarrow.motionlines")
									.font(.system(size: 12, weight: .semibold))
									.foregroundColor(model.isUniversalControlTrusted ? .blue : .red)
							}
							VStack(alignment: .leading, spacing: 1) {
								Text("Universal Control")
									.font(.subheadline.weight(.semibold))
									.foregroundColor(.primary)
								Text(model.isUniversalControlTrusted ? "Ready • Move cursor to Left/Right edge (or tap)" : "Tap to grant Mac Accessibility permission")
									.font(.caption2)
									.foregroundColor(model.isUniversalControlTrusted ? .secondary : .red)
							}
							Spacer()
							Image(systemName: model.isUniversalControlTrusted ? "arrow.right.circle" : "gearshape")
								.font(.footnote)
								.foregroundColor(.secondary)
						}
						.padding(.horizontal, 10)
						.padding(.vertical, 8)
						.background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
					}
					.buttonStyle(.plain)

					// Save Folder Row
					HStack(spacing: 10) {
						Button {
							model.openSaveFolder()
						} label: {
							HStack(spacing: 10) {
								ZStack {
									Circle()
										.fill(Color.green.opacity(0.15))
										.frame(width: 28, height: 28)
									Image(systemName: "folder.fill")
										.font(.system(size: 12, weight: .semibold))
										.foregroundColor(.green)
								}
								VStack(alignment: .leading, spacing: 1) {
									Text("Save Folder")
										.font(.subheadline.weight(.semibold))
										.foregroundColor(.primary)
									Text(URL(fileURLWithPath: model.saveFolderPath).lastPathComponent)
										.font(.caption2)
										.foregroundColor(.secondary)
								}
							}
						}
						.buttonStyle(.plain)
						Spacer()
						Button("Change") {
							model.chooseSaveFolder()
						}
						.font(.caption.weight(.semibold))
						.buttonStyle(.bordered)
						.controlSize(.small)
					}
					.padding(.horizontal, 10)
					.padding(.vertical, 8)
					.background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

					// Two-Way Link Handoff Button
					Button {
						model.beamLinkToPhone()
					} label: {
						HStack(spacing: 10) {
							ZStack {
								Circle()
									.fill(Color.blue.opacity(0.15))
									.frame(width: 28, height: 28)
								Image(systemName: "link.badge.plus")
									.font(.system(size: 13, weight: .semibold))
									.foregroundColor(.blue)
							}
							VStack(alignment: .leading, spacing: 1) {
								Text("Beam Link to Phone")
									.font(.subheadline.weight(.semibold))
									.foregroundColor(.primary)
								Text("Send active browser tab or copied URL")
									.font(.caption2)
									.foregroundColor(.secondary)
							}
							Spacer()
							Image(systemName: "arrow.up.right.square")
								.font(.footnote)
								.foregroundColor(.secondary)
						}
						.padding(.horizontal, 10)
						.padding(.vertical, 8)
						.background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
					}
					.buttonStyle(.plain)

					// Find My Phone Button
					Button {
						model.ringPhone()
					} label: {
						HStack(spacing: 10) {
							ZStack {
								Circle()
									.fill(Color.orange.opacity(0.15))
									.frame(width: 28, height: 28)
								Image(systemName: "bell.badge.fill")
									.font(.system(size: 13, weight: .semibold))
									.foregroundColor(.orange)
							}
							VStack(alignment: .leading, spacing: 1) {
								Text("Find My Phone")
									.font(.subheadline.weight(.semibold))
									.foregroundColor(.primary)
								Text("Ring phone at full volume")
									.font(.caption2)
									.foregroundColor(.secondary)
							}
							Spacer()
							Image(systemName: "speaker.wave.3.fill")
								.font(.footnote)
								.foregroundColor(.secondary)
						}
						.padding(.horizontal, 10)
						.padding(.vertical, 8)
						.background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
					}
					.buttonStyle(.plain)
				}
			}

			InstantDropZone()

			VStack(alignment: .leading, spacing: 8) {
				Text("Recent Transfers")
					.font(.subheadline.weight(.semibold))
				ForEach(model.recentTransfers) { item in
					VStack(alignment: .leading, spacing: 2) {
						Text(item.title)
							.font(.callout)
						Text(item.subtitle)
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(8)
					.background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
				}
			}

			Divider()

			HStack {
				Button {
					showSecurityLog.toggle()
				} label: {
					Label("Security Log", systemImage: "lock.shield")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				.buttonStyle(.plain)
				.popover(isPresented: $showSecurityLog, arrowEdge: .bottom) {
					VStack(alignment: .leading, spacing: 10) {
						HStack {
							Label("Session & Security Log", systemImage: "lock.shield.fill")
								.font(.subheadline.weight(.semibold))
							Spacer()
							if model.connectedDeviceName != nil {
								Button("Disconnect All") {
									AirLinkWebSocketServer.shared.disconnectAllClients()
									showSecurityLog = false
								}
								.font(.caption.weight(.semibold))
								.buttonStyle(.bordered)
								.tint(.red)
								.controlSize(.mini)
							}
						}
						Divider()
						if model.securityLogs.isEmpty {
							Text("No session events yet.")
								.font(.caption)
								.foregroundStyle(.secondary)
								.padding(.vertical, 8)
						} else {
							ScrollView {
								VStack(alignment: .leading, spacing: 6) {
									ForEach(model.securityLogs) { entry in
										HStack(alignment: .top, spacing: 8) {
											Circle()
												.fill(entry.isAlert ? Color.red : Color.green)
												.frame(width: 6, height: 6)
												.padding(.top, 5)
											VStack(alignment: .leading, spacing: 1) {
												Text(entry.title)
													.font(.caption.weight(.semibold))
												Text(entry.detail)
													.font(.caption2)
													.foregroundStyle(.secondary)
											}
											Spacer()
											Text(entry.timestamp, style: .time)
												.font(.caption2)
												.foregroundStyle(.tertiary)
										}
									}
								}
							}
							.frame(maxHeight: 200)
						}
					}
					.padding(12)
					.frame(width: 280)
				}

				Spacer()

				Button("Quit AirLink") {
					NSApplication.shared.terminate(nil)
				}
				.buttonStyle(.plain)
				.foregroundStyle(.secondary)
			}
		}
		.padding(16)
		.frame(width: 320)
	}
}

struct InstantDropZone: View {
	@State private var isTargeted = false

	var body: some View {
		VStack(spacing: 6) {
			Image(systemName: isTargeted ? "paperplane.fill" : "square.and.arrow.down")
				.font(.title2)
			Text(isTargeted ? "Release to send" : "Drop to send to Android")
				.font(.subheadline.weight(.medium))
			Text("Goes to the connected phone instantly. No device picker.")
				.font(.caption)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 24)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(isTargeted ? Color.accentColor.opacity(0.12) : Color.clear)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
				.foregroundStyle(isTargeted ? Color.accentColor : .secondary.opacity(0.7))
		)
		.onDrop(of: [UTType.fileURL], isTargeted: $isTargeted) { providers in
			loadDroppedFileURLs(from: providers)
			return true
		}
	}

	private func loadDroppedFileURLs(from providers: [NSItemProvider]) {
		for provider in providers {
			_ = provider.loadObject(ofClass: URL.self) { url, _ in
				guard let url, url.isFileURL else { return }
				DispatchQueue.main.async {
					AppDelegate.shared?.initiateFileSend(urls: [url])
				}
			}
		}
	}
}
