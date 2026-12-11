import Foundation

enum PayMethod: String, CaseIterable, Identifiable {
    case card, sbp
    var id: String { rawValue }
    var title: String { self == .card ? "Банковская карта" : "СБП" }
}

struct PaymentResponse: Decodable {
    let id: String
    let confirmationUrl: String
    enum CodingKeys: String, CodingKey { case id; case confirmationUrl = "confirmation_url" }
}

struct StatusResponse: Decodable { let status: String }

/// Клиент твоего бэкенда (см. /backend). Секретный ключ ЮKassa в приложении НЕ хранится.
struct PaymentService {
    private var base: URL {
        let s = Bundle.main.object(forInfoDictionaryKey: "BACKEND_URL") as? String ?? ""
        return URL(string: s) ?? URL(string: "https://invalid.example")!
    }

    func createPayment(amount: Decimal, description: String, method: PayMethod) async throws -> PaymentResponse {
        var req = URLRequest(url: base.appendingPathComponent("pay"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "amount": NSDecimalNumber(decimal: amount).stringValue,
            "description": description,
            "method": method.rawValue
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp)
        return try JSONDecoder().decode(PaymentResponse.self, from: data)
    }

    func status(id: String) async throws -> String {
        let url = base.appendingPathComponent("status").appendingPathComponent(id)
        let (data, resp) = try await URLSession.shared.data(from: url)
        try check(resp)
        return try JSONDecoder().decode(StatusResponse.self, from: data).status
    }

    private func check(_ resp: URLResponse) throws {
        guard let h = resp as? HTTPURLResponse, (200..<300).contains(h.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }
}
