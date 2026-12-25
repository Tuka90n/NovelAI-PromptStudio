import SwiftUI

struct BuilderView: View {
    @EnvironmentObject var store: Store
    @State private var negativeTab = false
    @State private var presetName = ""
    @State private var presetKind = "キャラクター"
    @State private var importText = ""
    @State private var showImport = false
    @State private var toast = ""

    private var shown: [PromptEntry] { store.entries.filter { $0.negative == negativeTab } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("対象", selection: $negativeTab) {
                        Text("ポジティブ").tag(false); Text("ネガティブ").tag(true)
                    }.pickerStyle(.segmented)
                    Toggle("アンダースコア表記", isOn: $store.useUnderscore)
                    if !store.duplicateTags.isEmpty {
                        Label("重複タグ: \(store.duplicateTags.joined(separator: ", "))",
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        Button("重複を取り除く") { store.removeDuplicates() }
                    }
                }
                Section(negativeTab ? "ネガティブタグ（ドラッグで並び替え）" : "ポジティブタグ（ドラッグで並び替え）") {
                    ForEach(shown) { entry in entryRow(entry) }
                        .onMove { move(from: $0, to: $1) }
                        .onDelete { delete(at: $0) }
                    if shown.isEmpty { Text("タグ辞典から「+追加／−追加」で追加してください").foregroundStyle(.secondary) }
                }
                Section("固定チャンク") {
                    TextField("品質チャンク", text: $store.qualityChunk, axis: .vertical)
                    TextField("ネガティブチャンク", text: $store.negativeChunk, axis: .vertical)
                    Button("チャンクを保存") { store.saveUserData(); showToast("保存しました") }
                }
                Section("出力（NovelAI V5形式・数値強調）") {
                    outputRow(title: "ポジティブ", text: store.positivePrompt())
                    outputRow(title: "ネガティブ（Undesired Content）", text: store.negativePrompt())
                    Button("プロンプトを保存") {
                        store.savedPrompts.insert(store.positivePrompt() + "\n---\n" + store.negativePrompt(), at: 0)
                        store.saveUserData(); showToast("保存しました")
                    }
                }
                Section("プリセット") {
                    Picker("種類", selection: $presetKind) {
                        ForEach(["キャラクター", "構図", "画風", "その他"], id: \.self) { Text($0).tag($0) }
                    }
                    HStack {
                        TextField("プリセット名", text: $presetName)
                        Button("現在の構成を保存") {
                            guard !presetName.isEmpty else { return }
                            store.presets.append(Preset(name: presetName, kind: presetKind, entries: store.entries))
                            presetName = ""; store.saveUserData()
                        }
                    }
                    ForEach(store.presets) { preset in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(preset.name); Text(preset.kind).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("適用") { store.entries = preset.entries; store.saveUserData() }
                            Button("追加") { store.entries += preset.entries; store.saveUserData() }
                        }
                    }
                    .onDelete { store.presets.remove(atOffsets: $0); store.saveUserData() }
                }
                Section("インポート／エクスポート") {
                    ShareLink(item: exportJSON()) { Label("JSONをエクスポート", systemImage: "square.and.arrow.up") }
                    Button("インポート（JSON貼り付け）") { showImport = true }
                }
                if !store.savedPrompts.isEmpty {
                    Section("保存済みプロンプト") {
                        ForEach(Array(store.savedPrompts.enumerated()), id: \.offset) { _, p in
                            Button(p) { copy(p); showToast("コピーしました") }.lineLimit(3)
                        }
                        .onDelete { store.savedPrompts.remove(atOffsets: $0); store.saveUserData() }
                    }
                }
            }
            .navigationTitle("プロンプトビルダー")
            .toolbar { EditButton() }
            .sheet(isPresented: $showImport) { importSheet }
            .overlay(alignment: .bottom) {
                if !toast.isEmpty {
                    Text(toast).font(.caption).padding(8).background(.thinMaterial, in: Capsule()).padding(.bottom, 8)
                }
            }
        }
    }

    private func entryRow(_ entry: PromptEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(store.formatEntry(entry)).font(.subheadline)
                Spacer()
                Button(entry.negative ? "→ポジ" : "→ネガ") {
                    if let i = store.entries.firstIndex(where: { $0.id == entry.id }) {
                        store.entries[i].negative.toggle(); store.saveUserData()
                    }
                }.font(.caption)
            }
            HStack {
                Text("強調").font(.caption)
                Slider(value: binding(for: entry), in: -3...3, step: 0.1)
                Text(String(format: "%.1f", entry.weight)).font(.caption).monospacedDigit()
                Button("1.0") { setWeight(entry, 1.0) }.font(.caption)
            }
        }
    }
    private func binding(for entry: PromptEntry) -> Binding<Double> {
        Binding(
            get: { store.entries.first(where: { $0.id == entry.id })?.weight ?? 1.0 },
            set: { setWeight(entry, $0) }
        )
    }
    private func setWeight(_ entry: PromptEntry, _ w: Double) {
        if let i = store.entries.firstIndex(where: { $0.id == entry.id }) {
            store.entries[i].weight = w; store.saveUserData()
        }
    }
    private func move(from: IndexSet, to: Int) {
        var sub = shown
        sub.move(fromOffsets: from, toOffset: to)
        var it = sub.makeIterator()
        store.entries = store.entries.map { $0.negative == negativeTab ? (it.next() ?? $0) : $0 }
        store.saveUserData()
    }
    private func delete(at offsets: IndexSet) {
        let ids = offsets.map { shown[$0].id }
        store.entries.removeAll { ids.contains($0.id) }
        store.saveUserData()
    }
    private func outputRow(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption.bold())
                Spacer()
                Button("ワンタップコピー") { copy(text); showToast("コピーしました") }.font(.caption)
            }
            Text(text.isEmpty ? "—" : text).font(.caption).textSelection(.enabled)
        }
    }
    private func exportJSON() -> String {
        let bundle = ExportBundle(entries: store.entries, presets: store.presets,
                                  qualityChunk: store.qualityChunk, negativeChunk: store.negativeChunk)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? enc.encode(bundle)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
    private var importSheet: some View {
        NavigationStack {
            VStack {
                TextEditor(text: $importText).border(Color.secondary.opacity(0.3))
                Text("エクスポートJSON、またはカンマ区切りタグを貼り付けてください").font(.caption)
            }
            .padding()
            .navigationTitle("インポート")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { showImport = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("取り込む") { doImport(); showImport = false }
                }
            }
        }
    }
    private func doImport() {
        if let data = importText.data(using: .utf8),
           let bundle = try? JSONDecoder().decode(ExportBundle.self, from: data) {
            store.entries = bundle.entries; store.presets = bundle.presets
            store.qualityChunk = bundle.qualityChunk; store.negativeChunk = bundle.negativeChunk
        } else {
            // Plain comma-separated tags -> positive entries (numeric emphasis kept as-is is not parsed)
            store.entries = importText.split(separator: ",")
                .map { PromptEntry(tag: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .filter { !$0.tag.isEmpty }
        }
        store.saveUserData(); showToast("取り込みました")
    }
    private func showToast(_ s: String) {
        toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { if toast == s { toast = "" } }
    }
}
