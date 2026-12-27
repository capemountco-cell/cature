import Foundation
import Network
import Security
import CryptoKit
import CatureCore

/// The encrypted local-network link between Silver on an iPhone and Silver for Mac.
///
/// TLS with a pre-shared key: the 32-byte key the Mac shows in its pairing QR code. Only a device that
/// scanned that code can connect or be connected to, and everything on the wire is encrypted. Nothing
/// goes through a server; both devices must be on the same network.
enum SyncTLS {
    static let identity = "silver-mac-sync-v1"

    static func parameters(key: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        // Derive the TLS key from the pairing key, so the raw pairing key is never used directly.
        let derived = HMAC<SHA256>.authenticationCode(for: Data(identity.utf8), using: SymmetricKey(data: key))
        let psk = Data(derived).withUnsafeBytes { DispatchData(bytes: $0) }
        let id = Data(identity.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, psk as __DispatchData, id as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions,
                                                    tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        // Pre-shared-key cipher suites are TLS 1.2 ones.
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let params = NWParameters(tls: tls, tcp: tcp)
        params.includePeerToPeer = true
        return params
    }
}

/// One connection, carrying `MacSync` messages and file bytes in both directions.
final class SyncChannel {
    let connection: NWConnection
    private var reader = MacSync.Reader()
    private let queue: DispatchQueue

    /// Called on `queue` with each event read from the other side.
    var onEvent: ((MacSync.Event) -> Void)?
    /// Called on `queue` once, when the connection ends for any reason.
    var onClose: ((Error?) -> Void)?
    var onReady: (() -> Void)?
    private var closed = false

    init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.onReady?()
                self.receive()
            case .failed(let e), .waiting(let e):
                self.close(e)
            case .cancelled:
                self.close(nil)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                do {
                    for event in try self.reader.feed(data) { self.onEvent?(event) }
                } catch {
                    self.close(error)
                    return
                }
            }
            if let error { self.close(error); return }
            if isComplete { self.close(nil); return }
            self.receive()
        }
    }

    /// Sends and calls back once the bytes are handed to the network, so a sender never runs ahead.
    func send(_ data: Data, completion: @escaping (Error?) -> Void) {
        connection.send(content: data, completion: .contentProcessed { completion($0) })
    }

    func send(_ message: MacSync.Message) {
        connection.send(content: MacSync.frame(message), completion: .contentProcessed { _ in })
    }

    func close(_ error: Error?) {
        guard !closed else { return }
        closed = true
        connection.cancel()
        onClose?(error)
    }
}
