import Foundation
import Network
import Security
import os.log

private let mediaLogger = Logger(subsystem: "com.replaycap", category: "CompanionMediaServer")

/// Pure HTTP Range header parser for single byte ranges (`bytes=start-end`,
/// `bytes=start-`, `bytes=-suffix`).
enum HTTPRangeParser {
    enum RangeError: Error, Equatable {
        case invalidSyntax
        case unsatisfiable
    }

    static func parse(_ headerValue: String, fileSize: Int64) -> Result<ClosedRange<Int64>, RangeError> {
        guard fileSize > 0 else { return .failure(.unsatisfiable) }
        let trimmed = headerValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes=") else {
            return .failure(.invalidSyntax)
        }
        let spec = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
        // Reject multi-range requests or empty specs.
        guard !spec.isEmpty, !spec.contains(",") else {
            return .failure(.invalidSyntax)
        }
        let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            return .failure(.invalidSyntax)
        }

        let startStr = String(parts[0]).trimmingCharacters(in: .whitespaces)
        let endStr = String(parts[1]).trimmingCharacters(in: .whitespaces)

        if startStr.isEmpty {
            // Suffix byte range: bytes=-<suffixLength>
            guard let suffix = Int64(endStr), suffix > 0 else {
                return .failure(.invalidSyntax)
            }
            let start = max(0, fileSize - suffix)
            return .success(start...(fileSize - 1))
        }

        guard let start = Int64(startStr), start >= 0 else {
            return .failure(.invalidSyntax)
        }
        guard start < fileSize else {
            return .failure(.unsatisfiable)
        }

        if endStr.isEmpty {
            return .success(start...(fileSize - 1))
        }

        guard let rawEnd = Int64(endStr), rawEnd >= start else {
            return .failure(.invalidSyntax)
        }
        let end = min(rawEnd, fileSize - 1)
        return .success(start...end)
    }
}

/// Pure HTTP/1.x request-head parser for `GET` / `HEAD /clips/<clipId>?token=<token>`
/// and `GET` / `HEAD /hls/<clipId>/<resource>?token=<token>`.
struct CompanionMediaHTTPRequest: Equatable {
    enum Route: Equatable {
        case clip(clipId: String)
        case hls(clipId: String, resource: String)
    }

    let method: String
    let route: Route
    let token: String?
    let rangeHeader: String?
    let keepAlive: Bool

    var clipId: String {
        switch route {
        case .clip(let clipId): return clipId
        case .hls(let clipId, _): return clipId
        }
    }

    enum ParseError: Error, Equatable {
        case badRequest
        case methodNotAllowed
        case notFound
    }

    static func parse(headerData: Data) -> Result<CompanionMediaHTTPRequest, ParseError> {
        guard let raw = String(data: headerData, encoding: .utf8) else {
            return .failure(.badRequest)
        }
        let lines = raw.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, !requestLine.isEmpty else {
            return .failure(.badRequest)
        }
        let tokens = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard tokens.count >= 2 else {
            return .failure(.badRequest)
        }
        let method = String(tokens[0]).uppercased()
        guard method == "GET" || method == "HEAD" else {
            return .failure(.methodNotAllowed)
        }
        let httpVersion = tokens.count >= 3 ? String(tokens[2]).uppercased() : "HTTP/1.1"

        let target = String(tokens[1])
        guard let components = URLComponents(string: target) else {
            return .failure(.badRequest)
        }
        let path = components.path
        let route: Route
        if path.hasPrefix("/clips/") {
            let clipId = String(path.dropFirst("/clips/".count))
            guard !clipId.isEmpty, !clipId.contains("/"), !clipId.contains("..") else {
                return .failure(.notFound)
            }
            route = .clip(clipId: clipId)
        } else if path.hasPrefix("/hls/") {
            let remainder = String(path.dropFirst("/hls/".count))
            let parts = remainder.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2 else {
                return .failure(.notFound)
            }
            let clipId = String(parts[0])
            let resource = String(parts[1])
            guard !clipId.isEmpty, !resource.isEmpty,
                  !clipId.contains(".."), !resource.contains("..") else {
                return .failure(.notFound)
            }
            route = .hls(clipId: clipId, resource: resource)
        } else {
            return .failure(.notFound)
        }

        let token = components.queryItems?.first(where: { $0.name == "token" })?.value
        var rangeHeader: String?
        var connectionHeader: String?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name == "range" {
                rangeHeader = value
            } else if name == "connection" {
                connectionHeader = value.lowercased()
            }
        }

        let keepAlive: Bool
        if httpVersion == "HTTP/1.0" {
            keepAlive = connectionHeader?.contains("keep-alive") ?? false
        } else {
            keepAlive = !(connectionHeader?.contains("close") ?? false)
        }

        return .success(CompanionMediaHTTPRequest(
            method: method,
            route: route,
            token: token,
            rangeHeader: rangeHeader,
            keepAlive: keepAlive
        ))
    }
}

/// Thread-safe store of short-lived per-clip playback tokens (both direct files
/// and live progressive HLS stream sessions).
final class CompanionMediaTokenStore: @unchecked Sendable {
    private enum Target: Sendable {
        case file(URL)
        case hls(CompanionHLSStreamSession)
    }

    private struct Entry: Sendable {
        let clipId: String
        let target: Target
        let expiresAt: Date
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private let ttl: TimeInterval

    init(ttl: TimeInterval = 15 * 60) {
        self.ttl = ttl
    }

    func issueToken(for clipId: String, fileURL: URL, now: Date = Date()) -> String {
        let token = Self.makeRandomHexToken()
        let entry = Entry(clipId: clipId, target: .file(fileURL), expiresAt: now.addingTimeInterval(ttl))
        lock.lock()
        pruneLocked(now: now)
        entries[token] = entry
        lock.unlock()
        return token
    }

    func issueHLSToken(for clipId: String, session: CompanionHLSStreamSession, now: Date = Date()) -> String {
        let token = Self.makeRandomHexToken()
        let entry = Entry(clipId: clipId, target: .hls(session), expiresAt: now.addingTimeInterval(ttl))
        lock.lock()
        pruneLocked(now: now)
        entries[token] = entry
        lock.unlock()
        return token
    }

    func resolve(token: String, clipId: String, now: Date = Date()) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        pruneLocked(now: now)
        guard let entry = entries[token],
              entry.expiresAt > now,
              entry.clipId.caseInsensitiveCompare(clipId) == .orderedSame,
              case .file(let url) = entry.target else {
            return nil
        }
        return url
    }

    func resolveHLS(token: String, clipId: String, now: Date = Date()) -> CompanionHLSStreamSession? {
        lock.lock()
        defer { lock.unlock() }
        pruneLocked(now: now)
        guard let entry = entries[token],
              entry.expiresAt > now,
              entry.clipId.caseInsensitiveCompare(clipId) == .orderedSame,
              case .hls(let session) = entry.target else {
            return nil
        }
        return session
    }

    func removeAll() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    var activeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        pruneLocked(now: Date())
        return entries.count
    }

    private func pruneLocked(now: Date) {
        entries = entries.filter { $0.value.expiresAt > now }
    }

    static func makeRandomHexToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for index in bytes.indices {
                bytes[index] = UInt8.random(in: 0...UInt8.max)
            }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Lightweight local HTTP/1.1 server over `NWListener` that streams authenticated
/// MP4 clips to paired companion clients with full HTTP byte-range support.
@MainActor
public final class CompanionMediaServer {
    public static let defaultTokenTTL: TimeInterval = 15 * 60
    nonisolated private static let maxHeaderBytes = 16 * 1024
    nonisolated private static let streamChunkSize = 256 * 1024

    public private(set) var isRunning = false
    public private(set) var listeningPort: UInt16 = 0 {
        didSet {
            if oldValue != listeningPort {
                onListeningPortChanged?(listeningPort)
            }
        }
    }
    public var onListeningPortChanged: (@MainActor (UInt16) -> Void)?

    private let tokenStore: CompanionMediaTokenStore
    private let serverQueue = DispatchQueue(label: "com.replaymac.companion-media-server", qos: .userInitiated)
    private let ioQueue = DispatchQueue(label: "com.replaymac.companion-media-io", qos: .userInitiated, attributes: .concurrent)

    private var listener: NWListener?
    private var activeConnections: [UUID: NWConnection] = [:]
    private var preferredPort: UInt16 = 0
    private var didAttemptFallbackPort = false

    public init(tokenTTL: TimeInterval = CompanionMediaServer.defaultTokenTTL) {
        self.tokenStore = CompanionMediaTokenStore(ttl: tokenTTL)
    }

    /// Starts the HTTP media listener on `preferredPort` (falling back to an
    /// ephemeral port `0` if `preferredPort` is already in use).
    public func start(preferredPort: UInt16) {
        stop()
        self.preferredPort = preferredPort
        self.didAttemptFallbackPort = false
        startListener(on: preferredPort)
    }

    public func stop() {
        tokenStore.removeAll()
        for (_, connection) in activeConnections {
            connection.cancel()
        }
        activeConnections.removeAll()
        listener?.cancel()
        listener = nil
        isRunning = false
        listeningPort = 0
        preferredPort = 0
        didAttemptFallbackPort = false
    }

    nonisolated public static func mimeType(for fileURL: URL) -> String {
        switch fileURL.pathExtension.lowercased() {
        case "png":
            return "image/png"
        case "jpg", "jpeg":
            return "image/jpeg"
        case "heic":
            return "image/heic"
        case "webp":
            return "image/webp"
        case "m3u8":
            return "application/vnd.apple.mpegurl"
        case "m4s":
            return "video/iso.segment"
        default:
            return "video/mp4"
        }
    }

    public func issueToken(for clipId: String, fileURL: URL) -> String {
        tokenStore.issueToken(for: clipId, fileURL: fileURL)
    }

    func issueHLSToken(for clipId: String, session: CompanionHLSStreamSession) -> String {
        tokenStore.issueHLSToken(for: clipId, session: session)
    }

    var activeTokenCount: Int {
        tokenStore.activeCount
    }

    private func startListener(on port: UInt16) {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            if port != 0 {
                didAttemptFallbackPort = true
                startListener(on: 0)
            }
            return
        }

        let newListener: NWListener
        do {
            newListener = try NWListener(using: parameters, on: nwPort)
        } catch {
            mediaLogger.warning("Media server failed to bind port \(port, privacy: .public): \(error.localizedDescription, privacy: .public)")
            if port != 0 && !didAttemptFallbackPort {
                didAttemptFallbackPort = true
                startListener(on: 0)
            }
            return
        }

        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
            Task { @MainActor [weak self, weak newListener] in
                guard let self, let newListener, self.listener === newListener else { return }
                self.handleListenerState(state, listener: newListener, requestedPort: port)
            }
        }

        newListener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in
                self?.handleNewConnection(connection)
            }
        }

        self.listener = newListener
        self.listeningPort = port
        newListener.start(queue: serverQueue)
    }

    private func handleListenerState(_ state: NWListener.State, listener: NWListener, requestedPort: UInt16) {
        switch state {
        case .ready:
            isRunning = true
            if let actualPort = listener.port?.rawValue {
                listeningPort = actualPort
            }
        case .failed(let error):
            mediaLogger.warning("Media listener failed on port \(requestedPort, privacy: .public): \(error.localizedDescription, privacy: .public)")
            listener.cancel()
            self.listener = nil
            isRunning = false
            listeningPort = 0
            if requestedPort != 0 && !didAttemptFallbackPort {
                didAttemptFallbackPort = true
                startListener(on: 0)
            }
        case .cancelled:
            isRunning = false
        default:
            break
        }
    }

    private func handleNewConnection(_ connection: NWConnection) {
        let connectionId = UUID()
        activeConnections[connectionId] = connection

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .ready:
                self.receiveRequestHeaders(on: connection, connectionId: connectionId, accumulated: Data())
            case .failed, .cancelled:
                Task { @MainActor [weak self] in
                    self?.activeConnections.removeValue(forKey: connectionId)
                }
            default:
                break
            }
        }

        connection.start(queue: serverQueue)
    }

    nonisolated private func receiveRequestHeaders(
        on connection: NWConnection,
        connectionId: UUID,
        accumulated: Data
    ) {
        if let headerRange = accumulated.range(of: Data("\r\n\r\n".utf8)) {
            let headerData = Data(accumulated[..<headerRange.lowerBound])
            let leftover = Data(accumulated[headerRange.upperBound...])
            handleParsedHeader(headerData, leftover: leftover, on: connection, connectionId: connectionId)
            return
        }

        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maxHeaderBytes) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if error != nil {
                self.closeConnection(connection, connectionId: connectionId)
                return
            }

            var buffer = accumulated
            if let data, !data.isEmpty {
                buffer.append(data)
            }

            if let headerRange = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = Data(buffer[..<headerRange.lowerBound])
                let leftover = Data(buffer[headerRange.upperBound...])
                self.handleParsedHeader(headerData, leftover: leftover, on: connection, connectionId: connectionId)
                return
            }

            if buffer.count >= Self.maxHeaderBytes {
                self.sendErrorResponse(status: "400 Bad Request", on: connection, connectionId: connectionId)
                return
            }

            if isComplete {
                self.closeConnection(connection, connectionId: connectionId)
                return
            }

            self.receiveRequestHeaders(on: connection, connectionId: connectionId, accumulated: buffer)
        }
    }

    nonisolated private func handleParsedHeader(
        _ headerData: Data,
        leftover: Data,
        on connection: NWConnection,
        connectionId: UUID
    ) {
        let parsed: CompanionMediaHTTPRequest
        switch CompanionMediaHTTPRequest.parse(headerData: headerData) {
        case .success(let request):
            parsed = request
        case .failure(.badRequest):
            sendErrorResponse(status: "400 Bad Request", on: connection, connectionId: connectionId)
            return
        case .failure(.methodNotAllowed):
            sendErrorResponse(status: "405 Method Not Allowed", on: connection, connectionId: connectionId)
            return
        case .failure(.notFound):
            sendErrorResponse(status: "404 Not Found", on: connection, connectionId: connectionId)
            return
        }

        guard let token = parsed.token, !token.isEmpty else {
            sendErrorResponse(status: "401 Unauthorized", on: connection, connectionId: connectionId)
            return
        }

        let isHead = parsed.method == "HEAD"
        switch parsed.route {
        case .clip(let clipId):
            guard let fileURL = tokenStore.resolve(token: token, clipId: clipId) else {
                sendErrorResponse(status: "401 Unauthorized", on: connection, connectionId: connectionId)
                return
            }
            serveFile(
                at: fileURL,
                rangeHeader: parsed.rangeHeader,
                isHead: isHead,
                cacheControl: nil,
                keepAlive: parsed.keepAlive,
                leftover: leftover,
                on: connection,
                connectionId: connectionId
            )

        case .hls(let clipId, let resource):
            guard let session = tokenStore.resolveHLS(token: token, clipId: clipId) else {
                sendErrorResponse(status: "401 Unauthorized", on: connection, connectionId: connectionId)
                return
            }
            if resource == "index.m3u8" {
                let (playlistData, isComplete) = session.renderPlaylist(token: token)
                let cacheControl = isComplete ? "private, max-age=300" : "no-cache, no-store"
                sendDataResponse(
                    data: playlistData,
                    contentType: "application/vnd.apple.mpegurl",
                    cacheControl: cacheControl,
                    isHead: isHead,
                    keepAlive: parsed.keepAlive,
                    leftover: leftover,
                    on: connection,
                    connectionId: connectionId
                )
                return
            }

            guard let fileURL = session.fileURL(forResource: resource) else {
                sendErrorResponse(status: "404 Not Found", on: connection, connectionId: connectionId)
                return
            }
            serveFile(
                at: fileURL,
                rangeHeader: parsed.rangeHeader,
                isHead: isHead,
                cacheControl: "private, max-age=3600",
                keepAlive: parsed.keepAlive,
                leftover: leftover,
                on: connection,
                connectionId: connectionId
            )
        }
    }

    nonisolated private static func connectionHeaders(keepAlive: Bool) -> [String] {
        if keepAlive {
            return ["Connection: keep-alive", "Keep-Alive: timeout=15, max=100"]
        }
        return ["Connection: close"]
    }

    nonisolated private func sendDataResponse(
        data: Data,
        contentType: String,
        cacheControl: String?,
        isHead: Bool,
        keepAlive: Bool,
        leftover: Data,
        on connection: NWConnection,
        connectionId: UUID
    ) {
        var headerLines = [
            "HTTP/1.1 200 OK",
            "Content-Length: \(data.count)",
            "Content-Type: \(contentType)"
        ]
        if let cacheControl {
            headerLines.append("Cache-Control: \(cacheControl)")
        }
        headerLines.append(contentsOf: Self.connectionHeaders(keepAlive: keepAlive))
        headerLines.append("")
        headerLines.append("")

        var payload = Data(headerLines.joined(separator: "\r\n").utf8)
        if !isHead {
            payload.append(data)
        }

        connection.send(content: payload, isComplete: !keepAlive, completion: .contentProcessed { [weak self] error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil || !keepAlive {
                self.closeConnection(connection, connectionId: connectionId)
                return
            }
            self.receiveRequestHeaders(on: connection, connectionId: connectionId, accumulated: leftover)
        })
    }

    nonisolated private func serveFile(
        at fileURL: URL,
        rangeHeader: String?,
        isHead: Bool,
        cacheControl: String?,
        keepAlive: Bool,
        leftover: Data,
        on connection: NWConnection,
        connectionId: UUID
    ) {
        let fileSize: Int64
        let fileHandle: FileHandle
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            guard let sizeNumber = attributes[.size] as? NSNumber else {
                sendErrorResponse(status: "404 Not Found", on: connection, connectionId: connectionId)
                return
            }
            fileSize = sizeNumber.int64Value
            fileHandle = try FileHandle(forReadingFrom: fileURL)
        } catch {
            sendErrorResponse(status: "404 Not Found", on: connection, connectionId: connectionId)
            return
        }

        let contentType = Self.mimeType(for: fileURL)
        if let rangeHeader {
            switch HTTPRangeParser.parse(rangeHeader, fileSize: fileSize) {
            case .success(let range):
                let length = range.upperBound - range.lowerBound + 1
                var headerLines = [
                    "HTTP/1.1 206 Partial Content",
                    "Accept-Ranges: bytes",
                    "Content-Range: bytes \(range.lowerBound)-\(range.upperBound)/\(fileSize)",
                    "Content-Length: \(length)",
                    "Content-Type: \(contentType)"
                ]
                if let cacheControl {
                    headerLines.append("Cache-Control: \(cacheControl)")
                }
                headerLines.append(contentsOf: Self.connectionHeaders(keepAlive: keepAlive))
                headerLines.append("")
                headerLines.append("")
                sendHeadersAndStream(
                    headers: headerLines.joined(separator: "\r\n"),
                    fileHandle: fileHandle,
                    startOffset: range.lowerBound,
                    length: isHead ? 0 : length,
                    keepAlive: keepAlive,
                    leftover: leftover,
                    on: connection,
                    connectionId: connectionId
                )
            case .failure(.unsatisfiable):
                try? fileHandle.close()
                let headers = [
                    "HTTP/1.1 416 Range Not Satisfiable",
                    "Content-Range: bytes */\(fileSize)",
                    "Content-Length: 0",
                    "Connection: close",
                    "",
                    ""
                ].joined(separator: "\r\n")
                sendErrorResponse(rawHeaders: headers, on: connection, connectionId: connectionId)
            case .failure(.invalidSyntax):
                try? fileHandle.close()
                sendErrorResponse(status: "400 Bad Request", on: connection, connectionId: connectionId)
            }
            return
        }

        var headerLines = [
            "HTTP/1.1 200 OK",
            "Accept-Ranges: bytes",
            "Content-Length: \(fileSize)",
            "Content-Type: \(contentType)"
        ]
        if let cacheControl {
            headerLines.append("Cache-Control: \(cacheControl)")
        }
        headerLines.append(contentsOf: Self.connectionHeaders(keepAlive: keepAlive))
        headerLines.append("")
        headerLines.append("")
        sendHeadersAndStream(
            headers: headerLines.joined(separator: "\r\n"),
            fileHandle: fileHandle,
            startOffset: 0,
            length: isHead ? 0 : fileSize,
            keepAlive: keepAlive,
            leftover: leftover,
            on: connection,
            connectionId: connectionId
        )
    }

    nonisolated private func sendHeadersAndStream(
        headers: String,
        fileHandle: FileHandle,
        startOffset: Int64,
        length: Int64,
        keepAlive: Bool,
        leftover: Data,
        on connection: NWConnection,
        connectionId: UUID
    ) {
        let headerData = Data(headers.utf8)
        let finishImmediately = length <= 0
        connection.send(content: headerData, isComplete: finishImmediately && !keepAlive, completion: .contentProcessed { [weak self] error in
            guard let self else {
                try? fileHandle.close()
                connection.cancel()
                return
            }
            if error != nil {
                try? fileHandle.close()
                self.closeConnection(connection, connectionId: connectionId)
                return
            }
            if finishImmediately {
                try? fileHandle.close()
                if keepAlive {
                    self.receiveRequestHeaders(on: connection, connectionId: connectionId, accumulated: leftover)
                } else {
                    self.closeConnection(connection, connectionId: connectionId)
                }
                return
            }
            self.ioQueue.async {
                do {
                    try fileHandle.seek(toOffset: UInt64(startOffset))
                    self.streamNextChunk(
                        fileHandle: fileHandle,
                        remaining: length,
                        keepAlive: keepAlive,
                        leftover: leftover,
                        on: connection,
                        connectionId: connectionId
                    )
                } catch {
                    try? fileHandle.close()
                    self.closeConnection(connection, connectionId: connectionId)
                }
            }
        })
    }

    nonisolated private func streamNextChunk(
        fileHandle: FileHandle,
        remaining: Int64,
        keepAlive: Bool,
        leftover: Data,
        on connection: NWConnection,
        connectionId: UUID
    ) {
        guard remaining > 0 else {
            try? fileHandle.close()
            if keepAlive {
                receiveRequestHeaders(on: connection, connectionId: connectionId, accumulated: leftover)
            } else {
                closeConnection(connection, connectionId: connectionId)
            }
            return
        }

        let toRead = Int(min(Int64(Self.streamChunkSize), remaining))
        let chunk: Data?
        do {
            chunk = try fileHandle.read(upToCount: toRead)
        } catch {
            try? fileHandle.close()
            closeConnection(connection, connectionId: connectionId)
            return
        }

        guard let chunk, !chunk.isEmpty else {
            try? fileHandle.close()
            closeConnection(connection, connectionId: connectionId)
            return
        }

        let nextRemaining = remaining - Int64(chunk.count)
        let isLastChunk = nextRemaining <= 0

        connection.send(content: chunk, isComplete: isLastChunk && !keepAlive, completion: .contentProcessed { [weak self] error in
            guard let self else {
                try? fileHandle.close()
                connection.cancel()
                return
            }
            if error != nil {
                try? fileHandle.close()
                self.closeConnection(connection, connectionId: connectionId)
                return
            }
            if isLastChunk {
                try? fileHandle.close()
                if keepAlive {
                    self.receiveRequestHeaders(on: connection, connectionId: connectionId, accumulated: leftover)
                } else {
                    self.closeConnection(connection, connectionId: connectionId)
                }
                return
            }
            self.ioQueue.async {
                self.streamNextChunk(
                    fileHandle: fileHandle,
                    remaining: nextRemaining,
                    keepAlive: keepAlive,
                    leftover: leftover,
                    on: connection,
                    connectionId: connectionId
                )
            }
        })
    }

    nonisolated private func sendErrorResponse(
        status: String,
        on connection: NWConnection,
        connectionId: UUID
    ) {
        let headers = [
            "HTTP/1.1 \(status)",
            "Content-Length: 0",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        sendErrorResponse(rawHeaders: headers, on: connection, connectionId: connectionId)
    }

    nonisolated private func sendErrorResponse(
        rawHeaders: String,
        on connection: NWConnection,
        connectionId: UUID
    ) {
        connection.send(content: Data(rawHeaders.utf8), isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.closeConnection(connection, connectionId: connectionId)
        })
    }

    nonisolated private func closeConnection(_ connection: NWConnection, connectionId: UUID) {
        connection.cancel()
        Task { @MainActor [weak self] in
            self?.activeConnections.removeValue(forKey: connectionId)
        }
    }
}
