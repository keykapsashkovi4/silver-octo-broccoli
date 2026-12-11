import Foundation

/// Сохраняем только маску карты. Полный номер никогда не записывается на диск.
struct SavedCard: Identifiable, Codable, Equatable {
    var id = UUID()
    var brand: String
    var last4: String
    var expiry: String   // MM/YY
}

struct ScannedCard {
    var pan: String      // живёт только в памяти, пока открыт экран
    var expiry: String

    var brand: String {
        if pan.hasPrefix("4") { return "Visa" }
        if let p = Int(pan.prefix(2)), (51...55).contains(p) { return "Mastercard" }
        if let p = Int(pan.prefix(4)), (2200...2204).contains(p) { return "МИР" }
        if let p = Int(pan.prefix(4)), (2221...2720).contains(p) { return "Mastercard" }
        return "Карта"
    }
    var last4: String { String(pan.suffix(4)) }
    var masked: String {
        let groups = stride(from: 0, to: pan.count, by: 4).map { i -> String in
            let s = pan.index(pan.startIndex, offsetBy: i)
            let e = pan.index(s, offsetBy: min(4, pan.count - i))
            return String(pan[s..<e])
        }
        return groups.enumerated().map { $0.offset == groups.count - 1 ? $0.element : "••••" }.joined(separator: " ")
    }
}

final class CardStore: ObservableObject {
    @Published private(set) var cards: [SavedCard] = []
    private let key = "saved_cards_v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([SavedCard].self, from: data) {
            cards = list
        }
    }

    func add(_ scanned: ScannedCard) {
        let card = SavedCard(brand: scanned.brand, last4: scanned.last4, expiry: scanned.expiry)
        guard !cards.contains(where: { $0.last4 == card.last4 && $0.expiry == card.expiry }) else { return }
        cards.append(card)
        save()
    }

    func remove(at offsets: IndexSet) {
        cards.remove(atOffsets: offsets)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(cards) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
