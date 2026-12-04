import CoreImage
import ReplayKit
import Darwin

/// The flutter_webrtc broadcast transport: HTTP-framed JPEGs over the shared
/// Unix socket. A single in-flight frame bounds extension memory and backpressure.
/// Protocol matches flutter_webrtc 1.6.0 FlutterSocketConnectionFrameReader.
final class ScreenSocketUploader {
    private let queue = DispatchQueue(label: "linkx.screen.frames")
    private let gate = DispatchSemaphore(value: 1)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let path: String
    private let failed: () -> Void
    private var descriptor: Int32 = -1
    private var closed = false
    private let started = Date()

    init(path: String, failed: @escaping () -> Void) {
        self.path = path
        self.failed = failed
    }

    func send(_ buffer: CMSampleBuffer) {
        guard gate.wait(timeout: .now()) == .success else { return }
        queue.async { [weak self] in
            guard let self else { return }
            defer { self.gate.signal() }
            autoreleasepool {
                guard !self.closed else { return }
                guard self.connect() else {
                    if Date().timeIntervalSince(self.started) > 12 { self.fail() }
                    return
                }
                guard let pixel = CMSampleBufferGetImageBuffer(buffer) else { return }
                let image = CIImage(cvPixelBuffer: pixel)
                // ReplayKit extensions have a tight memory budget. Scale before
                // JPEG encoding, rather than buffering full-resolution frames.
                let scale = min(1, 1280 / max(image.extent.width, image.extent.height))
                let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                guard let data = self.context.jpegRepresentation(of: scaled,
                    colorSpace: CGColorSpaceCreateDeviceRGB(),
                    options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.75]) else { return }
                let orientation = (CMGetAttachment(buffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber)?.intValue ?? 1
                let header = "HTTP/1.1 200 OK\r\nContent-Length: \(data.count)\r\nBuffer-Width: \(Int(scaled.extent.width))\r\nBuffer-Height: \(Int(scaled.extent.height))\r\nBuffer-Orientation: \(orientation)\r\n\r\n"
                guard self.write(Data(header.utf8)), self.write(data) else { self.fail(); return }
            }
        }
    }

    private func connect() -> Bool {
        if descriptor >= 0 { return true }
        guard FileManager.default.fileExists(atPath: path) else { return false }
        var address = sockaddr_un()
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return false }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            bytes.withUnsafeBytes { source in target.copyBytes(from: source) }
        }
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket >= 0 else { return false }
        var enabled: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        guard connected else { Darwin.close(socket); return false }
        descriptor = socket
        return true
    }

    private func write(_ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return true }
            var offset = 0
            while offset < bytes.count {
                let sent = Darwin.send(descriptor, base.advanced(by: offset), bytes.count - offset, 0)
                if sent < 0 && errno == EINTR { continue }
                guard sent > 0 else { return false }
                offset += sent
            }
            return true
        }
    }

    private func fail() {
        guard !closed else { return }
        closed = true
        if descriptor >= 0 { Darwin.close(descriptor); descriptor = -1 }
        DispatchQueue.main.async(execute: failed)
    }

    func close() {
        queue.async {
            self.closed = true
            if self.descriptor >= 0 { Darwin.close(self.descriptor); self.descriptor = -1 }
        }
    }
}
