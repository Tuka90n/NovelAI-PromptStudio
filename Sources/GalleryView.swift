import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct GalleryView: View {
    @EnvironmentObject var store: Store
    @State private var query = ""
    @State private var category: String? = nil
    @State private var sort: SortMode = .postCount
    @State private var favoritesOnly = false
    @State private var detail: TagItem? = nil
    @State private var toast = ""

    private var results: [TagItem] {
        store.search(query: query, category: category, sort: sort, favoritesOnly: favoritesOnly)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                categoryBar
                HStack {
                    Picker("並び順", selection: $sort) {
                        ForEach(SortMode.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.menu)
                    Toggle("お気に入りのみ", isOn: $favoritesOnly).fixedSize()
                    Spacer()
                    Button { randomTag() } label: { Label("ランダム", systemImage: "shuffle") }
                }
                .padding(.horizontal)
                Text("\(results.count)件").font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10)], spacing: 10) {
                        ForEach(results) { tag in card(tag) }
                    }.padding(.horizontal)
                }
                if !toast.isEmpty {
                    Text(toast).font(.caption).padding(6)
                        .background(.thinMaterial, in: Capsule())
                }
            }
            .navigationTitle("タグ辞典")
            .searchable(text: $query, prompt: "英語タグ・日本語で検索")
            .sheet(item: $detail) { tag in
                NavigationStack { TagDetailView(tag: tag) }
            }
        }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "すべて (\(store.visibleTags.count))", selected: category == nil) { category = nil }
                ForEach(store.categories, id: \.name) { c in
                    chip(title: "\(c.name) (\(c.count))", selected: category == c.name) { category = c.name }
                }
            }.padding(.horizontal)
        }
    }
    private func chip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption).padding(.horizontal, 10).padding(.vertical, 6)
            .background(selected ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
            .foregroundStyle(selected ? .white : .primary)
    }

    private func card(_ tag: TagItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(tag.name).font(.subheadline.bold()).lineLimit(2)
                Spacer()
                Button {
                    store.toggleFavorite(tag.name)
                } label: {
                    Image(systemName: store.favorites.contains(tag.name) ? "star.fill" : "star")
                        .foregroundStyle(.yellow)
                }.buttonStyle(.plain)
            }
            if !tag.ja.isEmpty { Text(tag.ja).font(.caption).lineLimit(2) }
            HStack {
                Text(tag.category).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("\(tag.postCount)件").font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button("+追加") { store.addToBuilder(tag.name, negative: false); showToast("ポジティブに追加: \(tag.name)") }
                Button("−追加") { store.addToBuilder(tag.name, negative: true); showToast("ネガティブに追加: \(tag.name)") }
                Button("詳細") { detail = tag }
            }.font(.caption).buttonStyle(.bordered)
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .onTapGesture { copy(tag.name); store.recordHistory(tag.name); showToast("コピー: \(tag.name)") }
        .onLongPressGesture { detail = tag }
    }

    private func randomTag() {
        if let t = store.visibleTags.randomElement() { detail = t }
    }
    private func showToast(_ s: String) {
        toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { if toast == s { toast = "" } }
    }
}

func copy(_ text: String) {
    #if canImport(UIKit)
    UIPasteboard.general.string = text
    #endif
}

struct TagDetailView: View {
    @EnvironmentObject var store: Store
    let tag: TagItem
    @State private var model = "full" // full / curated
    @State private var record = VerificationRecord()

    var body: some View {
        Form {
            Section("タグ") {
                LabeledContent("英語タグ", value: tag.name)
                LabeledContent("日本語訳", value: tag.ja.isEmpty ? "—" : tag.ja)
                LabeledContent("Danbooru投稿件数", value: "\(tag.postCount)件（V5での有効性とは別）")
                LabeledContent("カテゴリー", value: "\(tag.category) / \(tag.subcategory)")
                LabeledContent("レーティング", value: tag.rating)
                LabeledContent("取得元", value: tag.source.isEmpty ? "—" : tag.source)
                LabeledContent("最終更新", value: tag.updatedAt.isEmpty ? "—" : tag.updatedAt)
            }
            if !tag.desc.isEmpty {
                Section("日本語解説（独自解説）") { Text(tag.desc) }
            }
            if !tag.related.isEmpty {
                Section("関連タグ") { tagLinks(tag.related) }
            }
            if !tag.similar.isEmpty {
                Section("類似タグ（意味の違いは解説参照）") { tagLinks(tag.similar) }
            }
            Section("操作") {
                Button("コピー") { copy(tag.name); store.recordHistory(tag.name) }
                Button("ポジティブに追加") { store.addToBuilder(tag.name, negative: false) }
                Button("ネガティブに追加") { store.addToBuilder(tag.name, negative: true) }
                Button(store.favorites.contains(tag.name) ? "お気に入り解除" : "お気に入り登録") {
                    store.toggleFavorite(tag.name)
                }
            }
            Section("NovelAI V5 検証記録（個人記録）") {
                Picker("モデル", selection: $model) {
                    Text("V5 Full").tag("full"); Text("V5 Curated").tag("curated")
                }.pickerStyle(.segmented)
                Picker("状態", selection: $record.status) {
                    ForEach(["未検証", "効果あり", "効果が強い", "効果が弱い", "効果なし", "意図と異なる結果"], id: \.self) {
                        Text($0).tag($0)
                    }
                }
                HStack {
                    Text("強調数値")
                    Slider(value: $record.weight, in: -3...3, step: 0.1)
                    Text(String(format: "%.1f", record.weight)).monospacedDigit()
                }
                TextField("個人メモ", text: $record.memo, axis: .vertical)
                if !record.date.isEmpty { LabeledContent("検証日時", value: record.date) }
                Button("検証記録を保存") {
                    store.setVerification(tag: tag.name, model: model, record: record)
                    record = store.verification(tag: tag.name, model: model)
                }
            }
        }
        .navigationTitle(tag.name)
        .onAppear { record = store.verification(tag: tag.name, model: model); store.recordHistory(tag.name) }
        .onChange(of: model) { _, new in record = store.verification(tag: tag.name, model: new) }
    }

    private func tagLinks(_ names: [String]) -> some View {
        ForEach(names, id: \.self) { name in
            if let t = store.tag(named: name) {
                NavigationLink("\(t.name)（\(t.ja)）") { TagDetailView(tag: t) }
            } else {
                Text(name).foregroundStyle(.secondary)
            }
        }
    }
}
