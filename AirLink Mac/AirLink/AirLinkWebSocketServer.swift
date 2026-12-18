//
//  AirLinkWebSocketServer.swift
//  AirLink
//
//  Local WebSocket listener advertised over Bonjour as _airlink._tcp.
//  Powers Phase 2 (Universal Clipboard) and Notch Drop bidirectional sync.
//

import AppKit
import CommonCrypto
import Foundation
import LocalAuthentication
import Network
import UserNotifications
import CryptoKit
import AirLinkShare

final class AirLinkWebSocketServer: NSObject, NetServiceDelegate {
	static let shared = AirLinkWebSocketServer()

	static let bonjourType = "_airlink._tcp."
	static let defaultPort: UInt16 = 8080

	private var listener: NWListener?
	private var bonjourService: NetService?
	private var connections: [ObjectIdentifier: NWConnection] = [:]
	private var connectionLastSeen: [ObjectIdentifier: Date] = [:]
	private var discoveryWindowTimer: DispatchWorkItem?
	private var txtRefreshTimer: DispatchSourceTimer?
	private(set) var isOpenForDiscovery: Bool = false
	private var heartbeatTimer: DispatchSourceTimer?
	/// Most recently ready Android WebSocket. Dropped files go here directly.
	private var activeConnection: NWConnection?
	public var hasActiveConnection: Bool {
		guard let activeConnection else { return false }
		if case .ready = activeConnection.state { return true }
		return false
	}
	public private(set) var connectedDeviceName: String? = nil
	public private(set) var connectedDeviceIP: String? = nil
	private let queue = DispatchQueue(label: "com.airlink.websocket", qos: .userInteractive)

	private override init() {
		super.init()
	}

	func start(port: UInt16 = AirLinkWebSocketServer.defaultPort) {
		guard listener == nil else { return }

		do {
			let parameters = NWParameters.tcp
			parameters.allowLocalEndpointReuse = true
			parameters.includePeerToPeer = true
			let webSocketOptions = NWProtocolWebSocket.Options()
			webSocketOptions.autoReplyPing = true
			parameters.defaultProtocolStack.applicationProtocols.insert(webSocketOptions, at: 0)

			guard let nwPort = NWEndpoint.Port(rawValue: port) else {
				print("AirLink WebSocket: invalid port \(port)")
				return
			}

			let listener = try NWListener(using: parameters, on: nwPort)
			self.listener = listener

			listener.stateUpdateHandler = { [weak self] state in
				switch state {
				case .ready:
					let boundPort = listener.port?.rawValue ?? port
					print("AirLink WebSocket: listening on port \(boundPort)")
					self?.publishBonjour(port: Int32(boundPort))
				case .failed(let error):
					print("AirLink WebSocket: listener failed: \(error)")
				case .cancelled:
					print("AirLink WebSocket: listener cancelled")
				default:
					break
				}
			}

			listener.newConnectionHandler = { [weak self] connection in
				self?.handleNewConnection(connection)
			}

			listener.start(queue: queue)
		} catch {
			print("AirLink WebSocket: unable to start listener \(error)")
		}
	}

	func stop() {
		DispatchQueue.main.async { [weak self] in
			self?.bonjourService?.stop()
			self?.bonjourService = nil
		}
		stopHeartbeat()
		connections.values.forEach { $0.cancel() }
		connections.removeAll()
		connectionLastSeen.removeAll()
		activeConnection = nil
		connectedDeviceName = nil
		connectedDeviceIP = nil
		AirLinkSecurityManager.shared.clearActiveKey()
		DispatchQueue.main.async {
			AirLinkModel.shared.connectedDeviceName = nil
			AirLinkModel.shared.connectedDeviceIP = nil
			AirLinkModel.shared.batteryLevel = nil
			AirLinkModel.shared.isBatteryCharging = false
			AirLinkModel.shared.activeTransferStatus = "Disconnected"
			AirLinkModel.shared.isScanning = true
			AppDelegate.shared?.updateConnectedDevice(name: nil)
			PhoneMirroringWindowController.shared.closeMirroringWindow(notifyRemote: false)
			PhoneMirroringModel.shared.resetMirroringState()
		}
		listener?.cancel()
		listener = nil
	}

	private func publishBonjour(port: Int32 = 8080) {
		DispatchQueue.main.async { [weak self] in
			guard let self = self else { return }
			self.bonjourService?.stop()
			let hostName = Host.current().localizedName ?? "AirLink Mac"
			let service = NetService(domain: "local.", type: Self.bonjourType, name: hostName, port: port)
			service.delegate = self
			service.includesPeerToPeer = true
			if let tagData = AirLinkAccountManager.shared.currentAccountTag().data(using: .utf8),
			   let openData = (self.isOpenForDiscovery ? "1" : "0").data(using: .utf8) {
				let txtData = NetService.data(fromTXTRecord: ["accountTag": tagData, "open": openData])
				service.setTXTRecord(txtData)
			}
			service.schedule(in: .main, forMode: .common)
			service.publish()
			self.bonjourService = service
			self.startTxtRefreshTimerIfNeeded()
			print("AirLink WebSocket: advertising Bonjour service \(Self.bonjourType) as \"\(hostName)\" on port \(port)")
			fflush(stdout)
		}
	}

	// MARK: - Connection Lifecycle & Crash Prevention
	private func handleNewConnection(_ connection: NWConnection) {
		let id = ObjectIdentifier(connection)
		connections[id] = connection
		connectionLastSeen[id] = Date()

		connection.stateUpdateHandler = { [weak self, weak connection] state in
			guard let self, let connection else { return }
			switch state {
			case .ready:
				self.activeConnection = connection
				self.connectionLastSeen[id] = Date()
				let clientIP = self.extractIP(from: connection)
				if let clientIP, !clientIP.isEmpty {
					self.connectedDeviceIP = clientIP
					print("AirLink: Client Connected from IP: \(clientIP)")
					DispatchQueue.main.async {
						AirLinkModel.shared.connectedDeviceIP = clientIP
						PhoneMirroringModel.shared.updateDeviceIP(clientIP)
					}
				} else {
					print("AirLink: Client Connected")
				}
				fflush(stdout)
				self.startHeartbeatIfNeeded()
			case .failed(let error):
				print("AirLink WebSocket connection failed: \(error)")
				self.handleDisconnect(for: connection, reason: "Connection failed: \(error.localizedDescription)")
			case .cancelled:
				self.handleDisconnect(for: connection, reason: "Connection cancelled")
			case .waiting(let error):
				print("AirLink WebSocket connection waiting: \(error)")
				self.handleDisconnect(for: connection, reason: "Connection waiting: \(error.localizedDescription)")
			default:
				break
			}
		}

		connection.start(queue: queue)
		receive(on: connection)
	}

	private func handleDisconnect(for connection: NWConnection, reason: String) {
		let id = ObjectIdentifier(connection)
		connectionLastSeen.removeValue(forKey: id)
		if connections.removeValue(forKey: id) != nil {
			print("AirLink: Client Disconnected (\(reason))")
			fflush(stdout)
			connection.cancel()
		}
		if activeConnection === connection {
			activeConnection = connections.values.first { conn in
				if case .ready = conn.state { return true }
				return false
			}
		}
		if connections.isEmpty || activeConnection == nil {
			stopHeartbeat()
			handleAllClientsDisconnected()
		}
	}

	func disconnectAllClients() {
		queue.async { [weak self] in
			guard let self else { return }
			for conn in self.connections.values {
				conn.cancel()
			}
			self.connections.removeAll()
			self.activeConnection = nil
			self.stopHeartbeat()
			self.handleAllClientsDisconnected()
		}
	}

	private func handleAllClientsDisconnected() {
		let prevName = connectedDeviceName
		connectedDeviceName = nil
		connectedDeviceIP = nil
		AirLinkSecurityManager.shared.clearActiveKey()
		if let prevName, !prevName.isEmpty {
			DispatchQueue.main.async {
				AirLinkModel.shared.logSecurityEvent(title: "Session Disconnected", detail: prevName, isAlert: false)
			}
		}

		DispatchQueue.main.async {
			// 1. Close mirroring window safely without crashing and reset mirroring state
			PhoneMirroringWindowController.shared.closeMirroringWindow(notifyRemote: false)
			PhoneMirroringModel.shared.resetMirroringState()

			// 2. Reset all UI state variables to "Disconnected"
			AirLinkModel.shared.connectedDeviceName = nil
			AirLinkModel.shared.connectedDeviceIP = nil
			AirLinkModel.shared.batteryLevel = nil
			AirLinkModel.shared.isBatteryCharging = false
			AirLinkModel.shared.nowPlayingTitle = nil
			AirLinkModel.shared.nowPlayingArtist = nil
			AirLinkModel.shared.nowPlayingApp = nil
			AirLinkModel.shared.nowPlayingArtwork = nil
			AirLinkModel.shared.isMediaPlaying = false
			AirLinkModel.shared.isMacAudioEnabled = false
			MacAudioPlayer.shared.stop()
			AirLinkNotchDropManager.shared.updateMusicPlaybackState(isPlaying: false)
			UniversalControlManager.shared.exitRemote(edge: "left", normalizedY: 0.5, notifyAndroid: false)
			AirLinkModel.shared.activeTransferStatus = "Disconnected"
			AirLinkModel.shared.isScanning = true
			AppDelegate.shared?.updateConnectedDevice(name: nil)

			// 3. Restart mDNS device discovery to discover available devices
			AirLinkConnectionManager.shared.stopDeviceDiscovery()
			AirLinkConnectionManager.shared.startDeviceDiscovery()

			print("AirLink: UI state reset to Disconnected, restarted mDNS device discovery.")
			fflush(stdout)
		}
	}

	// MARK: - WebSocket Heartbeat (Ping/Pong)
	private func startHeartbeatIfNeeded() {
		queue.async { [weak self] in
			guard let self = self, self.heartbeatTimer == nil else { return }
			let timer = DispatchSource.makeTimerSource(queue: self.queue)
			timer.schedule(deadline: .now() + 15.0, repeating: 15.0)
			timer.setEventHandler { [weak self] in
				self?.sendHeartbeatPing()
			}
			timer.resume()
			self.heartbeatTimer = timer
			print("AirLink Heartbeat: Started 15s keepalive timer (60s idle timeout)")
			fflush(stdout)
		}
	}

	private func stopHeartbeat() {
		heartbeatTimer?.cancel()
		heartbeatTimer = nil
	}

	private func sendHeartbeatPing() {
		let now = Date()
		let pingJSON = "{\"type\":\"ping\"}"
		guard let pingData = pingJSON.data(using: .utf8) else { return }
		let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
		let context = NWConnection.ContentContext(identifier: "pingContext", metadata: [metadata])

		for (id, connection) in connections {
			if let lastSeen = connectionLastSeen[id], now.timeIntervalSince(lastSeen) > 60.0 {
				print("AirLink Heartbeat: Timeout (60s with no pong/activity) on connection, force-closing ghost connection")
				fflush(stdout)
				handleDisconnect(for: connection, reason: "Heartbeat timeout")
				continue
			}

			connection.send(content: pingData, contentContext: context, isComplete: true, completion: .contentProcessed { [weak self, weak connection] error in
				if let error = error, let connection = connection {
					print("AirLink Heartbeat: Ping send failed: \(error)")
					self?.handleDisconnect(for: connection, reason: "Ping send error: \(error.localizedDescription)")
				}
			})
		}
	}

	// MARK: - Receiving Data (Android -> Mac)
	private func receive(on connection: NWConnection) {
		connection.receiveMessage { [weak self, weak connection] data, context, _, error in
			guard let self, let connection else { return }

			if let error {
				print("AirLink WebSocket receive error: \(error)")
				self.handleDisconnect(for: connection, reason: "Receive error: \(error.localizedDescription)")
				return
			}

			if let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata,
			   metadata.opcode == .close {
				self.handleDisconnect(for: connection, reason: "Client closed WebSocket")
				return
			}

			let id = ObjectIdentifier(connection)
			self.connectionLastSeen[id] = Date()

			if let data, !data.isEmpty {
				self.processIncomingData(data, context: context, from: connection)
			}

			self.receive(on: connection)
		}
	}

	/// Decrypts incoming AES-256-GCM payloads (video frames or JSON) and routes accordingly
	private func processIncomingData(_ data: Data, context: NWConnection.ContentContext?, from connection: NWConnection) {
		let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
		let isBinaryOpcode = (metadata?.opcode == .binary)

		// 1. Attempt AES-256-GCM decryption if payload is encrypted binary
		var effectiveData = data
		if let decrypted = AirLinkSecurityManager.shared.decrypt(combinedData: data) {
			effectiveData = decrypted
		}

		// 2. Check if decrypted or plain data is a video image frame
		let hasImageHeader = hasImageMagicHeader(effectiveData)
		if isBinaryOpcode || hasImageHeader {
			PhoneMirroringModel.shared.applyBinaryFrame(effectiveData)
			return
		}

		// 3. Otherwise parse as JSON text
		guard let jsonString = String(data: effectiveData, encoding: .utf8) ?? String(data: effectiveData, encoding: .isoLatin1),
		      !jsonString.isEmpty else {
			return
		}

		let preview = jsonString.count > 100 ? String(jsonString.prefix(100)) + "..." : jsonString
		print("Raw Received: \(preview)")
		fflush(stdout)
		routeIncomingMessage(jsonString: jsonString, from: connection)
	}

	private func hasImageMagicHeader(_ data: Data) -> Bool {
		guard data.count >= 4 else { return false }
		// JPEG: 0xFF, 0xD8
		if data[0] == 0xFF && data[1] == 0xD8 { return true }
		// PNG: 0x89, 'P', 'N', 'G' (0x89, 0x50, 0x4E, 0x47)
		if data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47 { return true }
		// WebP: RIFF (0x52, 0x49, 0x46, 0x46)
		if data[0] == 0x52 && data[1] == 0x49 && data[2] == 0x46 && data[3] == 0x46 { return true }
		return false
	}

	func extractIP(from connection: NWConnection) -> String? {
		let endpoint = connection.currentPath?.remoteEndpoint ?? connection.endpoint
		switch endpoint {
		case .hostPort(let host, _):
			let hostStr: String
			switch host {
			case .ipv4(let addr):
				hostStr = "\(addr)"
			case .ipv6(let addr):
				hostStr = "\(addr)"
			case .name(let name, _):
				hostStr = name
			@unknown default:
				hostStr = "\(host)"
			}
			let clean = hostStr.components(separatedBy: "%").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? hostStr
			return clean.isEmpty ? nil : clean
		default:
			let endpointStr = "\(endpoint)"
			if let first = endpointStr.components(separatedBy: ":").first?.trimmingCharacters(in: .whitespacesAndNewlines), !first.isEmpty {
				let clean = first.components(separatedBy: "%").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? first
				return clean.isEmpty ? nil : clean
			}
			return nil
		}
	}

	private var lastLowBatteryAlerted = false
	private var lastFullBatteryAlerted = false

	private func parseAndApplyBattery(from json: [String: Any]) {
		let rawLevel = json["level"]
			?? json["battery"]
			?? json["batteryLevel"]
			?? json["battery_level"]
			?? json["percentage"]
			?? json["percent"]
			?? json["data"]

		let level: Int? = {
			if let intVal = rawLevel as? Int { return intVal }
			if let doubleVal = rawLevel as? Double { return Int(doubleVal) }
			if let numVal = rawLevel as? NSNumber { return numVal.intValue }
			if let strVal = rawLevel as? String {
				let cleaned = strVal.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
				return Int(cleaned)
			}
			return nil
		}()

		let isCharging: Bool = {
			if let boolVal = (json["isCharging"] as? Bool) ?? (json["charging"] as? Bool) ?? (json["is_charging"] as? Bool) {
				return boolVal
			}
			if let numVal = (json["isCharging"] as? NSNumber) ?? (json["charging"] as? NSNumber) ?? (json["is_charging"] as? NSNumber) {
				return numVal.boolValue
			}
			if let strVal = (json["isCharging"] as? String) ?? (json["charging"] as? String) ?? (json["is_charging"] as? String) {
				let lower = strVal.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
				return lower == "true" || lower == "1" || lower == "yes"
			}
			return false
		}()

		if let level = level {
			let clamped = max(0, min(100, level))
			print("AirLink Battery: Parsed level: \(clamped)%, isCharging: \(isCharging)")
			fflush(stdout)
			DispatchQueue.main.async {
				AirLinkModel.shared.batteryLevel = clamped
				AirLinkModel.shared.isBatteryCharging = isCharging
			}

			if clamped <= 15 && !isCharging && !lastLowBatteryAlerted {
				lastLowBatteryAlerted = true
				DispatchQueue.main.async {
					AirLinkNotchDropManager.shared.triggerReceivedFeedback(
						title: "Phone Battery Low (\(clamped)%)",
						subtitle: self.connectedDeviceName ?? "Android Phone"
					)
				}
			} else if clamped > 20 {
				lastLowBatteryAlerted = false
			}

			if clamped == 100 && isCharging && !lastFullBatteryAlerted {
				lastFullBatteryAlerted = true
				DispatchQueue.main.async {
					AirLinkNotchDropManager.shared.triggerReceivedFeedback(
						title: "Phone Fully Charged (100%)",
						subtitle: self.connectedDeviceName ?? "Android Phone"
					)
				}
			} else if clamped < 95 {
				lastFullBatteryAlerted = false
			}
		}
	}

	/// Extracts a 4-8 digit OTP/verification code when notification text indicates a security code.
	private func extractOTPCode(from text: String) -> String? {
		let lower = text.lowercased()
		let keywords = ["otp", "code", "verification", "verify", "passcode", "pin", "2fa", "security code"]
		guard keywords.contains(where: { lower.contains($0) }) else { return nil }
		guard let regex = try? NSRegularExpression(pattern: "\\b(\\d{4,8})\\b") else { return nil }
		let range = NSRange(text.startIndex..., in: text)
		if let match = regex.firstMatch(in: text, range: range),
		   let codeRange = Range(match.range(at: 1), in: text) {
			return String(text[codeRange])
		}
		return nil
	}

	private func handleIncomingNotification(from json: [String: Any]) {
		let nested = (json["notification"] as? [String: Any])
			?? (json["data"] as? [String: Any])
			?? json

		let appName = (nested["appName"] as? String)
			?? (nested["app_name"] as? String)
			?? (nested["app"] as? String)
			?? (nested["package"] as? String)
			?? (json["appName"] as? String)
			?? (json["app_name"] as? String)
			?? (json["app"] as? String)
			?? (json["package"] as? String)

		let rawTitle = (nested["title"] as? String)
			?? (nested["header"] as? String)
			?? (json["title"] as? String)
			?? appName
			?? (self.connectedDeviceName ?? "Android Notification")

		let rawBody = (nested["text"] as? String)
			?? (nested["body"] as? String)
			?? (nested["message"] as? String)
			?? (nested["content"] as? String)
			?? (nested["data"] as? String)
			?? (json["text"] as? String)
			?? (json["body"] as? String)
			?? (json["message"] as? String)
			?? (json["data"] as? String)
			?? ""

		let subTitle: String? = {
			if let app = appName, !app.isEmpty, app != rawTitle {
				return app
			}
			if let device = self.connectedDeviceName, !device.isEmpty {
				return "from \(device)"
			}
			return nil
		}()

		print("AirLink Notification: Incoming '\(rawTitle)' (\(subTitle ?? "")) - '\(rawBody)'")
		fflush(stdout)

		let notifKey = (nested["key"] as? String)
			?? (json["key"] as? String)

		let canReply = (nested["canReply"] as? Bool)
			?? (json["canReply"] as? Bool)
			?? (notifKey != nil && !notifKey!.isEmpty)

		showSystemNotification(title: rawTitle, subtitle: subTitle, body: rawBody, key: notifKey, canReply: canReply)

		let otpCode = extractOTPCode(from: "\(rawTitle) \(rawBody)")
		if let otpCode {
			AirLinkClipboardManager.shared.applyRemoteClipboard(text: otpCode)
			print("AirLink OTP: Auto-copied verification code '\(otpCode)' to Mac clipboard")
			fflush(stdout)
		}

		DispatchQueue.main.async {
			AirLinkNotchDropManager.shared.triggerReceivedFeedback(
				title: otpCode != nil ? "OTP Copied: \(otpCode!)" : rawTitle,
				subtitle: rawBody.isEmpty ? (subTitle ?? "Notification") : rawBody
			)
			AppDelegate.shared?.flashMenuBarIcon()
		}
	}

	func sendRejectCallWithSms(number: String, message: String) {
		let trimmedNumber = number.trimmingCharacters(in: .whitespacesAndNewlines)
		let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedNumber.isEmpty, !trimmedMessage.isEmpty else { return }
		let payload: [String: Any] = [
			"action": "REJECT_WITH_SMS",
			"number": trimmedNumber,
			"message": trimmedMessage
		]
		guard let data = try? JSONSerialization.data(withJSONObject: payload),
		      let jsonString = String(data: data, encoding: .utf8) else { return }
		print("AirLink: Sending REJECT_WITH_SMS to '\(trimmedNumber)': '\(trimmedMessage)'")
		fflush(stdout)
		sendMessage(json: jsonString)
	}

	func sendNotificationReply(key: String, message: String) {
		let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
		let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedKey.isEmpty, !trimmedMessage.isEmpty else { return }
		let payload: [String: Any] = [
			"action": "REPLY",
			"key": trimmedKey,
			"message": trimmedMessage
		]
		guard let data = try? JSONSerialization.data(withJSONObject: payload),
		      let jsonString = String(data: data, encoding: .utf8) else { return }
		print("AirLink: Sending REPLY for key '\(trimmedKey)': '\(trimmedMessage)'")
		fflush(stdout)
		sendMessage(json: jsonString)
	}

	func showSystemNotification(title: String, subtitle: String? = nil, body: String, key: String? = nil, canReply: Bool = false) {
		let content = UNMutableNotificationContent()
		content.title = title.isEmpty ? (self.connectedDeviceName ?? "Phone Notification") : title
		if let subtitle, !subtitle.isEmpty {
			content.subtitle = subtitle
		}
		content.body = body
		content.sound = .default

		if let key, !key.isEmpty {
			content.userInfo["key"] = key
			if canReply {
				content.categoryIdentifier = "REPLY_NOTIFICATION"
			}
		}

		let id = (key != nil && !key!.isEmpty) ? "android_notif_\(key!)" : "android_notif_\(UUID().uuidString)"
		let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)

		UNUserNotificationCenter.current().add(request) { error in
			if let error = error {
				print("AirLink Notification: Failed to post system notification: \(error)")
			} else {
				print("AirLink Notification: Successfully posted system notification: '\(title)'")
			}
			fflush(stdout)
		}
	}

// MARK: - Forgiving Incoming Call Payload Decoding
struct IncomingCallPayload: Codable {
	var type: String?
	var number: String?
	var phoneNumber: String?
	var phone_number: String?
	var caller: String?
	var callerNumber: String?
	var name: String?
	var callerName: String?
	var caller_name: String?
	var timestamp: Double?

	var resolvedNumber: String {
		number ?? phoneNumber ?? phone_number ?? caller ?? callerNumber ?? "Unknown Caller"
	}

	var resolvedCallerName: String {
		name ?? callerName ?? caller_name ?? resolvedNumber
	}
}

	private func routeIncomingMessage(jsonString: String, from connection: NWConnection) {
		let trimmed = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)
		print("[DEBUG] WebSocket text message received (\(trimmed.utf8.count) bytes): \(trimmed.prefix(120))")
		fflush(stdout)

		guard let data = trimmed.data(using: .utf8),
		      let json = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any] else {
			print("[DEBUG] AirLink Router: JSON parsing FAILED (not a valid JSON dictionary): \(trimmed)")
			fflush(stdout)
			return
		}

		let rawType = (json["type"] as? String) ?? (json["action"] as? String) ?? ""
		let type = rawType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		print("[DEBUG] AirLink Router: JSON parsing SUCCEEDED. Action/Type='\(type)'")
		fflush(stdout)

		// Dynamic IP capture from incoming payload or active connection
		let payloadIP = (json["ip"] as? String)
			?? (json["deviceIp"] as? String)
			?? (json["device_ip"] as? String)
			?? (json["host"] as? String)
		let resolvedIP = payloadIP?.trimmingCharacters(in: .whitespacesAndNewlines) ?? extractIP(from: connection)
		if let resolvedIP, !resolvedIP.isEmpty, resolvedIP != "localhost" {
			self.connectedDeviceIP = resolvedIP
			DispatchQueue.main.async {
				AirLinkModel.shared.connectedDeviceIP = resolvedIP
				PhoneMirroringModel.shared.updateDeviceIP(resolvedIP)
			}
		}

		// Battery status capture if present in payload
		if json["battery"] != nil || json["batteryLevel"] != nil || json["battery_level"] != nil || json["level"] != nil {
			parseAndApplyBattery(from: json)
		}

		// Decrypt AES-256-GCM envelope if received as {"type": "encrypted", ...}
		if type == "encrypted" {
			print("[DEBUG] AirLink Security: Attempting decryption of encrypted envelope...")
			fflush(stdout)

			var decryptedString: String? = nil

			// Format A: {"type": "encrypted", "iv": "<base64_12b>", "data": "<base64_cipher_tag>"}
			if let ivBase64 = json["iv"] as? String,
			   let dataBase64 = (json["data"] as? String) ?? (json["payload"] as? String),
			   let ivData = Data(base64Encoded: ivBase64),
			   let cipherData = Data(base64Encoded: dataBase64) {
				print("[DEBUG] AirLink Security: Found separate IV (\(ivData.count) bytes) and ciphertext (\(cipherData.count) bytes)")
				fflush(stdout)
				let combined = ivData + cipherData
				if let decryptedData = AirLinkSecurityManager.shared.decrypt(combinedData: combined) {
					decryptedString = String(data: decryptedData, encoding: .utf8)
				}
			}

			// Format B: {"type": "encrypted", "payload": "<combined_base64>"}
			if decryptedString == nil,
			   let rawPayload = (json["payload"] as? String) ?? (json["data"] as? String),
			   let cipherData = Data(base64Encoded: rawPayload) {
				print("[DEBUG] AirLink Security: Attempting combined payload decryption (\(cipherData.count) bytes)")
				fflush(stdout)
				if let decryptedData = AirLinkSecurityManager.shared.decrypt(combinedData: cipherData) {
					decryptedString = String(data: decryptedData, encoding: .utf8)
				}
			}

			if let decryptedString {
				print("[DEBUG] AirLink Security: Decryption SUCCEEDED. Decrypted payload: \(decryptedString)")
				fflush(stdout)
				routeIncomingMessage(jsonString: decryptedString, from: connection)
				return
			} else {
				print("[DEBUG] AirLink Security: Decryption FAILED for envelope: \(trimmed)")
				fflush(stdout)
				return
			}
		}

		// 1. First-time device pairing flow with AES-256-GCM key generation & exchange
		if type == "pairing_request" || type == "pairing" {
			let deviceName = (json["deviceName"] as? String)
				?? (json["device_name"] as? String)
				?? "Android Device"
			let deviceId = (json["deviceId"] as? String)
				?? (json["device_id"] as? String)
				?? deviceName

			print("AirLink Pairing: Received pairing_request from '\(deviceName)' (id: \(deviceId))")
			fflush(stdout)

			// Generate or retrieve persistent 256-bit AES shared key
			let keyResult = AirLinkSecurityManager.shared.getOrCreateKey(for: deviceId)

			// Step 1: Check cryptographic AirLink Account proof (Auto-Trust + Intrusion Detection)
			if let accountProof = json["accountProof"] as? String, !accountProof.isEmpty {
				let ts = (json["accountTimestamp"] as? Int64)
					?? (json["accountTimestamp"] as? NSNumber)?.int64Value
					?? 0
				if AirLinkAccountManager.shared.verifyAccountProof(deviceId: deviceId, timestamp: ts, proofHex: accountProof) {
					print("AirLink Account: Verified cryptographic proof from '\(deviceName)' (\(deviceId)). Requesting Touch ID / Mac Password.")
					fflush(stdout)
					AirLinkAccountManager.shared.authenticateWithBiometrics(reason: "Approve AirLink connection from \(deviceName)") { [weak self, weak connection] ok in
						guard let self = self else { return }
						if ok {
							AirLinkPairingManager.shared.trustDevice(id: deviceId, name: deviceName)
							self.connectedDeviceName = deviceName
							DispatchQueue.main.async {
								AirLinkModel.shared.connectedDeviceName = deviceName
								AppDelegate.shared?.updateConnectedDevice(name: deviceName)
							}
							if let connection = connection {
								self.sendPairingResponse(
									accepted: true,
									to: connection,
									sharedKeyBase64: keyResult.base64,
									accountSecretBase64: AirLinkAccountManager.shared.accountSecretBase64
								)
							}
						} else if let connection = connection {
							self.sendPairingResponse(accepted: false, to: connection)
							self.handleDisconnect(for: connection, reason: "Biometric approval cancelled")
						}
					}
					return
				} else {
					print("AirLink Security ALERT: Invalid accountProof from '\(deviceName)' (\(deviceId)) — blocking connection!")
					fflush(stdout)
					DispatchQueue.main.async {
						AirLinkNotchDropManager.shared.triggerReceivedFeedback(
							title: "Security Alert",
							subtitle: "Blocked unauthorized: \(deviceName)"
						)
					}
					self.sendPairingResponse(accepted: false, to: connection)
					self.handleDisconnect(for: connection, reason: "Invalid AirLink account proof")
					return
				}
			}

			// Step 2: Check Known Devices in UserDefaults
			if AirLinkPairingManager.shared.isDeviceTrusted(id: deviceId) {
				print("AirLink Pairing: Device '\(deviceName)' (\(deviceId)) is trusted. Auto-accepting with AES-256-GCM.")
				fflush(stdout)
				self.connectedDeviceName = deviceName
				DispatchQueue.main.async {
					AirLinkModel.shared.connectedDeviceName = deviceName
					AppDelegate.shared?.updateConnectedDevice(name: deviceName)
				}
				self.sendPairingResponse(
					accepted: true,
					to: connection,
					sharedKeyBase64: keyResult.base64,
					accountSecretBase64: AirLinkAccountManager.shared.accountSecretBase64
				)
				return
			}

			// Step 3: Strict Room Isolation — only show Notch prompt if Mac is in 60s Guest/Link window
			guard self.isOpenForDiscovery else {
				print("AirLink Security: Ignoring unauthenticated pairing_request from '\(deviceName)' (60s discovery window is closed)")
				fflush(stdout)
				self.sendPairingResponse(accepted: false, to: connection)
				self.handleDisconnect(for: connection, reason: "Discovery window closed")
				return
			}

			print("AirLink Pairing: 60s window open — requesting Notch + Touch ID approval for '\(deviceName)' (\(deviceId)).")
			fflush(stdout)
			AirLinkNotchDropManager.shared.showPairingPrompt(
				deviceName: deviceName,
				deviceId: deviceId,
				onAccept: { [weak self, weak connection] in
					guard let self = self else { return }
					AirLinkAccountManager.shared.authenticateWithBiometrics(reason: "Link \(deviceName) to AirLink") { ok in
						guard ok else {
							if let connection = connection {
								self.sendPairingResponse(accepted: false, to: connection)
								self.handleDisconnect(for: connection, reason: "Biometric approval cancelled")
							}
							return
						}
						print("AirLink Pairing: User accepted '\(deviceName)' (id: \(deviceId))")
						fflush(stdout)
						AirLinkPairingManager.shared.trustDevice(id: deviceId, name: deviceName)
						self.connectedDeviceName = deviceName
						DispatchQueue.main.async {
							AirLinkModel.shared.connectedDeviceName = deviceName
							AppDelegate.shared?.updateConnectedDevice(name: deviceName)
						}
						if let connection = connection {
							self.sendPairingResponse(
								accepted: true,
								to: connection,
								sharedKeyBase64: keyResult.base64,
								accountSecretBase64: AirLinkAccountManager.shared.accountSecretBase64
							)
						}
					}
				},
				onDecline: { [weak self, weak connection] in
					guard let self = self else { return }
					print("AirLink Pairing: User declined '\(deviceName)' (id: \(deviceId))")
					fflush(stdout)
					if let connection = connection {
						self.sendPairingResponse(accepted: false, to: connection)
						self.handleDisconnect(for: connection, reason: "Pairing declined by user")
					}
				}
			)
			return
		}

		// Safe dictionary extraction for device connection handshake
		if type == "connection" || type == "connect" || type == "handshake" || json["deviceName"] != nil || json["device_name"] != nil {
			let extractedName = (json["deviceName"] as? String)
				?? (json["device_name"] as? String)
				?? (json["deviceName"] as? CustomStringConvertible)?.description
				?? (json["device_name"] as? CustomStringConvertible)?.description
				?? (json["name"] as? String)
				?? (json["device"] as? String)

			if let deviceName = extractedName?.trimmingCharacters(in: .whitespacesAndNewlines), !deviceName.isEmpty {
				self.connectedDeviceName = deviceName
				print("AirLink Handshake: Connected deviceName: '\(deviceName)'")
				fflush(stdout)
				DispatchQueue.main.async {
					AirLinkModel.shared.connectedDeviceName = deviceName
					AppDelegate.shared?.updateConnectedDevice(name: deviceName)
				}
			} else {
				print("AirLink Router: 'connection' payload missing 'deviceName': \(json)")
			}
			return
		}

		switch type {
		case "clipboard":
			let clipboardText = (json["data"] as? String)
				?? (json["text"] as? String)
				?? (json["content"] as? String)
			if let clipboardText, !clipboardText.isEmpty {
				print("AirLink Router: received clipboard text (\(clipboardText.count) chars)")
				fflush(stdout)
				AirLinkClipboardManager.shared.applyRemoteClipboard(text: clipboardText)
				DispatchQueue.main.async {
					AirLinkNotchDropManager.shared.triggerReceivedFeedback(
						title: "Received from Android",
						subtitle: "Clipboard: \(clipboardText.prefix(30))"
					)
					AppDelegate.shared?.flashMenuBarIcon()
				}
			} else {
				print("AirLink Router: 'clipboard' message missing valid string 'data': \(json)")
			}

		case "portal_prepare":
			let fileName = (json["fileName"] as? String) ?? (json["filename"] as? String)
			DispatchQueue.main.async {
				AirLinkPortalOverlayManager.shared.showPrepare(fileName: fileName)
			}

		case "portal_cancel":
			DispatchQueue.main.async {
				AirLinkPortalOverlayManager.shared.hide()
			}

		case "file":
			let filename = (json["fileName"] as? String)
				?? (json["filename"] as? String)
				?? "received_file"
			let base64Str = (json["fileData"] as? String)
				?? (json["data"] as? String)
			if let base64Str, let fileData = Data(base64Encoded: base64Str) {
				saveIncomingFile(filename: filename, data: fileData)
				DispatchQueue.main.async {
					AirLinkPortalOverlayManager.shared.triggerLaunch(
						fileName: filename,
						fileData: fileData
					)
					AirLinkNotchDropManager.shared.triggerReceivedFeedback(
						title: "Received from Android",
						subtitle: filename
					)
					AppDelegate.shared?.flashMenuBarIcon()
				}
			} else {
				print("AirLink Router: invalid file payload: \(json)")
			}

		case "incoming_call", "call_incoming", "call":
			print("[DEBUG] AirLink: Processing incoming call message: \(trimmed)")
			fflush(stdout)

			// 1. Forgiving JSON decoding via JSONDecoder
			var rawNumber = "Unknown Caller"
			var callerName = "Unknown Caller"

			if let callData = trimmed.data(using: .utf8),
			   let decoded = try? JSONDecoder().decode(IncomingCallPayload.self, from: callData) {
				rawNumber = decoded.resolvedNumber
				callerName = decoded.resolvedCallerName
				print("[DEBUG] AirLink: JSONDecoder successfully decoded call payload -> name='\(callerName)', number='\(rawNumber)'")
				fflush(stdout)
			} else {
				rawNumber = (json["number"] as? String)
					?? (json["phoneNumber"] as? String)
					?? (json["phone_number"] as? String)
					?? (json["caller"] as? String)
					?? (json["callerNumber"] as? String)
					?? "Unknown Caller"
				callerName = (json["name"] as? String)
					?? (json["callerName"] as? String)
					?? (json["caller_name"] as? String)
					?? rawNumber
				print("[DEBUG] AirLink: Fallback dictionary decoded call payload -> name='\(callerName)', number='\(rawNumber)'")
				fflush(stdout)
			}

			let deviceName = self.connectedDeviceName ?? "Android Phone"

			// 2. Main Thread Enforcement: All UI, alerts, and SwiftUI state updates must run on main thread
			DispatchQueue.main.async {
				print("[DEBUG] AirLink: Running incoming call alert presentation on main thread for '\(callerName)' (\(rawNumber))")
				fflush(stdout)

				// Update SwiftUI Model
				AirLinkModel.shared.connectedDeviceName = deviceName

				// Present Floating Alert View Controller
				IncomingNotificationAlertController.shared.presentIncomingCall(
					callerName: callerName,
					number: rawNumber,
					deviceName: deviceName
				)

				// Present Notch feedback
				AirLinkNotchDropManager.shared.triggerReceivedFeedback(
					title: "Incoming Call",
					subtitle: callerName != rawNumber ? "\(callerName) (\(rawNumber))" : rawNumber
				)

				// Flash menu bar icon
				AppDelegate.shared?.flashMenuBarIcon()

				// System notification post
				let content = UNMutableNotificationContent()
				content.title = "Incoming Call"
				content.subtitle = deviceName
				content.body = callerName != rawNumber ? "\(callerName) (\(rawNumber))" : "Calling: \(rawNumber)"
				content.sound = .default
				content.categoryIdentifier = "INCOMING_CALL"
				content.userInfo = ["phoneNumber": rawNumber]

				let request = UNNotificationRequest(
					identifier: "incoming_call_\(UUID().uuidString)",
					content: content,
					trigger: nil
				)
				UNUserNotificationCenter.current().add(request) { error in
					if let error {
						print("[DEBUG] AirLink: Failed to post call notification: \(error)")
					} else {
						print("[DEBUG] AirLink: Successfully scheduled incoming call notification!")
					}
					fflush(stdout)
				}
			}

		case "notification", "incoming_notification", "android_notification", "remote_notification":
			handleIncomingNotification(from: json)

		case "clipboard_image":
			if let base64 = (json["data"] as? String) ?? (json["image"] as? String),
			   !base64.isEmpty {
				AirLinkClipboardManager.shared.applyRemoteClipboardImage(base64: base64)
				DispatchQueue.main.async {
					AirLinkNotchDropManager.shared.triggerReceivedFeedback(
						title: "Image Copied",
						subtitle: "Ready to paste (Cmd+V)"
					)
				}
			}

		case "now_playing":
			let trackTitle = (json["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			let artist = (json["artist"] as? String) ?? (json["appName"] as? String) ?? "Android Media"
			let appName = json["appName"] as? String
			let isPlaying = (json["isPlaying"] as? Bool) ?? !trackTitle.isEmpty
			let artworkImage: NSImage? = {
				if let b64 = json["artwork"] as? String, !b64.isEmpty, let data = Data(base64Encoded: b64) {
					return NSImage(data: data)
				}
				return nil
			}()
			DispatchQueue.main.async {
				if trackTitle.isEmpty {
					AirLinkModel.shared.nowPlayingTitle = nil
					AirLinkModel.shared.nowPlayingArtist = nil
					AirLinkModel.shared.nowPlayingApp = nil
					AirLinkModel.shared.nowPlayingArtwork = nil
					AirLinkModel.shared.isMediaPlaying = false
				} else {
					AirLinkModel.shared.nowPlayingTitle = trackTitle
					AirLinkModel.shared.nowPlayingArtist = artist
					AirLinkModel.shared.nowPlayingApp = appName
					if let artworkImage {
						AirLinkModel.shared.nowPlayingArtwork = artworkImage
					}
					AirLinkModel.shared.isMediaPlaying = isPlaying
				}
			}

		case "audio_frame":
			if let pcmData = (json["data"] as? String) ?? (json["pcm"] as? String), !pcmData.isEmpty {
				MacAudioPlayer.shared.enqueuePCM(base64: pcmData)
			}

		case "audio_stream_stopped":
			DispatchQueue.main.async {
				AirLinkModel.shared.isMacAudioEnabled = false
				MacAudioPlayer.shared.stop()
				AirLinkNotchDropManager.shared.updateMusicPlaybackState(isPlaying: false)
			}

		case "uc_exit":
			let edge = (json["edge"] as? String) ?? "left"
			let normY = (json["y"] as? Double) ?? 0.5
			UniversalControlManager.shared.exitRemote(edge: edge, normalizedY: normY, notifyAndroid: false)

		case "disconnect", "client_disconnect":
			disconnectAllClients()

		case "handoff_url", "open_url":
			if let urlString = (json["url"] as? String) ?? (json["data"] as? String),
			   let url = URL(string: urlString),
			   let scheme = url.scheme?.lowercased(),
			   scheme == "http" || scheme == "https" {
				DispatchQueue.main.async {
					NSWorkspace.shared.open(url)
					AirLinkNotchDropManager.shared.triggerReceivedFeedback(
						title: "Opened Link",
						subtitle: url.host ?? urlString
					)
				}
			}

		case "battery", "battery_status", "battery_info":
			parseAndApplyBattery(from: json)

		case "camera_frame":
			let frameData = (json["data"] as? String)
				?? (json["frame"] as? String)
			if let frameData, !frameData.isEmpty {
				DispatchQueue.global(qos: .userInteractive).async {
					ContinuityCameraModel.shared.applyFrame(base64: frameData)
				}
			}

		case "frame", "video_frame", "screen_frame", "mirror_frame":
			let frameData = (json["data"] as? String)
				?? (json["frame"] as? String)
				?? (json["image"] as? String)
			if let frameData, !frameData.isEmpty {
				DispatchQueue.global(qos: .userInteractive).async {
					PhoneMirroringModel.shared.applyFrame(base64: frameData)
				}
			}

		case "mirror_stream", "stream_info", "video_stream":
			if let urlStr = (json["url"] as? String) ?? (json["streamUrl"] as? String) {
				print("AirLink Router: Received video stream URL: \(urlStr)")
				DispatchQueue.main.async {
					PhoneMirroringModel.shared.setStreamURL(urlStr)
				}
			} else if let port = (json["port"] as? Int) ?? (json["port"] as? String).flatMap(Int.init),
			          let ip = self.connectedDeviceIP ?? extractIP(from: connection) {
				let constructedURL = "http://\(ip):\(port)/video"
				print("AirLink Router: Constructed stream URL from port: \(constructedURL)")
				DispatchQueue.main.async {
					PhoneMirroringModel.shared.setStreamURL(constructedURL)
				}
			}

		case "ping":
			let pongJSON = "{\"type\":\"pong\"}"
			if let pongData = pongJSON.data(using: .utf8) {
				let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
				let context = NWConnection.ContentContext(identifier: "pongContext", metadata: [metadata])
				connection.send(content: pongData, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
			}
			return

		case "pong":
			return

		case "mirroring":
			let action = (json["action"] as? String)?.lowercased() ?? ""
			if action == "stop" {
				print("AirLink Router: Received mirroring stop action from phone, closing mirror window and unregistering monitors")
				fflush(stdout)
				DispatchQueue.main.async {
					PhoneMirroringWindowController.shared.closeMirroringWindow(notifyRemote: false)
					PhoneMirroringModel.shared.resetMirroringState()
				}
			} else if action == "start" {
				print("AirLink Router: Received mirroring start action from phone")
				fflush(stdout)
				DispatchQueue.main.async {
					PhoneMirroringWindowController.shared.showMirroringWindow()
				}
			}

		case "stop_mirroring", "stop_mirror", "mirror_stop":
			print("AirLink Router: Received stop_mirroring from phone, closing mirror window and resetting state")
			fflush(stdout)
			DispatchQueue.main.async {
				PhoneMirroringWindowController.shared.closeMirroringWindow(notifyRemote: false)
				PhoneMirroringModel.shared.resetMirroringState()
			}

		case "start_mirroring", "start_mirror":
			print("AirLink Router: Received start_mirroring from phone, opening mirror window")
			fflush(stdout)
			DispatchQueue.main.async {
				PhoneMirroringWindowController.shared.showMirroringWindow()
			}

		default:
			print("AirLink Router: unknown message type '\(type)' in JSON: \(json)")
		}
	}

	private func saveIncomingFile(filename: String, data: Data) {
		let folderPath = UserDefaults.standard.string(forKey: "AirLinkSaveFolderPath")
			?? (FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")).appendingPathComponent("AirLink").path
		DispatchQueue.global(qos: .userInitiated).async {
			let folderURL = URL(fileURLWithPath: folderPath)
			try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
			var destinationURL = folderURL.appendingPathComponent(filename)

			// Avoid collision
			var counter = 1
			let stem = (filename as NSString).deletingPathExtension
			let ext = (filename as NSString).pathExtension
			while FileManager.default.fileExists(atPath: destinationURL.path) {
				let newName = ext.isEmpty ? "\(stem)_\(counter)" : "\(stem)_\(counter).\(ext)"
				destinationURL = folderURL.appendingPathComponent(newName)
				counter += 1
			}

			do {
				try data.write(to: destinationURL)
				print("AirLink WebSocket: saved file to \(destinationURL.path)")
				DispatchQueue.main.async {
					AirLinkModel.shared.recentTransfers.insert(
						RecentTransferItem(
							id: UUID(),
							title: "Received: \(destinationURL.lastPathComponent)",
							subtitle: "Saved to \(folderURL.lastPathComponent)",
							timestamp: Date()
						),
						at: 0
					)
				}
			} catch {
				print("AirLink WebSocket: failed to save incoming file: \(error)")
			}
		}
	}

	// MARK: - Sending Data (Mac -> Android) with AES-256-GCM
	func sendMessage(json: String) {
		// Encrypt outgoing JSON payloads with AES-256-GCM if shared key is established
		let finalJSON: String
		if let plainData = json.data(using: .utf8),
		   let (envelopeStr, _) = AirLinkSecurityManager.shared.encryptEnvelope(data: plainData) {
			finalJSON = envelopeStr
		} else {
			finalJSON = json
		}

		guard let data = finalJSON.data(using: .utf8) else { return }
		let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
		let context = NWConnection.ContentContext(identifier: "textContext", metadata: [metadata])

		queue.async { [weak self] in
			guard let self = self else { return }
			let clientCount = self.connections.count
			if !json.contains("\"uc_move\"") {
				print("AirLink WebSocket: Dispatching message to \(clientCount) connected client(s): \(json)")
				fflush(stdout)
			}
			for connection in self.connections.values {
				connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { [weak self, weak connection] error in
					if let error = error {
						print("AirLink WebSocket send error: \(error)")
						if let connection = connection {
							self?.handleDisconnect(for: connection, reason: "Socket send error: \(error.localizedDescription)")
						}
					}
				})
			}
		}
	}

	/// Sends a remote command to ring the connected Android phone
	func ringPhone() {
		let payload: [String: Any] = ["type": "ring_phone"]
		if let data = try? JSONSerialization.data(withJSONObject: payload),
		   let json = String(data: data, encoding: .utf8) {
			sendMessage(json: json)
			print("AirLink: Dispatched ring_phone command over WebSocket")
			fflush(stdout)
		}
	}

	var hasActiveClient: Bool {
		queue.sync {
			if let activeConnection, case .ready = activeConnection.state {
				return true
			}
			return connections.values.contains { conn in
				if case .ready = conn.state { return true }
				return false
			}
		}
	}

	/// Reads dropped file URLs and sends each one on the active Android `NWConnection`.
	/// Returns true if at least one file was handed to the socket.
	@discardableResult
	func sendDroppedFiles(urls: [URL]) -> Bool {
		guard !urls.isEmpty else { return false }
		guard hasActiveClient else {
			print("AirLink WebSocket: drop ignored — no connected Android client")
			return false
		}
		var sentAny = false
		for url in urls {
			let accessed = url.startAccessingSecurityScopedResource()
			defer {
				if accessed {
					url.stopAccessingSecurityScopedResource()
				}
			}
			do {
				let fileData = try Data(contentsOf: url)
				sendFileToActiveClient(filename: url.lastPathComponent, data: fileData)
				sentAny = true
			} catch {
				print("AirLink WebSocket: failed to read dropped file '\(url.lastPathComponent)': \(error)")
			}
		}
		return sentAny
	}

	/// Encodes a file and writes it immediately to the active WebSocket client as Base64 JSON.
	func sendFileToActiveClient(filename: String, data: Data) {
		let base64String = data.base64EncodedString()
		let payload: [String: Any] = [
			"type": "file",
			"fileName": filename,
			"fileData": base64String,
			"filename": filename,
			"data": base64String
		]
		guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
		      let jsonString = String(data: jsonData, encoding: .utf8) else {
			print("AirLink WebSocket: failed to encode file payload for '\(filename)'")
			return
		}

		sendMessage(json: jsonString)
	}

	private func readyActiveConnection() -> NWConnection? {
		if let activeConnection, case .ready = activeConnection.state {
			return activeConnection
		}
		let ready = connections.values.first { conn in
			if case .ready = conn.state { return true }
			return false
		}
		activeConnection = ready
		return ready
	}

	func broadcastClipboard(text: String) {
		let payload: [String: Any] = [
			"type": "clipboard",
			"data": text
		]
		if let jsonData = try? JSONSerialization.data(withJSONObject: payload),
		   let jsonString = String(data: jsonData, encoding: .utf8) {
			sendMessage(json: jsonString)
			print("AirLink Sent: Clipboard")
		}
	}

	func broadcastFile(filename: String, data: Data) {
		sendFileToActiveClient(filename: filename, data: data)
	}

	// MARK: - NetServiceDelegate
	func netServiceDidPublish(_ sender: NetService) {
		print("AirLink WebSocket: Bonjour published \(sender.type) as \"\(sender.name)\" on port \(sender.port)")
		fflush(stdout)
	}

	func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
		print("AirLink WebSocket: Bonjour publish failed: \(errorDict)")
		fflush(stdout)
	}

	// MARK: - Pairing Response Sender with AES Key Exchange
	func sendPairingResponse(accepted: Bool, to connection: NWConnection, sharedKeyBase64: String? = nil, accountSecretBase64: String? = nil) {
		let type = accepted ? "pairing_accepted" : "pairing_rejected"
		let devName = self.connectedDeviceName ?? "Android Device"
		DispatchQueue.main.async {
			AirLinkModel.shared.logSecurityEvent(
				title: accepted ? "Session Connected" : "Connection Declined",
				detail: accepted ? "\(devName) • E2EE AES-256" : "Blocked or declined pairing attempt",
				isAlert: !accepted
			)
		}
		var payload: [String: Any] = ["type": type]
		if accepted, let key = sharedKeyBase64 {
			payload["key"] = key
			payload["encryption"] = "AES-256-GCM"
		}
		if accepted, let secret = accountSecretBase64 {
			payload["accountSecret"] = secret
		}
		guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
		let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
		let context = NWConnection.ContentContext(identifier: "pairingContext", metadata: [metadata])

		connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { error in
			if let error {
				print("AirLink WebSocket send \(type) error: \(error)")
			} else {
				print("AirLink WebSocket: sent '\(type)' to client (AES-256-GCM key exchanged: \(sharedKeyBase64 != nil))")
				fflush(stdout)
			}
		})
	}

	func netServiceDidStop(_ sender: NetService) {
		print("AirLink WebSocket: Bonjour service stopped")
		fflush(stdout)
	}

	func openDiscoveryWindowFor60s(onExpire: (() -> Void)? = nil) {
		DispatchQueue.main.async { [weak self] in
			guard let self = self else { return }
			self.discoveryWindowTimer?.cancel()
			self.isOpenForDiscovery = true
			self.refreshBonjourAccountTag()
			print("AirLink Discovery: Opened 60s Guest/New-Device visibility window")
			fflush(stdout)
			let work = DispatchWorkItem { [weak self] in
				self?.closeDiscoveryWindow()
				onExpire?()
			}
			self.discoveryWindowTimer = work
			DispatchQueue.main.asyncAfter(deadline: .now() + 60.0, execute: work)
		}
	}

	func closeDiscoveryWindow() {
		DispatchQueue.main.async { [weak self] in
			guard let self = self else { return }
			self.discoveryWindowTimer?.cancel()
			self.discoveryWindowTimer = nil
			self.isOpenForDiscovery = false
			self.refreshBonjourAccountTag()
			print("AirLink Discovery: Closed Guest/New-Device visibility window")
			fflush(stdout)
		}
	}

	private func startTxtRefreshTimerIfNeeded() {
		guard txtRefreshTimer == nil else { return }
		let timer = DispatchSource.makeTimerSource(queue: .main)
		timer.schedule(deadline: .now() + 60.0, repeating: 60.0)
		timer.setEventHandler { [weak self] in
			self?.refreshBonjourAccountTag()
		}
		timer.resume()
		txtRefreshTimer = timer
	}

	func refreshBonjourAccountTag() {
		DispatchQueue.main.async { [weak self] in
			guard let self = self, let service = self.bonjourService else { return }
			if let tagData = AirLinkAccountManager.shared.currentAccountTag().data(using: .utf8),
			   let openData = (self.isOpenForDiscovery ? "1" : "0").data(using: .utf8) {
				let txtData = NetService.data(fromTXTRecord: ["accountTag": tagData, "open": openData])
				service.setTXTRecord(txtData)
			}
		}
	}
}

// MARK: - Zero-Knowledge AirLink Account Manager (Phase 1)
final class AirLinkAccountManager {
	static let shared = AirLinkAccountManager()
	private let accountSecretDefaultsKey = "AirLinkAccountMasterSecret"
	private let accountNameDefaultsKey = "AirLinkAccountDisplayName"
	private let accountUsernameDefaultsKey = "AirLinkAccountUsername"

	private init() {}

	var hasAccount: Bool {
		guard let user = UserDefaults.standard.string(forKey: accountUsernameDefaultsKey),
		      !user.isEmpty,
		      let existing = UserDefaults.standard.string(forKey: accountSecretDefaultsKey),
		      Data(base64Encoded: existing)?.count == 32 else {
			return false
		}
		return true
	}

	var accountName: String {
		get { UserDefaults.standard.string(forKey: accountNameDefaultsKey) ?? (Host.current().localizedName ?? "My Mac") }
		set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: accountNameDefaultsKey) }
	}

	var accountUsername: String {
		get { UserDefaults.standard.string(forKey: accountUsernameDefaultsKey) ?? "" }
		set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), forKey: accountUsernameDefaultsKey) }
	}

	func signOut() {
		UserDefaults.standard.removeObject(forKey: accountSecretDefaultsKey)
		UserDefaults.standard.removeObject(forKey: accountUsernameDefaultsKey)
		UserDefaults.standard.removeObject(forKey: accountNameDefaultsKey)
		AirLinkWebSocketServer.shared.refreshBonjourAccountTag()
	}

	var accountSecretBase64: String {
		if let existing = UserDefaults.standard.string(forKey: accountSecretDefaultsKey),
		   Data(base64Encoded: existing)?.count == 32 {
			return existing
		}
		let key = SymmetricKey(size: .bits256)
		let b64 = key.withUnsafeBytes { Data($0).base64EncodedString() }
		UserDefaults.standard.set(b64, forKey: accountSecretDefaultsKey)
		return b64
	}

	var accountFingerprint: String {
		guard let data = Data(base64Encoded: accountSecretBase64) else { return "AL-0000-0000" }
		let digest = SHA256.hash(data: data)
		let hex = digest.prefix(4).map { String(format: "%02X", $0) }.joined()
		let part1 = hex.prefix(4)
		let part2 = hex.suffix(4)
		return "AL-\(part1)-\(part2)"
	}

	@discardableResult
	func regenerateAccount() -> String {
		let key = SymmetricKey(size: .bits256)
		let b64 = key.withUnsafeBytes { Data($0).base64EncodedString() }
		UserDefaults.standard.set(b64, forKey: accountSecretDefaultsKey)
		AirLinkWebSocketServer.shared.refreshBonjourAccountTag()
		return b64
	}

	func importAccountSecret(_ base64: String) -> Bool {
		let trimmed = base64.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let data = Data(base64Encoded: trimmed), data.count == 32 else { return false }
		UserDefaults.standard.set(trimmed, forKey: accountSecretDefaultsKey)
		AirLinkWebSocketServer.shared.refreshBonjourAccountTag()
		return true
	}

	/// Derives deterministic 256-bit account secret from Username/Email + Password using PBKDF2-HMAC-SHA256 (100,000 rounds),
	/// gated by Touch ID / Mac Password. Display Name is per-device; same Username/Email + Password matches Mac & Android!
	func signInOrCreateAccount(displayName: String, username: String, password: String, completion: @escaping (Bool) -> Void) {
		let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		let cleanDisplay = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !cleanUser.isEmpty, !password.isEmpty else {
			completion(false)
			return
		}
		authenticateWithBiometrics(reason: "Verify your identity for AirLink Account '\(cleanUser)'") { [weak self] ok in
			guard ok, let self = self else {
				completion(false)
				return
			}
			let salt = Data("AirLink-v1:\(cleanUser)".utf8)
			let passwordData = Data(password.utf8)
			var derived = Data(count: 32)
			let status = derived.withUnsafeMutableBytes { derivedBytes in
				salt.withUnsafeBytes { saltBytes in
					passwordData.withUnsafeBytes { passBytes in
						CCKeyDerivationPBKDF(
							CCPBKDFAlgorithm(kCCPBKDF2),
							passBytes.bindMemory(to: Int8.self).baseAddress,
							passwordData.count,
							saltBytes.bindMemory(to: UInt8.self).baseAddress,
							salt.count,
							CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
							100_000,
							derivedBytes.bindMemory(to: UInt8.self).baseAddress,
							32
						)
					}
				}
			}
			guard status == kCCSuccess else {
				completion(false)
				return
			}
			self.accountUsername = cleanUser
			self.accountName = cleanDisplay.isEmpty ? cleanUser : cleanDisplay
			UserDefaults.standard.set(derived.base64EncodedString(), forKey: self.accountSecretDefaultsKey)
			AirLinkWebSocketServer.shared.refreshBonjourAccountTag()
			completion(true)
		}
	}

	/// Prompts Touch ID (with automatic Mac Password fallback if biometrics aren't available or fail).
	func authenticateWithBiometrics(reason: String, completion: @escaping (Bool) -> Void) {
		let context = LAContext()
		var error: NSError?
		if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
			context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
				DispatchQueue.main.async {
					completion(success)
				}
			}
		} else {
			DispatchQueue.main.async {
				completion(true)
			}
		}
	}

	private var symmetricKey: SymmetricKey? {
		guard let data = Data(base64Encoded: accountSecretBase64) else { return nil }
		return SymmetricKey(data: data)
	}

	/// Rotating 5-minute HMAC tag for private mDNS discovery without leaking identity.
	func currentAccountTag() -> String {
		guard let key = symmetricKey else { return "" }
		let bucket = Int64(Date().timeIntervalSince1970) / 300
		let msg = Data("\(bucket)".utf8)
		let mac = HMAC<SHA256>.authenticationCode(for: msg, using: key)
		return mac.prefix(8).map { String(format: "%02x", $0) }.joined()
	}

	/// Verifies HMAC-SHA256(accountSecret, "\(deviceId):\(timestamp)") within +/- 120s.
	func verifyAccountProof(deviceId: String, timestamp: Int64, proofHex: String) -> Bool {
		guard let key = symmetricKey else { return false }
		let now = Int64(Date().timeIntervalSince1970)
		guard abs(now - timestamp) <= 120 else { return false }
		let msg = Data("\(deviceId):\(timestamp)".utf8)
		let expected = HMAC<SHA256>.authenticationCode(for: msg, using: key)
		let expectedHex = expected.map { String(format: "%02x", $0) }.joined()
		return expectedHex.lowercased() == proofHex.lowercased()
	}
}

// MARK: - Pairing & Trusted Devices Manager
final class AirLinkPairingManager {
	static let shared = AirLinkPairingManager()
	private let trustedDevicesKey = "AirLinkTrustedDeviceIds"
	private let trustedNamesKey = "AirLinkTrustedDeviceNames"

	func isDeviceTrusted(id: String) -> Bool {
		let trusted = UserDefaults.standard.stringArray(forKey: trustedDevicesKey) ?? []
		return trusted.contains(id)
	}

	func trustedDevices() -> [(id: String, name: String)] {
		let ids = UserDefaults.standard.stringArray(forKey: trustedDevicesKey) ?? []
		let names = UserDefaults.standard.dictionary(forKey: trustedNamesKey) as? [String: String] ?? [:]
		return ids.map { ($0, names[$0] ?? $0) }
	}

	func trustDevice(id: String, name: String? = nil) {
		var trusted = UserDefaults.standard.stringArray(forKey: trustedDevicesKey) ?? []
		if !trusted.contains(id) {
			trusted.append(id)
			UserDefaults.standard.set(trusted, forKey: trustedDevicesKey)
			print("AirLink Pairing: Saved deviceId '\(id)' to trusted devices in UserDefaults")
			fflush(stdout)
		}
		if let name, !name.isEmpty {
			var names = UserDefaults.standard.dictionary(forKey: trustedNamesKey) as? [String: String] ?? [:]
			names[id] = name
			UserDefaults.standard.set(names, forKey: trustedNamesKey)
		}
	}

	func removeTrustedDevice(id: String) {
		var trusted = UserDefaults.standard.stringArray(forKey: trustedDevicesKey) ?? []
		trusted.removeAll { $0 == id }
		UserDefaults.standard.set(trusted, forKey: trustedDevicesKey)
		var names = UserDefaults.standard.dictionary(forKey: trustedNamesKey) as? [String: String] ?? [:]
		names.removeValue(forKey: id)
		UserDefaults.standard.set(names, forKey: trustedNamesKey)
	}
}

// MARK: - Mac Clipboard Monitor
final class AirLinkClipboardManager {
	static let shared = AirLinkClipboardManager()

	private var lastChangeCount: Int
	private var lastCopiedText: String = ""
	private var lastSentString: String = ""
	private var timer: Timer?
	private var remoteWrittenChangeCount: Int = -1

	private init() {
		self.lastChangeCount = NSPasteboard.general.changeCount
	}

	func startMonitoring() {
		guard timer == nil else { return }
		DispatchQueue.main.async {
			self.lastChangeCount = NSPasteboard.general.changeCount
			let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
				self?.checkPasteboard()
			}
			RunLoop.main.add(timer, forMode: .common)
			self.timer = timer
			print("AirLink Clipboard: monitoring active (1.0s interval)")
		}
	}

	func stopMonitoring() {
		DispatchQueue.main.async {
			self.timer?.invalidate()
			self.timer = nil
			print("AirLink Clipboard: monitoring stopped")
		}
	}

	private func checkPasteboard() {
		let currentCount = NSPasteboard.general.changeCount
		guard currentCount != lastChangeCount else { return }
		lastChangeCount = currentCount

		// Prevent echo loop when receiving remote clipboard payload
		if currentCount == remoteWrittenChangeCount {
			return
		}

		if let copiedText = NSPasteboard.general.string(forType: .string),
		   !copiedText.isEmpty {
			guard copiedText != lastSentString, copiedText != lastCopiedText else { return }
			lastCopiedText = copiedText
			lastSentString = copiedText

			let payload: [String: Any] = [
				"type": "clipboard",
				"data": copiedText
			]
			if let jsonData = try? JSONSerialization.data(withJSONObject: payload),
			   let jsonString = String(data: jsonData, encoding: .utf8) {
				AirLinkWebSocketServer.shared.sendMessage(json: jsonString)
				print("AirLink Sent: Clipboard (\(copiedText.count) chars)")
				fflush(stdout)
			}
			return
		}

		// Check for copied image on Mac pasteboard
		if let image = NSImage(pasteboard: NSPasteboard.general),
		   let tiff = image.tiffRepresentation,
		   let bitmap = NSBitmapImageRep(data: tiff),
		   let jpegData = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8]),
		   jpegData.count <= 2_500_000 {
			let b64 = jpegData.base64EncodedString()
			guard b64 != lastSentString else { return }
			lastSentString = b64
			let payload: [String: Any] = [
				"type": "clipboard_image",
				"data": b64
			]
			if let jsonData = try? JSONSerialization.data(withJSONObject: payload),
			   let jsonString = String(data: jsonData, encoding: .utf8) {
				AirLinkWebSocketServer.shared.sendMessage(json: jsonString)
				print("AirLink Sent: Clipboard Image (\(jpegData.count) bytes)")
				fflush(stdout)
			}
		}
	}

	func applyRemoteClipboardImage(base64: String) {
		DispatchQueue.main.async {
			guard let data = Data(base64Encoded: base64),
			      let image = NSImage(data: data) else { return }
			let pasteboard = NSPasteboard.general
			pasteboard.clearContents()
			pasteboard.writeObjects([image])
			self.remoteWrittenChangeCount = pasteboard.changeCount
			self.lastChangeCount = pasteboard.changeCount
			print("AirLink Clipboard: wrote remote image (\(data.count) bytes) to NSPasteboard")
			fflush(stdout)
		}
	}

	/// Writes remote clipboard text received from Android to the macOS system clipboard.
	func applyRemoteClipboard(text: String) {
		DispatchQueue.main.async {
			guard !text.isEmpty else { return }
			// Loop prevention: check against last sent or copied string to avoid echo loops
			guard text != self.lastSentString && text != self.lastCopiedText else {
				print("AirLink Clipboard: skipping remote text (already in sync/preventing echo loop)")
				return
			}
			print("AirLink Clipboard: writing remote text to local NSPasteboard (\(text.count) chars)")
			fflush(stdout)

			self.lastCopiedText = text
			self.lastSentString = text

			// Safe NSPasteboard write
			let pasteboard = NSPasteboard.general
			pasteboard.clearContents()
			pasteboard.setString(text, forType: .string)

			self.remoteWrittenChangeCount = pasteboard.changeCount
			self.lastChangeCount = pasteboard.changeCount

			// Show in Recent Transfers list
			let preview = text.prefix(35) + (text.count > 35 ? "..." : "")
			AirLinkModel.shared.recentTransfers.insert(
				RecentTransferItem(
					id: UUID(),
					title: "Universal Clipboard",
					subtitle: "Synced: \"\(preview)\"",
					timestamp: Date()
				),
				at: 0
			)
		}
	}
}

// MARK: - AES-256-GCM Security Manager
final class AirLinkSecurityManager {
	static let shared = AirLinkSecurityManager()

	private(set) var activeSymmetricKey: SymmetricKey?
	private let keyLock = NSLock()

	/// Generates or retrieves a 256-bit symmetric key for a given deviceId
	func getOrCreateKey(for deviceId: String) -> (key: SymmetricKey, base64: String) {
		keyLock.lock()
		defer { keyLock.unlock() }

		let userDefaultsKey = "AirLink_AES_Key_\(deviceId)"
		if let existingBase64 = UserDefaults.standard.string(forKey: userDefaultsKey),
		   let keyData = Data(base64Encoded: existingBase64),
		   keyData.count == 32 {
			let key = SymmetricKey(data: keyData)
			self.activeSymmetricKey = key
			return (key, existingBase64)
		}

		// Generate a new 256-bit (32 bytes) random symmetric key
		let newKey = SymmetricKey(size: .bits256)
		let keyData = newKey.withUnsafeBytes { Data($0) }
		let base64String = keyData.base64EncodedString()
		UserDefaults.standard.set(base64String, forKey: userDefaultsKey)
		self.activeSymmetricKey = newKey
		print("AirLink Security: Generated new AES-256-GCM key for device '\(deviceId)'")
		fflush(stdout)
		return (newKey, base64String)
	}

	func setActiveKey(base64: String) {
		keyLock.lock()
		defer { keyLock.unlock() }
		guard let keyData = Data(base64Encoded: base64), keyData.count == 32 else { return }
		self.activeSymmetricKey = SymmetricKey(data: keyData)
		print("AirLink Security: Set active AES-256-GCM key from client handshake")
		fflush(stdout)
	}

	func clearActiveKey() {
		keyLock.lock()
		defer { keyLock.unlock() }
		self.activeSymmetricKey = nil
	}

	/// Encrypts plaintext data using AES-256-GCM and formats it for cross-platform Android compatibility
	func encryptEnvelope(data: Data) -> (jsonString: String, combined: Data)? {
		keyLock.lock()
		guard let key = activeSymmetricKey else {
			keyLock.unlock()
			return nil
		}
		keyLock.unlock()

		do {
			let sealedBox = try AES.GCM.seal(data, using: key)
			let ivBase64 = Data(sealedBox.nonce).base64EncodedString()
			let cipherAndTag = sealedBox.ciphertext + sealedBox.tag
			let combinedData = sealedBox.combined ?? (Data(sealedBox.nonce) + cipherAndTag)
			let envelope: [String: Any] = [
				"type": "encrypted",
				"iv": ivBase64,
				"data": cipherAndTag.base64EncodedString(),
				"payload": combinedData.base64EncodedString()
			]
			if let envelopeData = try? JSONSerialization.data(withJSONObject: envelope),
			   let envelopeStr = String(data: envelopeData, encoding: .utf8) {
				return (envelopeStr, combinedData)
			}
			return nil
		} catch {
			print("AirLink Security: Encryption failed: \(error)")
			return nil
		}
	}

	/// Encrypts plaintext data using AES-256-GCM
	func encrypt(data: Data) -> Data? {
		keyLock.lock()
		guard let key = activeSymmetricKey else {
			keyLock.unlock()
			return nil
		}
		keyLock.unlock()

		do {
			let sealedBox = try AES.GCM.seal(data, using: key)
			return sealedBox.combined
		} catch {
			print("AirLink Security: Encryption failed: \(error)")
			return nil
		}
	}

	/// Decrypts AES-256-GCM combined data (nonce + ciphertext + tag)
	func decrypt(combinedData: Data) -> Data? {
		keyLock.lock()
		guard let key = activeSymmetricKey else {
			keyLock.unlock()
			print("[DEBUG] AirLinkSecurityManager: Decryption skipped — no active symmetric key")
			fflush(stdout)
			return nil
		}
		keyLock.unlock()

		var payload = combinedData
		// Android AirLinkCrypto prepends 4-byte MAGIC "AENC" (0x41, 0x45, 0x4E, 0x43)
		if payload.count >= 4 &&
		   payload[0] == 0x41 && payload[1] == 0x45 && payload[2] == 0x4E && payload[3] == 0x43 {
			payload = payload.subdata(in: 4..<payload.count)
		}

		// A valid AES-GCM sealed box must have at least 28 bytes (12 bytes nonce + 16 bytes tag)
		guard payload.count >= 28 else {
			print("[DEBUG] AirLinkSecurityManager: Decryption failed — payload too short (\(payload.count) bytes < 28 bytes minimum)")
			fflush(stdout)
			return nil
		}

		do {
			let sealedBox = try AES.GCM.SealedBox(combined: payload)
			let decrypted = try AES.GCM.open(sealedBox, using: key)
			print("[DEBUG] AirLinkSecurityManager: AES.GCM open succeeded (\(decrypted.count) decrypted bytes)")
			fflush(stdout)
			return decrypted
		} catch {
			print("[DEBUG] AirLinkSecurityManager: AES.GCM.open error: \(error.localizedDescription)")
			fflush(stdout)
			return nil
		}
	}
}
