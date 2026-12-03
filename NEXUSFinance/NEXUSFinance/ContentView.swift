
import SwiftUI
import UniformTypeIdentifiers

enum EntryKind: String, Codable, CaseIterable, Identifiable {
    case income = "Доход"
    case expense = "Расход"
    var id: String { rawValue }
    var sign: String { self == .income ? "+" : "−" }
    var tint: Color { self == .income ? Color(red: 0.65, green: 0.85, blue: 0.70) : Color(red: 0.95, green: 0.55, blue: 0.50) }
    var symbol: String { self == .income ? "arrow.down.left" : "arrow.up.right" }
    var categories: [String] {
        self == .income
        ? ["Зарплата", "Перевод", "Подработка", "Другое"]
        : ["Продукты", "Транспорт", "Покупки", "Жильё", "Здоровье", "Развлечения", "Другое"]
    }
}

struct FinanceEntry: Identifiable, Codable {
    var id: UUID = UUID()
    var kind: EntryKind
    var amount: Double
    var category: String
    var note: String
    var date: Date
}

struct FinanceBackup: Codable {
    var startingBalance: Double
    var entries: [FinanceEntry]
}

private struct LegacyWebBackup: Decodable {
    var base: Double
    var items: [LegacyWebItem]
}

private struct LegacyWebItem: Decodable {
    var kind: String
    var amount: Double
    var category: String
    var note: String
    var date: String
}

@MainActor
final class FinanceStore: ObservableObject {
    @Published var startingBalance: Double = 0 { didSet { save() } }
    @Published var entries: [FinanceEntry] = [] { didSet { save() } }

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("nexus-finance.json")
    }

    init() { load() }

    var balance: Double {
        startingBalance + entries.reduce(0) {
            $0 + ($1.kind == .income ? $1.amount : -$1.amount)
        }
    }

    var monthEntries: [FinanceEntry] {
        entries.filter {
            Calendar.current.isDate($0.date, equalTo: Date(), toGranularity: .month)
        }
    }

    var monthIncome: Double {
        monthEntries.filter { $0.kind == .income }.reduce(0) { $0 + $1.amount }
    }

    var monthExpense: Double {
        monthEntries.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amount }
    }

    func add(_ entry: FinanceEntry) {
        entries.append(entry)
        entries.sort { $0.date > $1.date }
    }

    func delete(_ entry: FinanceEntry) {
        entries.removeAll { $0.id == entry.id }
    }

    func backupData() -> Data? {
        try? JSONEncoder.nexus.encode(
            FinanceBackup(startingBalance: startingBalance, entries: entries)
        )
    }

    func restore(_ data: Data) throws {
        if let backup = try? JSONDecoder.nexus.decode(FinanceBackup.self, from: data) {
            startingBalance = backup.startingBalance
            entries = backup.entries.sorted { $0.date > $1.date }
            return
        }

        let legacy = try JSONDecoder().decode(LegacyWebBackup.self, from: data)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"

        startingBalance = legacy.base
        entries = legacy.items.compactMap { item in
            guard let date = formatter.date(from: item.date) else { return nil }
            return FinanceEntry(
                kind: item.kind == "income" ? .income : .expense,
                amount: item.amount,
                category: item.category,
                note: item.note,
                date: date
            )
        }.sorted { $0.date > $1.date }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let backup = try? JSONDecoder.nexus.decode(FinanceBackup.self, from: data)
        else { return }

        startingBalance = backup.startingBalance
        entries = backup.entries.sorted { $0.date > $1.date }
    }

    private func save() {
        guard let data = backupData() else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

extension JSONEncoder {
    static var nexus: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var nexus: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ContentView: View {
    @StateObject private var store = FinanceStore()
    @State private var showingEntry = false
    @State private var entryKind: EntryKind = .expense
    @State private var showingSettings = false
    @State private var showingBalanceEditor = false
    @State private var balanceText = ""
    @State private var exportDocument: BackupDocument?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var alertMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    balanceCard

                    HStack(spacing: 11) {
                        actionButton(title: "Доход", symbol: "plus", kind: .income)
                        actionButton(title: "Расход", symbol: "minus", kind: .expense)
                    }

                    HStack(spacing: 11) {
                        summaryTile(
                            title: "Доходы за месяц",
                            value: store.monthIncome,
                            color: EntryKind.income.tint,
                            sign: "+"
                        )
                        summaryTile(
                            title: "Расходы за месяц",
                            value: store.monthExpense,
                            color: EntryKind.expense.tint,
                            sign: "−"
                        )
                    }

                    historySection
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(Color(red: 0.06, green: 0.08, blue: 0.07))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NEXUS")
                            .font(.system(size: 21, weight: .black, design: .rounded))
                            .tracking(2)
                        Text("ЛИЧНЫЕ ФИНАНСЫ")
                            .font(.system(size: 9, weight: .medium))
                            .tracking(1.5)
                            .foregroundStyle(.secondary)
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingSettings = true } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 18, weight: .medium))
                    }
                }
            }
            .toolbarBackground(Color(red: 0.06, green: 0.08, blue: 0.07), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showingEntry) {
                EntryForm(kind: entryKind) { entry in store.add(entry) }
            }
            .sheet(isPresented: $showingSettings) {
                settingsSheet
            }
            .alert("Начальный баланс", isPresented: $showingBalanceEditor) {
                TextField("Сумма в рублях", text: $balanceText)
                    .keyboardType(.decimalPad)
                Button("Сохранить") {
                    let normalized = balanceText.replacingOccurrences(of: ",", with: ".")
                    if let value = Double(normalized), value >= 0 {
                        store.startingBalance = value
                    }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Укажи сумму, которая уже была у тебя до записанных операций.")
            }
            .alert(
                "NEXUS FINANCE",
                isPresented: Binding(
                    get: { alertMessage != nil },
                    set: { if !$0 { alertMessage = nil } }
                )
            ) {
                Button("ОК", role: .cancel) { alertMessage = nil }
            } message: {
                Text(alertMessage ?? "")
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: .json,
                defaultFilename: "NEXUS-Finance-Backup"
            ) { result in
                if case .failure(let error) = result {
                    alertMessage = "Не удалось сохранить копию: \(error.localizedDescription)"
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer {
                        if access { url.stopAccessingSecurityScopedResource() }
                    }
                    try store.restore(Data(contentsOf: url))
                    alertMessage = "Резервная копия восстановлена."
                } catch {
                    alertMessage = "Не удалось восстановить копию. Проверь файл."
                }
            }
        }
        .tint(Color(red: 0.65, green: 0.85, blue: 0.70))
    }

    private var balanceCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("ТЕКУЩИЙ БАЛАНС")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Color.white.opacity(0.75))

            Text(
                store.balance,
                format: .currency(code: "RUB").locale(Locale(identifier: "ru_RU"))
            )
            .font(.system(size: 37, weight: .bold, design: .rounded))
            .minimumScaleFactor(0.55)
            .lineLimit(1)

            HStack {
                Text("Начальный: \(store.startingBalance, format: .currency(code: "RUB").locale(Locale(identifier: "ru_RU")))")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.75))

                Spacer()

                Button("Изменить") {
                    balanceText = store.startingBalance == 0 ? "" : String(store.startingBalance)
                    showingBalanceEditor = true
                }
                .font(.system(size: 12, weight: .semibold))
            }
        }
        .padding(21)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.23, blue: 0.17),
                    Color(red: 0.09, green: 0.14, blue: 0.10)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 23)
                .stroke(Color(red: 0.25, green: 0.37, blue: 0.28), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 23))
    }

    private func actionButton(title: String, symbol: String, kind: EntryKind) -> some View {
        Button {
            entryKind = kind
            showingEntry = true
        } label: {
            Label(title, systemImage: symbol)
                .font(.system(size: 15, weight: .bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    kind == .income
                    ? EntryKind.income.tint
                    : Color(red: 0.24, green: 0.16, blue: 0.15)
                )
                .foregroundStyle(
                    kind == .income
                    ? Color(red: 0.07, green: 0.12, blue: 0.08)
                    : EntryKind.expense.tint
                )
                .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func summaryTile(
        title: String,
        value: Double,
        color: Color,
        sign: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Text("\(sign)\(value, format: .currency(code: "RUB").locale(Locale(identifier: "ru_RU")))")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .minimumScaleFactor(0.65)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(Color(red: 0.10, green: 0.13, blue: 0.11))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Последние операции")
                    .font(.system(size: 18, weight: .bold))
                Spacer()
                Text("\(store.entries.count)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            if store.entries.isEmpty {
                Text("Пока нет операций.\nДобавь первый доход или расход.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .background(Color(red: 0.10, green: 0.13, blue: 0.11))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            } else {
                ForEach(store.entries) { entry in
                    HStack(spacing: 11) {
                        Image(systemName: entry.kind.symbol)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(entry.kind.tint)
                            .frame(width: 38, height: 38)
                            .background(Color.white.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.note.isEmpty ? entry.category : entry.note)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)

                            Text("\(entry.category) · \(entry.date.formatted(date: .numeric, time: .omitted))")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 4)

                        Text("\(entry.kind.sign)\(entry.amount, format: .currency(code: "RUB").locale(Locale(identifier: "ru_RU")))")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(entry.kind.tint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(12)
                    .background(Color(red: 0.10, green: 0.13, blue: 0.11))
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                    .contextMenu {
                        Button(role: .destructive) {
                            store.delete(entry)
                        } label: {
                            Label("Удалить", systemImage: "trash")
                        }
                    }
                }
            }

            Text("Чтобы удалить операцию, зажми её пальцем.")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 3)
    }

    private var settingsSheet: some View {
        NavigationStack {
            List {
                Section("Резервная копия") {
                    Button {
                        exportDocument = store.backupData().map { BackupDocument(data: $0) }
                        showExporter = true
                        showingSettings = false
                    } label: {
                        Label("Экспортировать данные", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        showImporter = true
                        showingSettings = false
                    } label: {
                        Label("Восстановить из копии", systemImage: "square.and.arrow.down")
                    }
                }

                Section {
                    Text("Данные хранятся локально на этом iPhone. Регулярно сохраняй резервную копию.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { showingSettings = false }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct EntryForm: View {
    @Environment(\.dismiss) private var dismiss
    let kind: EntryKind
    let onSave: (FinanceEntry) -> Void

    @State private var amount = ""
    @State private var category = ""
    @State private var note = ""
    @State private var date = Date()
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Сумма") {
                    TextField("0 ₽", text: $amount)
                        .keyboardType(.decimalPad)
                }

                Section("Категория") {
                    Picker("Категория", selection: $category) {
                        ForEach(kind.categories, id: \.self) {
                            Text($0).tag($0)
                        }
                    }
                }

                Section("Комментарий") {
                    TextField("Необязательно", text: $note)
                        .textInputAutocapitalization(.sentences)
                }

                Section("Дата") {
                    DatePicker("Дата операции", selection: $date, displayedComponents: .date)
                }

                if let error {
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.footnote)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.06, green: 0.08, blue: 0.07))
            .navigationTitle(kind == .income ? "Новый доход" : "Новый расход")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Отмена") { dismiss() }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Сохранить") { save() }
                        .fontWeight(.bold)
                }
            }
            .onAppear {
                category = kind.categories[0]
            }
        }
        .tint(EntryKind.income.tint)
        .preferredColorScheme(.dark)
    }

    private func save() {
        let normalized = amount
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")

        guard let value = Double(normalized), value > 0 else {
            error = "Введи корректную сумму больше нуля."
            return
        }

        onSave(
            FinanceEntry(
                kind: kind,
                amount: value,
                category: category,
                note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                date: date
            )
        )
        dismiss()
    }
}
