//
//  Server.swift
//  feather
//
//  Created by samara on 22.08.2024.
//  Copyright © 2024 Lakr Aream. All Rights Reserved.
//  ORIGINALLY LICENSED UNDER GPL-3.0, MODIFIED FOR USE FOR FEATHER
//

import Foundation
import Vapor
import NIOSSL
import NIOTLS
import SwiftUI
import IDeviceSwift

// MARK: - Class
class ServerInstaller: Identifiable, ObservableObject {
	let id = UUID()
	let port = Int.random(in: 4000...8000)
	private var _needsShutdown = false
	
	var packageUrl: URL?
	var app: AppInfoPresentable
	@ObservedObject var viewModel: InstallerStatusViewModel
	private var _server: Application?

	init(app: AppInfoPresentable, viewModel: InstallerStatusViewModel) throws {
		self.app = app
		self.viewModel = viewModel
		try _setup()
		try _configureRoutes()
		try _server?.server.start()
		_needsShutdown = true
	}
	
	deinit {
		_shutdownServer()
	}
	
	private func _setup() throws {
		// Fork fix: Fully Local needs the downloaded SSL
		// certificate pack. Without it the server speaks plain
		// HTTP while the manifest URL says HTTPS, and the
		// install stalls halfway with no explanation. Say so.
		if getServerMethod() != 1,
		   Self.getUrl("server", ext: "crt") == nil || Self.getUrl("commonName", ext: "txt") == nil {
			DispatchQueue.main.async {
				self.viewModel.status = .broken(NSError(
					domain: "FeatherServerInstaller", code: 2,
					userInfo: [NSLocalizedDescriptionKey: "SSL certificates missing. Go to Settings, Installation, Server, and tap Update SSL Certificates, then try again."]
				))
			}
		}
		self._server = try? setupApp(port: port)
	}
		
	private func _configureRoutes() throws {
		// Fork fix: the system installer probes with HEAD
		// requests. Answer them like GET instead of 404, which
		// can stall a Fully Local install before it starts.
		_server?.on(.HEAD, "*") { [weak self] req in
			guard let self else { return Response(status: .badGateway) }
			switch req.url.path {
			case plistEndpoint.path:
				return Response(status: .ok, headers: ["Content-Type": "text/xml"], body: .empty)
			case payloadEndpoint.path:
				var headers = HTTPHeaders()
				headers.add(name: .contentType, value: "application/octet-stream")
				if let packageUrl,
				   let size = try? FileManager.default.attributesOfItem(atPath: packageUrl.path)[.size] as? NSNumber {
					headers.add(name: .contentLength, value: "\(size.int64Value)")
				}
				return Response(status: .ok, headers: headers, body: .empty)
			case displayImageSmallEndpoint.path, displayImageLargeEndpoint.path:
				return Response(status: .ok, headers: ["Content-Type": "image/png"], body: .empty)
			default:
				return Response(status: .notFound)
			}
		}
		_server?.get("*") { [weak self] req in
			guard let self else { return Response(status: .badGateway) }
			switch req.url.path {
			case plistEndpoint.path:
				self._updateStatus(.sendingManifest)
				return Response(status: .ok, version: req.version, headers: [
					"Content-Type": "text/xml",
				], body: .init(data: installManifestData))
			case displayImageSmallEndpoint.path:
				return Response(status: .ok, version: req.version, headers: [
					"Content-Type": "image/png",
				], body: .init(data: displayImageSmallData))
			case displayImageLargeEndpoint.path:
				return Response(status: .ok, version: req.version, headers: [
					"Content-Type": "image/png",
				], body: .init(data: displayImageLargeData))
			case payloadEndpoint.path:
				guard let packageUrl = packageUrl else {
					return Response(status: .notFound)
				}
				
				self._updateStatus(.sendingPayload)
				
				return req.fileio.streamFile(
					at: packageUrl.path
				) { result in
					switch result {
					case .success:
						self._updateStatus(.installing)
					case .failure(let error):
						self._updateStatus(.broken(error))
					}

				}
			case "/install":
				var headers = HTTPHeaders()
				headers.add(name: .contentType, value: "text/html")
				return Response(status: .ok, headers: headers, body: .init(string: self.html))
			default:
				return Response(status: .notFound)
			}
		}
	}
	
	private func _shutdownServer() {
		guard _needsShutdown else { return }
		
		_needsShutdown = false
		_server?.server.shutdown()
		_server?.shutdown()
	}
	
	private func _updateStatus(_ newStatus: InstallerStatusViewModel.InstallerStatus) {
		DispatchQueue.main.async {
			self.viewModel.status = newStatus
		}
	}
		
	func getServerMethod() -> Int {
		UserDefaults.standard.integer(forKey: "Feather.serverMethod")
	}
	
	func getIPFix() -> Bool {
		UserDefaults.standard.bool(forKey: "Feather.ipFix")
	}
}
