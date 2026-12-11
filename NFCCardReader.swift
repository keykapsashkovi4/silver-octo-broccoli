import CoreNFC

enum NFCCardError: LocalizedError {
    case unavailable, notPaymentCard, noData
    var errorDescription: String? {
        switch self {
        case .unavailable: return "NFC недоступен на этом устройстве."
        case .notPaymentCard: return "Это не платёжная карта."
        case .noData: return "Банк не отдаёт данные карты по NFC. Введите карту вручную."
        }
    }
}

/// Читает номер и срок действия EMV-карты (Visa / Mastercard / МИР) по NFC.
final class NFCCardReader: NSObject, NFCTagReaderSessionDelegate {
    private var session: NFCTagReaderSession?
    private var completion: ((Result<ScannedCard, Error>) -> Void)?

    func start(_ completion: @escaping (Result<ScannedCard, Error>) -> Void) {
        guard NFCTagReaderSession.readingAvailable else {
            completion(.failure(NFCCardError.unavailable)); return
        }
        self.completion = completion
        session = NFCTagReaderSession(pollingOption: .iso14443, delegate: self)
        session?.alertMessage = "Поднесите карту к верхней части iPhone."
        session?.begin()
    }

    private func finish(_ result: Result<ScannedCard, Error>) {
        let c = completion
        completion = nil
        DispatchQueue.main.async { c?(result) }
    }

    // MARK: NFCTagReaderSessionDelegate
    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        guard completion != nil else { return }
        if let e = error as? NFCReaderError, e.code == .readerSessionInvalidationErrorUserCanceled {
            completion = nil
            return
        }
        finish(.failure(error))
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let first = tags.first, case .iso7816(let tag) = first else {
            session.invalidate(errorMessage: NFCCardError.notPaymentCard.localizedDescription)
            finish(.failure(NFCCardError.notPaymentCard))
            return
        }
        session.connect(to: first) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                session.invalidate(errorMessage: "Не удалось подключиться.")
                self.finish(.failure(error)); return
            }
            Task {
                do {
                    let card = try await self.readCard(tag)
                    session.alertMessage = "Карта считана"
                    session.invalidate()
                    self.finish(.success(card))
                } catch {
                    session.invalidate(errorMessage: error.localizedDescription)
                    self.finish(.failure(error))
                }
            }
        }
    }

    // MARK: EMV
    private func send(_ tag: NFCISO7816Tag, cla: UInt8 = 0x00, ins: UInt8, p1: UInt8, p2: UInt8,
                      data: Data = Data(), le: Int = 256) async throws -> Data {
        let apdu = NFCISO7816APDU(instructionClass: cla, instructionCode: ins,
                                  p1Parameter: p1, p2Parameter: p2,
                                  data: data, expectedResponseLength: le)
        return try await withCheckedThrowingContinuation { cont in
            tag.sendCommand(apdu: apdu) { resp, sw1, sw2, error in
                if let error = error { cont.resume(throwing: error); return }
                guard sw1 == 0x90 || sw1 == 0x61 else { cont.resume(throwing: NFCCardError.noData); return }
                cont.resume(returning: resp)
            }
        }
    }

    private func readCard(_ tag: NFCISO7816Tag) async throws -> ScannedCard {
        // 1. PPSE → список приложений
        let ppse = Data("2PAY.SYS.DDF01".utf8)
        let ppseResp = try await send(tag, ins: 0xA4, p1: 0x04, p2: 0x00, data: ppse)
        let aids = TLV.parse(ppseResp).filter { $0.tag == 0x4F }.map { $0.value }
        guard let aid = aids.first else { throw NFCCardError.notPaymentCard }

        // 2. SELECT AID
        _ = try await send(tag, ins: 0xA4, p1: 0x04, p2: 0x00, data: aid)

        // 3. GET PROCESSING OPTIONS (пустой PDOL)
        var records: [TLV.Item] = []
        if let gpo = try? await send(tag, cla: 0x80, ins: 0xA8, p1: 0x00, p2: 0x00,
                                      data: Data([0x83, 0x00])) {
            records += TLV.parse(gpo)
        }

        // 4. READ RECORD по всем SFI/записям (дёшево, останавливаемся при ошибке записи)
        for sfi in 1...4 {
            for rec in 1...6 {
                guard let r = try? await send(tag, ins: 0xB2, p1: UInt8(rec),
                                              p2: UInt8((sfi << 3) | 4), le: 256) else { break }
                records += TLV.parse(r)
            }
        }

        var pan: String?
        var expiry: String?

        if let t = records.first(where: { $0.tag == 0x5A }) {
            pan = t.value.hex.replacingOccurrences(of: "F", with: "")
        }
        if let t = records.first(where: { $0.tag == 0x5F24 }) {
            let h = t.value.hex  // YYMMDD
            if h.count >= 4 { expiry = "\(h.dropFirst(2).prefix(2))/\(h.prefix(2))" }
        }
        if pan == nil || expiry == nil, let t = records.first(where: { $0.tag == 0x57 }) {
            let parts = t.value.hex.split(separator: "D", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                if pan == nil { pan = parts[0] }
                if expiry == nil, parts[1].count >= 4 {
                    expiry = "\(parts[1].dropFirst(2).prefix(2))/\(parts[1].prefix(2))"
                }
            }
        }
        guard let p = pan, p.count >= 13, let e = expiry else { throw NFCCardError.noData }
        return ScannedCard(pan: p, expiry: e)
    }
}

// MARK: - BER-TLV
enum TLV {
    struct Item { let tag: Int; let value: Data }

    private static let constructed: Set<Int> = [0x6F, 0xA5, 0x61, 0x70, 0x77, 0xBF0C, 0x73]

    static func parse(_ data: Data) -> [Item] {
        var out: [Item] = []
        let b = [UInt8](data)
        var i = 0
        while i < b.count {
            var tag = Int(b[i]); i += 1
            if tag & 0x1F == 0x1F {
                while i < b.count {
                    tag = (tag << 8) | Int(b[i]); i += 1
                    if b[i - 1] & 0x80 == 0 { break }
                }
            }
            guard i < b.count else { break }
            var len = Int(b[i]); i += 1
            if len & 0x80 != 0 {
                let n = len & 0x7F
                guard n <= 2, i + n <= b.count else { break }
                len = 0
                for _ in 0..<n { len = (len << 8) | Int(b[i]); i += 1 }
            }
            guard i + len <= b.count else { break }
            let value = Data(b[i..<(i + len)])
            i += len
            out.append(Item(tag: tag, value: value))
            if constructed.contains(tag) { out += parse(value) }
        }
        return out
    }
}

extension Data {
    var hex: String { map { String(format: "%02X", $0) }.joined() }
}
