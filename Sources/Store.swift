import Foundation
import SwiftUI

@MainActor
final class Store: ObservableObject {
    @Published var tags: [TagItem] = []
    @Published var favorites: Set<String> = []
    @Published var history: [String] = []
    @Published var entries: [PromptEntry] = []
    @Published var presets: [Preset] = []
    @Published var verifications: [String: VerificationRecord] = [:]
    @Published var qualityChunk: String = "very aesthetic, masterpiece, no text"
    @Published var negativeChunk: String = "lowres, bad anatomy, bad hands, text, error, missing fingers, extra digit, fewer digits, cropped, worst quality, low quality, normal quality, jpeg artifacts, signature, watermark, username, blurry"
    @Published var showAdult: Bool = false { didSet { saveSettings() } }
    @Published var useUnderscore: Bool = false { didSet { saveSettings() } }
    @Published var appearance: String = "system" { didSet { saveSettings() } } // system/light/dark
    @Published var autoUpdateCheck: Bool = true { didSet { saveSettings() } }
    @Published var updateURL: String = "" { didSet { saveSettings() } }
    @Published var updateStatus: String = "未確認"
    @Published var lastUpdateCheck: String = ""
    @Published var updateLog: [String] = []
    @Published var newTagNames: [String] = []
    @Published var savedPrompts: [String] = []

    private let defaults = UserDefaults.standard
    private var cacheURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("tags-cache.json")
    }

    init() { loadAll() }

    // MARK: - Loading (bundled tags.json -> cache override)
    func loadAll() {
        loadSettings()
        favorites = Set(decode([String].self, "favorites") ?? [])
        history = decode([String].self, "history") ?? []
        entries = decode([PromptEntry].self, "entries") ?? []
        presets = decode([Preset].self, "presets") ?? []
        verifications = decode([String: VerificationRecord].self, "verifications") ?? [:]
        savedPrompts = decode([String].self, "savedPrompts") ?? []
        updateLog = decode([String].self, "updateLog") ?? []
        newTagNames = decode([String].self, "newTagNames") ?? []
        if let q = defaults.string(forKey: "qualityChunk") { qualityChunk = q }
        if let n = defaults.string(forKey: "negativeChunk") { negativeChunk = n }
        lastUpdateCheck = defaults.string(forKey: "lastUpdateCheck") ?? ""
        tags = loadTagsFromCache() ?? loadBundledTags()
        if autoUpdateCheck { Task { await checkForUpdates(manual: false) } }
    }

    private func parseTagData(_ data: Data) -> [TagItem]? {
        let dec = JSONDecoder()
        if let arr = try? dec.decode([TagItem].self, from: data) { return arr }
        if let file = try? dec.decode(TagFile.self, from: data) { return file.tags }
        return nil
    }
    private func loadBundledTags() -> [TagItem] {
        // Bundled database: Resources/tags.json.gz (23,000 tags), gzip-decompressed at launch.
        if let url = Bundle.main.url(forResource: "tags.json", withExtension: "gz"),
           let raw = try? Data(contentsOf: url),
           let data = Gzip.decompress(raw),
           let parsed = parseTagData(data) { return parsed }
        guard let url = Bundle.main.url(forResource: "tags", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let parsed = parseTagData(data) else { return [] }
        return parsed
    }
    private func loadTagsFromCache() -> [TagItem]? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return parseTagData(data)
    }

    // MARK: - Persistence helpers (user data kept separate from tag DB)
    private func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    private func encode<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
    func saveUserData() {
        encode(Array(favorites), "favorites"); encode(history, "history")
        encode(entries, "entries"); encode(presets, "presets")
        encode(verifications, "verifications"); encode(savedPrompts, "savedPrompts")
        encode(updateLog, "updateLog"); encode(newTagNames, "newTagNames")
        defaults.set(qualityChunk, forKey: "qualityChunk")
        defaults.set(negativeChunk, forKey: "negativeChunk")
        defaults.set(lastUpdateCheck, forKey: "lastUpdateCheck")
    }
    private func loadSettings() {
        showAdult = defaults.bool(forKey: "showAdult")
        useUnderscore = defaults.bool(forKey: "useUnderscore")
        appearance = defaults.string(forKey: "appearance") ?? "system"
        autoUpdateCheck = defaults.object(forKey: "autoUpdateCheck") as? Bool ?? true
        updateURL = defaults.string(forKey: "updateURL") ?? ""
    }
    private func saveSettings() {
        defaults.set(showAdult, forKey: "showAdult")
        defaults.set(useUnderscore, forKey: "useUnderscore")
        defaults.set(appearance, forKey: "appearance")
        defaults.set(autoUpdateCheck, forKey: "autoUpdateCheck")
        defaults.set(updateURL, forKey: "updateURL")
    }

    // MARK: - Queries
    var visibleTags: [TagItem] { showAdult ? tags : tags.filter { !$0.isAdult } }
    var categories: [(name: String, count: Int)] {
        Dictionary(grouping: visibleTags, by: { $0.category })
            .map { (name: $0.key, count: $0.value.count) }
            .sorted { $0.count > $1.count }
    }
    func search(query: String, category: String?, sort: SortMode, favoritesOnly: Bool = false) -> [TagItem] {
        var result = visibleTags
        if let category { result = result.filter { $0.category == category } }
        if favoritesOnly { result = result.filter { favorites.contains($0.name) } }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            result = result.filter {
                $0.name.lowercased().contains(q) || $0.ja.contains(query) ||
                $0.desc.contains(query) || $0.subcategory.contains(query) ||
                $0.related.contains { $0.lowercased().contains(q) }
            }
        }
        switch sort {
        case .postCount: result.sort { $0.postCount > $1.postCount }
        case .name: result.sort { $0.name < $1.name }
        case .newest: result.sort { $0.updatedAt > $1.updatedAt }
        case .favorite:
            result.sort {
                let a = favorites.contains($0.name), b = favorites.contains($1.name)
                return a == b ? $0.postCount > $1.postCount : a
            }
        }
        return result
    }
    func tag(named name: String) -> TagItem? { tags.first { $0.name == name } }

    // MARK: - User actions
    func toggleFavorite(_ name: String) {
        if favorites.contains(name) { favorites.remove(name) } else { favorites.insert(name) }
        saveUserData()
    }
    func recordHistory(_ name: String) {
        history.removeAll { $0 == name }
        history.insert(name, at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
        saveUserData()
    }
    func addToBuilder(_ name: String, negative: Bool) {
        entries.append(PromptEntry(tag: name, negative: negative))
        recordHistory(name); saveUserData()
    }
    var duplicateTags: [String] {
        let names = entries.map { "\($0.negative ? "-" : "+")\($0.tag)" }
        return Array(Set(names.filter { n in names.filter { $0 == n }.count > 1 })).sorted()
    }
    func removeDuplicates() {
        var seen = Set<String>()
        entries = entries.filter { seen.insert("\($0.negative ? "-" : "+")\($0.tag)").inserted }
        saveUserData()
    }

    // MARK: - NovelAI V5 output (numeric emphasis: 1.5::tag:: / -1::tag::)
    func formatEntry(_ e: PromptEntry) -> String {
        let t = useUnderscore ? e.tag.replacingOccurrences(of: " ", with: "_")
                              : e.tag.replacingOccurrences(of: "_", with: " ")
        if abs(e.weight - 1.0) < 0.001 { return t }
        let w = e.weight == e.weight.rounded() ? String(Int(e.weight))
            : String(format: "%.2f", e.weight).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\.$", with: "", options: .regularExpression)
        return "\(w)::\(t)::"
    }
    func positivePrompt(includeChunk: Bool = true) -> String {
        var parts = entries.filter { !$0.negative }.map(formatEntry)
        if includeChunk && !qualityChunk.isEmpty { parts.append(qualityChunk) }
        return parts.joined(separator: ", ")
    }
    func negativePrompt(includeChunk: Bool = true) -> String {
        var parts = entries.filter { $0.negative }.map(formatEntry)
        if includeChunk && !negativeChunk.isEmpty { parts.append(negativeChunk) }
        return parts.joined(separator: ", ")
    }

    // MARK: - Verification (Full / Curated separate)
    func verification(tag: String, model: String) -> VerificationRecord {
        verifications["\(tag)|\(model)"] ?? VerificationRecord()
    }
    func setVerification(tag: String, model: String, record: VerificationRecord) {
        var r = record
        if r.date.isEmpty { r.date = Self.todayString() }
        verifications["\(tag)|\(model)"] = r
        saveUserData()
    }
    static func todayString() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    // MARK: - Update check (stub endpoint; diff merge, user data untouched)
    func checkForUpdates(manual: Bool) async {
        lastUpdateCheck = Self.todayString()
        guard let url = URL(string: updateURL), updateURL.hasPrefix("https://") else {
            updateStatus = "更新先URL未設定（同梱／キャッシュ済みデータでオフライン利用可）"
            if manual { log("更新確認: URL未設定のためスキップ") }
            saveUserData(); return
        }
        updateStatus = "確認中…"
        do {
            var req = URLRequest(url: url); req.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let remote = parseTagData(data) else {
                updateStatus = "更新失敗（応答不正）。キャッシュ済みデータを継続使用"
                log("更新失敗: 応答不正"); saveUserData(); return
            }
            let oldNames = Set(tags.map { $0.name })
            let added = remote.filter { !oldNames.contains($0.name) }.map { $0.name }
            // Differential merge: remote wins per-tag; favorites/presets/verifications are separate stores.
            var merged = Dictionary(uniqueKeysWithValues: tags.map { ($0.name, $0) })
            for t in remote { merged[t.name] = t }
            tags = Array(merged.values)
            newTagNames = added
            if let encoded = try? JSONEncoder().encode(tags) { try? encoded.write(to: cacheURL) }
            updateStatus = "更新完了: 全\(tags.count)件（新規\(added.count)件）"
            log(updateStatus)
        } catch {
            updateStatus = "更新失敗（通信エラー）。キャッシュ済みデータを継続使用"
            log("更新失敗: \(error.localizedDescription)")
        }
        saveUserData()
    }
    private func log(_ message: String) {
        updateLog.insert("\(Self.todayString()) \(message)", at: 0)
        if updateLog.count > 50 { updateLog = Array(updateLog.prefix(50)) }
    }
    func clearCache() {
        try? FileManager.default.removeItem(at: cacheURL)
        tags = loadBundledTags()
        updateStatus = "キャッシュを消去し同梱データに戻しました（お気に入り等は保持）"
        log(updateStatus); saveUserData()
    }
}
