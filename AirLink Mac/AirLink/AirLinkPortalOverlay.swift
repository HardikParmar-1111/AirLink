//
//  AirLinkPortalOverlay.swift
//  AirLink
//
//  Canopy-style right-edge iridescent aura + incoming file glide overlay for macOS AirLink:
//  - Transparent, click-through NSPanel anchored flush to the right edge of the main screen.
//  - Prepare phase: soft feathered rainbow/iridescent bezel aura blooming inward from the right edge.
//  - Arrival phase: incoming image/file thumbnail emerges out of the right-edge aura, glides
//    leftward into view, and settles cleanly as the edge aura fades out.
//

import AppKit
import Foundation
import SwiftUI

enum PortalPhase: Equatable {
	case hidden
	case preparing
	case dropping
}

@MainActor
final class PortalOverlayState: ObservableObject {
	static let shared = PortalOverlayState()

	@Published var phase: PortalPhase = .hidden
	@Published var glowIntensity: Double = 0.0
	@Published var shimmerPhase: Double = 0.0
	@Published var arrivedImage: NSImage? = nil
	@Published var arrivedFileName: String = ""
	@Published var arrivalSlideProgress: Double = 0.0
	@Published var arrivalOpacity: Double = 0.0

	private init() {}
}

struct AirLinkPortalOverlayView: View {
	@ObservedObject var state = PortalOverlayState.shared

	var body: some View {
		ZStack(alignment: .trailing) {
			if state.phase != .hidden || state.glowIntensity > 0.005 {
				let reach = 0.55 + 0.45 * min(1.0, state.glowIntensity)
				let breathe = sin(state.shimmerPhase * .pi * 2.0)
				let shiftY = 16.0 * cos(state.shimmerPhase * .pi * 2.0)

				ZStack(alignment: .trailing) {
					// Outer wide soft iridescent bloom (orange -> pink -> cyan -> gold)
					Ellipse()
						.fill(
							LinearGradient(
								colors: [
									Color(red: 1.0, green: 0.60, blue: 0.28).opacity(0.75),
									Color(red: 1.0, green: 0.38, blue: 0.66).opacity(0.70),
									Color(red: 0.45, green: 0.85, blue: 1.0).opacity(0.72),
									Color(red: 1.0, green: 0.86, blue: 0.42).opacity(0.65)
								],
								startPoint: .top,
								endPoint: .bottom
							)
						)
						.frame(width: 250 * reach, height: 500 + 24 * breathe)
						.blur(radius: 68)
						.offset(x: 115 - 35 * min(1.0, state.glowIntensity), y: shiftY)

					// Mid warm-peach & magenta-cyan luminous layer
					Ellipse()
						.fill(
							LinearGradient(
								colors: [
									Color(red: 1.0, green: 0.74, blue: 0.44).opacity(0.85),
									Color(red: 1.0, green: 0.54, blue: 0.78).opacity(0.82),
									Color(red: 0.62, green: 0.92, blue: 1.0).opacity(0.80)
								],
								startPoint: .top,
								endPoint: .bottom
							)
						)
						.frame(width: 150 * reach, height: 380 - 18 * breathe)
						.blur(radius: 40)
						.offset(x: 68 - 18 * min(1.0, state.glowIntensity), y: -shiftY * 0.6)

					// Bright white-iridescent core hugging the right bezel
					Ellipse()
						.fill(
							LinearGradient(
								colors: [
									Color(red: 1.0, green: 0.92, blue: 0.82),
									Color.white.opacity(0.95),
									Color(red: 0.82, green: 0.96, blue: 1.0)
								],
								startPoint: .top,
								endPoint: .bottom
							)
						)
						.frame(width: 48 * reach, height: 280)
						.blur(radius: 18)
						.offset(x: 20, y: 0)
				}
				.opacity(min(1.0, max(0.0, state.glowIntensity)))
			}

			// Arriving image/file emerging from the right-edge aura and gliding leftward
			if state.arrivalOpacity > 0.01 {
				let p = state.arrivalSlideProgress
				let emergeX: CGFloat = p < 0.6
					? 40.0 - 210.0 * sin((p / 0.6) * .pi * 0.5)
					: -170.0 + 95.0 * ((p - 0.6) / 0.4)
				let emergeY: CGFloat = p < 0.6
					? 10.0 - 55.0 * (p / 0.6)
					: -45.0 - 85.0 * ((p - 0.6) / 0.4)
				let emergeScale: CGFloat = p < 0.6
					? 0.45 + 0.75 * sin((p / 0.6) * .pi * 0.5)
					: 1.20 - 0.25 * ((p - 0.6) / 0.4)

				VStack(spacing: 5) {
					if let image = state.arrivedImage {
						Image(nsImage: image)
							.resizable()
							.aspectRatio(contentMode: .fill)
							.frame(width: 68, height: 68)
							.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
							.overlay(
								RoundedRectangle(cornerRadius: 10, style: .continuous)
									.stroke(Color.white.opacity(0.9), lineWidth: 2)
							)
					} else {
						RoundedRectangle(cornerRadius: 10, style: .continuous)
							.fill(Color.black.opacity(0.78))
							.frame(width: 64, height: 64)
							.overlay(
								Image(systemName: "doc.fill")
									.font(.system(size: 26, weight: .semibold))
									.foregroundColor(.white)
							)
							.overlay(
								RoundedRectangle(cornerRadius: 10, style: .continuous)
									.stroke(Color.white.opacity(0.65), lineWidth: 1.5)
							)
					}

					if !state.arrivedFileName.isEmpty {
						Text(state.arrivedFileName)
							.font(.system(size: 11, weight: .medium))
							.foregroundColor(.white)
							.lineLimit(1)
							.truncationMode(.middle)
							.padding(.horizontal, 8)
							.padding(.vertical, 2)
							.background(Capsule().fill(Color.black.opacity(0.68)))
							.frame(maxWidth: 130)
					}
				}
				.shadow(color: Color.black.opacity(0.35), radius: 14, y: 6)
				.scaleEffect(emergeScale)
				.offset(x: emergeX, y: emergeY)
				.opacity(state.arrivalOpacity)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
		.ignoresSafeArea()
		.allowsHitTesting(false)
	}
}

// MARK: - Portal Overlay Window Manager
@MainActor
final class AirLinkPortalOverlayManager {
	static let shared = AirLinkPortalOverlayManager()

	private var panel: NSPanel?
	private var hideWorkItem: DispatchWorkItem?
	private var prepareTimeoutWorkItem: DispatchWorkItem?

	private let panelWidth: CGFloat = 420
	private let panelHeight: CGFloat = 680

	private init() {}

	func setup() {
		guard panel == nil else { return }
		let p = NSPanel(
			contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
			styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)
		p.isOpaque = false
		p.backgroundColor = .clear
		p.hasShadow = false
		p.level = .popUpMenu
		p.ignoresMouseEvents = true
		p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
		p.isReleasedWhenClosed = false

		let hostingView = NSHostingView(rootView: AirLinkPortalOverlayView())
		hostingView.wantsLayer = true
		hostingView.layer?.backgroundColor = NSColor.clear.cgColor
		p.contentView = hostingView

		positionPanelOnRightEdge(p)
		panel = p
	}

	private func positionPanelOnRightEdge(_ p: NSPanel) {
		guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
		let frame = screen.frame
		let x = frame.maxX - panelWidth
		let y = frame.midY - (panelHeight / 2)
		p.setFrame(NSRect(x: x, y: y, width: panelWidth, height: panelHeight), display: true)
	}

	/// Blooms the soft iridescent aura inward from the right edge while Android prepares/drags a file.
	func showPrepare(fileName: String? = nil) {
		setup()
		hideWorkItem?.cancel()
		prepareTimeoutWorkItem?.cancel()

		if let p = panel {
			positionPanelOnRightEdge(p)
			p.orderFrontRegardless()
		}

		let state = PortalOverlayState.shared
		state.phase = .preparing
		state.arrivalOpacity = 0.0
		state.arrivalSlideProgress = 0.0

		withAnimation(.easeOut(duration: 0.55)) {
			state.glowIntensity = 1.0
		}
		withAnimation(.linear(duration: 3.2).repeatForever(autoreverses: false)) {
			state.shimmerPhase = 1.0
		}

		let timeout = DispatchWorkItem { [weak self] in
			self?.hide()
		}
		prepareTimeoutWorkItem = timeout
		DispatchQueue.main.asyncAfter(deadline: .now() + 15.0, execute: timeout)
	}

	/// Smoothly retracts and fades out the edge aura and arrived preview.
	func hide() {
		prepareTimeoutWorkItem?.cancel()
		hideWorkItem?.cancel()

		let state = PortalOverlayState.shared
		withAnimation(.easeInOut(duration: 0.75)) {
			state.glowIntensity = 0.0
			state.arrivalOpacity = 0.0
		}

		let closeWork = DispatchWorkItem { [weak self] in
			state.phase = .hidden
			state.shimmerPhase = 0.0
			state.arrivalSlideProgress = 0.0
			state.arrivedImage = nil
			self?.panel?.orderOut(nil)
		}
		hideWorkItem = closeWork
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.78, execute: closeWork)
	}

	/// Pulses the right-edge aura and glides the arriving image/file leftward into view before fading out.
	func triggerLaunch(fileName: String, fileData: Data? = nil) {
		setup()
		prepareTimeoutWorkItem?.cancel()
		hideWorkItem?.cancel()

		if let p = panel {
			positionPanelOnRightEdge(p)
			p.orderFrontRegardless()
		}

		let state = PortalOverlayState.shared
		state.phase = .dropping
		state.arrivedFileName = fileName
		state.arrivedImage = fileData.flatMap { NSImage(data: $0) }
		state.arrivalSlideProgress = 0.0
		state.arrivalOpacity = 1.0

		withAnimation(.easeOut(duration: 0.35)) {
			state.glowIntensity = 1.15
		}
		if state.shimmerPhase == 0.0 {
			withAnimation(.linear(duration: 3.2).repeatForever(autoreverses: false)) {
				state.shimmerPhase = 1.0
			}
		}

		withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.85)) {
			state.arrivalSlideProgress = 1.0
		}

		let fadeWork = DispatchWorkItem { [weak self] in
			self?.hide()
		}
		hideWorkItem = fadeWork
		DispatchQueue.main.asyncAfter(deadline: .now() + 1.25, execute: fadeWork)
	}
}
