import Foundation
import Combine
import Network

struct LANPeer: Identifiable, Hashable {
    let id: String
    let name: String
    let host: String
    let port: Int
}

enum LANMigrationError: LocalizedError {
    case unavailablePort
    case invalidPeer
    case badResponse(Int)

    var errorDescription: String? {
        switch self {
        case .unavailablePort:
            return "无法确定局域网服务端口"
        case .invalidPeer:
            return "对方设备信息无效"
        case .badResponse(let code):
            return "局域网传输失败（HTTP \(code)）"
        }
    }
}

final class LANMigrationService: NSObject, ObservableObject {
    static let serviceType = "_shortslibrary._tcp."

    @Published private(set) var isServing = false
    @Published private(set) var isDiscovering = false
    @Published private(set) var status = "未开始"
    @Published private(set) var peers: [LANPeer] = []

    private let queue = DispatchQueue(label: "com.leo12025.shortslibrary.lan", qos: .userInitiated)
    private var listener: NWListener?
    private var publishedService: NetService?
    private var browser: NetServiceBrowser?
    private var resolvingServices: [NetService] = []
    private var archiveURL: URL?
    private var readyContinuation: CheckedContinuation<NWEndpoint.Port, Error>?

    func startServing(archiveURL: URL) async throws {
        stopNetwork()

        let listener = try NWListener(using: .tcp)
        let port = try await withCheckedThrowingContinuation { continuation in
            self.readyContinuation = continuation
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard let port = listener.port else {
                        self?.resumeReady(with: .failure(LANMigrationError.unavailablePort))
                        return
                    }
                    self?.resumeReady(with: .success(port))
                case .failed(let error):
                    self?.resumeReady(with: .failure(error))
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener.start(queue: self.queue)
        }

        let service = NetService(
            domain: "local.",
            type: Self.serviceType,
            name: ProcessInfo.processInfo.hostName,
            port: Int32(port.rawValue)
        )
        service.delegate = self
        service.publish()

        self.archiveURL = archiveURL
        self.listener = listener
        self.publishedService = service
        publish(isServing: true, status: "正在发送：\(archiveURL.lastPathComponent)")
    }

    func stopServing() {
        publishedService?.delegate = nil
        publishedService?.stop()
        publishedService = nil
        listener?.cancel()
        listener = nil
        archiveURL = nil
        publish(isServing: false, status: "已停止发送")
    }

    func startDiscovery() {
        guard !isDiscovering else { return }
        peers = []
        browser = NetServiceBrowser()
        browser?.delegate = self
        browser?.searchForServices(ofType: Self.serviceType, inDomain: "local.")
        publish(status: "正在搜索局域网设备", isDiscovering: true)
    }

    func stopDiscovery() {
        browser?.stop()
        browser?.delegate = nil
        browser = nil
        resolvingServices.forEach { $0.delegate = nil; $0.stop() }
        resolvingServices.removeAll()
        publish(status: "已停止搜索", isDiscovering: false)
    }

    func stopNetwork() {
        if isServing { stopServing() }
        if isDiscovering { stopDiscovery() }
    }

    func downloadArchive(from peer: LANPeer) async throws -> URL {
        guard let url = URL(string: "http://\(peer.host):\(peer.port)/archive") else {
            throw LANMigrationError.invalidPeer
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard statusCode == 200 else { throw LANMigrationError.badResponse(statusCode) }

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("lan-\(UUID().uuidString).shortsarchive")
        try data.write(to: destination, options: .atomic)
        return destination
    }

    private func resumeReady(with result: Result<NWEndpoint.Port, Error>) {
        guard let continuation = readyContinuation else { return }
        readyContinuation = nil
        switch result {
        case .success(let port): continuation.resume(returning: port)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        readRequest(from: connection, accumulated: Data())
    }

    private func readRequest(from connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var request = accumulated
            if let data { request.append(data) }
            let text = String(decoding: request, as: UTF8.self)

            if !text.contains("\r\n\r\n"), !isComplete, error == nil {
                self.readRequest(from: connection, accumulated: request)
                return
            }
            guard error == nil else { connection.cancel(); return }

            if text.hasPrefix("GET /archive") {
                self.sendArchive(on: connection)
            } else {
                let body = Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
                connection.send(content: body, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    private func sendArchive(on connection: NWConnection) {
        guard let archiveURL, let data = try? Data(contentsOf: archiveURL) else {
            let body = Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
            connection.send(content: body, completion: .contentProcessed { _ in connection.cancel() })
            return
        }
        var payload = Data(
            """
            HTTP/1.1 200 OK\r
            Content-Type: application/octet-stream\r
            Content-Length: \(data.count)\r
            Cache-Control: no-store\r
            Connection: close\r
            \r
            """.utf8
        )
        payload.append(data)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func publish(isServing: Bool? = nil, status: String? = nil, isDiscovering: Bool? = nil) {
        DispatchQueue.main.async {
            if let isServing { self.isServing = isServing }
            if let isDiscovering { self.isDiscovering = isDiscovering }
            if let status { self.status = status }
        }
    }
}

extension LANMigrationService: NetServiceDelegate {
    func netServiceDidPublish(_ sender: NetService) {
        publish(status: "已就绪，等待其他设备接收")
    }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        publish(status: "局域网服务发布失败：\(errorDict)")
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        let name = sender.name
        let host = sender.hostName ?? ""
        let port = sender.port
        guard !host.isEmpty, port > 0 else {
            removeResolving(sender)
            return
        }
        let peer = LANPeer(id: "\(name)-\(host)-\(port)", name: name, host: host, port: port)
        DispatchQueue.main.async {
            if !self.peers.contains(peer) { self.peers.append(peer) }
            self.status = "已发现 \(self.peers.count) 台设备"
        }
        removeResolving(sender)
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        removeResolving(sender)
    }

    private func removeResolving(_ service: NetService) {
        service.delegate = nil
        service.stop()
        if let index = resolvingServices.firstIndex(where: { $0 === service }) {
            resolvingServices.remove(at: index)
        }
    }
}

extension LANMigrationService: NetServiceBrowserDelegate {
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        resolvingServices.append(service)
        service.resolve(withTimeout: 5)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        let id = "\(service.name)-\(service.hostName ?? "")-\(service.port)"
        DispatchQueue.main.async {
            self.peers.removeAll { $0.id == id }
        }
    }

    func netServiceBrowserDidStopSearch(_ browser: NetServiceBrowser) {
        publish(isDiscovering: false)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        publish(status: "局域网搜索失败：\(errorDict)", isDiscovering: false)
    }
}
