import Foundation

// MARK: - MQTT 3.1.1, solo ciò che serve per ascoltare
// OpenF1 manda i dati in diretta con MQTT dentro un WebSocket. Qui ci sono i pacchetti, non la rete: collegarsi,
// iscriversi, ricevere (QoS 0 e 1), restare vivi. Un messaggio WebSocket può contenere mezzo pacchetto o più d'uno.
// Specifica: docs.oasis-open.org/mqtt/mqtt/v3.1.1

enum MQTT {
    enum Packet: Equatable {
        case connected(code: Int)                       // 0 = accettato
        case subscribed(id: Int, granted: [Int])        // 128 = rifiutato
        case message(topic: String, payload: Data, ack: Int?)
        case pong
        case other(Int)
    }

    static func connect(client: String, user: String, password: String, keepAlive: Int) -> Data {
        var b = string("MQTT")
        b += [4, 0b1100_0010, UInt8(keepAlive >> 8 & 255), UInt8(keepAlive & 255)]      // utente, password, sessione pulita
        b += string(client) + string(user) + string(password)
        return packet(0x10, b)
    }

    static func subscribe(id: Int, topics: [String]) -> Data {
        var b = [UInt8(id >> 8 & 255), UInt8(id & 255)]
        for t in topics { b += string(t) + [0] }
        return packet(0x82, b)
    }

    static func ack(_ id: Int) -> Data { packet(0x40, [UInt8(id >> 8 & 255), UInt8(id & 255)]) }
    static let ping = Data([0xC0, 0])
    static let disconnect = Data([0xE0, 0])

    /// Che cosa vuol dire un rifiuto.
    static func refusal(_ code: Int) -> String {
        switch code {
        case 4, 5: return "OpenF1 did not accept the account for live data."
        case 3: return "The live service is unavailable."
        default: return "The live service refused the connection (\(code))."
        }
    }

    private static func string(_ s: String) -> [UInt8] {
        let u = Array(s.utf8.prefix(65_535))
        return [UInt8(u.count >> 8), UInt8(u.count & 255)] + u
    }

    private static func packet(_ head: UInt8, _ body: [UInt8]) -> Data {
        var out = [head]
        var n = body.count
        repeat {
            let byte = UInt8(n % 128)
            n /= 128
            out.append(n > 0 ? byte | 128 : byte)
        } while n > 0
        return Data(out + body)
    }

    /// Rimette insieme i pacchetti da pezzi qualsiasi.
    struct Reader {
        static let maxSize = 8_000_000                  // byte: oltre, il flusso è rotto

        private var buffer: [UInt8] = []

        mutating func read(_ data: Data) throws -> [Packet] {
            buffer += data
            var out: [Packet] = []
            var at = 0
            while let (head, body) = try next(from: &at) { out.append(try decode(head, body)) }
            buffer.removeFirst(at)
            return out
        }

        private func next(from at: inout Int) throws -> (UInt8, ArraySlice<UInt8>)? {
            guard at < buffer.count else { return nil }
            var size = 0, scale = 1, i = at + 1
            while true {
                guard i < buffer.count else { return nil }
                size += Int(buffer[i] & 127) * scale
                i += 1
                if buffer[i - 1] < 128 { break }
                scale *= 128
                guard i - at <= 4 else { throw FeedError(text: "Broken live stream") }
            }
            guard size <= Self.maxSize else { throw FeedError(text: "Broken live stream") }
            guard i + size <= buffer.count else { return nil }
            defer { at = i + size }
            return (buffer[at], buffer[i..<(i + size)])
        }

        private func decode(_ head: UInt8, _ b: ArraySlice<UInt8>) throws -> Packet {
            let a = b.startIndex
            func word(_ i: Int) throws -> Int {
                guard i + 1 < b.endIndex else { throw FeedError(text: "Broken live stream") }
                return Int(b[i]) << 8 | Int(b[i + 1])
            }
            switch head >> 4 {
            case 2: return .connected(code: try word(a) & 255)
            case 3:
                let n = try word(a)
                var i = a + 2 + n
                guard i <= b.endIndex else { throw FeedError(text: "Broken live stream") }
                let topic = String(decoding: b[(a + 2)..<i], as: UTF8.self)
                var id: Int?
                if head >> 1 & 3 > 0 {
                    id = try word(i)
                    i += 2
                }
                return .message(topic: topic, payload: Data(b[i...]), ack: id)
            case 9: return .subscribed(id: try word(a), granted: b.dropFirst(2).map { Int($0) })
            case 13: return .pong
            default: return .other(Int(head >> 4))
            }
        }
    }
}
