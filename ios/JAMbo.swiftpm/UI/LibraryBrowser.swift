import Core
import SwiftUI

/// Что вводят в окне ввода браузера.
enum LibInput: Equatable {
    case newFolder
    case rename(String)
    /// SAVE AS… после вопроса о занятом имени.
    case saveAs
}

/// Браузер библиотеки (S11b) на месте центра: вверху ‹, путь, NEW FOLDER, IMPORT, EXPORT (S11c:
/// выбор — файл или .zip, иначе открытая папка .zip, в корне — вся библиотека), ✕;
/// список (папки, потом сэмплы ∿ и пресеты ◆; слева ▶ — предпрослушка; свайп влево — карандаш и корзина);
/// внизу — NAME и SAVE HERE (сохранение), выбор нескольких (LOAD, CANCEL) и строка «что загружено».
struct LibraryBrowser: View {
    let model: AppModel
    @State private var input: LibInput? = nil
    @State private var text: String = ""
    @State private var name: String = ""
    @State private var overwrite: LibNode? = nil
    @State private var confirmId: String = ""
    /// Перетаскивание своих папок (порядок).
    @State private var reorder = ReorderState()
    /// EXPORT: готовый временный файл (окно сохранения в «Файлы»).
    @State private var exported: URL? = nil
    /// Левый край строки заголовка («root»).
    @State private var headerX: CGFloat = 0

    @AppStorage("dialogKeyboard") private var embedded = true

    var body: some View {
        // Содержимое — AnyView: цепочка модификаторов ниже оборачивает маленький тип (S14, память сборки).
        AnyView(libMain)
        .onAppear { name = model.libDefaultName }
        .onChange(of: model.browser) { _, _ in name = model.libDefaultName }
        .onChange(of: model.libFolder) { _, _ in confirmId = "" }
        .onChange(of: text) { old, new in
            if new.count > Library.nameLimit && new.count > old.count { text = old }
        }
        .inputAlert(inputTitle, shown: inputShown, text: $text) { enter() }
        .fileMover(isPresented: exportShown, file: exported) { _ in exported = nil }
        .confirmationDialog(tableTitle, isPresented: tableShown, titleVisibility: .visible) { tableButtons }
        .alert("“\(overwrite?.name ?? "")” already exists", isPresented: overwriteShown) {
            Button("OVERWRITE", role: .destructive) { confirmOverwrite() }
            Button("SAVE AS…") { askSaveAs() }
            Button("CANCEL", role: .cancel) {}
        }
        .noticeAlert("Too large to import", shown: warningShown, message: model.libWarning ?? "") { model.libWarning = nil }
    }

    private var libMain: some View {
        verticalStack(spacing: Layout.gap) {
            verticalStack(spacing: Layout.barGap) {
                header.fixedFrame(height: model.barH)
                list
            }
            if model.saveMode { saveBar.fixedFrame(height: model.barH) }
            if model.libPicked != nil { pickBar.fixedFrame(height: model.barH) }
            Text(note).font(.system(size: 12)).foregroundStyle(theme.dim).lineLimit(1)
                .flexibleFrame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
        }
    }

    private var warningShown: Binding<Bool> {
        Binding(get: { model.libWarning != nil }, set: { if !$0 { model.libWarning = nil } })
    }

    /// Путь — до левого края кнопки EQ верхней панели: с него — NEW FOLDER, IMPORT, EXPORT (поровну) и ✕
    /// (решение пользователя; пока рамки верхней панели неизвестны — прежние ширины).
    private var header: some View {
        let top: TopFrames = model.topFrames
        let pathW: CGFloat = top.ready ? max(40, top.eq.minX - headerX - model.barH - 2 * Layout.gap) : 0
        let w: CGFloat? = top.ready ? nil : 96
        return horizontalStack(spacing: Layout.gap) {
            ToolButton(title: "‹", enabled: model.libFolder != Library.root, width: model.barH) { model.libUp() }
            Text(model.libPath).font(.system(size: 13, weight: .bold)).foregroundStyle(theme.text)
                .lineLimit(1).truncationMode(.head)
                .padding(.horizontal, 6)
                .fixedFrame(width: top.ready ? pathW : nil, alignment: .leading)
                .flexibleFrame(maxWidth: top.ready ? nil : .infinity, alignment: .leading)
            ToolButton(title: "NEW FOLDER", width: top.ready ? nil : 120) { ask(.newFolder, "New folder") }
            ToolButton(title: "IMPORT", width: w) { model.chooseLibraryFiles() }
            ToolButton(title: "EXPORT", enabled: model.libFolder != LibraryBuiltins.folderId, width: w) { export() }
            ToolButton(title: "✕", width: model.barH) { model.closeBrowser() }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("root")).minX } action: { headerX = $0 }
    }

    @ViewBuilder
    private var list: some View {
        let items: [LibNode] = model.libItems
        verticalStack(spacing: 0) {
            if items.isEmpty {
                Text(emptyText).font(.system(size: 12)).foregroundStyle(theme.dim)
                    .flexibleFrame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(10)
            } else {
                MenuScroll { rows(items) }.scrollDisabled(reorder.active).padding(6)
            }
        }
        .tile(theme.panel2)
    }

    /// Строки; свои папки — удержание и перетаскивание меняют их порядок (как пресеты EQ).
    private func rows(_ items: [LibNode]) -> some View {
        let folders: [String] = model.libMovableFolders.map { $0.id }
        return verticalStack(spacing: 4) {
            ForEach(items, id: \.id) { n in
                row(n, folders.firstIndex(of: n.id), folders.count)
            }
        }
        .padding(.trailing, 6)
    }

    private func row(_ n: LibNode, _ k: Int?, _ count: Int) -> AnyView {
        let id: String = "\(n.id)#\(n.name)#\(n.updated)#\(n.order ?? -1)"
        guard let k = k, model.libPicked == nil else {
            return AnyView(LibRow(model: model, node: n, confirm: confirmId == n.id, rename: { ask(.rename(n.id), n.name) },
                                  delete: { delete(n) }).id(id))
        }
        let d: HoldDrag = reorder.hold(k, count) { model.libMoveFolder($0, to: $1) }
        let r: LibRow = LibRow(model: model, node: n, confirm: confirmId == n.id, rename: { ask(.rename(n.id), n.name) },
                               delete: { delete(n) }, drag: d, reorder: reorder)
        return AnyView(r.modifier(ReorderDrag(index: k, count: count, state: reorder)).id(id))
    }

    private var saveBar: some View {
        horizontalStack(spacing: Layout.gap) {
            Text("NAME").font(.system(size: 9)).foregroundStyle(theme.dim).padding(.leading, 6)
            if embedded {
                Button { ask(.saveAs, name) } label: {
                    Text(name.isEmpty ? "Name" : name)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .background(theme.panel, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            } else {
                TextField("Name", text: $name)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.text)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 10).flexibleFrame(maxHeight: .infinity)
                    .background(theme.panel, in: RoundedRectangle(cornerRadius: 8))
                    .onSubmit { save() }
                    .onChange(of: name) { old, new in
                        if new.count > Library.nameLimit && new.count > old.count { name = old }
                    }
            }
            // По ширине ARRANGE верхней панели, жирным.
            ToolButton(title: "SAVE HERE", width: buttonW(model.topFrames.arrange, 130), bold: true) { save() }
        }
    }

    private var pickBar: some View {
        horizontalStack(spacing: Layout.gap) {
            Text("\(model.libPicked?.count ?? 0) selected · tap " + (model.tableMode ? "tables" : model.browser == .source ? "samples" : "samples and presets") + " to add or remove")
                .font(.system(size: 12)).foregroundStyle(theme.text).lineLimit(1)
                .flexibleFrame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
            // По ширине PATTERNS и ARRANGE верхней панели, жирным; SELECT ALL (14.11) — все сэмплы и пресеты папки
            // (в LOAD TABLE — таблицы).
            ToolButton(title: "SELECT ALL", width: buttonW(model.topFrames.patterns, 110), bold: true) { model.libPickAll() }
            ToolButton(title: "LOAD", width: buttonW(model.topFrames.patterns, 110), bold: true) { model.libLoadPicked() }
            ToolButton(title: "CANCEL", width: buttonW(model.topFrames.arrange, 110), bold: true) { model.libPicked = nil }
        }
    }

    /// Ширина кнопки по кнопке верхней панели (пока неизвестна — fallback).
    private func buttonW(_ r: CGRect, _ fallback: CGFloat) -> CGFloat {
        return r.width > 0 ? r.width : fallback
    }

    private var emptyText: String {
        if model.libFolder == Library.recordings { return "Stems recorded from each track will be saved here." }
        if model.tableMode { return "No tables here. IMPORT a wavetable WAV from the iPad or iCloud Drive." }
        return "Empty folder. NEW FOLDER, or IMPORT files from the iPad or iCloud Drive."
    }

    private var note: String {
        if !model.libNote.isEmpty { return model.libNote }
        let steps: [Int] = model.browserSteps
        switch model.browser ?? .load(steps: []) {
        case .load where !steps.isEmpty: return "Loading a sample onto " + AppModel.stepsLabel(steps).lowercased() + "."
        case .load: return "Tap a sample or preset to load it on the track. Hold one to select several."
        case .loadTable: return "Tap a table to load it on the WTABLE track. IMPORT reads WAV files as wavetables."
        case .ref: return "Tap a sample to use it as the reference track, or IMPORT an audio file."
        case .source: return "Tap a sample to load it. Hold one to select several."
        default: return "Choose a folder, name it and SAVE HERE."
        }
    }

    // MARK: — размер кадра таблицы (IMPORT в LOAD TABLE)

    private var tableTitle: String {
        return (model.libTableAsk.first?.name ?? "") + ": frame size"
    }

    private var tableShown: Binding<Bool> {
        Binding(get: { !model.libTableAsk.isEmpty }, set: { _ in })
    }

    @ViewBuilder
    private var tableButtons: some View {
        if let t = model.libTableAsk.first {
            let auto: Int = WtWav.autoFrameSize(t.wav)
            Button("AUTO · \(auto) · \(WtWav.framesFor(t.wav, auto)) frames") { model.libAnswerTable(auto) }
            ForEach(WtWav.frameSizes, id: \.self) { s in
                Button("\(s) · \(WtWav.framesFor(t.wav, s)) frames") { model.libAnswerTable(s) }
            }
        }
        Button("CANCEL", role: .cancel) { model.libAnswerTable(nil) }
    }

    // MARK: — действия

    private func export() {
        model.libExport { url in
            if let u = url { exported = u } else { model.libNote = "Nothing to export" }
        }
    }

    private var exportShown: Binding<Bool> {
        Binding(get: { exported != nil }, set: { if !$0 { exported = nil } })
    }

    private func delete(_ n: LibNode) {
        // Непустая папка — второй тап подтверждает (DELETE?).
        if n.kind == .folder && model.library.countInside(n.id) > 0 && confirmId != n.id {
            confirmId = n.id
            return
        }
        confirmId = ""
        model.libDelete(n.id)
    }

    private func save() {
        let n: String = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? model.libDefaultName : name
        if let same = model.libSameName(n) {
            name = n
            overwrite = same
            return
        }
        model.libSave(n)
    }

    private func confirmOverwrite() {
        guard let same = overwrite else { return }
        overwrite = nil
        model.libSave(name, over: same.id)
    }

    private func askSaveAs() {
        overwrite = nil
        ask(.saveAs, model.libFreeName(name))
    }

    private func ask(_ what: LibInput, _ initial: String) {
        text = initial
        input = what
    }

    private var inputShown: Binding<Bool> {
        Binding(get: { input != nil }, set: { if !$0 { input = nil } })
    }

    private var overwriteShown: Binding<Bool> {
        Binding(get: { overwrite != nil }, set: { if !$0 { overwrite = nil } })
    }

    private var inputTitle: String {
        switch input {
        case .newFolder: return "NEW FOLDER"
        case .rename: return "RENAME"
        case .saveAs: return "SAVE AS"
        case nil: return ""
        }
    }

    private func enter() {
        let what: LibInput? = input
        input = nil
        switch what {
        case .newFolder: model.libNewFolder(text)
        case .rename(let id): model.libRename(id, text)
        case .saveAs:
            // Если и это имя занято — снова вопрос.
            name = text
            save()
        case nil: break
        }
    }
}
