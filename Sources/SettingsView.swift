import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var store: Store
    @State private var detail: TagItem? = nil
    var body: some View {
        NavigationStack {
            List {
                Section("お気に入り") {
                    let favs = store.visibleTags.filter { store.favorites.contains($0.name) }
                    if favs.isEmpty { Text("まだありません").foregroundStyle(.secondary) }
                    ForEach(favs) { tag in row(tag) }
                }
                Section("閲覧履歴") {
                    if store.history.isEmpty { Text("まだありません").foregroundStyle(.secondary) }
                    ForEach(store.history, id: \.self) { name in
                        if let tag = store.tag(named: name) { row(tag) }
                        else { Text(name).foregroundStyle(.secondary) }
                    }
                    if !store.history.isEmpty {
                        Button("履歴を消去", role: .destructive) { store.history = []; store.saveUserData() }
                    }
                }
                if !store.newTagNames.isEmpty {
                    Section("新着タグ") {
                        ForEach(store.newTagNames, id: \.self) { name in
                            if let tag = store.tag(named: name) { row(tag) } else { Text(name) }
                        }
                    }
                }
            }
            .navigationTitle("お気に入り・履歴")
            .sheet(item: $detail) { tag in NavigationStack { TagDetailView(tag: tag) } }
        }
    }
    private func row(_ tag: TagItem) -> some View {
        Button { detail = tag } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(tag.name); if !tag.ja.isEmpty { Text(tag.ja).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(); Text("\(tag.postCount)件").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        NavigationStack {
            Form {
                Section("表示") {
                    Picker("外観", selection: $store.appearance) {
                        Text("システム").tag("system"); Text("ライト").tag("light"); Text("ダーク").tag("dark")
                    }
                    Toggle("成人向け分類を表示", isOn: $store.showAdult)
                    Text("成人向けタグは通常カテゴリーと分離し、OFF時は検索・一覧から除外します。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("タグデータ更新") {
                    LabeledContent("収録タグ数", value: "\(store.tags.count)件")
                    LabeledContent("最終更新確認", value: store.lastUpdateCheck.isEmpty ? "—" : store.lastUpdateCheck)
                    Text(store.updateStatus).font(.caption)
                    TextField("更新先URL（https://…/tags.json）", text: $store.updateURL)
                        .autocorrectionDisabled()
                    Toggle("起動時に自動更新確認", isOn: $store.autoUpdateCheck)
                    Button("今すぐ更新確認") { Task { await store.checkForUpdates(manual: true) } }
                    Button("キャッシュを消去して同梱データに戻す", role: .destructive) { store.clearCache() }
                    Text("差分マージ方式のため、更新してもお気に入り・プリセット・検証記録は消えません。オフライン時はキャッシュ済み／同梱データを利用できます。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("データ取得元") {
                    let sources = Array(Set(store.tags.map { $0.source }.filter { !$0.isEmpty })).sorted()
                    if sources.isEmpty { Text("—").foregroundStyle(.secondary) }
                    ForEach(sources, id: \.self) { Text($0).font(.caption) }
                    Text("Danbooru投稿件数は人気の目安であり、NovelAI V5での有効性を保証しません。検証状況は各タグ詳細の個人記録で管理してください。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !store.updateLog.isEmpty {
                    Section("更新履歴") {
                        ForEach(Array(store.updateLog.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption)
                        }
                    }
                }
                Section("アプリ") {
                    LabeledContent("バージョン", value: versionString)
                    Text("NovelAI V5 Ultimate Prompt Studio").font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("設定")
        }
    }
    private var versionString: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }
}
