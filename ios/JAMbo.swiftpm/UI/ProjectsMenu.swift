import Core
import SwiftUI

/// Что вводят в окне ввода меню PROJECTS: имя копии (SAVE AS), имя нового проекта при первом SAVE (подставлено
/// случайное), новое имя проекта из списка (карандаш).
enum ProjectInput: Hashable, Identifiable {
    var id: Self { self }

    case saveAs
    case saveNew
    case renameId(String)
}

/// Меню PROJECTS (S9c): стрелка назад и «имя · unsaved»; NEW, SAVE, SAVE AS
/// (переименование — карандашом в списке, решение пользователя), EXPORT, IMPORT (S11a, файл .jambo — AppModelFiles);
/// список проектов: тап — окно LOAD / MIX, свайп влево — карандаш и корзина (у Autosave — только корзина).
/// SAVE AS с именем существующего проекта спрашивает, перезаписать ли его. IMPORT кончается окном LOAD / MIX.
struct ProjectsPage: View {
    let model: AppModel
    let back: () -> Void
    let close: () -> Void
    /// EXPORT SONG — страница меню (того же размера).
    var song: () -> Void = {}
    @State private var input: ProjectInput? = nil
    @State private var text: String = ""
    @State private var confirmedInput: ProjectInput? = nil
    @State private var overwrite: ProjectInfo? = nil
    @State private var opening: ProjectInfo? = nil
    /// EXPORT: готовый временный файл (окно сохранения в «Файлы»); ошибка EXPORT или IMPORT.
    @State private var exported: URL? = nil
    @State private var failure: String? = nil

    var body: some View {
        // Содержимое — AnyView: цепочка модификаторов ниже оборачивает маленький тип (S14, память сборки).
        AnyView(projectsMain)
        .onAppear {
            model.refreshProjects()
            imported(model.projectImport)
        }
        .inputAlert("SAVE", shown: inputShown, text: $text) { enter() }
        .fullScreenCover(item: namePanelInput, onDismiss: finishNamePanel) { what in
            ProjectNamePanel(title: what == .saveAs ? "SAVE AS" : "RENAME", text: $text,
                             new: what == .saveAs ? suggestName : nil, cancel: {
                input = nil
            }, confirm: {
                confirmedInput = what
                input = nil
            })
            .presentationBackground(.clear)
        }
        .fileMover(isPresented: exportShown, file: exported) { _ in exported = nil }
        .onChange(of: model.projectImport) { _, r in imported(r) }
        .noticeAlert(failure ?? "", shown: failureShown)
        .alert("Overwrite", isPresented: overwriteShown) {
            Button("CANCEL", role: .cancel) {}
            Button("OVERWRITE", role: .destructive) { confirmOverwrite() }
        } message: {
            Text("“\(overwrite?.name ?? "")” already exists. Overwrite it?")
        }
    }

    private var projectsMain: some View {
        verticalStack(alignment: .leading, spacing: 8) {
            header
            actions
            MenuHead(title: "PROJECTS")
            list
        }
        .flexibleFrame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay { openPanel }
    }

    private var header: some View {
        MenuBackHeader(title: model.unsaved ? "\(model.session.name) · unsaved" : model.session.name, caps: false, back: back)
    }

    /// Три ряда: NEW, SAVE, SAVE AS; EXPORT, IMPORT; EXPORT SONG.
    private var actions: some View {
        verticalStack(spacing: 4) {
            MenuChoiceButtons(items: [
                MenuChoice(title: "NEW", current: false) {
                    close()
                    model.newProject()
                },
                MenuChoice(title: "SAVE", current: false) { save() },
                MenuChoice(title: "SAVE AS", current: false) { ask(.saveAs, model.session.name) },
            ])
            MenuChoiceButtons(items: [
                MenuChoice(title: "EXPORT", current: false) { export() },
                MenuChoice(title: "IMPORT", current: false) { model.chooseProjectFile() },
            ])
            // Песня из аранжировки в аудиофайл (AppModelSongExport).
            MenuItem(title: "EXPORT SONG") { song() }
        }
    }

    // MARK: — EXPORT, IMPORT (S11a)

    private func export() {
        model.exportProjectFile { url in
            if let u = url { exported = u } else { failure = "Can’t export the project." }
        }
    }

    /// Итог IMPORT: новый проект — окно LOAD / MIX, ошибка — сообщение.
    private func imported(_ r: ProjectImport?) {
        guard let r = r else { return }
        model.projectImport = nil
        switch r {
        case .done(let info): opening = info
        case .failed(let text): failure = text
        }
    }

    private var exportShown: Binding<Bool> {
        Binding(get: { exported != nil }, set: { if !$0 { exported = nil } })
    }

    private var failureShown: Binding<Bool> {
        Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    }

    private var list: AnyView {
        if model.projectList.isEmpty {
            return AnyView(Text("No saved projects yet — save one with SAVE").font(.system(size: 12)).foregroundStyle(theme.dim))
        } else {
            return AnyView(MenuScroll { rows })
        }
    }

    private var rows: some View {
        let items: [ProjectInfo] = model.projectList
        return verticalStack(spacing: 4) {
            ForEach(items, id: \.id) { info in
                row(info).id("\(info.id)#\(info.name)#\(info.updated)")
            }
        }
    }

    private func row(_ info: ProjectInfo) -> some View {
        let auto: Bool = info.id == ProjectStore.autosaveId
        let autoName = auto ? info.projectName : nil
        let separateName = autoName?.isEmpty == false
        let title = separateName ? "\(ProjectSession.autosaveName)\n\(autoName ?? "")" : info.name
        let edit: (() -> Void)? = auto ? nil : { ask(.renameId(info.id), info.name) }
        let current: Bool = !auto && info.id == model.session.id
        var r = SwipeRow(title: title, subtitle: ProjectsPage.date(info.updated), meta: "\(Int(info.bpm.rounded()))",
                         tint: auto ? theme.accentText : nil, current: current,
                         height: separateName ? 64 : 48, tap: { opening = info }, rename: edit,
                         delete: { model.deleteProject(id: info.id) })
        r.titleLines = separateName ? 2 : 1
        r.key = (ProjectSession.keyName(info), keyColor(info, current: current))
        return r
    }

    /// Тональность проекта по квинтовому кругу от открытого: жёлтая — та же или соседняя, оранжевая — через 2–3
    /// шага, красная — дальше; у открытого проекта и у Chromatic — цветом строки.
    private func keyColor(_ info: ProjectInfo, current: Bool) -> Color {
        let plain: Color = current ? theme.onAccent : theme.text
        if current { return plain }
        let p = model.project
        guard let d = KeyMatch.distance(scale: p.scale, root: p.root, scale: info.scale, root: info.root) else {
            return plain.opacity(0.65)
        }
        let g: Int = KeyMatch.grade(d)
        return g == 0 ? theme.accentText : (g == 1 ? theme.gr : theme.rec)
    }

    /// LOAD или MIX (переход между проектами, S10).
    @ViewBuilder
    private var openPanel: some View {
        if let info = opening {
            layerStack {
                Color.black.opacity(0.35).onTapGesture { opening = nil }
                OpenProjectPanel(text: openText(info), load: {
                    opening = nil
                    close()
                    model.openProject(id: info.id)
                }, mix: {
                    opening = nil
                    close()
                    model.mixProject(id: info.id)
                }, importRows: {
                    opening = nil
                    if model.importProjectRows(id: info.id) > 0 {
                        close()
                    } else {
                        failure = "Nothing to import: the project has no patterns or the grid has no free rows."
                    }
                })
            }
        }
    }

    /// Текущий проект открывается в сохранённом виде (кнопкой SAVE) — несохранённое пропадёт.
    private func openText(_ info: ProjectInfo) -> String {
        if info.id == model.session.id && model.unsaved {
            return "Open saved “\(info.name)”? Unsaved changes will be lost."
        }
        return "Open “\(info.name)”"
    }

    static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "dd MMM, HH:mm"
        return f
    }()

    static func date(_ t: Double) -> String {
        return dateFormat.string(from: Date(timeIntervalSince1970: t))
    }

    // MARK: — окна ввода

    /// SAVE: новый (ещё не сохранённый) проект — окно имени со случайным именем, иначе запись сразу.
    private func save() {
        if model.isNewProject {
            ask(.saveNew, ProjectSession.randomName(model.projectList))
        } else {
            model.saveProject()
        }
    }

    private func ask(_ what: ProjectInput, _ initial: String) {
        text = initial
        input = what
    }

    private var inputShown: Binding<Bool> {
        Binding(get: { input == .saveNew }, set: { if !$0 && input == .saveNew { input = nil } })
    }

    private var namePanelInput: Binding<ProjectInput?> {
        Binding(get: { input == .saveNew ? nil : input }, set: { if input != .saveNew { input = $0 } })
    }

    private func suggestName() {
        text = ProjectSession.randomName(model.projectList, avoiding: [ProjectSession.clean(text), model.session.name])
    }

    private func finishNamePanel() {
        guard let what = confirmedInput else { return }
        confirmedInput = nil
        let name = ProjectSession.clean(text)
        if case .renameId(let id) = what {
            model.renameProject(id: id, to: name)
        } else {
            saveNamedProject(name)
        }
    }

    private var overwriteShown: Binding<Bool> {
        Binding(get: { overwrite != nil }, set: { if !$0 { overwrite = nil } })
    }

    private func enter() {
        guard input == .saveNew else { return }
        input = nil
        saveNamedProject(ProjectSession.clean(text))
    }

    private func saveNamedProject(_ name: String) {
        if let same = model.projectNamed(name) {
            overwrite = same
        } else {
            model.saveProjectAs(name, replace: nil)
        }
    }

    private func confirmOverwrite() {
        guard let same = overwrite else { return }
        overwrite = nil
        model.saveProjectAs(same.name, replace: same)
    }
}

/// Отдельная панель позволяет менять черновик имени, не закрывая окно.
private struct ProjectNamePanel: View {
    private static let nameFont: Font = .system(size: 17)

    let title: String
    @Binding var text: String
    let new: (() -> Void)?
    let cancel: () -> Void
    let confirm: () -> Void
    @FocusState private var editing: Bool

    private var nameTooLong: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).count > ProjectSession.nameLimit
    }

    var body: some View {
        verticalStack(spacing: 16) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .flexibleFrame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    if let new {
                        Button("New", action: new)
                            .font(Self.nameFont)
                            .padding(.horizontal, 7)
                            .fixedFrame(height: 44)
                            .rectangularHitArea()
                            .buttonStyle(.plain)
                    }
                }
            TextField("Project name", text: $text)
                .font(Self.nameFont)
                .textFieldStyle(.plain)
                .padding(.horizontal, 13)
                .fixedFrame(height: 44)
                .background(Color(uiColor: .secondarySystemFill), in: Capsule())
                .focused($editing)
                .submitLabel(.done)
                .onSubmit { if !nameTooLong { confirm() } }
            if nameTooLong {
                Text("Use up to \(ProjectSession.nameLimit) characters.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            horizontalStack(spacing: 8) {
                action("Cancel", run: cancel)
                    .keyboardShortcut(.cancelAction)
                action("OK", run: confirm)
                    .disabled(nameTooLong)
                    .opacity(nameTooLong ? 0.45 : 1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 22)
        .padding(.bottom, 14)
        .flexibleFrame(maxWidth: 310)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 29))
        .padding(.horizontal, 16)
        .flexibleFrame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.35).ignoresSafeArea())
        .onAppear { editing = true }
    }

    private func action(_ title: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title)
                .font(.system(size: 17, weight: .medium))
                .flexibleFrame(maxWidth: .infinity)
                .fixedFrame(height: 44)
                .background(Color(uiColor: .secondarySystemFill), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Окно открытия проекта: текст, LOAD, MIX и IMPORT, пояснение.
struct OpenProjectPanel: View {
    let text: String
    let load: () -> Void
    let mix: () -> Void
    let importRows: () -> Void

    var body: some View {
        verticalStack(alignment: .leading, spacing: 8) {
            Text(text).font(.system(size: 14)).foregroundStyle(theme.text).padding(.horizontal, 6).padding(.top, 4)
            MenuChoiceButtons(items: [
                MenuChoice(title: "LOAD", current: false, action: load),
                MenuChoice(title: "MIX", current: false, action: mix),
                MenuChoice(title: "IMPORT", current: false, action: importRows),
            ])
            Text("LOAD replaces the current project now. MIX keeps the playing patterns in the bottom row (PREV) and blends tempo and settings with the crossfader. IMPORT adds the project’s rows with their sounds to free rows of this grid.")
                .font(.system(size: 12)).foregroundStyle(theme.dim)
        }
        .fixedFrame(width: 300)
        .menuPanel()
    }
}
