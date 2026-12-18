//
//  AirLinkNotchDrop.swift
//  AirLink
//
//  Dynamic Island UI (NotchNook style) for macOS AirLink:
//  - Borderless, transparent NSPanel anchored to absolute top-center at .popUpMenu level.
//  - Permanent resting hit box (300x60) with ignoresMouseEvents = false for reliable drag capture.
//  - Flat top edge (0 radius) and rounded bottom corners (24 radius) to merge with hardware notch.
//  - Invisible resting state via Color.clear (no opacity(0) bugs) maintaining hit testing.
//  - Expanded state: 400x120 NotchNook split layout (Left: Files Tray, Right: Connected Device box).
//  - Fluid Apple-style spring animation pulling downward from the top bezel.
//

import AppKit
import Foundation
import SwiftUI

// MARK: - Notch Geometry Shape (Flared Concave Top Ears, Rounded Bottom Corners)
struct NotchShape: Shape {
	var topEarRadius: CGFloat = 14
	var bottomRadius: CGFloat = 24

	var animatableData: AnimatablePair<CGFloat, CGFloat> {
		get { AnimatablePair(topEarRadius, bottomRadius) }
		set {
			topEarRadius = newValue.first
			bottomRadius = newValue.second
		}
	}

	func path(in rect: CGRect) -> Path {
		var path = Path()
		let ear = min(topEarRadius, rect.height / 3, rect.width / 6)
		let br = min(bottomRadius, max(0, rect.height - ear), max(0, (rect.width - 2 * ear) / 2))
		let bodyMinX = rect.minX + ear
		let bodyMaxX = rect.maxX - ear

		// Top edge from top-left ear tip to top-right ear tip
		path.move(to: CGPoint(x: rect.minX, y: rect.minY))
		path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
		// Concave flared top-right corner
		path.addQuadCurve(
			to: CGPoint(x: bodyMaxX, y: rect.minY + ear),
			control: CGPoint(x: bodyMaxX, y: rect.minY)
		)
		// Right wall down to bottom-right rounded corner
		path.addLine(to: CGPoint(x: bodyMaxX, y: rect.maxY - br))
		path.addArc(
			center: CGPoint(x: bodyMaxX - br, y: rect.maxY - br),
			radius: br,
			startAngle: .degrees(0),
			endAngle: .degrees(90),
			clockwise: false
		)
		// Bottom edge
		path.addLine(to: CGPoint(x: bodyMinX + br, y: rect.maxY))
		// Bottom-left rounded corner
		path.addArc(
			center: CGPoint(x: bodyMinX + br, y: rect.maxY - br),
			radius: br,
			startAngle: .degrees(90),
			endAngle: .degrees(180),
			clockwise: false
		)
		// Left wall up to top-left concave ear
		path.addLine(to: CGPoint(x: bodyMinX, y: rect.minY + ear))
		path.addQuadCurve(
			to: CGPoint(x: rect.minX, y: rect.minY),
			control: CGPoint(x: bodyMinX, y: rect.minY)
		)
		path.closeSubpath()
		return path
	}
}

// MARK: - Notch Drop State
final class NotchDropState: ObservableObject {
	static let shared = NotchDropState()

	@Published var isExpanded: Bool = false
	@Published var isSuccess: Bool = false
	@Published var isReceived: Bool = false
	@Published var isPairingRequest: Bool = false
	@Published var isMusicPlayingMode: Bool = false
	@Published var activeTab: Int = 0 // 0: Actions & Drop, 1: Now Playing
	@Published var pairingDeviceName: String = ""
	@Published var pairingDeviceId: String = ""
	@Published var activeFileName: String? = nil
	@Published var feedbackTitle: String = "Sent to Android"
	@Published var feedbackSubtitle: String? = nil

	var onAcceptPairing: (() -> Void)?
	var onDeclinePairing: (() -> Void)?

	private init() {}
}

// MARK: - Notch Drop SwiftUI View
struct NotchDropContentView: View {
	@ObservedObject var state = NotchDropState.shared
	@ObservedObject var model = AirLinkModel.shared

	private let springAnimation = Animation.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)

	private var currentWidth: CGFloat {
		guard state.isExpanded else { return 300 }
		if state.activeTab == 1 && !state.isPairingRequest && !state.isReceived {
			return 360
		}
		return 560
	}

	private var currentHeight: CGFloat {
		guard state.isExpanded else { return 60 }
		if state.activeTab == 1 && !state.isPairingRequest && !state.isReceived {
			return 152
		}
		return 148
	}

	var body: some View {
		ZStack(alignment: .top) {
			// Root notch shape: pure hardware #000000 with zero outer stroke or shadow halo
			notchBackground(
				width: currentWidth,
				height: currentHeight,
				isExpanded: state.isExpanded
			)
			.contentShape(Rectangle())
			.overlay(
				Group {
					if state.isExpanded {
						if state.isPairingRequest {
							pairingView
								.transition(.opacity.combined(with: .scale(scale: 0.96)))
						} else if state.isReceived {
							notificationBannerView
								.transition(.opacity.combined(with: .scale(scale: 0.96)))
						} else {
							expandedView
								.transition(.opacity.combined(with: .scale(scale: 0.96)))
						}
					}
				}
			)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		.ignoresSafeArea()
		.animation(springAnimation, value: state.isExpanded)
		.animation(springAnimation, value: state.isSuccess)
		.animation(springAnimation, value: state.isReceived)
		.animation(springAnimation, value: state.isPairingRequest)
		.animation(springAnimation, value: state.activeTab)
	}

	@ViewBuilder
	private func notchBackground(width: CGFloat, height: CGFloat, isExpanded: Bool) -> some View {
		NotchShape(topEarRadius: 18, bottomRadius: 26)
			.fill(isExpanded ? Color(.displayP3, red: 0, green: 0, blue: 0, opacity: 1) : Color.clear)
			.frame(width: width, height: height)
	}

	// MARK: - Arriving Notification Banner inside Notch
	private var notificationBannerView: some View {
		HStack(spacing: 14) {
			ZStack {
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.fill(Color.white.opacity(0.10))
					.frame(width: 44, height: 44)
				Image(systemName: "bell.badge.fill")
					.font(.system(size: 19, weight: .semibold))
					.foregroundColor(.white)
			}

			VStack(alignment: .leading, spacing: 3) {
				Text(state.feedbackTitle.isEmpty ? "Notification" : state.feedbackTitle)
					.font(.system(size: 14, weight: .bold, design: .rounded))
					.foregroundColor(.white)
					.lineLimit(1)
					.truncationMode(.tail)
				if let sub = state.feedbackSubtitle, !sub.isEmpty {
					Text(sub)
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(.white.opacity(0.72))
						.lineLimit(2)
						.truncationMode(.tail)
				}
			}

			Spacer(minLength: 0)
		}
		.padding(.top, 38)
		.padding(.bottom, 14)
		.padding(.horizontal, 26)
	}

	// MARK: - Expanded Compact Pure-Black BoringNotch Layout
	private var expandedView: some View {
		VStack(spacing: 10) {
			// Top Header Row flanking the physical hardware notch
			HStack(spacing: 8) {
				HStack(spacing: 6) {
					tabIconButton(icon: "square.grid.2x2.fill", isSelected: state.activeTab == 0) {
						state.activeTab = 0
					}
					tabIconButton(icon: "music.note", isSelected: state.activeTab == 1) {
						state.activeTab = 1
					}
					if state.activeTab == 0 {
						Circle()
							.fill(model.connectedDeviceName != nil ? Color.green : Color.orange)
							.frame(width: 6, height: 6)
							.padding(.leading, 4)
						Text(model.connectedDeviceName ?? "Waiting")
							.font(.system(size: 11, weight: .semibold, design: .rounded))
							.foregroundColor(.white.opacity(0.85))
							.lineLimit(1)
					}
				}

				Spacer(minLength: 0)

				if state.activeTab == 0 {
					if model.connectedDeviceName != nil, let battery = model.batteryLevel {
						HStack(spacing: 5) {
							Text("\(battery)%")
								.font(.system(size: 11, weight: .bold, design: .rounded))
								.foregroundColor(.white)
							Image(systemName: model.batteryIconName)
								.font(.system(size: 13, weight: .semibold))
								.foregroundColor(model.batteryColor)
						}
					} else {
						Text("AirLink")
							.font(.system(size: 11, weight: .semibold, design: .rounded))
							.foregroundColor(.white.opacity(0.5))
					}
				}
			}
			.frame(height: 26)

			// Compact Middle Row
			if state.activeTab == 0 {
				HStack(spacing: 10) {
					actionsDashedBox
					dropDashedBox
				}
				.frame(maxHeight: .infinity)
			} else {
				musicNotchContent
					.frame(maxHeight: .infinity)
			}
		}
		.padding(.top, 8)
		.padding(.bottom, 12)
		.padding(.horizontal, 26)
	}

	private func tabIconButton(icon: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: icon)
				.font(.system(size: 11, weight: .semibold))
				.foregroundColor(isSelected ? .white : .white.opacity(0.5))
				.frame(width: 24, height: 24)
				.background(
					Circle()
						.fill(isSelected ? Color.white.opacity(0.18) : Color.white.opacity(0.08))
				)
		}
		.buttonStyle(.plain)
	}

	private var actionsDashedBox: some View {
		HStack(spacing: 12) {
			notchActionCircle(icon: "bell.fill", label: "Ring", active: false) {
				model.ringPhone()
			}
			notchActionCircle(icon: "iphone.gen3", label: "Mirror", active: false) {
				PhoneMirroringWindowController.shared.showMirroringWindow()
			}
			notchActionCircle(icon: "video.fill", label: "Camera", active: false) {
				ContinuityCameraWindowController.shared.showCameraWindow()
			}
			notchActionCircle(icon: "waveform", label: "Audio", active: model.isMacAudioEnabled) {
				model.toggleMacAudio()
			}
		}
		.padding(.horizontal, 14)
		.frame(maxHeight: .infinity)
		.background(
			RoundedRectangle(cornerRadius: 16, style: .continuous)
				.strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
				.foregroundColor(Color.white.opacity(0.15))
		)
	}

	private func notchActionCircle(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			VStack(spacing: 5) {
				ZStack {
					Circle()
						.fill(active ? Color.green.opacity(0.28) : Color.white.opacity(0.12))
						.frame(width: 34, height: 34)
					Image(systemName: icon)
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(active ? .green : .white)
				}
				Text(label)
					.font(.system(size: 10, weight: .medium, design: .rounded))
					.foregroundColor(.white.opacity(0.85))
					.lineLimit(1)
			}
		}
		.buttonStyle(.plain)
	}

	private var dropDashedBox: some View {
		let isFeedback = state.isSuccess || state.isReceived
		let iconName = state.isSuccess
			? "checkmark.circle.fill"
			: (state.isReceived ? "arrow.down.circle.fill" : "tray.and.arrow.down")
		let titleText = state.isSuccess
			? "Sent!"
			: (state.isReceived ? (state.feedbackTitle.isEmpty ? "Received!" : state.feedbackTitle) : "Drop files here")

		return VStack(spacing: 6) {
			Image(systemName: iconName)
				.font(.system(size: 20, weight: .medium))
				.foregroundColor(isFeedback ? .green : .white.opacity(0.7))
			Text(titleText)
				.font(.system(size: 12, weight: .semibold, design: .rounded))
				.foregroundColor(isFeedback ? .white : .white.opacity(0.7))
				.lineLimit(1)
				.truncationMode(.tail)
		}
		.padding(.horizontal, 12)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(
			RoundedRectangle(cornerRadius: 16, style: .continuous)
				.fill(isFeedback ? Color.green.opacity(0.12) : Color.clear)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 16, style: .continuous)
				.strokeBorder(style: StrokeStyle(lineWidth: 1, dash: isFeedback ? [] : [5, 4]))
				.foregroundColor(isFeedback ? Color.green.opacity(0.6) : Color.white.opacity(0.15))
		)
	}

	private var musicNotchContent: some View {
		let hasTrack = (model.nowPlayingTitle?.isEmpty == false)
		let title = hasTrack ? (model.nowPlayingTitle ?? "") : "No Music Playing"
		let artist = hasTrack ? (model.nowPlayingArtist ?? "Android Media") : (model.connectedDeviceName ?? "Play music on phone")
		let sourceLabel: String = {
			let pkg = (model.nowPlayingApp ?? "").lowercased()
			if pkg.contains("youtube") { return "YouTube" }
			if pkg.contains("spotify") { return "Spotify" }
			if pkg.contains("apple") || pkg.contains("music") { return "Music" }
			return "Android"
		}()

		return VStack(spacing: 10) {
			HStack(alignment: .top, spacing: 12) {
				VStack(spacing: 4) {
					ZStack {
						RoundedRectangle(cornerRadius: 8, style: .continuous)
							.fill(Color.white.opacity(0.10))
							.frame(width: 72, height: 46)
						if hasTrack, let artwork = model.nowPlayingArtwork {
							Image(nsImage: artwork)
								.resizable()
								.aspectRatio(contentMode: .fill)
								.frame(width: 72, height: 46)
								.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
						} else {
							Image(systemName: hasTrack ? "music.note" : "music.note.list")
								.font(.system(size: 16, weight: .semibold))
								.foregroundColor(hasTrack ? .white : .white.opacity(0.45))
						}
					}

					if hasTrack {
						HStack(spacing: 4) {
							Image(systemName: sourceLabel == "YouTube" ? "play.rectangle.fill" : "music.note")
								.font(.system(size: 9, weight: .bold))
								.foregroundColor(sourceLabel == "YouTube" ? .red : (sourceLabel == "Spotify" ? .green : .white.opacity(0.7)))
							Text(sourceLabel)
								.font(.system(size: 10, weight: .semibold, design: .rounded))
								.foregroundColor(sourceLabel == "YouTube" ? .red.opacity(0.9) : .white.opacity(0.7))
						}
					}
				}

				VStack(alignment: .leading, spacing: 3) {
					Text(title)
						.font(.system(size: 13, weight: .semibold, design: .rounded))
						.foregroundColor(hasTrack ? .white : .white.opacity(0.6))
						.lineLimit(1)
						.truncationMode(.tail)
					Text(artist)
						.font(.system(size: 11, weight: .medium))
						.foregroundColor(.white.opacity(0.55))
						.lineLimit(1)
						.truncationMode(.tail)
				}
				.padding(.top, 2)

				Spacer(minLength: 0)
			}

			HStack(spacing: 38) {
				Button { model.sendMediaCommand("previous") } label: {
					Image(systemName: "gobackward.5")
						.font(.system(size: 16, weight: .semibold))
						.foregroundColor(hasTrack ? .white.opacity(0.85) : .white.opacity(0.35))
				}
				.buttonStyle(.plain)
				.disabled(!hasTrack)

				Button { model.sendMediaCommand("play_pause") } label: {
					Image(systemName: model.isMediaPlaying ? "pause.fill" : "play.fill")
						.font(.system(size: 20, weight: .bold))
						.foregroundColor(hasTrack ? .white.opacity(0.9) : .white.opacity(0.35))
				}
				.buttonStyle(.plain)
				.disabled(!hasTrack)

				Button { model.sendMediaCommand("next") } label: {
					Image(systemName: "goforward.5")
						.font(.system(size: 16, weight: .semibold))
						.foregroundColor(hasTrack ? .white.opacity(0.85) : .white.opacity(0.35))
				}
				.buttonStyle(.plain)
				.disabled(!hasTrack)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	// MARK: - Pairing Request Layout
	private var pairingView: some View {
		HStack(spacing: 12) {
			// Left Side: Device information
			VStack(alignment: .leading, spacing: 3) {
				HStack(spacing: 5) {
					Circle()
						.fill(Color.blue)
						.frame(width: 7, height: 7)
					Text("Pairing Request")
						.font(.system(size: 10, weight: .bold, design: .rounded))
						.foregroundColor(.blue)
						.textCase(.uppercase)
					Spacer(minLength: 0)
				}

				Text(state.pairingDeviceName.isEmpty ? "Android Device" : state.pairingDeviceName)
					.font(.system(size: 13, weight: .bold, design: .rounded))
					.foregroundColor(.white)
					.lineLimit(1)
					.truncationMode(.tail)

				Text("wants to connect")
					.font(.system(size: 10, weight: .medium))
					.foregroundColor(.white.opacity(0.65))
					.lineLimit(1)
			}
			.padding(.horizontal, 12)
			.padding(.vertical, 8)
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
			.background(
				RoundedRectangle(cornerRadius: 14, style: .continuous)
					.fill(Color(white: 0.1))
			)

			// Right Side: Accept & Decline buttons
			HStack(spacing: 8) {
				Button(action: {
					state.onDeclinePairing?()
				}) {
					Text("Decline")
						.font(.system(size: 11, weight: .semibold, design: .rounded))
						.foregroundColor(.white.opacity(0.85))
						.frame(maxWidth: .infinity, maxHeight: .infinity)
						.background(
							RoundedRectangle(cornerRadius: 12, style: .continuous)
								.fill(Color.red.opacity(0.2))
						)
						.overlay(
							RoundedRectangle(cornerRadius: 12, style: .continuous)
								.stroke(Color.red.opacity(0.6), lineWidth: 1)
						)
				}
				.buttonStyle(.plain)

				Button(action: {
					state.onAcceptPairing?()
				}) {
					Text("Accept")
						.font(.system(size: 11, weight: .bold, design: .rounded))
						.foregroundColor(.white)
						.frame(maxWidth: .infinity, maxHeight: .infinity)
						.background(
							RoundedRectangle(cornerRadius: 12, style: .continuous)
								.fill(Color.green)
						)
				}
				.buttonStyle(.plain)
			}
			.frame(width: 140)
			.frame(maxHeight: .infinity)
		}
		.padding(.top, 34)
		.padding(.bottom, 12)
		.padding(.horizontal, 14)
	}
}

// MARK: - Zero-Latency AppKit Drag Destination View
final class NotchDropContainerView: NSView {
	var onDragEntered: (() -> Void)?
	var onDragExited: (() -> Void)?
	var onDropURLs: (([URL]) -> Void)?

	override init(frame: NSRect) {
		super.init(frame: frame)
		setupDrag()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		setupDrag()
	}

	private func setupDrag() {
		registerForDraggedTypes([
			.fileURL,
			NSPasteboard.PasteboardType("NSFilenamesPboardType")
		])
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		let result = super.hitTest(point)
		return result ?? self
	}

	// Instant millisecond trigger: synchronous callback on main thread
	override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
		let pboard = sender.draggingPasteboard
		if pboard.canReadItem(withDataConformingToTypes: [NSPasteboard.PasteboardType.fileURL.rawValue]) ||
		   pboard.types?.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")) == true {
			onDragEntered?()
			return .copy
		}
		return []
	}

	override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
		return .copy
	}

	override func draggingExited(_ sender: (any NSDraggingInfo)?) {
		onDragExited?()
	}

	override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
		return true
	}

	override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
		let pboard = sender.draggingPasteboard

		var urls: [URL] = []
		if let fileURLs = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
			urls = fileURLs
		} else if let paths = pboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
			urls = paths.map { URL(fileURLWithPath: $0) }
		}

		guard !urls.isEmpty else {
			onDragExited?()
			return false
		}

		// Process .fileURL immediately — no device selection UI.
		onDropURLs?(urls)
		return true
	}
}

// MARK: - Notch Drop Window Manager
final class AirLinkNotchDropManager: NSObject {
	static let shared = AirLinkNotchDropManager()

	private var panel: NSPanel?
	private var containerView: NotchDropContainerView?
	private var hostingView: NSHostingView<NotchDropContentView>?

	// Permanent resting hit box: width 300, height 60 anchored to top-center
	private let restingWidth: CGFloat = 300
	private let restingHeight: CGFloat = 60

	// Expanded: BoringNotch-style Dynamic Island dimensions
	private let expandedWidth: CGFloat = 560
	private let expandedHeight: CGFloat = 148

	private var collapseWorkItem: DispatchWorkItem?
	private var feedbackWorkItem: DispatchWorkItem?
	private var hoverTimer: Timer?
	private var isPointerInside: Bool = false
	private var isDraggingOver: Bool = false
	private var lastCollapseTime: Date = .distantPast

	private override init() {
		super.init()
	}

	func setup() {
		guard panel == nil else { return }

		let panel = NSPanel(
			contentRect: NSRect(x: 0, y: 0, width: restingWidth, height: restingHeight),
			styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)

		panel.isOpaque = false
		panel.backgroundColor = .clear
		panel.hasShadow = false
		panel.hidesOnDeactivate = false
		panel.canHide = false
		panel.level = .popUpMenu // Always on top of menu bar and hardware notch
		panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
		panel.isMovable = false
		panel.isMovableByWindowBackground = false
		panel.ignoresMouseEvents = false // Ensure mouse and drag events are detected

		updateFrame(panel: panel, width: restingWidth, height: restingHeight)

		let container = NotchDropContainerView(frame: NSRect(x: 0, y: 0, width: restingWidth, height: restingHeight))
		container.autoresizingMask = [.width, .height]

		let hosting = NSHostingView(rootView: NotchDropContentView())
		hosting.frame = container.bounds
		hosting.autoresizingMask = [.width, .height]

		container.addSubview(hosting)
		panel.contentView = container

		self.panel = panel
		self.containerView = container
		self.hostingView = hosting

		container.onDragEntered = { [weak self] in
			self?.isDraggingOver = true
			self?.isPointerInside = true
			self?.expandNotch()
		}

		container.onDragExited = { [weak self] in
			self?.isDraggingOver = false
			self?.isPointerInside = false
			if NotchDropState.shared.isMusicPlayingMode {
				withAnimation(.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)) {
					NotchDropState.shared.activeTab = 1
				}
			} else if !NotchDropState.shared.isPairingRequest {
				self?.collapseNotch()
			}
		}

		container.onDropURLs = { [weak self] urls in
			self?.isDraggingOver = false
			self?.handleDroppedFiles(urls: urls)
		}

		startHoverMonitor()

		panel.orderFrontRegardless()

		NotificationCenter.default.addObserver(
			self,
			selector: #selector(screenParametersChanged),
			name: NSApplication.didChangeScreenParametersNotification,
			object: nil
		)
		print("AirLink Dynamic Island: Permanent hit box active (resting 300x60, expanded 400x120, ignoresMouseEvents: false)")
	}

	private func expandNotch() {
		guard let panel = panel else { return }
		collapseWorkItem?.cancel()
		collapseWorkItem = nil

		let expandBlock = {
			// Instantly expand window frame so SwiftUI spring animation is not clipped
			self.updateFrame(panel: panel, width: self.expandedWidth, height: self.expandedHeight)
			withAnimation(.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)) {
				NotchDropState.shared.isExpanded = true
			}
		}

		if Thread.isMainThread {
			expandBlock()
		} else {
			DispatchQueue.main.async(execute: expandBlock)
		}
	}

	private func startHoverMonitor() {
		hoverTimer?.invalidate()
		let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
			self?.evaluateHoverState()
		}
		RunLoop.main.add(timer, forMode: .common)
		hoverTimer = timer
	}

	private func evaluateHoverState() {
		guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
		if isDraggingOver || NSEvent.pressedMouseButtons != 0 { return }

		let mouse = NSEvent.mouseLocation
		let state = NotchDropState.shared

		if !state.isExpanded {
			if Date().timeIntervalSince(lastCollapseTime) < 0.30 { return }
			let triggerRect = NSRect(
				x: screen.frame.midX - 110,
				y: screen.frame.maxY - 38,
				width: 220,
				height: 38
			)
			if triggerRect.contains(mouse) {
				isPointerInside = true
				expandNotch()
			}
		} else {
			let visibleRect = currentVisibleNotchRect(on: screen)
			let inside = visibleRect.contains(mouse)
			if inside {
				isPointerInside = true
			} else if isPointerInside {
				isPointerInside = false
				if state.isPairingRequest { return }
				if state.isMusicPlayingMode {
					withAnimation(.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)) {
						state.isSuccess = false
						state.isReceived = false
						state.activeTab = 1
					}
				} else if !state.isSuccess && !state.isReceived {
					collapseNotch()
				}
			}
		}
	}

	private func currentVisibleNotchRect(on screen: NSScreen) -> NSRect {
		let state = NotchDropState.shared
		let isMusicCompact = state.activeTab == 1 && !state.isPairingRequest && !state.isReceived
		let w: CGFloat = (isMusicCompact ? 360 : 560) + 12
		let h: CGFloat = (isMusicCompact ? 152 : 148) + 8
		return NSRect(
			x: screen.frame.midX - (w / 2),
			y: screen.frame.maxY - h,
			width: w,
			height: h
		)
	}

	private func collapseNotch() {
		guard let panel = panel else { return }
		collapseWorkItem?.cancel()
		collapseWorkItem = nil
		lastCollapseTime = Date()
		isPointerInside = false

		let collapseBlock = {
			withAnimation(.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)) {
				NotchDropState.shared.isExpanded = false
				NotchDropState.shared.isSuccess = false
				NotchDropState.shared.isReceived = false
			}
			let workItem = DispatchWorkItem { [weak self] in
				guard let self = self else { return }
				if !NotchDropState.shared.isExpanded && !NotchDropState.shared.isSuccess && !NotchDropState.shared.isReceived {
					self.updateFrame(panel: panel, width: self.restingWidth, height: self.restingHeight)
				}
			}
			self.collapseWorkItem = workItem
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
		}

		if Thread.isMainThread {
			collapseBlock()
		} else {
			DispatchQueue.main.async(execute: collapseBlock)
		}
	}

	private func isMouseCurrentlyInsidePanel() -> Bool {
		guard let screen = NSScreen.main ?? NSScreen.screens.first else { return false }
		return currentVisibleNotchRect(on: screen).contains(NSEvent.mouseLocation)
	}

	func triggerSentFeedback(title: String = "Sent to Android", subtitle: String? = nil) {
		DispatchQueue.main.async { [weak self] in
			guard let self = self, let panel = self.panel else { return }
			self.collapseWorkItem?.cancel()
			self.feedbackWorkItem?.cancel()

			NotchDropState.shared.feedbackTitle = title
			NotchDropState.shared.feedbackSubtitle = subtitle
			NotchDropState.shared.isReceived = false

			self.updateFrame(panel: panel, width: self.expandedWidth, height: self.expandedHeight)
			withAnimation(.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)) {
				NotchDropState.shared.isExpanded = true
				NotchDropState.shared.isSuccess = true
			}

			let item = DispatchWorkItem { [weak self] in
				guard let self = self else { return }
				if NotchDropState.shared.isMusicPlayingMode || self.isMouseCurrentlyInsidePanel() {
					withAnimation(.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)) {
						NotchDropState.shared.isSuccess = false
						if NotchDropState.shared.isMusicPlayingMode && !self.isMouseCurrentlyInsidePanel() {
							NotchDropState.shared.activeTab = 1
						}
					}
				} else {
					self.collapseNotch()
				}
			}
			self.feedbackWorkItem = item
			DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: item)
		}
	}

	func updateMusicPlaybackState(isPlaying: Bool) {
		DispatchQueue.main.async { [weak self] in
			guard let self = self, let panel = self.panel else { return }
			let shouldShowMusic = AirLinkModel.shared.isMacAudioEnabled
			NotchDropState.shared.isMusicPlayingMode = shouldShowMusic

			if shouldShowMusic {
				self.collapseWorkItem?.cancel()
				self.collapseWorkItem = nil
				self.updateFrame(panel: panel, width: self.expandedWidth, height: self.expandedHeight)
				withAnimation(.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)) {
					NotchDropState.shared.activeTab = 1
					NotchDropState.shared.isExpanded = true
				}
			} else if !self.isMouseCurrentlyInsidePanel() && !NotchDropState.shared.isSuccess && !NotchDropState.shared.isReceived && !NotchDropState.shared.isPairingRequest {
				self.collapseNotch()
			}
		}
	}

	func triggerReceivedFeedback(title: String = "Received from Android", subtitle: String? = nil) {
		DispatchQueue.main.async { [weak self] in
			guard let self = self, let panel = self.panel else { return }
			self.collapseWorkItem?.cancel()
			self.feedbackWorkItem?.cancel()

			NotchDropState.shared.feedbackTitle = title
			NotchDropState.shared.feedbackSubtitle = subtitle
			NotchDropState.shared.isSuccess = false

			self.updateFrame(panel: panel, width: self.expandedWidth, height: self.expandedHeight)
			withAnimation(.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)) {
				NotchDropState.shared.isExpanded = true
				NotchDropState.shared.isReceived = true
			}

			let item = DispatchWorkItem { [weak self] in
				guard let self = self else { return }
				if NotchDropState.shared.isMusicPlayingMode || self.isMouseCurrentlyInsidePanel() {
					withAnimation(.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)) {
						NotchDropState.shared.isReceived = false
						if NotchDropState.shared.isMusicPlayingMode && !self.isMouseCurrentlyInsidePanel() {
							NotchDropState.shared.activeTab = 1
						}
					}
				} else {
					self.collapseNotch()
				}
			}
			self.feedbackWorkItem = item
			DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: item)
		}
	}

	private func updateFrame(panel: NSPanel, width: CGFloat, height: CGFloat) {
		let screen = NSScreen.main ?? NSScreen.screens[0]
		let screenFrame = screen.frame
		let x = screenFrame.midX - (width / 2)
		let y = screenFrame.maxY - height
		panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true, animate: false)
	}

	private func handleDroppedFiles(urls: [URL]) {
		guard !urls.isEmpty else {
			collapseNotch()
			return
		}

		let filename = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
		print("AirLink Notch Drop: auto-sending \(filename) to active Android client")

		NotchDropState.shared.activeFileName = filename

		let sent = AirLinkWebSocketServer.shared.sendDroppedFiles(urls: urls)
		guard sent else {
			collapseNotch()
			return
		}

		Task { @MainActor in
			AirLinkModel.shared.recentTransfers.insert(
				RecentTransferItem(
					id: UUID(),
					title: "Sent to Android",
					subtitle: filename,
					timestamp: Date()
				),
				at: 0
			)
			AppDelegate.shared?.flashMenuBarIcon()
			self.triggerSentFeedback(title: "Sent to Android", subtitle: filename)
		}
	}

	func showPairingPrompt(deviceName: String, deviceId: String, onAccept: @escaping () -> Void, onDecline: @escaping () -> Void) {
		DispatchQueue.main.async { [weak self] in
			guard let self = self, let panel = self.panel else { return }
			self.collapseWorkItem?.cancel()

			NotchDropState.shared.isPairingRequest = true
			NotchDropState.shared.pairingDeviceName = deviceName
			NotchDropState.shared.pairingDeviceId = deviceId
			NotchDropState.shared.isSuccess = false
			NotchDropState.shared.isReceived = false
			NotchDropState.shared.onAcceptPairing = { [weak self] in
				onAccept()
				self?.collapsePairingPrompt()
			}
			NotchDropState.shared.onDeclinePairing = { [weak self] in
				onDecline()
				self?.collapsePairingPrompt()
			}

			self.updateFrame(panel: panel, width: self.expandedWidth, height: self.expandedHeight)
			withAnimation(.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)) {
				NotchDropState.shared.isExpanded = true
			}
		}
	}

	func collapsePairingPrompt() {
		DispatchQueue.main.async { [weak self] in
			guard let self = self, let panel = self.panel else { return }
			self.collapseWorkItem?.cancel()
			withAnimation(.spring(response: 0.3, dampingFraction: 0.65, blendDuration: 0)) {
				NotchDropState.shared.isExpanded = false
				NotchDropState.shared.isPairingRequest = false
			}
			let workItem = DispatchWorkItem { [weak self] in
				guard let self = self else { return }
				if !NotchDropState.shared.isExpanded && !NotchDropState.shared.isPairingRequest {
					self.updateFrame(panel: panel, width: self.restingWidth, height: self.restingHeight)
				}
			}
			self.collapseWorkItem = workItem
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
		}
	}

	@objc private func screenParametersChanged() {
		guard let panel = panel else { return }
		let isExp = NotchDropState.shared.isExpanded || NotchDropState.shared.isSuccess || NotchDropState.shared.isReceived || NotchDropState.shared.isPairingRequest
		let w = isExp ? expandedWidth : restingWidth
		let h = isExp ? expandedHeight : restingHeight
		updateFrame(panel: panel, width: w, height: h)
	}
}
