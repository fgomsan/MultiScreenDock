import Cocoa
import ApplicationServices

// MARK: - Pure Context Menu Classification, Positioning & Curation Math (Direct & Mac App Store Unit-Testable)

struct DockContextMenuRawMenuItem: Equatable, Sendable {
    let index: Int
    let title: String
    let isEnabled: Bool
    let isSeparator: Bool
    let hasSubmenu: Bool
    let cmdChar: String
    let modifiersMask: Int?
}

struct DockContextMenuRawWindow: Equatable, Sendable {
    let index: Int
    let title: String
    let isMinimized: Bool
    let isFocused: Bool
}

struct DockContextMenuCuratedWindow: Equatable, Sendable {
    let sourceIndex: Int
    let displayTitle: String
    let isMinimized: Bool
    let isFocused: Bool
}

struct DockContextMenuCuratedAction: Equatable, Sendable {
    let sourceIndex: Int
    let displayTitle: String
    let rawTitle: String
    let keyEquivalent: String
    let modifierMaskRawValue: UInt
    let priority: Int
}

struct DockContextMenuCuratedRecentItem: Equatable, Sendable {
    let sourceIndex: Int?
    let displayTitle: String
    let rawTitle: String
    let isSeparator: Bool
}

enum DockContextMenuMath {
    static let maxWindowItems: Int = 12
    static let maxCreationActions: Int = 3
    static let maxRecentItems: Int = 12
    static let maxWindowTitleLength: Int = 56
    static let maxRecentTitleLength: Int = 64

    /// Invisible directional/format scalars (e.g. LRM/RLM in WhatsApp, BOM) that break title matching & display.
    private static let invisibleScalars: Set<UnicodeScalar> = [
        "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}", "\u{200F}",
        "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
        "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}", "\u{FEFF}"
    ]

    /// Strips invisible bidi/control scalars, normalizes NBSP to ASCII space, and trims whitespace.
    static func cleanDisplayTitle(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(raw.unicodeScalars.count)
        for s in raw.unicodeScalars {
            if invisibleScalars.contains(s) { continue }
            if s == "\u{00A0}" || s == "\u{202F}" || s == "\t" || s == "\n" || s == "\r" {
                scalars.append(" ")
            } else {
                scalars.append(s)
            }
        }
        let collapsed = String(scalars)
            .split(whereSeparator: { $0 == " " })
            .joined(separator: " ")
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Strips Qt/wxWidgets/Electron mnemonic `&` / fullwidth `＆` accelerator markers both at word start
    /// and interior (e.g. `Effa&cer`, `ar&chivos`) as well as CJK trailing `(&C)` / `(＆C)` / `（＆C）`
    /// suffixes, while preserving spaced conjunctions (` & `) and escaped `&&` -> `&`.
    static func stripMnemonicAccelerators(_ text: String) -> String {
        guard text.contains("&") || text.contains("\u{FF06}") else { return text }
        var out = ""
        out.reserveCapacity(text.count)
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let isAmp: (Character) -> Bool = { $0 == "&" || $0 == "\u{FF06}" }
            // Strip parenthesized CJK/Qt mnemonic suffixes like `(&C)`, `(＆C)`, or `（＆C）`.
            if (chars[i] == "(" || chars[i] == "（"),
               i + 3 < chars.count,
               isAmp(chars[i + 1]),
               (chars[i + 2].isLetter || chars[i + 2].isNumber),
               (chars[i + 3] == ")" || chars[i + 3] == "）") {
                i += 4
                continue
            }
            if isAmp(chars[i]) && i + 1 < chars.count {
                let next = chars[i + 1]
                if isAmp(next) {
                    out.append("&")
                    i += 2
                    continue
                }
                if next.isLetter || next.isNumber {
                    i += 1
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Lowercased, mnemonic-, apostrophe-, and ellipsis-normalized key suitable for multilingual rule matching.
    static func matchKey(_ raw: String) -> String {
        stripMnemonicAccelerators(cleanDisplayTitle(raw))
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "…", with: "...")
            .lowercased()
    }

    /// Word-boundary aware match for Latin/alphabetic scripts so short foreign words (e.g. Turkish "aç"
    /// or "sil") can NEVER collide with unrelated substrings (e.g. Portuguese "navegação" or "brasil").
    /// For non-spacing CJK/Hiragana/Katakana phrases, falls back to direct substring containment.
    static func containsTerm(_ term: String, in key: String) -> Bool {
        guard !term.isEmpty, !key.isEmpty else { return false }
        let hasNonLatinScript = term.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (v >= 0x2E80 && v <= 0x9FFF)
                || (v >= 0x3040 && v <= 0x30FF)
                || (v >= 0xAC00 && v <= 0xD7AF)
                || (v >= 0xF900 && v <= 0xFAFF)
        }
        if hasNonLatinScript {
            return key.contains(term)
        }
        var searchStart = key.startIndex
        while let range = key.range(of: term, range: searchStart..<key.endIndex) {
            let leftOK: Bool
            if range.lowerBound == key.startIndex {
                leftOK = true
            } else {
                let prev = key[key.index(before: range.lowerBound)]
                leftOK = !(prev.isLetter || prev.isNumber)
            }
            let rightOK: Bool
            if range.upperBound == key.endIndex {
                rightOK = true
            } else {
                let next = key[range.upperBound]
                rightOK = !(next.isLetter || next.isNumber)
            }
            if leftOK && rightOK {
                return true
            }
            searchStart = key.index(after: range.lowerBound)
        }
        return false
    }

    static func truncateEnd(_ text: String, maxLength: Int) -> String {
        let clean = cleanDisplayTitle(text)
        guard maxLength >= 4, clean.count > maxLength else { return clean }
        return String(clean.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Middle-truncates filesystem paths (e.g. VS Code `~/Projects/.../MultiScreenDock`) so both
    /// the root hint and the project folder name remain readable; end-truncates plain titles.
    static func truncateRecentTitle(_ text: String, maxLength: Int = maxRecentTitleLength) -> String {
        let clean = cleanDisplayTitle(text)
        guard maxLength >= 10, clean.count > maxLength else { return clean }
        let looksLikePath = clean.contains("/") || clean.contains("\\")
        if looksLikePath {
            let tailLen = max(14, (maxLength * 2) / 3)
            let headLen = max(4, maxLength - tailLen - 1)
            if headLen + tailLen + 1 <= maxLength {
                return String(clean.prefix(headLen)) + "…" + String(clean.suffix(tailLen))
            }
        }
        return truncateEnd(clean, maxLength: maxLength)
    }

    // MARK: - Top-Level File / Shell Menu Identification

    private static let standardFileMenuTitles: Set<String> = [
        "file",         // EN / IT
        "archivo",      // ES
        "fichier",      // FR
        "ablage",       // DE (macOS standard)
        "datei",        // DE (Electron / cross-platform)
        "arquivo",      // PT-BR
        "ficheiro",     // PT-PT
        "archivio",     // IT (legacy)
        "ファイル",       // JA
        "文件",          // ZH-Hans
        "檔案",          // ZH-Hant
        "dosya",        // TR
        "bestand",      // NL
        "plik",         // PL
        "файл",         // RU
        "파일"           // KO
    ]

    private static let shellFallbackMenuTitles: Set<String> = [
        "shell",
        "terminal",
        "sesión",
        "session",
        "シェル"
    ]

    /// Strict allowlist of known terminal emulators eligible for the `Shell` fallback menu.
    private static let knownTerminalBundleIDs: Set<String> = [
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "dev.warp.warp-stable",
        "dev.warp.warp-preview",
        "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "io.alacritty",
        "com.github.wez.wezterm",
        "co.zeit.hyper",
        "com.raphaelamorim.rio",
        "com.panic.prompt",
        "co.tabby"
    ]

    static func isTerminalEmulator(bundleID: String?) -> Bool {
        guard let raw = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return false
        }
        return knownTerminalBundleIDs.contains(raw)
    }

    /// Selects the index of the File menu inside `topLevelTitles`.
    /// Handles both `[Apple, App, File, Edit]` and `[App, File, Edit]` without relying on `dropFirst(2)`,
    /// and skips the application's own bold menu at index 0 or 1 (preventing `["Apple", "Terminal", "Shell", "Edit"]`
    /// from selecting the `"Terminal"` app menu instead of `"Shell"`).
    /// Falls back to `Shell`/`Terminal` ONLY for known terminal emulators.
    static func selectPrimaryFileMenuIndex(
        from topLevelTitles: [String],
        bundleID: String? = nil,
        appName: String? = nil
    ) -> Int? {
        let appKey = appName.map { matchKey($0) } ?? ""
        func shouldSkipAppOrAppleMenu(idx: Int, key: String) -> Bool {
            if key == "apple" || key == "" { return true }
            if idx <= 1 && !appKey.isEmpty && key == appKey { return true }
            return false
        }

        for (idx, raw) in topLevelTitles.enumerated() {
            let key = matchKey(raw)
            if shouldSkipAppOrAppleMenu(idx: idx, key: key) { continue }
            if standardFileMenuTitles.contains(key) {
                return idx
            }
        }
        if isTerminalEmulator(bundleID: bundleID) {
            for (idx, raw) in topLevelTitles.enumerated() {
                let key = matchKey(raw)
                if shouldSkipAppOrAppleMenu(idx: idx, key: key) { continue }
                if shellFallbackMenuTitles.contains(key) {
                    return idx
                }
            }
        }
        return nil
    }

    // MARK: - Open Recent Submenu Detection & Curation

    private static let openRecentKeywords: [String] = [
        "open recent", "recent files", "recent projects", "recent documents",
        "recent workspaces", "recent folders", "recent repositories", "recent vaults",
        "recently opened",
        "abrir recientes", "abrir reciente", "archivos recientes", "proyectos recientes", "documentos recientes",
        "ouvrir l'élément récent", "ouvrir un élément récent", "ouvrir les fichiers récents", "ouvrir un flux récent", "fichiers récents", "projets récents", "éléments récents", "récents",
        "benutzte dokumente", "zuletzt benutzt", "zuletzt geöffnet", "aktuelle projekte",
        "abrir recentes", "abrir recente", "abrir arquivo recente", "abrir ficheiro recente", "arquivos recentes", "ficheiros recentes", "projetos recentes", "documentos recentes",
        "apri recenti", "apri recente", "documenti recenti", "file recenti", "progetti recenti",
        "最近使った", "最近開いた",
        "打开最近", "開啟最近", "最近打开", "最近開啟", "最近使用", "最近项目", "最近項目",
        "son kullanılan", "son kullanılanlar", "son kullanılanı aç", "son kullanılanları aç", "son açılan", "son açılanlar"
    ]

    private static let clearRecentKeywords: [String] = [
        "clear menu", "clear recent", "clear recents", "clear recently", "clear history", "clear list", "clear items", "clear all",
        "remove all", "delete all", "erase all",
        "vaciar menú", "vaciar menu", "borrar recientes", "borrar historial", "limpiar recientes", "limpiar archivos recientes", "borrar menú", "borrar menu",
        "effacer le menu", "effacer les éléments récents", "effacer les fichiers récents", "effacer l'historique", "vider le menu",
        "menü löschen", "einträge löschen", "verlauf löschen", "liste löschen",
        "limpar menu", "limpar recentes", "limpar arquivos recentes", "apagar recentes", "esvaziar menu",
        "cancella menu", "cancella recenti", "cancella i file recenti", "svuota menu", "elimina recenti",
        "メニューを消去", "履歴を消去", "項目を消去", "ファイルを消去", "最近使ったファイルを消去",
        "メニューをクリア", "履歴をクリア", "リストをクリア", "項目をクリア", "ファイルをクリア", "最近の項目をクリア", "最近開いた項目をクリア",
        "清除菜单", "清除選單", "清除最近", "清空菜单", "清空選單", "清除历史", "清除歷史",
        "menüyü boşalt", "menuyu bosalt", "menüyü temizle", "menuyu temizle",
        "son kullanılanları temizle", "geçmişi temizle", "boşalt", "temizle"
    ]

    /// Standalone leading destructive verbs in an Open Recent submenu (applied ONLY to non-path,
    /// non-extension entries so a real project named `~/Projects/clear-logs` or `clear-report.pdf` is kept,
    /// while commands like `"Limpiar archivos recientes"`, `"Effacer les fichiers récents"`, `"Remove All"`,
    /// or `"Borrar historial"` are always stripped even with novel phrasing).
    private static let clearRecentLeadingVerbs: [String] = [
        "clear", "empty", "erase", "remove", "delete", "purge", "wipe", "reset",
        "vaciar", "borrar", "limpiar", "eliminar",
        "effacer", "vider", "supprimer",
        "löschen", "leeren", "entfernen",
        "limpar", "apagar", "esvaziar", "remover",
        "cancella", "svuota", "elimina", "rimuovi",
        "boşalt", "temizle", "sil"
    ]

    private static let clearRecentObjectWords: [String] = [
        "menu", "menú", "menü", "menüyü", "recent", "recents", "recently", "reciente", "recientes",
        "récent", "récents", "recente", "recentes", "recenti", "history", "historial", "historique",
        "verlauf", "histórico", "cronologia", "all", "todo", "todos", "tout", "tous", "alle", "tutto", "tutti",
        "list", "lista", "liste", "items", "éléments", "einträge", "files", "file", "archivos", "fichiers", "arquivos", "dateien"
    ]

    static func isOpenRecentSubmenu(_ item: DockContextMenuRawMenuItem) -> Bool {
        guard !item.isSeparator, item.isEnabled, item.hasSubmenu else { return false }
        let key = matchKey(item.title)
        guard !key.isEmpty else { return false }
        if isClearRecentAction(item.title) {
            return false
        }
        if containsTerm("reopen closed", in: key) || containsTerm("volver a abrir", in: key) {
            return false
        }
        return openRecentKeywords.contains { containsTerm($0, in: key) }
    }

    static func isClearRecentAction(_ title: String) -> Bool {
        let key = matchKey(title)
        guard !key.isEmpty else { return false }
        // Protect real filesystem paths (starting with `/`, `~/`, `./`, `../`, `\\`, or drive `C:\`)
        // and real documents with file extensions (`Clear History.pdf`, `.mp3`, `.code-workspace`)
        // BEFORE keyword matching — while NOT letting slash-separated prose like `Clear Recent Files/Folders`
        // pose as a filesystem path.
        let looksLikePath = key.hasPrefix("/")
            || key.hasPrefix("~/")
            || key.hasPrefix("./")
            || key.hasPrefix("../")
            || key.hasPrefix("\\\\")
            || (key.count >= 3 && key.first?.isLetter == true && key.dropFirst().hasPrefix(":\\"))
        let looksLikeFileWithExt: Bool = {
            guard !key.hasSuffix("..."),
                  let dot = key.lastIndex(of: "."),
                  dot > key.startIndex else { return false }
            let ext = key[key.index(after: dot)...]
            return ext.count >= 1
                && ext.count <= 16
                && ext.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
                && ext.contains(where: \.isLetter)
        }()
        if looksLikePath || looksLikeFileWithExt {
            return false
        }
        if clearRecentKeywords.contains(where: { containsTerm($0, in: key) }) {
            return true
        }
        let startsWithDestructiveVerb = clearRecentLeadingVerbs.contains { verb in
            key == verb || key.hasPrefix("\(verb) ")
        }
        if startsWithDestructiveVerb && clearRecentObjectWords.contains(where: { containsTerm($0, in: key) }) {
            return true
        }
        return false
    }

    /// Curates items inside an app's Open Recent submenu: drops destructive "Clear Menu" / history-clearing
    /// items across all locales (including AppKit TR/ZH-Hant and Audacity ES/FR/IT/PT-BR with `&` accelerators),
    /// disabled placeholders, and nested submenus; collapses consecutive/edge separators; caps count cleanly.
    static func curateRecentItems(
        _ rawItems: [DockContextMenuRawMenuItem],
        maxItems: Int = maxRecentItems
    ) -> [DockContextMenuCuratedRecentItem] {
        guard maxItems > 0 else { return [] }
        var out: [DockContextMenuCuratedRecentItem] = []
        var actionableCount = 0
        var pendingSeparator = false

        for item in rawItems {
            if item.isSeparator {
                if actionableCount > 0 {
                    pendingSeparator = true
                }
                continue
            }
            guard item.isEnabled, !item.hasSubmenu else { continue }
            let clean = cleanDisplayTitle(item.title)
            guard !clean.isEmpty, !isClearRecentAction(clean) else { continue }
            if actionableCount >= maxItems {
                break
            }
            if pendingSeparator {
                out.append(DockContextMenuCuratedRecentItem(sourceIndex: nil, displayTitle: "", rawTitle: "", isSeparator: true))
                pendingSeparator = false
            }
            out.append(DockContextMenuCuratedRecentItem(
                sourceIndex: item.index,
                displayTitle: truncateRecentTitle(clean),
                rawTitle: item.title,
                isSeparator: false
            ))
            actionableCount += 1
        }
        return out
    }

    // MARK: - App Creation Actions Classification (New Window / Private Window / Document / Tab)

    /// Word-boundary matched deny terms (prevents destructive, close/save/print/open, and noisy secondary
    /// actions from ever leaking into the Dock right-click menu).
    private static let creationDenyTerms: [String] = [
        // Destructive / irreversible verbs (base + conjugated forms)
        "erase", "erases", "erasing", "remove", "removes", "removing", "delete", "deletes", "deleting",
        "trash", "wipe", "wipes", "wiping", "reset", "resets", "resetting", "destroy", "destroys", "destroying",
        "purge", "purges", "purging", "clear", "clears", "clearing", "empty", "empties", "emptying",
        "revoke", "revokes", "terminate", "terminates", "kill", "kills", "uninstall", "format", "formats",
        "shred", "overwrite", "overwrites", "overwriting", "discard", "discards", "abandon", "replace", "replaces",
        "eliminar", "elimina", "borrar", "borra", "vaciar", "vacía", "limpiar", "limpia", "restablecer", "sobrescribe",
        "supprimer", "supprime", "effacer", "efface", "vider", "vide", "réinitialiser",
        "löschen", "löscht", "entfernen", "entfernt", "leeren", "zurücksetzen",
        "apagar", "apaga", "remover", "limpar", "limpa", "esvaziar", "redefinir",
        "rimuovi", "cancella", "svuota", "ripristina",
        "削除", "消去", "リセット",
        "删除", "刪除", "清除", "清空", "抹掉", "重置",
        "sil", "kaldır", "boşalt", "temizle", "sıfırla",
        // Non-creation File actions
        "close", "cerrar", "fermer", "schließen", "fechar", "chiudi", "閉じる", "关闭", "關閉", "kapat",
        "save", "guardar", "enregistrer", "sichern", "speichern", "salvar", "salva", "保存", "儲存", "kaydet",
        "print", "imprimir", "imprimer", "drucken", "stampa", "プリント", "打印", "列印", "yazdır",
        "export", "exportar", "exporter", "exportieren", "esporta", "書き出", "导出", "匯出",
        "import", "importar", "importer", "importieren", "importa", "読み込", "导入", "匯入",
        "share", "compartir", "partager", "teilen", "partilhar", "condividi", "共有", "共享", "分享",
        "rename", "renombrar", "duplicate", "duplicar", "compress", "comprimir",
        "page setup", "ajustar página", "revert", "lock", "bloquear", "archive",
        "add to dock", "añadir al dock",
        "open", "abrir", "ouvrir", "öffnen", "apri", "開く", "aç",
        // Secondary / noisy creation variants
        "from clipboard", "del portapapeles", "from template", "a partir de plantilla",
        "from selection", "con la selección", "smart folder", "carpeta inteligente",
        "folder", "carpeta", "dossier", "ordner", "pasta", "cartella", "フォルダ", "文件夹", "資料夾", "klasör",
        "to the right", "a la derecha", "at end", "al final",
        "tab group", "grupo de pestañas", "groupe d'onglets", "tab-gruppe",
        "call", "llamada", "appel", "anruf", "chiamata",
        "group", "grupo", "groupe", "gruppe", "gruppo",
        "link", "enlace", "lien",
        "side chat", "chat lateral", "section", "sección",
        "profile", "perfil", "window with", "ventana con", "from file", "desde archivo",
        "key", "clave", "clé", "schlüssel", "chave", "chiave", "certificate", "token", "secret", "password"
    ]

    /// Compound conjunctions indicating multi-action or synthetic menu items (e.g. "New File and Erase All Data").
    private static let compoundConjunctions: [String] = [
        " and ", " & ", " + ", " y ", " et ", " und ", " e "
    ]

    private static let privateWindowKeywords: [String] = [
        "private", "privada", "privado", "privée", "privé", "privat", "privates", "privatfenster", "privata",
        "incognito", "incógnito", "inkognito", "inkognitofenster", "inprivate",
        "anônima", "anónima", "anônimo", "anónimo",
        "temporary", "temporal", "temporaire",
        "guest", "invitado", "invité", "gast",
        "シークレット", "プライベート", "无痕", "無痕", "隐身", "隱身", "隐私", "私密",
        "gizli", "özel"
    ]

    private static let privateEligibleNouns: [String] = [
        "window", "ventana", "fenêtre", "fenster", "inkognitofenster", "privatfenster", "janela", "finestra",
        "ウインドウ", "ウィンドウ", "窗口", "視窗", "pencere",
        "tab", "pestaña", "onglet", "aba", "guia", "separador", "scheda", "pannello", "タブ", "标签页", "分頁", "sekme",
        "chat", "sohbet",
        "session", "sesión", "sitzung", "sessão", "sessione",
        "browsing", "navegación", "navegação", "navigation"
    ]

    private static let newPrefixes: [String] = [
        "new", "nueva", "nuevo", "crear",
        "nouveau", "nouvelle", "nouvel",
        "neu", "neues", "neue", "neuer",
        "novo", "nova", "nuovo", "nuova",
        "新規", "新しい", "新建", "新增", "打开新", "開啟新", "开新", "開新", "新", "yeni"
    ]

    private static let windowNouns: [String] = [
        "window", "ventana", "fenêtre", "fenster", "janela", "finestra",
        "ウインドウ", "ウィンドウ", "窗口", "視窗", "pencere"
    ]

    private static let primaryCreationNouns: [String] = [
        "document", "documento", "dokument", "ドキュメント", "文档", "文件", "belge",
        "note", "nota", "notiz", "メモ", "备忘录", "笔记", "筆記",
        "chat", "sohbet",
        "message", "mensaje", "mensagem", "messaggio", "nachricht", "メッセージ", "邮件", "信息",
        "mail", "email", "correo",
        "presentation", "presentación", "présentation", "präsentation", "apresentação", "presentazione", "プレゼンテーション", "演示文稿",
        "spreadsheet", "workbook", "libro", "hoja", "arbeitsmappe",
        "session", "sesión", "sitzung", "sessão", "sessione",
        "project", "proyecto", "projet", "projekt", "projeto", "progetto", "プロジェクト", "项目", "專案", "proje",
        "repository", "repositorio", "dépôt", "リポジトリ", "仓库", "儲存庫", "depo",
        "text file", "file", "archivo", "fichier", "datei", "arquivo", "ファイル", "dosya",
        "tab", "pestaña", "onglet", "aba", "guia", "separador", "scheda", "pannello", "タブ", "标签页", "分頁", "sekme"
    ]

    private static let bareNewTitles: Set<String> = [
        "new", "new...", "nuevo", "nuevo...", "nueva", "nueva...",
        "nouveau", "nouveau...", "neu", "neu...",
        "novo", "novo...", "nuovo", "nuovo...",
        "新規", "新規...", "新建", "新建...", "新增", "新增...",
        "yeni", "yeni..."
    ]

    static func keyEquivalentSpec(cmdChar: String, modifiersMask: Int?) -> (keyEquivalent: String, modifierMaskRawValue: UInt) {
        let clean = cmdChar.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count == 1,
              let scalar = clean.unicodeScalars.first,
              scalar.value >= 0x21 && scalar.value <= 0x7E else {
            return ("", 0)
        }
        // kAXMenuItemCmdModifiersAttribute: 0x01=Shift, 0x02=Option, 0x04=Control, 0x08=NoCommand
        let mask = modifiersMask ?? 0
        var flags: NSEvent.ModifierFlags = []
        if (mask & 0x08) == 0 { flags.insert(.command) }
        if (mask & 0x01) != 0 { flags.insert(.shift) }
        if (mask & 0x02) != 0 { flags.insert(.option) }
        if (mask & 0x04) != 0 { flags.insert(.control) }
        guard !flags.isEmpty else { return ("", 0) }
        return (clean.lowercased(), flags.rawValue)
    }

    /// Returns a priority rank (1 = New Window, 2 = New Private/Incognito/Temp Window/Tab/Chat,
    /// 3 = Primary New Document/Note/Chat/Tab/etc.) or `nil` if the File menu item should not be surfaced.
    static func creationActionPriority(for item: DockContextMenuRawMenuItem) -> Int? {
        guard !item.isSeparator, item.isEnabled, !item.hasSubmenu else { return nil }
        let key = matchKey(item.title)
        guard !key.isEmpty else { return nil }

        // Reject parenthetical annotations, dash/colon clauses, and compound multi-action titles
        // (e.g. "New File (Deletes Original)", "New Window – Deletes History", "New File and Erase All Data")
        // strictly BEFORE truncation so no destructive qualifier can ever be clipped off-screen.
        if key.contains("(") || key.contains(")") || key.contains("（") || key.contains("）")
            || key.contains(" - ") || key.contains(" – ") || key.contains(" — ") || key.contains(":") {
            return nil
        }
        for conj in compoundConjunctions where key.contains(conj) {
            return nil
        }

        // Word-boundary aware deny list checked first so destructive/irrelevant items never slip through.
        for denied in creationDenyTerms where containsTerm(denied, in: key) {
            return nil
        }

        // Special guard for CJK "打开..." / "開啟...": only allow "打开新..." / "開啟新..." (Chrome CN/TW).
        if (key.hasPrefix("打开") && !key.hasPrefix("打开新"))
            || (key.hasPrefix("開啟") && !key.hasPrefix("開啟新")) {
            return nil
        }

        let startsWithNew = newPrefixes.contains { prefix in
            key == prefix
                || key == "\(prefix)..."
                || key.hasPrefix("\(prefix) ")
                || (prefix.unicodeScalars.allSatisfy { !$0.isASCII } && key.hasPrefix(prefix))
        }
        guard startsWithNew else { return nil }

        let hasWindowNoun = windowNouns.contains { containsTerm($0, in: key) }
        let hasPrivateKeyword = privateWindowKeywords.contains { containsTerm($0, in: key) }
        let hasPrivateEligibleNoun = privateEligibleNouns.contains { containsTerm($0, in: key) }

        if hasPrivateKeyword && hasPrivateEligibleNoun {
            return 2
        }
        if hasPrivateKeyword {
            // Reject ambiguous non-window/non-browsing "New Private <noun>" items (e.g. "New Private Key").
            return nil
        }
        if hasWindowNoun {
            return 1
        }
        if bareNewTitles.contains(key) {
            return 3
        }
        if primaryCreationNouns.contains(where: { containsTerm($0, in: key) }) {
            return 3
        }
        return nil
    }

    /// Selects up to `maxActions` curated creation items ordered by priority (preserving menu order within ties)
    /// and deduplicated by normalized title.
    static func curateCreationActions(
        _ rawItems: [DockContextMenuRawMenuItem],
        maxActions: Int = maxCreationActions
    ) -> [DockContextMenuCuratedAction] {
        guard maxActions > 0 else { return [] }
        var candidates: [DockContextMenuCuratedAction] = []
        var seenKeys = Set<String>()

        for item in rawItems {
            guard let priority = creationActionPriority(for: item) else { continue }
            let clean = cleanDisplayTitle(item.title)
            let dedupKey = matchKey(clean)
            guard !clean.isEmpty, seenKeys.insert(dedupKey).inserted else { continue }
            let shortcut = keyEquivalentSpec(cmdChar: item.cmdChar, modifiersMask: item.modifiersMask)
            candidates.append(DockContextMenuCuratedAction(
                sourceIndex: item.index,
                displayTitle: truncateEnd(clean, maxLength: maxWindowTitleLength),
                rawTitle: item.title,
                keyEquivalent: shortcut.keyEquivalent,
                modifierMaskRawValue: shortcut.modifierMaskRawValue,
                priority: priority
            ))
        }

        candidates.sort { lhs, rhs in
            if lhs.priority != rhs.priority {
                return lhs.priority < rhs.priority
            }
            return lhs.sourceIndex < rhs.sourceIndex
        }
        return Array(candidates.prefix(maxActions))
    }

    // MARK: - Open & Minimized Window Curation

    /// Curates an app's AX windows for the top of the right-click menu:
    /// focused window(s) first, then visible windows (preserving AX order), then minimized windows.
    static func curateWindows(
        _ rawWindows: [DockContextMenuRawWindow],
        appName: String,
        maxCount: Int = maxWindowItems
    ) -> [DockContextMenuCuratedWindow] {
        guard maxCount > 0 else { return [] }
        let fallbackName = cleanDisplayTitle(appName).isEmpty ? "Window" : cleanDisplayTitle(appName)
        let sorted = rawWindows.sorted { lhs, rhs in
            if lhs.isFocused != rhs.isFocused {
                return lhs.isFocused
            }
            if lhs.isMinimized != rhs.isMinimized {
                return !lhs.isMinimized
            }
            return lhs.index < rhs.index
        }
        return sorted.prefix(maxCount).map { win in
            let cleaned = cleanDisplayTitle(win.title)
            let title = cleaned.isEmpty ? fallbackName : truncateEnd(cleaned, maxLength: maxWindowTitleLength)
            return DockContextMenuCuratedWindow(
                sourceIndex: win.index,
                displayTitle: title,
                isMinimized: win.isMinimized,
                isFocused: win.isFocused
            )
        }
    }

    // MARK: - Edge-Aware Context Menu Anchor Computation (Bottom / Left / Right Docks + RTL + Tight Screens)

    /// Computes the anchor screen coordinate for `NSMenu.popUp(positioning: nil, at: ..., in: ...)`
    /// (top-left in LTR, top-right in RTL) so the menu clears the Dock icon cleanly on Bottom, Left,
    /// and Right edges and NEVER places its top edge above `visibleFrame.maxY` even on short displays.
    static func computePopupTopLeftInScreen(
        tileScreenRect: NSRect,
        barScreenRect: NSRect,
        menuSize: NSSize,
        edge: DockScreenEdge,
        visibleFrame: NSRect,
        isRTL: Bool = false
    ) -> NSPoint {
        let gap: CGFloat = 6.0
        let margin: CGFloat = 6.0
        let w = max(120.0, menuSize.width)
        let h = max(32.0, menuSize.height)

        let rawX: CGFloat
        let rawTopY: CGFloat

        switch edge {
        case .bottom:
            rawX = tileScreenRect.minX
            rawTopY = max(barScreenRect.maxY, tileScreenRect.maxY) + gap + h
        case .left:
            rawX = max(barScreenRect.maxX, tileScreenRect.maxX) + gap
            rawTopY = tileScreenRect.maxY
        case .right:
            rawX = min(barScreenRect.minX, tileScreenRect.minX) - gap - w
            rawTopY = tileScreenRect.maxY
        }

        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - w - margin)
        let clampedX = min(max(rawX, minX), maxX)

        // Never allow topY above `visibleFrame.maxY - margin` (even if menu height exceeds visibleFrame height,
        // so AppKit's native menu scroller stays strictly inside visibleFrame).
        let ceilingTopY = visibleFrame.maxY - margin
        let clampedTopY: CGFloat
        if h + 2 * margin <= visibleFrame.height {
            let floorTopY = visibleFrame.minY + h + margin
            clampedTopY = min(max(rawTopY, floorTopY), ceilingTopY)
        } else {
            clampedTopY = ceilingTopY
        }

        let anchorX = isRTL ? min(visibleFrame.maxX - margin, clampedX + w) : clampedX
        return NSPoint(x: anchorX, y: clampedTopY)
    }
}

// MARK: - Snapshot & Action Payloads

#if APP_STORE

struct DockContextMenuSnapshot: Sendable {}

@MainActor
final class DockContextMenuController: NSObject {
    static let shared = DockContextMenuController()
    private override init() { super.init() }

    func cancelPending(for barPanel: DockBarPanel? = nil) {}

    func isEligibleForAsyncIntrospection(kind: DockItemKind, runningApp: NSRunningApplication?) -> Bool {
        false
    }

    func fetchAndPresent(
        for tileView: DockTileView,
        barPanel: DockBarPanel,
        runningApp: NSRunningApplication,
        appName: String,
        includeFileActions: Bool,
        buildMenu: @escaping @MainActor @Sendable (DockContextMenuSnapshot?, NSRunningApplication?) -> NSMenu
    ) {
        barPanel.isContextMenuOpen = true
        defer { barPanel.isContextMenuOpen = false }
        let menu = buildMenu(nil, runningApp.isTerminated ? nil : runningApp)
        menu.update()
        let tileScreen = barPanel.convertToScreen(tileView.convert(tileView.bounds, to: nil))
        let visibleFrame = (barPanel.assignedScreen ?? barPanel.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let isRTL = tileView.userInterfaceLayoutDirection == .rightToLeft
        let anchorScreen = DockContextMenuMath.computePopupTopLeftInScreen(
            tileScreenRect: tileScreen,
            barScreenRect: barPanel.visibleBarScreenRect(),
            menuSize: menu.size,
            edge: barPanel.currentEdge,
            visibleFrame: visibleFrame,
            isRTL: isRTL
        )
        let anchorInWin = barPanel.convertPoint(fromScreen: anchorScreen)
        let anchorInTile = tileView.convert(anchorInWin, from: nil)
        menu.popUp(positioning: nil, at: anchorInTile, in: tileView)
    }

    func populateAppSpecificSections(
        into menu: NSMenu,
        snapshot: DockContextMenuSnapshot,
        runningApp: NSRunningApplication,
        appName: String
    ) -> Bool {
        false
    }
}

#else

private final class DockContextMenuTokenBox: @unchecked Sendable {
    private let lock = NSLock()
    private var token: UInt64 = 0

    func current() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return token
    }

    @discardableResult
    func advance() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        token &+= 1
        return token
    }

    func isCurrent(_ candidate: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return token == candidate
    }
}

private struct ContextMenuSendableAX: @unchecked Sendable {
    let element: AXUIElement
}

/// Process-identity token verifying that an `NSRunningApplication` has not terminated or been replaced
/// by a recycled PID before any AX read/write or activation occurs.
private struct ContextMenuProcessIdentity: @unchecked Sendable {
    let runningApp: NSRunningApplication
    let pid: pid_t
    let launchDate: Date?
    let bundleID: String?
    let bundleURL: URL?

    init(runningApp: NSRunningApplication) {
        self.runningApp = runningApp
        self.pid = runningApp.processIdentifier
        self.launchDate = runningApp.launchDate
        self.bundleID = runningApp.bundleIdentifier
        self.bundleURL = runningApp.bundleURL
    }

    func isStillSameLiveProcess() -> Bool {
        guard pid > 0,
              !runningApp.isTerminated,
              runningApp.processIdentifier == pid,
              let current = NSRunningApplication(processIdentifier: pid),
              !current.isTerminated,
              current == runningApp else {
            return false
        }
        if let expectedLaunch = launchDate, current.launchDate != expectedLaunch {
            return false
        }
        if current.bundleIdentifier != bundleID {
            return false
        }
        return true
    }
}

struct DockContextMenuSnapshot: @unchecked Sendable {
    struct WindowEntry: @unchecked Sendable {
        let curated: DockContextMenuCuratedWindow
        let axElement: AXUIElement
    }

    struct FileActionEntry: @unchecked Sendable {
        let curated: DockContextMenuCuratedAction
        let axElement: AXUIElement
    }

    struct RecentEntry: @unchecked Sendable {
        let curated: DockContextMenuCuratedRecentItem
        let axElement: AXUIElement?
    }

    let pid: pid_t
    let windows: [WindowEntry]
    let creationActions: [FileActionEntry]
    let openRecentTitle: String?
    let recentItems: [RecentEntry]

    var hasAnyItems: Bool {
        !windows.isEmpty || !creationActions.isEmpty || (!recentItems.isEmpty && openRecentTitle != nil)
    }
}

private final class DockContextMenuWindowActionPayload: NSObject {
    let identity: ContextMenuProcessIdentity
    let axWindow: AXUIElement

    init(identity: ContextMenuProcessIdentity, axWindow: AXUIElement) {
        self.identity = identity
        self.axWindow = axWindow
    }
}

private final class DockContextMenuAXItemPayload: NSObject {
    let identity: ContextMenuProcessIdentity
    let axMenuItem: AXUIElement
    let expectedCleanTitle: String

    init(identity: ContextMenuProcessIdentity, axMenuItem: AXUIElement, expectedCleanTitle: String) {
        self.identity = identity
        self.axMenuItem = axMenuItem
        self.expectedCleanTitle = expectedCleanTitle
    }
}

/// Dedicated off-main-thread AX introspector & action dispatcher for right-click Dock context menus
/// (Direct / Homebrew only). Separates read snapshots (`snapshotQueue`) from user-clicked actions
/// (`actionQueue`), uses monotonic `DispatchTime` deadlines clamped before every single IPC call,
/// checks cooperative token cancellation between IPC calls, and applies strict CFBoolean / array
/// type verification fail-closed before pressing any menu item.
enum DockContextMenuIntrospector {
    static let snapshotQueue = DispatchQueue(
        label: "io.github.fgomsan.MultiScreenDock.contextMenuSnapshotAX",
        qos: .userInteractive
    )
    static let actionQueue = DispatchQueue(
        label: "io.github.fgomsan.MultiScreenDock.contextMenuActionAX",
        qos: .userInteractive
    )

    enum AXWindowPresence: Equatable, Sendable {
        case present
        case absent
        case unknown
    }

    /// Strict CFBoolean decoder: rejects arbitrary numeric `NSNumber` (e.g. `NSNumber(2)`).
    static func decodeStrictCFBoolean(_ ref: CFTypeRef?) -> Bool? {
        guard let ref, CFGetTypeID(ref) == CFBooleanGetTypeID(), let num = ref as? NSNumber else {
            return nil
        }
        return num.boolValue
    }

    /// Strict AXSize decoder without `unsafeBitCast` warnings under Swift 6.
    private static func decodeCGSize(_ ref: CFTypeRef?) -> CGSize? {
        guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        let axVal = ref as! AXValue
        var sz = CGSize.zero
        return AXValueGetValue(axVal, .cgSize, &sz) ? sz : nil
    }

    /// Remaining monotonic budget in seconds, or `nil` if the deadline has already elapsed.
    private static func remainingSeconds(until deadlineNanos: UInt64) -> Float? {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now < deadlineNanos else { return nil }
        let diff = deadlineNanos - now
        return Float(diff) / 1_000_000_000.0
    }

    static func hasUsableBudget(remainingSeconds: Float) -> Bool {
        remainingSeconds >= 0.005
    }

    /// Verifies cooperative cancellation + monotonic deadline and clamps the AX messaging timeout
    /// to the smaller of `maxSeconds` and the remaining budget before an IPC call (aborting immediately
    /// when less than 5 ms remain rather than exceeding the budget).
    private static func prepareIPC(
        on elem: AXUIElement,
        maxSeconds: Float,
        deadlineNanos: UInt64,
        token: UInt64,
        tokenBox: DockContextMenuTokenBox
    ) -> Bool {
        guard tokenBox.isCurrent(token),
              let rem = remainingSeconds(until: deadlineNanos),
              hasUsableBudget(remainingSeconds: rem) else {
            return false
        }
        let clamped = min(maxSeconds, rem)
        LiveAppMenuIntrospector.applyTimeout(elem, seconds: clamped)
        return true
    }

    static func queryAXWindowPresence(_ target: AXUIElement, inPID pid: pid_t) -> AXWindowPresence {
        guard pid > 0 else { return .absent }
        if let app = NSRunningApplication(processIdentifier: pid), app.isTerminated {
            return .absent
        }
        let appElem = AXUIElementCreateApplication(pid)
        LiveAppMenuIntrospector.applyTimeout(appElem, seconds: 0.15)
        var windowsRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef)
        guard err == .success, let axWindows = windowsRef as? [AXUIElement] else {
            return .unknown
        }
        return axWindows.contains { CFEqual($0, target) } ? .present : .absent
    }

    /// Strict fail-closed validation of an AXMenuItem immediately before pressing it:
    /// requires live role == `AXMenuItem`, strict `CFBoolean` `AXEnabled == true`, exact matching
    /// cleaned title, and confirmed absence of child submenu (rejecting unexpected types & timeouts).
    static func isAXMenuItemValidToPress(_ elem: AXUIElement, expectedCleanTitle: String) -> Bool {
        LiveAppMenuIntrospector.applyTimeout(elem, seconds: 0.18)

        var roleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, kAXRoleAttribute as CFString, &roleRef) == .success,
              let role = roleRef as? String,
              role == "AXMenuItem" else {
            return false
        }

        var enabledRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, kAXEnabledAttribute as CFString, &enabledRef) == .success,
              decodeStrictCFBoolean(enabledRef) == true else {
            return false
        }

        var titleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, kAXTitleAttribute as CFString, &titleRef) == .success,
              let liveTitle = titleRef as? String,
              DockContextMenuMath.cleanDisplayTitle(liveTitle) == expectedCleanTitle else {
            return false
        }

        var childrenRef: CFTypeRef?
        let childErr = AXUIElementCopyAttributeValue(elem, kAXChildrenAttribute as CFString, &childrenRef)
        switch childErr {
        case .success:
            // Strict type verification: unexpected non-array CFTypeRef on .success fails closed!
            guard let kids = childrenRef as? [AXUIElement], kids.isEmpty else {
                return false
            }
        case .attributeUnsupported, .noValue:
            break
        default:
            return false
        }

        return true
    }

    fileprivate static func readSnapshotSynchronously(
        identity: ContextMenuProcessIdentity,
        appName: String,
        includeFileActions: Bool,
        deadlineNanos: UInt64,
        token: UInt64,
        tokenBox: DockContextMenuTokenBox
    ) -> DockContextMenuSnapshot? {
        guard tokenBox.isCurrent(token),
              remainingSeconds(until: deadlineNanos) != nil,
              identity.isStillSameLiveProcess() else {
            return nil
        }

        let appElem = AXUIElementCreateApplication(identity.pid)

        let windowEntries = readWindows(
            appElem: appElem,
            appName: appName,
            deadlineNanos: deadlineNanos,
            token: token,
            tokenBox: tokenBox
        )
        var creationEntries: [DockContextMenuSnapshot.FileActionEntry] = []
        var openRecentTitle: String? = nil
        var recentEntries: [DockContextMenuSnapshot.RecentEntry] = []

        if includeFileActions,
           tokenBox.isCurrent(token),
           remainingSeconds(until: deadlineNanos) != nil,
           identity.isStillSameLiveProcess() {
            let menuResult = readFileMenuAndRecents(
                appElem: appElem,
                bundleID: identity.bundleID,
                appName: appName,
                deadlineNanos: deadlineNanos,
                token: token,
                tokenBox: tokenBox
            )
            creationEntries = menuResult.creationActions
            openRecentTitle = menuResult.openRecentTitle
            recentEntries = menuResult.recentItems
        }

        guard tokenBox.isCurrent(token), identity.isStillSameLiveProcess() else {
            return nil
        }

        return DockContextMenuSnapshot(
            pid: identity.pid,
            windows: windowEntries,
            creationActions: creationEntries,
            openRecentTitle: openRecentTitle,
            recentItems: recentEntries
        )
    }

    private static func readWindows(
        appElem: AXUIElement,
        appName: String,
        deadlineNanos: UInt64,
        token: UInt64,
        tokenBox: DockContextMenuTokenBox
    ) -> [DockContextMenuSnapshot.WindowEntry] {
        guard prepareIPC(on: appElem, maxSeconds: 0.05, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else {
            return []
        }
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let axWindows = windowsRef as? [AXUIElement],
              !axWindows.isEmpty else {
            return []
        }

        var focusedElem: AXUIElement?
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            guard prepareIPC(on: appElem, maxSeconds: 0.04, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else {
                break
            }
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElem, attr as CFString, &ref) == .success,
               let elem = LiveAppMenuIntrospector.asAXElement(ref) {
                focusedElem = elem
                break
            }
        }

        var rawWindows: [DockContextMenuRawWindow] = []
        var elementsByIndex: [Int: AXUIElement] = [:]

        for (idx, win) in axWindows.prefix(20).enumerated() {
            guard prepareIPC(on: win, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else { break }
            var roleRef: CFTypeRef?
            let roleErr = AXUIElementCopyAttributeValue(win, kAXRoleAttribute as CFString, &roleRef)
            if roleErr == .cannotComplete { break }
            let role = (roleErr == .success) ? (roleRef as? String) : nil

            guard prepareIPC(on: win, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else { break }
            var subroleRef: CFTypeRef?
            let subroleErr = AXUIElementCopyAttributeValue(win, kAXSubroleAttribute as CFString, &subroleRef)
            if subroleErr == .cannotComplete { break }
            let subrole = (subroleErr == .success) ? (subroleRef as? String) : nil

            guard WindowCyclerMath.isCycleableWindow(role: role, subrole: subrole) else {
                continue
            }

            guard prepareIPC(on: win, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else { break }
            var minRef: CFTypeRef?
            let minErr = AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minRef)
            if minErr == .cannotComplete { break }
            let isMin = (minErr == .success) ? (decodeStrictCFBoolean(minRef) ?? false) : false

            if !isMin {
                guard prepareIPC(on: win, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else { break }
                var sizeRef: CFTypeRef?
                let sizeErr = AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &sizeRef)
                if sizeErr == .cannotComplete { break }
                if sizeErr == .success, let sz = decodeCGSize(sizeRef), (sz.width < 80 || sz.height < 60) {
                    continue
                }
            }

            guard prepareIPC(on: win, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else { break }
            var titleRef: CFTypeRef?
            let titleErr = AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &titleRef)
            if titleErr == .cannotComplete { break }
            let title = (titleErr == .success) ? ((titleRef as? String) ?? "") : ""
            let isFocused = focusedElem.map { CFEqual($0, win) } ?? false

            rawWindows.append(DockContextMenuRawWindow(
                index: idx,
                title: title,
                isMinimized: isMin,
                isFocused: isFocused
            ))
            elementsByIndex[idx] = win
        }

        let curated = DockContextMenuMath.curateWindows(rawWindows, appName: appName)
        return curated.compactMap { item in
            guard let el = elementsByIndex[item.sourceIndex] else { return nil }
            return DockContextMenuSnapshot.WindowEntry(curated: item, axElement: el)
        }
    }

    private static func readFileMenuAndRecents(
        appElem: AXUIElement,
        bundleID: String?,
        appName: String,
        deadlineNanos: UInt64,
        token: UInt64,
        tokenBox: DockContextMenuTokenBox
    ) -> (
        creationActions: [DockContextMenuSnapshot.FileActionEntry],
        openRecentTitle: String?,
        recentItems: [DockContextMenuSnapshot.RecentEntry]
    ) {
        guard prepareIPC(on: appElem, maxSeconds: 0.05, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else {
            return ([], nil, [])
        }
        var menuBarRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuBarElem = LiveAppMenuIntrospector.asAXElement(menuBarRef) else {
            return ([], nil, [])
        }

        guard prepareIPC(on: menuBarElem, maxSeconds: 0.04, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else {
            return ([], nil, [])
        }
        var topChildrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBarElem, kAXChildrenAttribute as CFString, &topChildrenRef) == .success,
              let topChildren = topChildrenRef as? [AXUIElement],
              !topChildren.isEmpty else {
            return ([], nil, [])
        }

        let candidates = Array(topChildren.prefix(8))
        var topTitles: [String] = []
        topTitles.reserveCapacity(candidates.count)
        for child in candidates {
            guard prepareIPC(on: child, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else {
                return ([], nil, [])
            }
            var tRef: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(child, kAXTitleAttribute as CFString, &tRef)
            if err == .cannotComplete { return ([], nil, []) }
            topTitles.append((err == .success) ? ((tRef as? String) ?? "") : "")
        }

        guard let selectedIdx = DockContextMenuMath.selectPrimaryFileMenuIndex(
            from: topTitles,
            bundleID: bundleID,
            appName: appName
        ), selectedIdx < candidates.count else {
            return ([], nil, [])
        }

        let fileMenuBarItem = candidates[selectedIdx]
        let (rawFileItems, fileElementsByIdx) = readMenuChildren(
            under: fileMenuBarItem,
            maxItems: 30,
            deadlineNanos: deadlineNanos,
            token: token,
            tokenBox: tokenBox
        )
        let curatedActions = DockContextMenuMath.curateCreationActions(rawFileItems)
        let actionEntries: [DockContextMenuSnapshot.FileActionEntry] = curatedActions.compactMap { action in
            guard let el = fileElementsByIdx[action.sourceIndex] else { return nil }
            return DockContextMenuSnapshot.FileActionEntry(curated: action, axElement: el)
        }

        var openRecentTitle: String? = nil
        var recentEntries: [DockContextMenuSnapshot.RecentEntry] = []
        if tokenBox.isCurrent(token),
           remainingSeconds(until: deadlineNanos) != nil,
           let recentRawItem = rawFileItems.first(where: { DockContextMenuMath.isOpenRecentSubmenu($0) }),
           let recentParentAX = fileElementsByIdx[recentRawItem.index] {
            let (rawRecentItems, recentElementsByIdx) = readMenuChildren(
                under: recentParentAX,
                maxItems: 24,
                deadlineNanos: deadlineNanos,
                token: token,
                tokenBox: tokenBox
            )
            let curatedRecents = DockContextMenuMath.curateRecentItems(rawRecentItems)
            if !curatedRecents.isEmpty {
                openRecentTitle = DockContextMenuMath.cleanDisplayTitle(recentRawItem.title)
                recentEntries = curatedRecents.map { r in
                    DockContextMenuSnapshot.RecentEntry(
                        curated: r,
                        axElement: r.sourceIndex.flatMap { recentElementsByIdx[$0] }
                    )
                }
            }
        }

        return (actionEntries, openRecentTitle, recentEntries)
    }

    private static func readMenuChildren(
        under containerItem: AXUIElement,
        maxItems: Int,
        deadlineNanos: UInt64,
        token: UInt64,
        tokenBox: DockContextMenuTokenBox
    ) -> (items: [DockContextMenuRawMenuItem], elementsByIndex: [Int: AXUIElement]) {
        guard prepareIPC(on: containerItem, maxSeconds: 0.04, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else {
            return ([], [:])
        }

        var subRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(containerItem, kAXChildrenAttribute as CFString, &subRef) == .success,
              let subs = subRef as? [AXUIElement],
              let submenu = subs.first else {
            return ([], [:])
        }

        guard prepareIPC(on: submenu, maxSeconds: 0.04, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else {
            return ([], [:])
        }
        var itemsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(submenu, kAXChildrenAttribute as CFString, &itemsRef) == .success,
              let children = itemsRef as? [AXUIElement] else {
            return ([], [:])
        }

        var rawItems: [DockContextMenuRawMenuItem] = []
        var elementsByIdx: [Int: AXUIElement] = [:]

        for (idx, child) in children.prefix(maxItems).enumerated() {
            guard prepareIPC(on: child, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else { break }
            var roleRef: CFTypeRef?
            let roleErr = AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &roleRef)
            if roleErr == .cannotComplete { break }
            guard roleErr == .success, let role = roleRef as? String else { continue }

            guard prepareIPC(on: child, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else { break }
            var titleRef: CFTypeRef?
            let titleErr = AXUIElementCopyAttributeValue(child, kAXTitleAttribute as CFString, &titleRef)
            if titleErr == .cannotComplete { break }
            let title = (titleErr == .success) ? ((titleRef as? String) ?? "") : ""

            if role == "AXSeparator" || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                rawItems.append(DockContextMenuRawMenuItem(
                    index: idx,
                    title: "",
                    isEnabled: false,
                    isSeparator: true,
                    hasSubmenu: false,
                    cmdChar: "",
                    modifiersMask: nil
                ))
                continue
            }

            guard role == "AXMenuItem" else { continue }

            // Strict CFBoolean fail-closed read for AXEnabled (rejects timeouts & non-boolean NSNumber).
            guard prepareIPC(on: child, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else { break }
            var enabledRef: CFTypeRef?
            let enabledErr = AXUIElementCopyAttributeValue(child, kAXEnabledAttribute as CFString, &enabledRef)
            if enabledErr == .cannotComplete { break }
            let isEnabled = (enabledErr == .success) ? (decodeStrictCFBoolean(enabledRef) ?? false) : false

            guard prepareIPC(on: child, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else { break }
            var cmdRef: CFTypeRef?
            let cmdErr = AXUIElementCopyAttributeValue(child, kAXMenuItemCmdCharAttribute as CFString, &cmdRef)
            if cmdErr == .cannotComplete { break }
            let cmdChar = (cmdErr == .success) ? ((cmdRef as? String) ?? "") : ""

            guard prepareIPC(on: child, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else { break }
            var modRef: CFTypeRef?
            let modErr = AXUIElementCopyAttributeValue(child, kAXMenuItemCmdModifiersAttribute as CFString, &modRef)
            if modErr == .cannotComplete { break }
            let modMask = (modErr == .success) ? (modRef as? NSNumber)?.intValue : nil

            // Strict array verification for AXChildren: fail closed on timeout OR unexpected non-array CFTypeRef.
            guard prepareIPC(on: child, maxSeconds: 0.035, deadlineNanos: deadlineNanos, token: token, tokenBox: tokenBox) else { break }
            var subKidsRef: CFTypeRef?
            let subErr = AXUIElementCopyAttributeValue(child, kAXChildrenAttribute as CFString, &subKidsRef)
            if subErr == .cannotComplete { break }
            let hasSubmenu: Bool
            switch subErr {
            case .success:
                guard let subKids = subKidsRef as? [AXUIElement] else { continue }
                hasSubmenu = !subKids.isEmpty
            case .attributeUnsupported, .noValue:
                hasSubmenu = false
            default:
                continue
            }

            rawItems.append(DockContextMenuRawMenuItem(
                index: idx,
                title: title,
                isEnabled: isEnabled,
                isSeparator: false,
                hasSubmenu: hasSubmenu,
                cmdChar: cmdChar,
                modifiersMask: modMask
            ))
            elementsByIdx[idx] = child
        }

        return (rawItems, elementsByIdx)
    }
}

/// Coordinates non-blocking right-click context menu introspection and safe AX action dispatch across
/// all connected Dock panels so rapid multi-monitor clicks never race, leak state, or stall the main thread.
@MainActor
final class DockContextMenuController: NSObject {
    static let shared = DockContextMenuController()

    private let tokenBox = DockContextMenuTokenBox()
    private var pendingWatchdog: DispatchWorkItem?
    private weak var pendingBarPanel: DockBarPanel?
    private var pendingLocalCancelMonitor: Any?
    private var pendingGlobalCancelMonitor: Any?
    private var pendingAppActivationObserver: NSObjectProtocol?

    private override init() {
        super.init()
    }

    func isEligibleForAsyncIntrospection(kind: DockItemKind, runningApp: NSRunningApplication?) -> Bool {
        guard !DockSettings.effectiveIsSandboxed,
              LiveAppMenuIntrospector.isAccessibilityTrusted,
              let runningApp,
              !runningApp.isTerminated else {
            return false
        }
        switch kind {
        case .application, .finder:
            return true
        case .directoryOrFile, .trash, .separator, .spacer:
            return false
        }
    }

    private func removePendingCancelMonitors() {
        if let m = pendingLocalCancelMonitor {
            NSEvent.removeMonitor(m)
            pendingLocalCancelMonitor = nil
        }
        if let m = pendingGlobalCancelMonitor {
            NSEvent.removeMonitor(m)
            pendingGlobalCancelMonitor = nil
        }
        if let obs = pendingAppActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            pendingAppActivationObserver = nil
        }
    }

    private func installPendingCancelMonitors(forToken expectedToken: UInt64) {
        removePendingCancelMonitors()
        let localMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        pendingLocalCancelMonitor = NSEvent.addLocalMonitorForEvents(matching: localMask) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown && event.keyCode != 53 { // Escape only on local keyDown
                return event
            }
            if self.tokenBox.isCurrent(expectedToken) {
                self.cancelPending()
            }
            return event
        }
        // Global mouse monitor runs directly on the main thread per AppKit docs; cancel synchronously
        // without an extra DispatchQueue.main.async hop so an already-queued AX reply can never beat it.
        // Intentionally excludes global .keyDown to honor our strict zero-keystroke-monitoring privacy guarantee
        // (Escape while another app is active is additionally checked via CGEventSource.keyState(53) right before popUp).
        pendingGlobalCancelMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.tokenBox.isCurrent(expectedToken) {
                    self.cancelPending()
                }
            }
        }
        pendingAppActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.tokenBox.isCurrent(expectedToken) {
                    self.cancelPending()
                }
            }
        }
    }

    func cancelPending(for barPanel: DockBarPanel? = nil) {
        if let barPanel, let active = pendingBarPanel, active !== barPanel {
            return
        }
        tokenBox.advance()
        pendingWatchdog?.cancel()
        pendingWatchdog = nil
        removePendingCancelMonitors()
        if let active = pendingBarPanel {
            pendingBarPanel = nil
            active.setPendingContextMenuFetch(false)
        }
    }

    func fetchAndPresent(
        for tileView: DockTileView,
        barPanel: DockBarPanel,
        runningApp: NSRunningApplication,
        appName: String,
        includeFileActions: Bool,
        buildMenu: @escaping @MainActor @Sendable (DockContextMenuSnapshot?, NSRunningApplication?) -> NSMenu
    ) {
        // Cancel any previous in-flight right-click on ANY monitor.
        cancelPending()

        let token = tokenBox.advance()
        let identity = ContextMenuProcessIdentity(runningApp: runningApp)
        // Strict monotonic 130 ms click-time budget (immune to NTP / wall-clock jumps).
        let deadlineNanos = DispatchTime.now().uptimeNanoseconds &+ 130_000_000
        let sharedTokenBox = tokenBox

        pendingBarPanel = barPanel
        barPanel.setPendingContextMenuFetch(true)
        installPendingCancelMonitors(forToken: token)

        let presentIfCurrent: @MainActor @Sendable (DockContextMenuSnapshot?) -> Void = { [weak self, weak tileView, weak barPanel] snapshot in
            guard let self, self.tokenBox.isCurrent(token) else { return }
            // Consume token immediately to guarantee strictly at-most-once presentation.
            self.tokenBox.advance()
            self.pendingWatchdog?.cancel()
            self.pendingWatchdog = nil
            self.removePendingCancelMonitors()
            self.pendingBarPanel = nil

            // Abort cleanly if Escape (kVK_Escape == 53) is held or the tile/panel is no longer active.
            let escapeHeld = CGEventSource.keyState(.combinedSessionState, key: 53)
            guard !escapeHeld,
                  let tileView, let barPanel,
                  tileView.window === barPanel,
                  barPanel.isVisible else {
                barPanel?.setPendingContextMenuFetch(false)
                return
            }

            // Atomically hand off from pending-fetch lock to modal-menu lock so auto-hide never drops in between.
            barPanel.transitionPendingContextMenuToModal()
            defer { barPanel.finishModalContextMenu() }

            let liveSameProcess = identity.isStillSameLiveProcess()
            let effectiveSnapshot = liveSameProcess ? snapshot : nil
            let liveRunningApp = liveSameProcess ? identity.runningApp : nil
            let menu = buildMenu(effectiveSnapshot, liveRunningApp)
            menu.update()

            // Recompute anchor from the tile's live screen rect at presentation time (immune to wave drift)
            // and place cleanly outside Bottom / Left / Right Docks within visibleFrame (LTR & RTL aware).
            let tileScreen = barPanel.convertToScreen(tileView.convert(tileView.bounds, to: nil))
            let visibleFrame = (barPanel.assignedScreen ?? barPanel.screen ?? NSScreen.main)?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let isRTL = tileView.userInterfaceLayoutDirection == .rightToLeft
            let anchorScreen = DockContextMenuMath.computePopupTopLeftInScreen(
                tileScreenRect: tileScreen,
                barScreenRect: barPanel.visibleBarScreenRect(),
                menuSize: menu.size,
                edge: barPanel.currentEdge,
                visibleFrame: visibleFrame,
                isRTL: isRTL
            )
            let anchorInWin = barPanel.convertPoint(fromScreen: anchorScreen)
            let anchorInTile = tileView.convert(anchorInWin, from: nil)
            menu.popUp(positioning: nil, at: anchorInTile, in: tileView)
        }

        // Hard 150 ms main-thread watchdog: if the target app is hung, show the standard menu immediately.
        let watchdog = DispatchWorkItem {
            MainActor.assumeIsolated {
                presentIfCurrent(nil)
            }
        }
        pendingWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: watchdog)

        DockContextMenuIntrospector.snapshotQueue.async {
            let snap = DockContextMenuIntrospector.readSnapshotSynchronously(
                identity: identity,
                appName: appName,
                includeFileActions: includeFileActions,
                deadlineNanos: deadlineNanos,
                token: token,
                tokenBox: sharedTokenBox
            )
            guard sharedTokenBox.isCurrent(token) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    presentIfCurrent(snap)
                }
            }
        }
    }

    /// Populates Open/Minimized Windows, App Creation Actions, and Open Recent submenu at the top of `menu`.
    /// Returns `true` if at least one app-specific item was added.
    @discardableResult
    func populateAppSpecificSections(
        into menu: NSMenu,
        snapshot: DockContextMenuSnapshot,
        runningApp: NSRunningApplication,
        appName: String
    ) -> Bool {
        let identity = ContextMenuProcessIdentity(runningApp: runningApp)
        guard identity.pid == snapshot.pid,
              identity.isStillSameLiveProcess(),
              snapshot.hasAnyItems else {
            return false
        }

        var addedAny = false

        // 1. Open & Minimized Windows (matching Apple's native Dock: ✓ active, ◆ minimized)
        if !snapshot.windows.isEmpty {
            let minimizedDiamond = NSImage(systemSymbolName: "diamond.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 7.0, weight: .semibold))
            minimizedDiamond?.isTemplate = true

            for entry in snapshot.windows {
                let winItem = NSMenuItem(
                    title: entry.curated.displayTitle,
                    action: #selector(ctxFocusAXWindow(_:)),
                    keyEquivalent: ""
                )
                winItem.target = self
                winItem.isEnabled = true
                if entry.curated.isMinimized {
                    if let diamond = minimizedDiamond {
                        winItem.mixedStateImage = diamond
                        winItem.state = .mixed
                    } else {
                        winItem.title = "◆ \(entry.curated.displayTitle)"
                    }
                    winItem.toolTip = L10n.windowPreviewMinimizedBadge
                } else if entry.curated.isFocused {
                    winItem.state = .on
                }
                winItem.representedObject = DockContextMenuWindowActionPayload(
                    identity: identity,
                    axWindow: entry.axElement
                )
                menu.addItem(winItem)
                addedAny = true
            }
        }

        // 2. App-specific Creation Actions & Open Recent submenu
        let hasCreation = !snapshot.creationActions.isEmpty
        let hasRecents = !snapshot.recentItems.isEmpty && snapshot.openRecentTitle != nil

        if hasCreation || hasRecents {
            if addedAny {
                menu.addItem(.separator())
            }
            for action in snapshot.creationActions {
                let menuItem = NSMenuItem(
                    title: action.curated.displayTitle,
                    action: #selector(ctxPerformAXMenuAction(_:)),
                    keyEquivalent: action.curated.keyEquivalent
                )
                if action.curated.modifierMaskRawValue != 0 {
                    menuItem.keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: action.curated.modifierMaskRawValue)
                }
                menuItem.target = self
                menuItem.isEnabled = true
                menuItem.representedObject = DockContextMenuAXItemPayload(
                    identity: identity,
                    axMenuItem: action.axElement,
                    expectedCleanTitle: DockContextMenuMath.cleanDisplayTitle(action.curated.rawTitle)
                )
                menu.addItem(menuItem)
                addedAny = true
            }

            if let recentTitle = snapshot.openRecentTitle, !snapshot.recentItems.isEmpty {
                let recentSubmenu = NSMenu(title: recentTitle)
                recentSubmenu.autoenablesItems = false
                for recent in snapshot.recentItems {
                    if recent.curated.isSeparator {
                        recentSubmenu.addItem(.separator())
                        continue
                    }
                    guard let axElem = recent.axElement else { continue }
                    let rItem = NSMenuItem(
                        title: recent.curated.displayTitle,
                        action: #selector(ctxPerformAXMenuAction(_:)),
                        keyEquivalent: ""
                    )
                    rItem.target = self
                    rItem.isEnabled = true
                    rItem.representedObject = DockContextMenuAXItemPayload(
                        identity: identity,
                        axMenuItem: axElem,
                        expectedCleanTitle: DockContextMenuMath.cleanDisplayTitle(recent.curated.rawTitle)
                    )
                    recentSubmenu.addItem(rItem)
                }
                if !recentSubmenu.items.isEmpty {
                    let parentItem = NSMenuItem(title: recentTitle, action: nil, keyEquivalent: "")
                    parentItem.submenu = recentSubmenu
                    parentItem.isEnabled = true
                    menu.addItem(parentItem)
                    addedAny = true
                }
            }
        }

        return addedAny
    }

    @objc private func ctxFocusAXWindow(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? DockContextMenuWindowActionPayload else { return }
        let identity = payload.identity
        guard identity.isStillSameLiveProcess(),
              LiveAppMenuIntrospector.isAccessibilityTrusted else {
            return
        }
        let axHandle = ContextMenuSendableAX(element: payload.axWindow)

        DockContextMenuIntrospector.actionQueue.async {
            // Re-verify process identity and require strictly `.present` before touching the window.
            guard identity.isStillSameLiveProcess(),
                  DockContextMenuIntrospector.queryAXWindowPresence(axHandle.element, inPID: identity.pid) == .present else {
                return
            }

            let axWin = axHandle.element
            LiveAppMenuIntrospector.applyTimeout(axWin, seconds: 0.2)
            var minRef: CFTypeRef?
            let minReadErr = AXUIElementCopyAttributeValue(axWin, kAXMinimizedAttribute as CFString, &minRef)
            if minReadErr == .invalidUIElement { return }
            if minReadErr == .success, DockContextMenuIntrospector.decodeStrictCFBoolean(minRef) == true {
                guard identity.isStillSameLiveProcess() else { return }
                let unminErr = AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                if unminErr == .invalidUIElement { return }
            }

            guard identity.isStillSameLiveProcess() else { return }
            let raiseErr = AXUIElementPerformAction(axWin, kAXRaiseAction as CFString)
            let mainErr = AXUIElementSetAttributeValue(axWin, kAXMainAttribute as CFString, kCFBooleanTrue)
            let focusErr = AXUIElementSetAttributeValue(axWin, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            // Abort activation if the window disappeared mid-operation (all focus ops failed or invalidUIElement).
            if raiseErr == .invalidUIElement || mainErr == .invalidUIElement || focusErr == .invalidUIElement {
                return
            }
            guard raiseErr == .success || mainErr == .success || focusErr == .success else {
                return
            }

            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard identity.isStillSameLiveProcess() else { return }
                    if identity.runningApp.isHidden {
                        identity.runningApp.unhide()
                    }
                    let reinforce: @Sendable () -> Void = {
                        DockContextMenuIntrospector.actionQueue.asyncAfter(deadline: .now() + 0.04) {
                            guard identity.isStillSameLiveProcess(),
                                  DockContextMenuIntrospector.queryAXWindowPresence(axHandle.element, inPID: identity.pid) == .present else {
                                return
                            }
                            let targetWin = axHandle.element
                            LiveAppMenuIntrospector.applyTimeout(targetWin, seconds: 0.15)
                            guard identity.isStillSameLiveProcess() else { return }
                            _ = AXUIElementPerformAction(targetWin, kAXRaiseAction as CFString)
                            _ = AXUIElementSetAttributeValue(targetWin, kAXMainAttribute as CFString, kCFBooleanTrue)
                            _ = AXUIElementSetAttributeValue(targetWin, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                        }
                    }
                    if #available(macOS 14.0, *) {
                        NSApp.yieldActivation(to: identity.runningApp)
                        _ = identity.runningApp.activate()
                    } else {
                        _ = identity.runningApp.activate(options: [.activateIgnoringOtherApps])
                    }
                    reinforce()
                }
            }
        }
    }

    @objc private func ctxPerformAXMenuAction(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? DockContextMenuAXItemPayload else { return }
        let identity = payload.identity
        let expectedCleanTitle = payload.expectedCleanTitle
        guard identity.isStillSameLiveProcess(),
              LiveAppMenuIntrospector.isAccessibilityTrusted else {
            return
        }
        let axHandle = ContextMenuSendableAX(element: payload.axMenuItem)

        DockContextMenuIntrospector.actionQueue.async {
            guard identity.isStillSameLiveProcess() else { return }
            let elem = axHandle.element
            // Strict fail-closed validation: verify role, strict CFBoolean AXEnabled, unchanged title, and leaf status.
            guard DockContextMenuIntrospector.isAXMenuItemValidToPress(elem, expectedCleanTitle: expectedCleanTitle) else {
                return
            }
            // Re-verify process identity IMMEDIATELY before AXPress (zero race gap after validation reads).
            guard identity.isStillSameLiveProcess() else { return }
            LiveAppMenuIntrospector.applyTimeout(elem, seconds: 0.35)
            let err = AXUIElementPerformAction(elem, kAXPressAction as CFString)
            guard err == .success else { return }

            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard identity.isStillSameLiveProcess() else { return }
                    if identity.runningApp.isHidden {
                        identity.runningApp.unhide()
                    }
                    if #available(macOS 14.0, *) {
                        NSApp.yieldActivation(to: identity.runningApp)
                        _ = identity.runningApp.activate()
                    } else {
                        _ = identity.runningApp.activate(options: [.activateIgnoringOtherApps])
                    }
                }
            }
        }
    }
}

#endif
