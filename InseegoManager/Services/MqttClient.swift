import Foundation
import Network

/// Lightweight native Swift MQTT 3.1.1 over TLS client using Apple's Network.framework.
/// Zero third-party dependencies — connects directly to EMQX Cloud Serverless (port 8883).
final class SimpleMqttClient {
    enum State: Equatable {
        case disconnected
        case connecting
        case connected
        case failed(String)
    }

    var onStateChange: ((State) -> Void)?
    var onMessage: ((String, Data) -> Void)?

    private let queue = DispatchQueue(label: "com.inseegomanager.mqtt", qos: .userInitiated)
    private var connection: NWConnection?
    private var readBuffer = Data()
    private var pingTimer: DispatchSourceTimer?
    private var nextPacketId: UInt16 = 1

    private var host: String = ""
    private var port: UInt16 = 8883
    private var username: String = ""
    private var password: String = ""
    private var subscriptions: [String] = []
    private var isConnected = false

    func connect(
        host: String,
        port: UInt16 = 8883,
        username: String,
        password: String,
        subscriptions: [String]
    ) {
        disconnect()
        self.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        self.port = port
        self.username = username
        self.password = password
        self.subscriptions = subscriptions
        self.readBuffer.removeAll()
        self.isConnected = false

        guard !self.host.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else {
            notifyState(.failed("Địa chỉ MQTT Broker không hợp lệ."))
            return
        }

        notifyState(.connecting)

        let tlsOptions = NWProtocolTLS.Options()
        let params = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        let conn = NWConnection(host: NWEndpoint.Host(self.host), port: nwPort, using: params)
        self.connection = conn

        conn.stateUpdateHandler = { [weak self] nwState in
            guard let self else { return }
            switch nwState {
            case .ready:
                self.sendConnectPacket()
                self.receiveLoop()
            case .failed(let err):
                self.isConnected = false
                self.stopPingTimer()
                self.notifyState(.failed("Lỗi kết nối TLS: \(err.localizedDescription)"))
            case .waiting(let err):
                self.notifyState(.failed("Đang chờ mạng: \(err.localizedDescription)"))
            case .cancelled:
                self.isConnected = false
                self.stopPingTimer()
            default:
                break
            }
        }

        conn.start(queue: queue)
    }

    func disconnect() {
        stopPingTimer()
        if isConnected {
            sendRaw(Data([0xE0, 0x00])) // DISCONNECT
        }
        isConnected = false
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        readBuffer.removeAll()
        notifyState(.disconnected)
    }

    func publish(topic: String, message: String) {
        queue.async { [weak self] in
            guard let self, self.isConnected else { return }
            var body = Data()
            Self.appendMqttString(&body, topic)
            body.append(Data(message.utf8))
            var pkt = Data([0x30]) // PUBLISH QoS 0
            Self.appendRemainingLength(&pkt, body.count)
            pkt.append(body)
            self.sendRaw(pkt)
        }
    }

    // MARK: - Protocol Encoding

    private func sendConnectPacket() {
        let clientId = "ios_m2000_\(Int.random(in: 10000...99999))"
        var varHeader = Data()
        Self.appendMqttString(&varHeader, "MQTT")
        varHeader.append(0x04) // Protocol Level 4 (3.1.1)

        var flags: UInt8 = 0x02 // Clean Session
        if !username.isEmpty { flags |= 0x80 }
        if !password.isEmpty { flags |= 0x40 }
        varHeader.append(flags)

        // Keep Alive = 45s
        varHeader.append(0x00)
        varHeader.append(45)

        var payload = Data()
        Self.appendMqttString(&payload, clientId)
        if !username.isEmpty { Self.appendMqttString(&payload, username) }
        if !password.isEmpty { Self.appendMqttString(&payload, password) }

        var pkt = Data([0x10]) // CONNECT
        Self.appendRemainingLength(&pkt, varHeader.count + payload.count)
        pkt.append(varHeader)
        pkt.append(payload)
        sendRaw(pkt)
    }

    private func sendSubscribePackets() {
        guard !subscriptions.isEmpty else { return }
        let pid = nextPacketId
        nextPacketId = nextPacketId == UInt16.max ? 1 : nextPacketId + 1

        var body = Data()
        body.append(UInt8((pid >> 8) & 0xFF))
        body.append(UInt8(pid & 0xFF))
        for topic in subscriptions {
            Self.appendMqttString(&body, topic)
            body.append(0x00) // QoS 0
        }

        var pkt = Data([0x82]) // SUBSCRIBE
        Self.appendRemainingLength(&pkt, body.count)
        pkt.append(body)
        sendRaw(pkt)
    }

    private func startPingTimer() {
        stopPingTimer()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 25, repeating: 25)
        timer.setEventHandler { [weak self] in
            guard let self, self.isConnected else { return }
            self.sendRaw(Data([0xC0, 0x00])) // PINGREQ
        }
        timer.resume()
        pingTimer = timer
    }

    private func stopPingTimer() {
        pingTimer?.cancel()
        pingTimer = nil
    }

    private func sendRaw(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    // MARK: - Receiving & Parsing

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            if let content, !content.isEmpty {
                self.readBuffer.append(content)
                self.drainBuffer()
            }
            if let error {
                self.isConnected = false
                self.stopPingTimer()
                self.notifyState(.failed("Mất kết nối MQTT: \(error.localizedDescription)"))
                return
            }
            if isComplete {
                self.isConnected = false
                self.stopPingTimer()
                self.notifyState(.disconnected)
                return
            }
            self.receiveLoop()
        }
    }

    private func drainBuffer() {
        while readBuffer.count >= 2 {
            let headerByte = readBuffer[readBuffer.startIndex]
            // Decode variable-length Remaining Length
            var multiplier = 1
            var remainingLen = 0
            var idx = 1
            var completeLen = false
            while idx < readBuffer.count && idx <= 4 {
                let encoded = Int(readBuffer[readBuffer.startIndex + idx])
                remainingLen += (encoded & 127) * multiplier
                idx += 1
                if (encoded & 128) == 0 {
                    completeLen = true
                    break
                }
                multiplier *= 128
            }
            if !completeLen { return }

            let totalPacketLen = idx + remainingLen
            if readBuffer.count < totalPacketLen { return }

            let packetPayload = readBuffer.subdata(in: (readBuffer.startIndex + idx)..<(readBuffer.startIndex + totalPacketLen))
            readBuffer.removeFirst(totalPacketLen)

            handlePacket(header: headerByte, payload: packetPayload)
        }
    }

    private func handlePacket(header: UInt8, payload: Data) {
        let packetType = header >> 4
        switch packetType {
        case 2: // CONNACK
            guard payload.count >= 2 else { return }
            let rc = payload[1]
            if rc == 0 {
                isConnected = true
                startPingTimer()
                sendSubscribePackets()
                notifyState(.connected)
            } else {
                isConnected = false
                let msg = rc == 4 || rc == 5 ? "Sai Username hoặc Password EMQX Cloud." : "Broker từ chối kết nối (mã \(rc))."
                notifyState(.failed(msg))
            }

        case 3: // PUBLISH
            guard payload.count >= 2 else { return }
            let topicLen = (Int(payload[0]) << 8) | Int(payload[1])
            let qos = (header >> 1) & 0x03
            var cursor = 2
            guard cursor + topicLen <= payload.count else { return }
            let topicData = payload.subdata(in: cursor..<(cursor + topicLen))
            let topic = String(data: topicData, encoding: .utf8) ?? ""
            cursor += topicLen
            if qos > 0 {
                guard cursor + 2 <= payload.count else { return }
                cursor += 2 // skip Packet Identifier
            }
            let msgData = cursor <= payload.count ? payload.subdata(in: cursor..<payload.count) : Data()
            DispatchQueue.main.async { [weak self] in
                self?.onMessage?(topic, msgData)
            }

        default:
            break
        }
    }

    private func notifyState(_ state: State) {
        DispatchQueue.main.async { [weak self] in
            self?.onStateChange?(state)
        }
    }

    private static func appendMqttString(_ data: inout Data, _ str: String) {
        let utf8 = Data(str.utf8)
        data.append(UInt8((utf8.count >> 8) & 0xFF))
        data.append(UInt8(utf8.count & 0xFF))
        data.append(utf8)
    }

    private static func appendRemainingLength(_ data: inout Data, _ length: Int) {
        var x = length
        repeat {
            var encoded = UInt8(x % 128)
            x /= 128
            if x > 0 { encoded |= 0x80 }
            data.append(encoded)
        } while x > 0
    }
}
