//
//  ContinuityCameraView.swift
//  AirLink
//
//  Live Continuity Camera viewer window for macOS AirLink:
//  - Sends start_camera / stop_camera / flip_camera commands to Android.
//  - Renders incoming JPEG frames ("camera_frame") at live FPS.
//

import AppKit
import Foundation
import SwiftUI

@MainActor
final class ContinuityCameraModel: ObservableObject {
	static let shared = ContinuityCameraModel()

	@Published var currentFrame: NSImage? = nil
	@Published var isStreaming: Bool = false

	private init() {}

	nonisolated func applyFrame(base64: String) {
		guard let data = Data(base64Encoded: base64),
		      let image = NSImage(data: data) else { return }
		DispatchQueue.main.async {
			self.currentFrame = image
			self.isStreaming = true
		}
	}

	func reset() {
		currentFrame = nil
		isStreaming = false
	}
}

struct ContinuityCameraView: View {
	@ObservedObject var model = ContinuityCameraModel.shared

	var body: some View {
		VStack(spacing: 0) {
			// Top toolbar
			HStack {
				HStack(spacing: 6) {
					Circle()
						.fill(model.isStreaming ? Color.green : Color.orange)
						.frame(width: 8, height: 8)
					Text(model.isStreaming ? "Continuity Camera Live" : "Waiting for phone camera...")
						.font(.subheadline.weight(.semibold))
				}

				Spacer()

				Button {
					AirLinkWebSocketServer.shared.sendMessage(json: "{\"type\":\"flip_camera\"}")
				} label: {
					Label("Flip", systemImage: "arrow.triangle.2.circlepath.camera")
				}
				.buttonStyle(.bordered)
				.controlSize(.small)

				Button("Stop") {
					ContinuityCameraWindowController.shared.closeWindow()
				}
				.buttonStyle(.borderedProminent)
				.tint(.red)
				.controlSize(.small)
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 10)
			.background(Color(nsColor: .windowBackgroundColor))

			Divider()

			// Live camera viewport
			ZStack {
				Color.black
				if let frame = model.currentFrame {
					Image(nsImage: frame)
						.resizable()
						.aspectRatio(contentMode: .fit)
				} else {
					VStack(spacing: 10) {
						Image(systemName: "video.fill")
							.font(.system(size: 36))
							.foregroundColor(.white.opacity(0.6))
						Text("Accept camera permission on your Android phone if prompted.")
							.font(.caption)
							.foregroundColor(.white.opacity(0.7))
					}
				}
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.frame(minWidth: 480, minHeight: 360)
	}
}

@MainActor
final class ContinuityCameraWindowController: NSObject, NSWindowDelegate {
	static let shared = ContinuityCameraWindowController()

	private var window: NSWindow?

	private override init() {
		super.init()
	}

	func showCameraWindow() {
		AirLinkWebSocketServer.shared.sendMessage(json: "{\"type\":\"start_camera\"}")

		if let existing = window {
			existing.makeKeyAndOrderFront(nil)
			NSApp.activate(ignoringOtherApps: true)
			return
		}

		let win = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
			styleMask: [.titled, .closable, .miniaturizable, .resizable],
			backing: .buffered,
			defer: false
		)
		win.title = "AirLink Continuity Camera"
		win.center()
		win.isReleasedWhenClosed = false
		win.delegate = self
		win.contentView = NSHostingView(rootView: ContinuityCameraView())
		win.makeKeyAndOrderFront(nil)
		NSApp.activate(ignoringOtherApps: true)
		window = win
	}

	func closeWindow() {
		AirLinkWebSocketServer.shared.sendMessage(json: "{\"type\":\"stop_camera\"}")
		ContinuityCameraModel.shared.reset()
		window?.close()
	}

	func windowWillClose(_ notification: Notification) {
		AirLinkWebSocketServer.shared.sendMessage(json: "{\"type\":\"stop_camera\"}")
		ContinuityCameraModel.shared.reset()
	}
}
