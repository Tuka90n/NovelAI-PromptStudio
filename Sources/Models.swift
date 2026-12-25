import Foundation

struct TagItem: Identifiable, Codable, Hashable {
    var name: String
    var ja: String
    var desc: String
    var postCount: Int
    var category: String
    var subcategory: String
    var related: [String]
    var similar: [String]
    var source: String
    var updatedAt: String
    var rating: String
    var id: String { name }
    var isAdult: Bool { rating == "explicit" || rating == "questionable" || category.contains("成人") }

    enum CodingKeys: String, CodingKey {
        case name, ja, desc, description, descriptionJa = "description_ja", postCount, postCountSnake = "post_count", category, subcategory, related, similar, source, updatedAt, updatedAtSnake = "updated_at", rating, danbooruCategory = "danbooru_category"
    }
    init(name: String, ja: String = "", desc: String = "", postCount: Int = 0, category: String = "その他",
         subcategory: String = "", related: [String] = [], similar: [String] = [],
         source: String = "", updatedAt: String = "", rating: String = "general") {
        self.name = name; self.ja = ja; self.desc = desc; self.postCount = postCount
        self.category = category; self.subcategory = subcategory; self.related = related
        self.similar = similar; self.source = source; self.updatedAt = updatedAt; self.rating = rating
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        ja = (try? c.decode(String.self, forKey: .ja)) ?? ""
        desc = (try? c.decode(String.self, forKey: .desc)) ?? (try? c.decode(String.self, forKey: .description)) ?? (try? c.decode(String.self, forKey: .descriptionJa)) ?? ""
        postCount = (try? c.decode(Int.self, forKey: .postCount)) ?? (try? c.decode(Int.self, forKey: .postCountSnake)) ?? 0
        category = (try? c.decode(String.self, forKey: .category)) ?? "その他"
        subcategory = (try? c.decode(String.self, forKey: .subcategory)) ?? ""
        related = (try? c.decode([String].self, forKey: .related)) ?? []
        similar = (try? c.decode([String].self, forKey: .similar)) ?? []
        source = (try? c.decode(String.self, forKey: .source)) ?? ""
        updatedAt = (try? c.decode(String.self, forKey: .updatedAt)) ?? (try? c.decode(String.self, forKey: .updatedAtSnake)) ?? ""
        rating = (try? c.decode(String.self, forKey: .rating)) ?? (try? c.decode(String.self, forKey: .danbooruCategory)) ?? "general"
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name); try c.encode(ja, forKey: .ja)
        try c.encode(desc, forKey: .desc); try c.encode(postCount, forKey: .postCount)
        try c.encode(category, forKey: .category); try c.encode(subcategory, forKey: .subcategory)
        try c.encode(related, forKey: .related); try c.encode(similar, forKey: .similar)
        try c.encode(source, forKey: .source); try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(rating, forKey: .rating)
    }
}

struct TagFile: Codable { var tags: [TagItem] }

struct PromptEntry: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var tag: String
    var weight: Double = 1.0
    var negative: Bool = false
}

struct Preset: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var kind: String // キャラクター / 構図 / 画風 / その他
    var entries: [PromptEntry]
}

struct VerificationRecord: Codable, Hashable {
    var status: String = "未検証" // 未検証/効果あり/効果が強い/効果が弱い/効果なし/意図と異なる結果
    var memo: String = ""
    var date: String = ""
    var weight: Double = 1.0
}

struct ExportBundle: Codable {
    var entries: [PromptEntry]
    var presets: [Preset]
    var qualityChunk: String
    var negativeChunk: String
}

enum SortMode: String, CaseIterable, Identifiable {
    case postCount = "投稿件数順", name = "名前順", newest = "新着順", favorite = "お気に入り順"
    var id: String { rawValue }
}
