import SwiftUI

/// 背诵库浏览界面：内置古诗文 / 英语名篇按学段浏览、搜索、预览后一键导入；
/// 「我的文库」里是用户自己保存的教材内容，同样可以导入或删除。
struct RecitationLibraryView: View {
    @EnvironmentObject var store: LocalStore
    @Environment(\.dismiss) private var dismiss
    /// 续录模式下，导入的内容追加到当前文章
    var appendMode: Bool = false
    /// 用户点击导入：(条目, 是否仅导入名句)
    var onImport: ((RecitationItem, Bool) -> Void)? = nil

    /// 库中的一条素材及其预先算好的搜索键
    private struct Entry: Identifiable {
        let item: RecitationItem
        let key: String
        var id: String { item.id }
    }

    @State private var pack: RecitationPack? = nil
    @State private var loadFailed: Bool = false
    @State private var builtInEntries: [Entry] = []
    @State private var personalEntries: [Entry] = []
    @State private var stage: String = RecitationLibrary.builtInStages[0]
    @State private var sub: String = ""
    @State private var query: String = ""
    @State private var previewItem: RecitationItem? = nil
    @State private var deleteTarget: RecitationItem? = nil

    private var stages: [String] { RecitationLibrary.builtInStages + [RecitationLibrary.stagePersonal] }

    /// 列表界面每次渲染只算一遍的派生数据
    private struct ListModel {
        let counts: [String: Int]
        let subOptions: [String]
        let filtered: [RecitationItem]
        let searching: Bool
    }

    var body: some View {
        NavigationStack {
            Group {
                if pack == nil && !loadFailed {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载背诵库…")
                            .font(.system(size: 14))
                            .foregroundColor(Arco.textSecondary)
                    }
                } else if pack == nil {
                    VStack(spacing: 8) {
                        Text("背诵库加载失败")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Arco.textPrimary)
                        Text("请重新打开 App 后再试")
                            .font(.system(size: 14))
                            .foregroundColor(Arco.textMuted)
                    }
                } else if let item = previewItem, let p = pack {
                    previewView(item, pack: p)
                } else {
                    listView
                }
            }
            .background(Arco.pageBg.ignoresSafeArea())
            .navigationTitle(previewItem == nil ? "背诵库" : "预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if previewItem != nil {
                        Button("返回") { previewItem = nil }
                    } else {
                        Button("关闭") { dismiss() }
                    }
                }
                // 自建文库条目允许删除；内置篇目不可删
                ToolbarItem(placement: .navigationBarTrailing) {
                    if let item = previewItem, item.stage == RecitationLibrary.stagePersonal {
                        Button(role: .destructive) { deleteTarget = item } label: { Image(systemName: "trash") }
                    }
                }
            }
        }
        .onAppear(perform: loadIfNeeded)
        .onChange(of: store.snapshot.libraryItems) { _ in rebuildPersonal() }
        .alert("从我的文库删除", isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )) {
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("删除", role: .destructive) {
                if let target = deleteTarget {
                    store.deleteLibraryItem(target.id.replacingOccurrences(of: "lib:", with: ""))
                    previewItem = nil
                }
                deleteTarget = nil
            }
        } message: {
            Text("确定删除「\(deleteTarget?.title ?? "")」吗？已经导入的文章不受影响，但之后不能再从文库导入它。")
        }
    }

    // MARK: - 数据

    private func loadIfNeeded() {
        if pack == nil && !loadFailed {
            LocalStore.loadRecitationPack { loaded in
                guard let loaded = loaded else {
                    loadFailed = true
                    return
                }
                // 1297 条的搜索键在后台算好，避免打开时卡顿
                Task.detached(priority: .userInitiated) {
                    let entries = loaded.items.map { Entry(item: $0, key: RecitationLibrary.searchKey($0)) }
                    await MainActor.run {
                        pack = loaded
                        builtInEntries = entries
                    }
                }
            }
        }
        rebuildPersonal()
    }

    private func rebuildPersonal() {
        personalEntries = store.snapshot.libraryItems.map { lib in
            let item = RecitationLibrary.toRecitationItem(lib)
            return Entry(item: item, key: RecitationLibrary.searchKey(item))
        }
    }

    private func buildModel() -> ListModel {
        let all = builtInEntries + personalEntries
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let searching = !trimmed.isEmpty
        var counts: [String: Int] = [:]
        for e in all { counts[e.item.stage, default: 0] += 1 }
        let subOptions = RecitationLibrary.subFilters(all.filter { $0.item.stage == stage }.map { $0.item }, stage: stage)
        let filtered: [RecitationItem]
        if searching {
            let key = RecitationLibrary.plain(trimmed)
            filtered = all.filter { RecitationLibrary.matches(entryKey: $0.key, normalizedQuery: key) }.map { $0.item }
        } else {
            filtered = RecitationLibrary.filter(all.map { $0.item }, stage: stage, sub: sub)
        }
        return ListModel(counts: counts, subOptions: subOptions, filtered: filtered, searching: searching)
    }

    // MARK: - 列表

    private var listView: some View {
        let model = buildModel()
        let personalEmpty = stage == RecitationLibrary.stagePersonal && !model.searching && model.filtered.isEmpty
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15))
                    .foregroundColor(Arco.textMuted)
                TextField("搜索标题、作者或开头", text: $query)
                    .font(.system(size: 15))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button(action: { query = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(Arco.textMuted)
                            .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(minHeight: 44)
            .background(Arco.cardBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 10)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(stages, id: \.self) { s in
                        RcChip(text: "\(RecitationLibrary.stageLabel(s)) \(model.counts[s] ?? 0)", selected: !model.searching && stage == s) {
                            stage = s
                            sub = ""
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            if !model.searching && model.subOptions.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        RcChip(text: "全部", selected: sub.isEmpty) { sub = "" }
                        ForEach(model.subOptions, id: \.self) { opt in
                            RcChip(text: opt, selected: sub == opt) { sub = opt }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            Text(model.searching
                 ? "在全部学段中找到 \(model.filtered.count) 篇"
                 : "共 \(model.filtered.count) 篇 · 内置 \(builtInEntries.count) 篇，我的文库 \(personalEntries.count) 篇")
                .font(.system(size: 13))
                .foregroundColor(Arco.textMuted)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)

            if personalEmpty {
                // 我的文库的空状态单独说明内容从哪里来
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "books.vertical")
                        .font(.system(size: 32))
                        .foregroundColor(Arco.primary)
                    Text("我的文库还是空的")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Arco.textPrimary)
                    Text("在添加篇目页保存时打开「同时存入我的文库」，内容就会留在这里。只存在这台设备上。")
                        .font(.system(size: 14))
                        .lineSpacing(5)
                        .foregroundColor(Arco.textMuted)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                Spacer()
            } else if model.filtered.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Text("没有找到匹配的篇目")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Arco.textPrimary)
                    Text("换个关键词试试，可以按标题、作者或开头搜索")
                        .font(.system(size: 14))
                        .lineSpacing(5)
                        .foregroundColor(Arco.textMuted)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                Spacer()
            } else {
                List {
                    ForEach(model.filtered) { item in
                        Button(action: { previewItem = item }) {
                            row(item, showStage: model.searching)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .background(Arco.pageBg)
    }

    private func row(_ item: RecitationItem, showStage: Bool) -> some View {
        ArcoCard {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(RecitationLibrary.displayTitle(item))
                        .font(Arco.paperFont(17).weight(.semibold))
                        .foregroundColor(Arco.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(RecitationLibrary.subtitleOf(item))
                        .font(.system(size: 13))
                        .foregroundColor(Arco.textMuted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Arco.borderStrong)
                    .padding(.top, 4)
            }
            HStack(spacing: 8) {
                if showStage {
                    ArcoTag(text: RecitationLibrary.stageLabel(item.stage), bg: Arco.primaryLight, fg: Arco.primary)
                }
                if !item.category.isEmpty && item.category != item.volume {
                    ArcoTag(text: item.category)
                }
                if item.stage == "英语" {
                    ArcoTag(text: item.volume.isEmpty ? "名篇" : item.volume, bg: Arco.primaryLight, fg: Arco.primary)
                }
                if item.recite == "section" {
                    ArcoTag(text: "课标只要求背名句", bg: Arco.warningLight, fg: Arco.warningDeep)
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - 预览

    private func previewView(_ item: RecitationItem, pack: RecitationPack) -> some View {
        let isPersonal = item.stage == RecitationLibrary.stagePersonal
        let verb = appendMode ? "追加" : "导入"
        let perPage = store.snapshot.settings.sentencesPerPage
        let fullSegments = RecitationLibrary.toSegments(item.text, maxLines: min(8, max(2, perPage)))
        let blockCount = PaginationEngine.buildArticlePages(
            content: PaginationEngine.mergeSegments(fullSegments),
            explicitPages: fullSegments,
            sentencesPerPage: perPage
        ).count
        let attribution = item.source.isEmpty ? (item.lang == "EN" ? pack.attribution.en : pack.attribution.zh) : item.source

        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(RecitationLibrary.displayTitle(item))
                        .font(Arco.paperFont(22).weight(.bold))
                        .foregroundColor(Arco.textPrimary)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(RecitationLibrary.stageLabel(item.stage)) · \(RecitationLibrary.subtitleOf(item)) · 约 \(blockCount) 段")
                        .font(.system(size: 13))
                        .foregroundColor(Arco.textMuted)
                    HStack(spacing: 8) {
                        if !item.category.isEmpty { ArcoTag(text: item.category) }
                        if item.recite == "section" { ArcoTag(text: "课标只要求背名句", bg: Arco.warningLight, fg: Arco.warningDeep) }
                        ArcoTag(text: item.lang == "EN" ? "英语" : "中文", bg: Arco.primaryLight, fg: Arco.primary)
                    }

                    if !item.keyLines.isEmpty {
                        ArcoCard(bgColor: Arco.primaryLight) {
                            Text("课标要求背诵的名句（\(item.keyLines.count) 句）")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Arco.primary)
                            ForEach(Array(item.keyLines.enumerated()), id: \.offset) { idx, line in
                                Text("\(idx + 1). \(line)")
                                    .font(Arco.paperFont(17))
                                    .lineSpacing(6)
                                    .foregroundColor(Arco.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    ArcoCard {
                        Text("正文")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Arco.textMuted)
                        // 预览正文用朗读字体放大；诗按行居中
                        Text(item.text)
                            .font(Arco.paperFont(19))
                            .lineSpacing(12)
                            .foregroundColor(Arco.textPrimary)
                            .multilineTextAlignment(HomeAgenda.isVerse(item.text) ? .center : .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: HomeAgenda.isVerse(item.text) ? .center : .leading)
                    }

                    Text(isPersonal
                         ? "这是我自己保存的文库内容，只存在这台设备上。"
                         : "来源：\(attribution)")
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .foregroundColor(Arco.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }

            VStack(spacing: 10) {
                if !item.keyLines.isEmpty {
                    Button { onImport?(item, true) } label: {
                        Text(appendMode ? "\(verb)名句（\(item.keyLines.count) 句）到这篇文章" : "\(verb)名句（\(item.keyLines.count) 句）")
                    }
                    .buttonStyle(RcPrimaryButtonStyle())
                    Button { onImport?(item, false) } label: {
                        Text("\(verb)全文（\(RecitationLibrary.countChars(item.text)) 字）")
                    }
                    .buttonStyle(RcSecondaryButtonStyle(color: Arco.textPrimary, bg: Arco.cardBg))
                } else {
                    Button { onImport?(item, false) } label: {
                        Text(appendMode ? "追加到这篇文章" : "导入并开始背诵")
                    }
                    .buttonStyle(RcPrimaryButtonStyle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Arco.pageBg.ignoresSafeArea(edges: .bottom))
        }
        .background(Arco.pageBg)
    }
}
