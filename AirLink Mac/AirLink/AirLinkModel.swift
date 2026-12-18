//
//  AirLinkModel.swift
//  AirLink
//

import Foundation
import AirLinkShare
import SwiftUI
import AppKit
import AVFoundation
import ApplicationServices

struct RecentTransferItem: Identifiable {
	let id: UUID
	let title: String
	let subtitle: String
	let timestamp: Date
}

struct SecurityEventItem: Identifiable {
	let id = UUID()
	let title: String
	let detail: String
	let isAlert: Bool
	let timestamp: Date
}

struct DiscoveredDevice: Identifiable, Equatable {
	let id: String
	let name: String
	let type: RemoteDeviceInfo.DeviceType

	var systemIcon: String {
		switch type {
		case .phone: return "iphone"
		case .tablet: return "ipad"
		case .computer: return "laptopcomputer"
		default: return "display"
		}
	}
}

@MainActor
final class AirLinkModel: ObservableObject, ShareExtensionDelegate {
	static let shared = AirLinkModel()

	@Published var isDiscoverable: Bool {
		didSet {
			applyDiscoverability()
		}
	}

	@Published var recentTransfers: [RecentTransferItem]
	@Published var discoveredDevices: [DiscoveredDevice] = []
	@Published var isScanning: Bool = true
	@Published var activeTransferStatus: String?
	@Published var connectedDeviceName: String? = nil {
		didSet {
			UniversalControlManager.shared.isDeviceConnected = (connectedDeviceName != nil)
			if connectedDeviceName != nil {
				UniversalControlManager.shared.start()
			}
		}
	}
	@Published var connectedDeviceIP: String? = nil
	@Published var batteryLevel: Int? = nil
	@Published var isBatteryCharging: Bool = false
	@Published var nowPlayingTitle: String? = nil
	@Published var nowPlayingArtist: String? = nil
	@Published var nowPlayingApp: String? = nil
	@Published var nowPlayingArtwork: NSImage? = nil
	@Published var isMediaPlaying: Bool = false
	@Published var isMacAudioEnabled: Bool = false
	@Published var isUniversalControlEnabled: Bool = true {
		didSet {
			UniversalControlManager.shared.isEnabled = isUniversalControlEnabled
		}
	}
	@Published var isUniversalControlTrusted: Bool = AXIsProcessTrusted()
	@Published var securityLogs: [SecurityEventItem] = []
	@Published var saveFolderPath: String = {
		if let saved = UserDefaults.standard.string(forKey: "AirLinkSaveFolderPath"), !saved.isEmpty {
			return saved
		}
		let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")
		return downloads.appendingPathComponent("AirLink").path
	}() {
		didSet {
			UserDefaults.standard.set(saveFolderPath, forKey: "AirLinkSaveFolderPath")
		}
	}

	func chooseSaveFolder() {
		let panel = NSOpenPanel()
		panel.canChooseFiles = false
		panel.canChooseDirectories = true
		panel.canCreateDirectories = true
		panel.allowsMultipleSelection = false
		panel.prompt = "Select Save Folder"
		if panel.runModal() == .OK, let url = panel.url {
			saveFolderPath = url.path
		}
	}

	func openSaveFolder() {
		let url = URL(fileURLWithPath: saveFolderPath)
		try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		NSWorkspace.shared.open(url)
	}

	func logSecurityEvent(title: String, detail: String, isAlert: Bool = false) {
		DispatchQueue.main.async {
			self.securityLogs.insert(
				SecurityEventItem(title: title, detail: detail, isAlert: isAlert, timestamp: Date()),
				at: 0
			)
			if self.securityLogs.count > 50 {
				self.securityLogs.removeLast(self.securityLogs.count - 50)
			}
		}
	}

	func beamLinkToPhone() {
		let urlString = currentActiveBrowserOrClipboardURL()
		guard let urlString, !urlString.isEmpty else {
			AirLinkNotchDropManager.shared.triggerReceivedFeedback(
				title: "No Link Found",
				subtitle: "Copy a URL or open a page in Safari/Chrome"
			)
			return
		}
		let payload: [String: Any] = ["type": "open_url", "url": urlString]
		guard let data = try? JSONSerialization.data(withJSONObject: payload),
		      let json = String(data: data, encoding: .utf8) else { return }
		AirLinkWebSocketServer.shared.sendMessage(json: json)
		AirLinkNotchDropManager.shared.triggerSentFeedback(
			title: "Link Sent to Phone",
			subtitle: URL(string: urlString)?.host ?? urlString
		)
	}

	private func currentActiveBrowserOrClipboardURL() -> String? {
		let scripts = [
			"tell application \"Google Chrome\" to if (count of windows) > 0 then get URL of active tab of front window",
			"tell application \"Safari\" to if (count of documents) > 0 then get URL of front document"
		]
		for src in scripts {
			if let appleScript = NSAppleScript(source: src) {
				var err: NSDictionary?
				let res = appleScript.executeAndReturnError(&err)
				if err == nil, let str = res.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
				   (str.hasPrefix("http://") || str.hasPrefix("https://")) {
					return str
				}
			}
		}
		if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
		   (clip.hasPrefix("http://") || clip.hasPrefix("https://")) {
			return clip
		}
		return nil
	}

	var batteryIconName: String {
		guard let level = batteryLevel else { return "battery.0" }
		if isBatteryCharging {
			return "battery.100.bolt"
		}
		switch level {
		case 80...100: return "battery.100"
		case 55..<80: return "battery.75"
		case 30..<55: return "battery.50"
		case 10..<30: return "battery.25"
		default: return "battery.0"
		}
	}

	var batteryColor: Color {
		if isBatteryCharging { return .green }
		guard let level = batteryLevel else { return .secondary }
		if level <= 20 { return .red }
		if level <= 35 { return .orange }
		return .green
	}

	private init() {
		isDiscoverable = true
		recentTransfers = [
			RecentTransferItem(id: UUID(), title: "No transfers yet", subtitle: "Incoming Quick Share files will appear here", timestamp: Date())
		]
		// Register as discovery delegate and ensure continuous scanner is active
		AirLinkConnectionManager.shared.addShareExtensionDelegate(self)
		AirLinkConnectionManager.shared.startDeviceDiscovery()
	}

	func applyDiscoverability() {
		DispatchQueue.global(qos: .userInitiated).async {
			if self.isDiscoverable {
				AirLinkConnectionManager.shared.becomeVisible()
			} else {
				AirLinkConnectionManager.shared.becomeInvisible()
			}
		}
	}

	func ringPhone() {
		AirLinkWebSocketServer.shared.ringPhone()
		AirLinkNotchDropManager.shared.triggerReceivedFeedback(
			title: "Ringing Phone",
			subtitle: connectedDeviceName ?? "Android Device"
		)
	}

	func sendMediaCommand(_ command: String) {
		let payload: [String: Any] = [
			"type": "media_control",
			"command": command
		]
		guard let data = try? JSONSerialization.data(withJSONObject: payload),
		      let json = String(data: data, encoding: .utf8) else { return }
		AirLinkWebSocketServer.shared.sendMessage(json: json)
		if command == "play_pause" {
			isMediaPlaying.toggle()
		}
	}

	func toggleMacAudio() {
		isMacAudioEnabled.toggle()
		let type = isMacAudioEnabled ? "start_audio_stream" : "stop_audio_stream"
		if isMacAudioEnabled {
			MacAudioPlayer.shared.start()
		} else {
			MacAudioPlayer.shared.stop()
		}
		AirLinkWebSocketServer.shared.sendMessage(json: "{\"type\":\"\(type)\"}")
		AirLinkNotchDropManager.shared.updateMusicPlaybackState(isPlaying: isMacAudioEnabled)
	}

	func sendFiles(urls: [URL], to device: DiscoveredDevice) {
		let fileTitle = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
		activeTransferStatus = "Connecting to \(device.name)..."

		recentTransfers.insert(
			RecentTransferItem(
				id: UUID(),
				title: "Sending: \(fileTitle)",
				subtitle: "Connecting to \(device.name)...",
				timestamp: Date()
			),
			at: 0
		)

		AirLinkConnectionManager.shared.startOutgoingTransfer(
			deviceID: device.id,
			delegate: self,
			urls: urls
		)
	}

	// MARK: - ShareExtensionDelegate
	nonisolated func addDevice(device: RemoteDeviceInfo) {
		guard let id = device.id else { return }
		Task { @MainActor in
			if !self.discoveredDevices.contains(where: { $0.id == id }) {
				let item = DiscoveredDevice(id: id, name: device.name, type: device.type)
				self.discoveredDevices.append(item)
				print("AirLinkModel: Discovered device '\(device.name)' (\(id))")
			}
		}
	}

	nonisolated func removeDevice(id: String) {
		Task { @MainActor in
			self.discoveredDevices.removeAll(where: { $0.id == id })
			print("AirLinkModel: Device removed '\(id)'")
		}
	}

	nonisolated func startTransferWithQrCode(device: RemoteDeviceInfo) {}

	nonisolated func connectionWasEstablished(pinCode: String) {
		Task { @MainActor in
			self.activeTransferStatus = "PIN: \(pinCode) — Confirm on recipient"
		}
	}

	nonisolated func connectionFailed(with error: Error) {
		Task { @MainActor in
			self.activeTransferStatus = "Transfer failed: \(error.localizedDescription)"
		}
	}

	nonisolated func transferAccepted() {
		Task { @MainActor in
			self.activeTransferStatus = "Transfer accepted. Sending payload..."
		}
	}

	nonisolated func transferProgress(progress: Double) {
		Task { @MainActor in
			let percent = Int(progress * 100)
			self.activeTransferStatus = "Sending... \(percent)%"
		}
	}

	nonisolated func transferFinished() {
		Task { @MainActor in
			self.activeTransferStatus = "Sent successfully!"
			DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
				self.activeTransferStatus = nil
			}
		}
	}
}

// MARK: - Mac Audio Stream Player (Phone -> Mac Speakers)
final class MacAudioPlayer {
	static let shared = MacAudioPlayer()

	private let engine = AVAudioEngine()
	private let playerNode = AVAudioPlayerNode()
	private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 1, interleaved: false)!
	private let queue = DispatchQueue(label: "com.airlink.macaudio", qos: .userInteractive)
	private var isRunning = false

	private init() {
		engine.attach(playerNode)
		engine.connect(playerNode, to: engine.mainMixerNode, format: format)
	}

	func start() {
		queue.async { [weak self] in
			guard let self, !self.isRunning else { return }
			do {
				if !self.engine.isRunning {
					try self.engine.start()
				}
				self.playerNode.play()
				self.isRunning = true
			} catch {
				print("AirLink MacAudioPlayer start error: \(error.localizedDescription)")
			}
		}
	}

	func stop() {
		queue.async { [weak self] in
			guard let self else { return }
			self.isRunning = false
			self.playerNode.stop()
			if self.engine.isRunning {
				self.engine.stop()
			}
		}
	}

	func enqueuePCM(base64: String) {
		queue.async { [weak self] in
			guard let self, self.isRunning,
			      let data = Data(base64Encoded: base64),
			      data.count >= 2 else { return }
			let sampleCount = data.count / 2
			guard let buffer = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(sampleCount)),
			      let channelData = buffer.floatChannelData?[0] else { return }
			buffer.frameLength = AVAudioFrameCount(sampleCount)
			data.withUnsafeBytes { rawBuffer in
				let int16Ptr = rawBuffer.bindMemory(to: Int16.self)
				for i in 0..<sampleCount {
					channelData[i] = Float(Int16(littleEndian: int16Ptr[i])) / 32768.0
				}
			}
			self.playerNode.scheduleBuffer(buffer, completionHandler: nil)
		}
	}
}

// MARK: - Universal Control (Both-Side Edge Cursor Handoff)
final class UniversalControlManager {
	static let shared = UniversalControlManager()

	private var eventTap: CFMachPort?
	private var runLoopSource: CFRunLoopSource?
	private var retryTimer: Timer?
	private(set) var isRemoteActive = false
	var isEnabled: Bool = true
	var isDeviceConnected: Bool = false
	private var activeEntryEdge: String = "left" // "left" = phone is right of Mac; "right" = phone is left of Mac
	private var lastExitTime: Date = .distantPast
	private var isCursorHidden = false
	private var pendingDx: Double = 0
	private var pendingDy: Double = 0
	private var moveFlushScheduled = false

	private init() {}

	func start() {
		let trusted = AXIsProcessTrusted()
		DispatchQueue.main.async {
			AirLinkModel.shared.isUniversalControlTrusted = trusted
		}
		if eventTap != nil { return }

		if !trusted {
			let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
			_ = AXIsProcessTrustedWithOptions(opts)
			scheduleRetryIfNeeded()
			return
		}

		let mask: CGEventMask = (
			(1 << CGEventType.mouseMoved.rawValue) |
			(1 << CGEventType.leftMouseDown.rawValue) |
			(1 << CGEventType.leftMouseUp.rawValue) |
			(1 << CGEventType.leftMouseDragged.rawValue) |
			(1 << CGEventType.rightMouseDown.rawValue) |
			(1 << CGEventType.rightMouseUp.rawValue) |
			(1 << CGEventType.scrollWheel.rawValue) |
			(1 << CGEventType.keyDown.rawValue)
		)

		let callback: CGEventTapCallBack = { _, type, event, refcon in
			guard let refcon else { return Unmanaged.passUnretained(event) }
			let manager = Unmanaged<UniversalControlManager>.fromOpaque(refcon).takeUnretainedValue()
			return manager.handleEvent(type: type, event: event)
		}

		let selfPtr = Unmanaged.passUnretained(self).toOpaque()
		guard let tap = CGEvent.tapCreate(
			tap: .cgSessionEventTap,
			place: .headInsertEventTap,
			options: .defaultTap,
			eventsOfInterest: mask,
			callback: callback,
			userInfo: selfPtr
		) else {
			print("AirLink UniversalControl: CGEventTap unavailable (grant Accessibility permission in System Settings)")
			scheduleRetryIfNeeded()
			return
		}

		retryTimer?.invalidate()
		retryTimer = nil
		eventTap = tap
		let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
		runLoopSource = source
		CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
		CGEvent.tapEnable(tap: tap, enable: true)
		DispatchQueue.main.async {
			AirLinkModel.shared.isUniversalControlTrusted = true
		}
		print("AirLink UniversalControl: Both-side edge cursor active")
	}

	private func scheduleRetryIfNeeded() {
		guard retryTimer == nil else { return }
		DispatchQueue.main.async { [weak self] in
			guard let self, self.retryTimer == nil else { return }
			let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
				self?.start()
			}
			RunLoop.main.add(timer, forMode: .common)
			self.retryTimer = timer
		}
	}

	func openAccessibilitySettings() {
		if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
			NSWorkspace.shared.open(url)
		}
	}

	func activateRemoteNow() {
		start()
		guard eventTap != nil, isDeviceConnected else {
			openAccessibilitySettings()
			return
		}
		enterRemote(entryEdge: "left", normalizedY: 0.5)
	}

	private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
		if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
			if let tap = eventTap {
				CGEvent.tapEnable(tap: tap, enable: true)
			}
			return Unmanaged.passUnretained(event)
		}

		guard isEnabled, isDeviceConnected else {
			if isRemoteActive {
				exitRemote(edge: activeEntryEdge, normalizedY: 0.5, notifyAndroid: true)
			}
			return Unmanaged.passUnretained(event)
		}

		if isRemoteActive {
			if type == .keyDown {
				let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
				if keyCode == 53 { // Esc fail-safe
					exitRemote(edge: activeEntryEdge, normalizedY: 0.5, notifyAndroid: true)
					return nil
				}
				return Unmanaged.passUnretained(event)
			}

			switch type {
			case .mouseMoved, .leftMouseDragged:
				let dx = event.getDoubleValueField(.mouseEventDeltaX)
				let dy = event.getDoubleValueField(.mouseEventDeltaY)
				if dx != 0 || dy != 0 {
					pendingDx += dx
					pendingDy += dy
					if !moveFlushScheduled {
						moveFlushScheduled = true
						DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
							guard let self else { return }
							self.moveFlushScheduled = false
							let outDx = self.pendingDx
							let outDy = self.pendingDy
							self.pendingDx = 0
							self.pendingDy = 0
							if self.isRemoteActive && (outDx != 0 || outDy != 0) {
								self.sendJson(["type": "uc_move", "dx": outDx, "dy": outDy])
							}
						}
					}
				}
			case .leftMouseDown:
				sendJson(["type": "uc_click", "button": "left", "action": "down"])
			case .leftMouseUp:
				sendJson(["type": "uc_click", "button": "left", "action": "up"])
			case .rightMouseDown:
				sendJson(["type": "uc_click", "button": "right", "action": "down"])
			case .rightMouseUp:
				sendJson(["type": "uc_click", "button": "right", "action": "up"])
			case .scrollWheel:
				let dy = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
				let dx = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
				if dx != 0 || dy != 0 {
					sendJson(["type": "uc_scroll", "dx": dx, "dy": dy])
				}
			default:
				break
			}
			return nil
		}

		// Not remote yet: detect Mac screen edge push (Left or Right)
		if type == .mouseMoved {
			if Date().timeIntervalSince(lastExitTime) < 0.45 {
				return Unmanaged.passUnretained(event)
			}
			let dx = event.getDoubleValueField(.mouseEventDeltaX)
			let loc = event.location
			guard let mainDisplayBounds = NSScreen.screens.first?.frame else {
				return Unmanaged.passUnretained(event)
			}
			// CGEvent location uses top-left origin for primary display
			let cgBounds = CGDisplayBounds(CGMainDisplayID())
			let normY = max(0.05, min(0.95, (loc.y - cgBounds.minY) / max(1.0, cgBounds.height)))

			if loc.x >= cgBounds.maxX - 1.5 && dx > 0.1 && !hasScreenAdjacent(to: .maxX, of: mainDisplayBounds) {
				enterRemote(entryEdge: "left", normalizedY: normY)
				return nil
			} else if loc.x <= cgBounds.minX + 1.5 && dx < -0.1 && !hasScreenAdjacent(to: .minX, of: mainDisplayBounds) {
				enterRemote(entryEdge: "right", normalizedY: normY)
				return nil
			}
		}

		return Unmanaged.passUnretained(event)
	}

	private enum EdgeSide { case minX, maxX }

	private func hasScreenAdjacent(to side: EdgeSide, of primary: NSRect) -> Bool {
		for screen in NSScreen.screens where screen.frame != primary {
			if side == .maxX && abs(screen.frame.minX - primary.maxX) < 5 { return true }
			if side == .minX && abs(screen.frame.maxX - primary.minX) < 5 { return true }
		}
		return false
	}

	private func enterRemote(entryEdge: String, normalizedY: Double) {
		isRemoteActive = true
		activeEntryEdge = entryEdge
		CGAssociateMouseAndMouseCursorPosition(0)
		DispatchQueue.main.async {
			if !self.isCursorHidden {
				NSCursor.hide()
				self.isCursorHidden = true
			}
		}
		sendJson(["type": "uc_enter", "edge": entryEdge, "y": normalizedY])
	}

	func exitRemote(edge: String, normalizedY: Double, notifyAndroid: Bool = false) {
		guard isRemoteActive || isCursorHidden else { return }
		isRemoteActive = false
		lastExitTime = Date()
		CGAssociateMouseAndMouseCursorPosition(1)

		let cgBounds = CGDisplayBounds(CGMainDisplayID())
		let clampedY = max(0.05, min(0.95, normalizedY))
		let targetY = cgBounds.minY + clampedY * cgBounds.height
		let targetX = (edge == "left") ? (cgBounds.maxX - 14.0) : (cgBounds.minX + 14.0)
		CGWarpMouseCursorPosition(CGPoint(x: targetX, y: targetY))

		DispatchQueue.main.async {
			if self.isCursorHidden {
				NSCursor.unhide()
				self.isCursorHidden = false
			}
		}
		if notifyAndroid {
			sendJson(["type": "uc_exit"])
		}
	}

	private func sendJson(_ payload: [String: Any]) {
		guard let data = try? JSONSerialization.data(withJSONObject: payload),
		      let json = String(data: data, encoding: .utf8) else { return }
		AirLinkWebSocketServer.shared.sendMessage(json: json)
	}
}
