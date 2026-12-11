import SwiftUI
import SafariServices

struct ContentView: View {
    @EnvironmentObject var store: CardStore
    @State private var scanned: ScannedCard?
    @State private var errorText: String?
    @State private var showPay = false
    private let reader = NFCCardReader()

    var body: some View {
        NavigationView {
            List {
                Section("Мои карты") {
                    if store.cards.isEmpty {
                        Text("Карт пока нет").foregroundColor(.secondary)
                    }
                    ForEach(store.cards) { c in
                        HStack {
                            Image(systemName: "creditcard.fill").foregroundColor(.accentColor)
                            VStack(alignment: .leading) {
                                Text("\(c.brand) •••• \(c.last4)").font(.headline)
                                Text("до \(c.expiry)").font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                    .onDelete(perform: store.remove)
                }
                Section {
                    Button { scan() } label: {
                        Label("Добавить карту по NFC", systemImage: "wave.3.right.circle")
                    }
                    Button { showPay = true } label: {
                        Label("Оплатить", systemImage: "rublesign.circle.fill")
                    }
                }
            }
            .navigationTitle("Кошелёк")
            .sheet(isPresented: $showPay) { PayView() }
            .alert("Карта считана", isPresented: Binding(get: { scanned != nil }, set: { if !$0 { scanned = nil } })) {
                Button("Сохранить") { if let s = scanned { store.add(s) }; scanned = nil }
                Button("Отмена", role: .cancel) { scanned = nil }
            } message: {
                Text("\(scanned?.brand ?? "") \(scanned?.masked ?? "")\nдо \(scanned?.expiry ?? "")\nСохраняются только последние 4 цифры.")
            }
            .alert("Ошибка", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorText ?? "") }
        }
    }

    private func scan() {
        reader.start { result in
            switch result {
            case .success(let c): scanned = c
            case .failure(let e): errorText = e.localizedDescription
            }
        }
    }
}

struct PayView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var comment = "Оплата"
    @State private var method: PayMethod = .card
    @State private var busy = false
    @State private var message: String?
    @State private var confirmURL: URL?
    @State private var paymentId: String?
    private let service = PaymentService()

    var body: some View {
        NavigationView {
            Form {
                Section("Сумма, ₽") {
                    TextField("0.00", text: $amount).keyboardType(.decimalPad)
                    TextField("Назначение", text: $comment)
                }
                Section("Способ") {
                    Picker("Способ", selection: $method) {
                        ForEach(PayMethod.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                }
                Section {
                    Button(busy ? "Подождите…" : "Оплатить") { Task { await pay() } }
                        .disabled(busy || Decimal(string: amount.replacingOccurrences(of: ",", with: ".")) == nil)
                }
                if let m = message { Section { Text(m) } }
            }
            .navigationTitle("Оплата")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .sheet(item: Binding(get: { confirmURL.map(IdentURL.init) }, set: { _ in confirmURL = nil; Task { await refresh() } })) {
                SafariView(url: $0.url)
            }
        }
    }

    private func pay() async {
        guard let value = Decimal(string: amount.replacingOccurrences(of: ",", with: ".")), value > 0 else { return }
        busy = true; message = nil
        defer { busy = false }
        do {
            let p = try await service.createPayment(amount: value, description: comment, method: method)
            paymentId = p.id
            confirmURL = URL(string: p.confirmationUrl)
        } catch {
            message = "Не удалось создать платёж: \(error.localizedDescription)"
        }
    }

    private func refresh() async {
        guard let id = paymentId else { return }
        do {
            switch try await service.status(id: id) {
            case "succeeded": message = "✅ Оплата прошла"
            case "canceled": message = "❌ Платёж отменён"
            default: message = "⏳ Ожидает подтверждения"
            }
        } catch { message = "Не удалось проверить статус" }
    }
}

struct IdentURL: Identifiable { let url: URL; var id: String { url.absoluteString } }

struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}
