import Foundation
@preconcurrency import ImageCaptureCore

@MainActor final class ImageCapture: NSObject {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
        static let disconnected = Failure("The camera disconnected. Reconnect it in Remote Shoot (PC Remote) mode.")
        static let busy = Failure("A camera request is already in progress. Wait for it to finish.")
    }

    private enum Operation { case scan, open, command, close }
    private struct Request {
        let id = UUID()
        let operation: Operation
        let continuation: CheckedContinuation<Data, Error>
    }

    private let browser = ICDeviceBrowser()
    private var cameras: [(id: String, device: ICCameraDevice)] = []
    private var selected: ICCameraDevice?
    private var pending: Request?

    func list() async throws -> [(id: String, model: String)] {
        guard pending == nil else { throw Failure.busy }
        if !browser.isBrowsing {
            browser.delegate = self
            let localCameras = ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue
            browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: localCameras) ?? .camera
            _ = try await request(.scan) { _ in browser.start() }
        }
        return cameras.map { ($0.id, $0.device.name ?? "Sony camera") }
    }

    func open(id: String) async throws {
        guard pending == nil, selected == nil else { throw Failure.busy }
        guard let camera = cameras.first(where: { $0.id == id })?.device else { throw Failure.disconnected }
        guard !camera.hasOpenSession else {
            throw Failure("Close other camera apps, then reconnect the camera.")
        }
        selected = camera
        camera.delegate = self
        _ = try await request(.open) { id in
            camera.requestOpenSession(options: nil) { [weak self] error in
                DispatchQueue.main.async {
                    // a slow open may succeed after the timeout has already detached the delegate.
                    guard let self, self.pending?.id == id else {
                        if camera.hasOpenSession, self?.selected !== camera {
                            camera.requestCloseSession(options: nil) { _ in }
                        }
                        return
                    }
                    guard error == nil, camera.hasOpenSession else {
                        self.detach()
                        let message = "Unable to open the camera. Close other camera apps and select Remote Shoot (PC Remote)."
                        return self.finish(.failure(Failure(message)))
                    }
                    self.finish(.success(Data()))
                }
            }
        }
        guard selected === camera, camera.hasOpenSession else { throw Failure.disconnected }
        guard camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanAcceptPTPCommands.rawValue) else {
            try? await close()
            throw Failure("Select Remote Shoot (PC Remote) on the camera, then reconnect the USB cable.")
        }
    }

    func perform(_ opcode: UInt16, _ params: [UInt32], _ payload: Data?) async throws -> Data {
        guard let camera = selected, camera.hasOpenSession else { throw Failure.disconnected }
        let command = try Self.command(opcode, params)
        return try await request(.command) { id in
            camera.requestSendPTPCommand(command, outData: payload) { [weak self] data, response, error in
                // keep our own bytes before the framework can recycle its callback buffers.
                let data = data.withUnsafeBytes { Data($0) }
                let response = response.withUnsafeBytes { Data($0) }
                DispatchQueue.main.async {
                    guard let self, self.pending?.id == id else { return }
                    guard self.selected?.hasOpenSession == true else {
                        self.detach()
                        return self.finish(.failure(Failure.disconnected))
                    }
                    self.finish(Result {
                        if error != nil {
                            throw Failure("USB communication failed. Check the camera settings and reconnect the cable.")
                        }
                        try Self.validate(response)
                        return data
                    })
                }
            }
        }
    }

    func close() async throws {
        guard pending == nil else { throw Failure.busy }
        guard let camera = selected else { return }
        guard camera.hasOpenSession else { return detach() }
        _ = try await request(.close) { _ in camera.requestCloseSession() }
    }

    func shutdown() {
        abandon()
        finish(.failure(Failure.disconnected))
        browser.delegate = nil
        if browser.isBrowsing { browser.stop() }
        cameras.removeAll()
    }

    // serialize every operation. a late completion or timer must never finish a newer command.
    private func request(_ operation: Operation, start: (UUID) -> Void) async throws -> Data {
        guard pending == nil else { throw Failure.busy }
        return try await withCheckedThrowingContinuation { continuation in
            let request = Request(operation: operation, continuation: continuation)
            let id = request.id
            pending = request
            let timeout = operation == .scan ? 2.5 : 3.5
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, self.pending?.id == id else { return }
                if operation == .scan { return self.finish(.success(Data())) }
                self.abandon()
                self.finish(.failure(Failure("The camera timed out. Check its settings, unplug USB, then reconnect.")))
            }
            start(id)
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        let request = pending
        pending = nil
        request?.continuation.resume(with: result)
    }

    private func detach() {
        selected?.delegate = nil
        selected = nil
    }

    // after a timeout require rediscovery before allowing another session on this device.
    private func abandon() {
        guard let camera = selected else { return }
        cameras.removeAll { $0.device === camera }
        if pending?.operation != .close, pending?.operation != .open { camera.requestCloseSession() }
        detach()
    }

    private func removed(_ device: ICDevice) {
        cameras.removeAll { $0.device === device }
        guard selected === device else { return }
        detach()
        finish(.failure(Failure.disconnected))
    }

    private static func command(_ opcode: UInt16, _ params: [UInt32]) throws -> Data {
        guard params.count <= 5 else { throw Failure("Too many parameters for a USB camera command.") }
        var packet = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { packet.append(contentsOf: $0) }
        }
        append(UInt32(12 + 4 * params.count))
        append(UInt16(1))
        append(opcode)
        append(UInt32(0)) // image capture manages the session's transaction numbers.
        for param in params { append(param) }
        return packet
    }

    private static func validate(_ response: Data) throws {
        let code = try response.withUnsafeBytes { bytes -> UInt16 in
            guard (12...32).contains(bytes.count), bytes.count.isMultiple(of: 4),
                  UInt32(littleEndian: bytes.loadUnaligned(as: UInt32.self)) == bytes.count,
                  UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: 4, as: UInt16.self)) == 3 else {
                throw Failure("The camera sent an invalid USB response. Reconnect and check its settings.")
            }
            return UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: 6, as: UInt16.self))
        }
        switch code {
        case 0x2001: return
        case 0x2003: throw Failure.disconnected
        case 0x2005: throw Failure("The camera does not support this command. Select Remote Shoot (PC Remote).")
        case 0x200F: throw Failure("Camera access denied. Close other camera apps and reconnect.")
        case 0x2019: throw Failure("The camera is busy. Close its menu and wait for it to finish.")
        default: throw Failure(String(format: "The camera rejected the command (0x%04X). Check its settings.", code))
        }
    }
}

extension ImageCapture: ICDeviceBrowserDelegate {
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.browser.isBrowsing,
                  let camera = device as? ICCameraDevice, camera.usbVendorID == 0x054C,
                  camera.transportType == ICDeviceTransport.transportTypeUSB.rawValue,
                  !self.cameras.contains(where: { $0.device === camera }) else { return }
            self.cameras.append((UUID().uuidString, camera))
        }
    }

    nonisolated func deviceBrowserDidEnumerateLocalDevices(_ browser: ICDeviceBrowser) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pending?.operation == .scan else { return }
            self.finish(.success(Data()))
        }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        DispatchQueue.main.async { [weak self] in self?.removed(device) }
    }
}

extension ImageCapture: ICCameraDeviceDelegate {
    nonisolated func didRemove(_ device: ICDevice) {
        DispatchQueue.main.async { [weak self] in self?.removed(device) }
    }

    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.selected === device else { return }
            self.detach()
            guard self.pending?.operation == .close else { return self.finish(.failure(Failure.disconnected)) }
            if error != nil {
                return self.finish(.failure(Failure("Unable to close the camera session. Reconnect the USB cable.")))
            }
            self.finish(.success(Data()))
        }
    }

    // required delegate methods. this helper does not access the media catalog.
    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, shouldGetThumbnailOf item: ICCameraItem) -> Bool { false }
    nonisolated func cameraDevice(_ camera: ICCameraDevice, shouldGetMetadataOf item: ICCameraItem) -> Bool { false }
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {}
    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}
