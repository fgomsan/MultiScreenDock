import Foundation

enum L10n {
    static let buyMeACoffeeURL = URL(string: "https://buymeacoffee.com/fgomsan")!

    /// Used by unit tests to verify all translations without mutating UserDefaults or instantiating DockSettings.
    static var overrideLanguageForTesting: AppLanguage?

    static func detectLanguage(from preferredLanguages: [String]) -> AppLanguage {
        for pref in preferredLanguages {
            let code = pref.lowercased()
            if code.hasPrefix("es") { return .es }
            if code.hasPrefix("fr") { return .fr }
            if code.hasPrefix("de") { return .de }
            if code.hasPrefix("pt") { return .pt }
            if code.hasPrefix("it") { return .it }
            if code.hasPrefix("ja") { return .ja }
            if code == "zh" || code.hasPrefix("zh-hans") || code.hasPrefix("zh-cn") || code.hasPrefix("zh-sg") {
                return .zhHans
            }
            if code.hasPrefix("zh") {
                // Traditional Chinese (zh-Hant / zh-TW / zh-HK) falls back to next preferred language or English
                continue
            }
            if code.hasPrefix("en") { return .en }
        }
        return .en
    }

    static var systemDetectedLanguage: AppLanguage {
        detectLanguage(from: Locale.preferredLanguages)
    }

    static var current: AppLanguage {
        if let override = overrideLanguageForTesting {
            return override == .system ? systemDetectedLanguage : override
        }
        let selected = DockSettings.shared.appLanguage
        return selected == .system ? systemDetectedLanguage : selected
    }

    private static func tr(
        en: String,
        es: String,
        fr: String,
        de: String,
        pt: String,
        it: String,
        ja: String,
        zh: String
    ) -> String {
        switch current {
        case .en, .system: return en
        case .es: return es
        case .fr: return fr
        case .de: return de
        case .pt: return pt
        case .it: return it
        case .ja: return ja
        case .zhHans: return zh
        }
    }

    // MARK: - Status & Menu
    static var tooltipStatus: String {
        tr(
            en: "MultiScreenDock — Smart multi-monitor Dock",
            es: "MultiScreenDock — Dock inteligente en todas tus pantallas",
            fr: "MultiScreenDock — Dock intelligent sur tous vos écrans",
            de: "MultiScreenDock — Intelligentes Dock auf allen Monitoren",
            pt: "MultiScreenDock — Dock inteligente em todos os monitores",
            it: "MultiScreenDock — Dock intelligente su tutti i monitor",
            ja: "MultiScreenDock — すべての画面にスマートなDockを表示",
            zh: "MultiScreenDock — 所有显示器上的智能程序坞"
        )
    }

    private static func plural(_ count: Int, one: String, other: String) -> String {
        count == 1 ? one : other
    }

    static func headerAutoHide(enabledCount: Int, total: Int) -> String {
        tr(
            en: "MultiScreenDock — Auto-hide active on \(enabledCount) of \(total) \(plural(total, one: "display", other: "displays"))",
            es: "MultiScreenDock — Auto-ocultación activa en \(enabledCount) de \(total) \(plural(total, one: "pantalla", other: "pantallas"))",
            fr: "MultiScreenDock — Masquage auto actif : \(enabledCount) sur \(total) \(plural(total, one: "écran", other: "écrans"))",
            de: "MultiScreenDock — Autom. Ausblenden aktiv auf \(enabledCount) von \(total) \(plural(total, one: "Display", other: "Displays"))",
            pt: "MultiScreenDock — Ocultação automática ativa em \(enabledCount) de \(total) \(plural(total, one: "monitor", other: "monitores"))",
            it: "MultiScreenDock — Nascondi automaticamente attivo su \(enabledCount) di \(total) \(plural(total, one: "schermo", other: "schermi"))",
            ja: "MultiScreenDock — 自動非表示：\(total)台中\(enabledCount)台のディスプレイで有効",
            zh: "MultiScreenDock — 自动隐藏已在 \(enabledCount)/\(total) 台显示器上启用"
        )
    }

    static func headerAllPanels(visible: Int, total: Int) -> String {
        tr(
            en: "MultiScreenDock — Fixed on \(visible) of \(total) \(plural(total, one: "display", other: "displays"))",
            es: "MultiScreenDock — Fijo en \(visible) de \(total) \(plural(total, one: "pantalla", other: "pantallas"))",
            fr: "MultiScreenDock — Fixe : \(visible) sur \(total) \(plural(total, one: "écran", other: "écrans"))",
            de: "MultiScreenDock — Sichtbar fixiert auf \(visible) von \(total) \(plural(total, one: "Display", other: "Displays"))",
            pt: "MultiScreenDock — Fixo em \(visible) de \(total) \(plural(total, one: "monitor", other: "monitores"))",
            it: "MultiScreenDock — Fisso su \(visible) di \(total) \(plural(total, one: "schermo", other: "schermi"))",
            ja: "MultiScreenDock — 常時表示：\(total)台中\(visible)台のディスプレイ",
            zh: "MultiScreenDock — 已固定显示在 \(visible)/\(total) 台显示器上"
        )
    }

    static func headerHybrid(visible: Int, total: Int) -> String {
        tr(
            en: "MultiScreenDock — \(visible) \(plural(visible, one: "panel", other: "panels")) + native Dock (\(total) \(plural(total, one: "display", other: "displays")))",
            es: "MultiScreenDock — \(visible) \(plural(visible, one: "panel", other: "paneles")) + Dock nativo (\(total) \(plural(total, one: "pantalla", other: "pantallas")))",
            fr: "MultiScreenDock — \(visible) \(plural(visible, one: "panneau", other: "panneaux")) + Dock natif (\(total) \(plural(total, one: "écran", other: "écrans")))",
            de: "MultiScreenDock — \(visible) \(plural(visible, one: "Leiste", other: "Leisten")) + System-Dock (\(total) \(plural(total, one: "Display", other: "Displays")))",
            pt: "MultiScreenDock — \(visible) \(plural(visible, one: "painel", other: "painéis")) + Dock nativo (\(total) \(plural(total, one: "monitor", other: "monitores")))",
            it: "MultiScreenDock — \(visible) \(plural(visible, one: "barra", other: "barre")) + Dock di sistema (\(total) \(plural(total, one: "schermo", other: "schermi")))",
            ja: "MultiScreenDock — \(visible)パネル + 標準Dock（計\(total)台）",
            zh: "MultiScreenDock — \(visible) 个面板 + 原生程序坞（共 \(total) 台显示器）"
        )
    }

    static func headerSmartAutoHide(visible: Int, enabledCount: Int, total: Int) -> String {
        tr(
            en: "MultiScreenDock — Smart auto-hide (\(visible)/\(enabledCount) visible across \(total) \(plural(total, one: "display", other: "displays")))",
            es: "MultiScreenDock — Ocultación inteligente (\(visible)/\(enabledCount) visibles en \(total) \(plural(total, one: "pantalla", other: "pantallas")))",
            fr: "MultiScreenDock — Masquage intelligent (\(visible)/\(enabledCount) visibles sur \(total) \(plural(total, one: "écran", other: "écrans")))",
            de: "MultiScreenDock — Intelligentes Ausblenden (\(visible)/\(enabledCount) sichtbar auf \(total) \(plural(total, one: "Display", other: "Displays")))",
            pt: "MultiScreenDock — Ocultação inteligente (\(visible)/\(enabledCount) visíveis em \(total) \(plural(total, one: "monitor", other: "monitores")))",
            it: "MultiScreenDock — Nascondi intelligente (\(visible)/\(enabledCount) visibili su \(total) \(plural(total, one: "schermo", other: "schermi")))",
            ja: "MultiScreenDock — スマート自動非表示（全\(total)台中 \(visible)/\(enabledCount)台表示中）",
            zh: "MultiScreenDock — 智能避让隐藏（共 \(total) 台显示器，当前显示 \(visible)/\(enabledCount)）"
        )
    }

    static var modeAutoHide: String {
        tr(
            en: "Auto-hide & reveal on bottom hover",
            es: "Ocultar y mostrar al acercar el ratón abajo",
            fr: "Masquer et afficher au survol du bord inférieur",
            de: "Automatisch ausblenden & am unteren Rand einblenden",
            pt: "Ocultar e mostrar ao passar o cursor na borda inferior",
            it: "Nascondi e mostra al passaggio sul bordo inferiore",
            ja: "自動的に隠す（画面下端にカーソルを合わせて表示）",
            zh: "自动隐藏（鼠标移至底部边缘时显示）"
        )
    }

    static var modeSmartAutoHide: String {
        tr(
            en: "Smart auto-hide (only when a window overlaps the Dock)",
            es: "Ocultación inteligente (solo si una ventana tapa el Dock)",
            fr: "Masquage intelligent (uniquement si une fenêtre couvre le Dock)",
            de: "Intelligent ausblenden (nur wenn ein Fenster das Dock überlappt)",
            pt: "Ocultação inteligente (apenas quando uma janela cobre o Dock)",
            it: "Nascondi intelligente (solo se una finestra copre il Dock)",
            ja: "スマート自動非表示（ウィンドウがDockに重なる時のみ隠す）",
            zh: "智能自动隐藏（仅当窗口遮挡程序坞时隐藏）"
        )
    }

    static var modeAlwaysVisible: String {
        tr(
            en: "Keep Dock always fixed & visible",
            es: "Mantener el Dock siempre fijo y visible",
            fr: "Garder le Dock toujours fixe et visible",
            de: "Dock immer sichtbar fixieren",
            pt: "Manter o Dock sempre fixo e visível",
            it: "Mantieni il Dock sempre fisso e visibile",
            ja: "Dockを常に表示したままにする",
            zh: "始终保持程序坞固定可见"
        )
    }

    static var showHintPill: String {
        tr(
            en: "Show subtle bottom edge indicator when hidden",
            es: "Mostrar línea guía sutil abajo al estar oculto",
            fr: "Afficher un discret repère en bas lorsque masqué",
            de: "Dezente Hinweislinie am unteren Rand anzeigen",
            pt: "Mostrar indicador sutil na borda inferior quando oculto",
            it: "Mostra indicatore discreto in basso quando nascosto",
            ja: "非表示時に画面下端の控えめなガイドバーを表示",
            zh: "隐藏时在底部显示柔和提示条"
        )
    }

    static var responsivenessMenu: String {
        tr(
            en: "Hover Reveal Sensitivity",
            es: "Sensibilidad al acercar el ratón",
            fr: "Sensibilité d’apparition au survol",
            de: "Ansprechverhalten beim Einblenden",
            pt: "Sensibilidade ao aproximar o cursor",
            it: "Sensibilità di comparsa al passaggio",
            ja: "表示の反応速度（感度）",
            zh: "底部悬停唤出灵敏度"
        )
    }

    static var respFast: String {
        tr(
            en: "Instant (40 ms)",
            es: "Instantánea (40 ms)",
            fr: "Instantanée (40 ms)",
            de: "Sofort (40 ms)",
            pt: "Instantânea (40 ms)",
            it: "Istantanea (40 ms)",
            ja: "高速（40 ms）",
            zh: "即时（40 毫秒）"
        )
    }

    static var respBalanced: String {
        tr(
            en: "Balanced — Recommended (anti-crossing filter)",
            es: "Equilibrada — Recomendada (filtro al cruzar pantallas)",
            fr: "Équilibrée — Recommandée (filtre inter-écrans)",
            de: "Ausgewogen — Empfohlen (Filter bei Bildschirmwechsel)",
            pt: "Equilibrada — Recomendada (filtro entre telas)",
            it: "Bilanciata — Consigliata (filtro cambio schermo)",
            ja: "標準 — 推奨（上下画面の通過誤作動を防止）",
            zh: "均衡 — 推荐（带跨屏防误触过滤）"
        )
    }

    static var respRelaxed: String {
        tr(
            en: "Deliberate (slower trigger)",
            es: "Pausada (requiere detener más el cursor)",
            fr: "Posée (déclenchement plus lent)",
            de: "Verzögert (längeres Verweilen nötig)",
            pt: "Pausada (ativação mais lenta)",
            it: "Rilassata (attivazione più lenta)",
            ja: "ゆっくり（少し長めに静止して表示）",
            zh: "舒缓（需稍作停留才唤出）"
        )
    }

    static var skipPrimaryDisplay: String {
        tr(
            en: "Skip primary display (use native macOS Dock there)",
            es: "Omitir en el monitor principal (usar allí el Dock original)",
            fr: "Ignorer l’écran principal (y garder le Dock macOS natif)",
            de: "Hauptdisplay überspringen (dort macOS-Dock nutzen)",
            pt: "Ignorar monitor principal (usar lá o Dock nativo do macOS)",
            it: "Ignora schermo principale (usa lì il Dock nativo di macOS)",
            ja: "メインディスプレイを除外（標準のmacOS Dockを使用）",
            zh: "跳过主显示器（在主屏使用 macOS 原生程序坞）"
        )
    }

    static var primaryBadge: String {
        tr(
            en: "Primary",
            es: "Principal",
            fr: "Principal",
            de: "Hauptdisplay",
            pt: "Principal",
            it: "Principale",
            ja: "メイン",
            zh: "主显示器"
        )
    }

    static var hideNativeDock: String {
        tr(
            en: "Auto-hide Apple's native Dock",
            es: "Ocultar automáticamente el Dock nativo de Apple",
            fr: "Masquer automatiquement le Dock natif d’Apple",
            de: "Apples System-Dock automatisch ausblenden",
            pt: "Ocultar automaticamente o Dock nativo da Apple",
            it: "Nascondi automaticamente il Dock nativo di Apple",
            ja: "Apple標準のDockを自動的に隠す",
            zh: "自动隐藏 Apple 原生程序坞"
        )
    }

    static var avoidOverlap: String {
        tr(
            en: "Avoid overlapping where native Dock is visible",
            es: "No duplicar donde asome el Dock nativo",
            fr: "Éviter le chevauchement où le Dock natif est visible",
            de: "Überlappung mit sichtbarem System-Dock vermeiden",
            pt: "Evitar sobreposição onde o Dock nativo estiver visível",
            it: "Evita sovrapposizioni dove il Dock nativo è visibile",
            ja: "標準Dockが表示されている画面では重複表示しない",
            zh: "原生程序坞可见时避免重叠显示"
        )
    }

    static var keepOverFullScreen: String {
        tr(
            en: "Allow on full-screen apps",
            es: "Funcionar también sobre apps a pantalla completa",
            fr: "Autoriser sur les apps en plein écran",
            de: "Auch über Vollbild-Apps anzeigen",
            pt: "Permitir sobre apps em tela cheia",
            it: "Consenti sopra le app a tutto schermo",
            ja: "フルスクリーンアプリ上でも表示を許可",
            zh: "允许在全屏应用上方显示"
        )
    }

    static var hoverMagnification: String {
        tr(
            en: "Smooth hover magnification",
            es: "Ampliación suave al pasar el ratón",
            fr: "Agrandissement fluide au survol",
            de: "Sanfte Vergrößerung beim Überfahren",
            pt: "Ampliação suave ao passar o cursor",
            it: "Ingrandimento fluido al passaggio del mouse",
            ja: "ホバー時のスムーズな拡大表示",
            zh: "鼠标悬停平滑放大图标"
        )
    }

    static var animateOpeningApplications: String {
        tr(
            en: "Animate opening applications",
            es: "Animar apertura de aplicaciones",
            fr: "Animer l’ouverture des applications",
            de: "Öffnen von Programmen animieren",
            pt: "Animar abertura de aplicativos",
            it: "Anima l’apertura delle applicazioni",
            ja: "起動中のアプリケーションをアニメーション表示",
            zh: "动画显示打开的应用程序"
        )
    }

    static var showUnpinnedApps: String {
        tr(
            en: "Show running unpinned apps",
            es: "Mostrar también apps abiertas no ancladas",
            fr: "Afficher les apps ouvertes non épinglées",
            de: "Laufende nicht angeheftete Apps anzeigen",
            pt: "Mostrar apps abertos não fixados",
            it: "Mostra app aperte non mantenute nel Dock",
            ja: "起動中の未固定アプリも表示",
            zh: "显示正在运行但未固定的应用"
        )
    }

    static var iconSizeMenu: String {
        tr(
            en: "Icon Size",
            es: "Tamaño de iconos",
            fr: "Taille des icônes",
            de: "Symbolgröße",
            pt: "Tamanho dos ícones",
            it: "Dimensione icone",
            ja: "アイコンのサイズ",
            zh: "图标大小"
        )
    }

    static var appearanceMenu: String {
        tr(
            en: "Appearance",
            es: "Apariencia",
            fr: "Apparence",
            de: "Erscheinungsbild",
            pt: "Aparência",
            it: "Aspetto",
            ja: "外観モード",
            zh: "外观"
        )
    }

    static var appearanceSystemAuto: String {
        tr(
            en: "System (Follow macOS Light / Dark)",
            es: "Sistema (Seguir modo claro / oscuro de macOS)",
            fr: "Système (Suivre le mode clair / sombre de macOS)",
            de: "System (macOS Hell / Dunkel folgen)",
            pt: "Sistema (Seguir modo claro / escuro do macOS)",
            it: "Sistema (Segui modalità chiara / scura di macOS)",
            ja: "システム設定に従う（ライト / ダーク）",
            zh: "跟随系统（浅色 / 深色）"
        )
    }

    static var appearanceLight: String {
        tr(
            en: "Light Glass",
            es: "Cristal claro",
            fr: "Verre clair",
            de: "Helles Glas",
            pt: "Vidro claro",
            it: "Vetro chiaro",
            ja: "ライトガラス",
            zh: "浅色毛玻璃"
        )
    }

    static var appearanceDark: String {
        tr(
            en: "Dark Glass",
            es: "Cristal oscuro",
            fr: "Verre sombre",
            de: "Dunkles Glas",
            pt: "Vidro escuro",
            it: "Vetro scuro",
            ja: "ダークガラス",
            zh: "深色毛玻璃"
        )
    }

    static var positionMenu: String {
        tr(
            en: "Position on Screen",
            es: "Posición en pantalla",
            fr: "Position à l’écran",
            de: "Position auf dem Bildschirm",
            pt: "Posição na tela",
            it: "Posizione sullo schermo",
            ja: "画面上の位置",
            zh: "屏幕上的位置"
        )
    }

    static var positionSystemAuto: String {
        tr(
            en: "Same as macOS Dock (Auto)",
            es: "Igual que el Dock de macOS (Automático)",
            fr: "Comme le Dock macOS (Auto)",
            de: "Wie macOS-Dock (Automatisch)",
            pt: "Igual ao Dock do macOS (Automático)",
            it: "Come il Dock di macOS (Automatico)",
            ja: "macOS標準Dockと同じ（自動）",
            zh: "与 macOS 原生程序坞相同（自动）"
        )
    }

    static var positionBottom: String {
        tr(
            en: "Bottom",
            es: "Abajo",
            fr: "Bas",
            de: "Unten",
            pt: "Inferior",
            it: "In basso",
            ja: "下",
            zh: "底部"
        )
    }

    static var positionLeft: String {
        tr(
            en: "Left",
            es: "Izquierda",
            fr: "Gauche",
            de: "Links",
            pt: "Esquerda",
            it: "A sinistra",
            ja: "左",
            zh: "左侧"
        )
    }

    static var positionRight: String {
        tr(
            en: "Right",
            es: "Derecha",
            fr: "Droite",
            de: "Rechts",
            pt: "Direita",
            it: "A destra",
            ja: "右",
            zh: "右侧"
        )
    }

    static var positionFollowGlobal: String {
        tr(
            en: "Global",
            es: "Global",
            fr: "Global",
            de: "Global",
            pt: "Global",
            it: "Globale",
            ja: "グローバル",
            zh: "全局默认"
        )
    }

    static var showDockOnDisplay: String {
        tr(
            en: "Show Dock on This Display",
            es: "Mostrar Dock en esta pantalla",
            fr: "Afficher le Dock sur cet écran",
            de: "Dock auf diesem Display anzeigen",
            pt: "Mostrar Dock nesta tela",
            it: "Mostra il Dock su questo schermo",
            ja: "このディスプレイにDockを表示",
            zh: "在此显示器上显示程序坞"
        )
    }

    static func localizedEdgeName(_ edge: DockScreenEdge) -> String {
        switch edge {
        case .bottom: return positionBottom
        case .left: return positionLeft
        case .right: return positionRight
        }
    }

    static var sizeCompact: String {
        tr(
            en: "Compact (28 pt)",
            es: "Compacto (28 pt)",
            fr: "Compact (28 pt)",
            de: "Kompakt (28 pt)",
            pt: "Compacto (28 pt)",
            it: "Compatta (28 pt)",
            ja: "コンパクト (28 pt)",
            zh: "紧凑 (28 pt)"
        )
    }

    static var sizeDefault: String {
        tr(
            en: "Standard (36 pt)",
            es: "Estándar (36 pt)",
            fr: "Standard (36 pt)",
            de: "Standard (36 pt)",
            pt: "Padrão (36 pt)",
            it: "Standard (36 pt)",
            ja: "標準 (36 pt)",
            zh: "标准 (36 pt)"
        )
    }

    static var sizeMedium: String {
        tr(
            en: "Medium (44 pt)",
            es: "Mediano (44 pt)",
            fr: "Moyen (44 pt)",
            de: "Mittel (44 pt)",
            pt: "Médio (44 pt)",
            it: "Media (44 pt)",
            ja: "中 (44 pt)",
            zh: "中等 (44 pt)"
        )
    }

    static var sizeLarge: String {
        tr(
            en: "Large (52 pt)",
            es: "Grande (52 pt)",
            fr: "Grand (52 pt)",
            de: "Groß (52 pt)",
            pt: "Grande (52 pt)",
            it: "Grande (52 pt)",
            ja: "大 (52 pt)",
            zh: "大号 (52 pt)"
        )
    }

    static func sizeSystemDock(_ pts: Int) -> String {
        tr(
            en: "System Dock (\(pts) pt)",
            es: "Dock del sistema (\(pts) pt)",
            fr: "Dock système (\(pts) pt)",
            de: "System-Dock (\(pts) pt)",
            pt: "Dock do sistema (\(pts) pt)",
            it: "Dock di sistema (\(pts) pt)",
            ja: "標準Dock（\(pts) pt）",
            zh: "系统程序坞（\(pts) pt）"
        )
    }

    static func activeScreensMenu(_ count: Int) -> String {
        tr(
            en: "Active Displays (\(count))",
            es: "Pantallas activas (\(count))",
            fr: "Écrans actifs (\(count))",
            de: "Aktive Displays (\(count))",
            pt: "Monitores ativos (\(count))",
            it: "Schermi attivi (\(count))",
            ja: "対象ディスプレイ (\(count))",
            zh: "活动显示器 (\(count))"
        )
    }

    static var rowUpper: String {
        tr(
            en: "Upper",
            es: "Arriba",
            fr: "Haut",
            de: "Oben",
            pt: "Superior",
            it: "Superiore",
            ja: "上段",
            zh: "上排"
        )
    }

    static var rowLower: String {
        tr(
            en: "Lower",
            es: "Abajo",
            fr: "Bas",
            de: "Unten",
            pt: "Inferior",
            it: "Inferiore",
            ja: "下段",
            zh: "下排"
        )
    }

    static var languageMenu: String {
        tr(
            en: "Language",
            es: "Idioma",
            fr: "Langue",
            de: "Sprache",
            pt: "Idioma",
            it: "Lingua",
            ja: "言語 (Language)",
            zh: "语言 (Language)"
        )
    }

    static func languageSystemAuto(_ detectedName: String) -> String {
        tr(
            en: "Automatic (macOS — \(detectedName))",
            es: "Automático (macOS — \(detectedName))",
            fr: "Automatique (macOS — \(detectedName))",
            de: "Automatisch (macOS — \(detectedName))",
            pt: "Automático (macOS — \(detectedName))",
            it: "Automatico (macOS — \(detectedName))",
            ja: "自動（macOS — \(detectedName)）",
            zh: "自动跟随系统（macOS — \(detectedName)）"
        )
    }

    static var syncNow: String {
        tr(
            en: "Sync Dock Icons Now",
            es: "Sincronizar iconos del Dock ahora",
            fr: "Synchroniser les icônes du Dock maintenant",
            de: "Dock-Symbole jetzt synchronisieren",
            pt: "Sincronizar ícones do Dock agora",
            it: "Sincronizza icone del Dock ora",
            ja: "Dockアイコンを今すぐ同期",
            zh: "立即同步程序坞图标"
        )
    }

    static var authorizeNativeDockSync: String {
        tr(
            en: "Import Pinned Apps from macOS Dock…",
            es: "Importar iconos anclados del Dock de macOS…",
            fr: "Importer les apps épinglées du Dock macOS…",
            de: "Angeheftete Apps aus dem macOS-Dock importieren…",
            pt: "Importar apps fixados do Dock do macOS…",
            it: "Importa app mantenute dal Dock di macOS…",
            ja: "macOS標準Dockの固定アプリを読み込む…",
            zh: "从 macOS 原生程序坞导入固定应用…"
        )
    }

    static var authorizeDockSyncPanelMessage: String {
        tr(
            en: "Select com.apple.dock.plist (or your Library/Preferences folder) so MultiScreenDock can mirror your pinned macOS Dock apps.",
            es: "Selecciona com.apple.dock.plist (o tu carpeta Library/Preferences) para que MultiScreenDock sincronice tus iconos anclados del Dock de macOS.",
            fr: "Sélectionnez com.apple.dock.plist (ou le dossier Library/Preferences) pour synchroniser vos applications épinglées au Dock macOS.",
            de: "Wähle com.apple.dock.plist (oder den Ordner Library/Preferences), damit MultiScreenDock deine angehefteten macOS-Dock-Apps spiegeln kann.",
            pt: "Selecione com.apple.dock.plist (ou a pasta Library/Preferences) para que o MultiScreenDock sincronize seus apps fixados no Dock do macOS.",
            it: "Seleziona com.apple.dock.plist (o la cartella Library/Preferences) affinché MultiScreenDock sincronizzi le app mantenute nel Dock di macOS.",
            ja: "macOS標準Dockの固定アプリを同期するため、com.apple.dock.plist（または Library/Preferences フォルダ）を選択してください。",
            zh: "请选择 com.apple.dock.plist（或 Library/Preferences 文件夹），以便 MultiScreenDock 同步您在 macOS 程序坞中固定的应用。"
        )
    }

    static var authorizeDockSyncPanelPrompt: String {
        tr(
            en: "Sync Dock",
            es: "Sincronizar Dock",
            fr: "Synchroniser le Dock",
            de: "Dock synchronisieren",
            pt: "Sincronizar Dock",
            it: "Sincronizza Dock",
            ja: "Dockを同期",
            zh: "同步程序坞"
        )
    }

    static var launchAtLogin: String {
        tr(
            en: "Launch at Login",
            es: "Abrir automáticamente al iniciar sesión",
            fr: "Ouvrir à la connexion",
            de: "Bei der Anmeldung öffnen",
            pt: "Abrir ao iniciar sessão",
            it: "Apri al login",
            ja: "ログイン時に開く",
            zh: "登录时自动打开"
        )
    }

    static var buyMeACoffee: String {
        tr(
            en: "Buy Me a Coffee…",
            es: "Invítame a un café…",
            fr: "M’offrir un café…",
            de: "Spendier mir einen Kaffee…",
            pt: "Pague-me um café…",
            it: "Offrimi un caffè…",
            ja: "開発者にコーヒーを贈る…",
            zh: "请开发者喝杯咖啡…"
        )
    }

    static var dockSettingsSubmenu: String {
        tr(
            en: "MultiScreenDock Settings",
            es: "Ajustes de MultiScreenDock",
            fr: "Réglages MultiScreenDock",
            de: "MultiScreenDock-Einstellungen",
            pt: "Ajustes do MultiScreenDock",
            it: "Impostazioni MultiScreenDock",
            ja: "MultiScreenDock の設定",
            zh: "MultiScreenDock 设置"
        )
    }

    static var quitApp: String {
        tr(
            en: "Quit MultiScreenDock",
            es: "Salir de MultiScreenDock",
            fr: "Quitter MultiScreenDock",
            de: "MultiScreenDock beenden",
            pt: "Encerrar MultiScreenDock",
            it: "Esci da MultiScreenDock",
            ja: "MultiScreenDock を終了",
            zh: "退出 MultiScreenDock"
        )
    }

    // MARK: - Items & Context Menu
    static var finderLabel: String {
        tr(
            en: "Finder",
            es: "Finder",
            fr: "Finder",
            de: "Finder",
            pt: "Finder",
            it: "Finder",
            ja: "Finder",
            zh: "访达"
        )
    }

    static var runningAccessibilityState: String {
        tr(
            en: "Running",
            es: "En ejecución",
            fr: "Ouverte",
            de: "Aktiv",
            pt: "Em execução",
            it: "In esecuzione",
            ja: "起動中",
            zh: "正在运行"
        )
    }

    static var trashLabel: String {
        tr(
            en: "Trash",
            es: "Papelera",
            fr: "Corbeille",
            de: "Papierkorb",
            pt: "Lixo",
            it: "Cestino",
            ja: "ゴミ箱",
            zh: "废纸篓"
        )
    }

    static var newFinderWindow: String {
        tr(
            en: "New Finder Window",
            es: "Nueva ventana del Finder",
            fr: "Nouvelle fenêtre du Finder",
            de: "Neues Finder-Fenster",
            pt: "Nova Janela do Finder",
            it: "Nuova finestra del Finder",
            ja: "新規Finderウインドウ",
            zh: "新建访达窗口"
        )
    }

    static func showApp(_ name: String) -> String {
        tr(
            en: "Show \(name)",
            es: "Mostrar \(name)",
            fr: "Afficher \(name)",
            de: "\(name) einblenden",
            pt: "Mostrar \(name)",
            it: "Mostra \(name)",
            ja: "\(name)を表示",
            zh: "显示 \(name)"
        )
    }

    static func openApp(_ name: String) -> String {
        tr(
            en: "Open \(name)",
            es: "Abrir \(name)",
            fr: "Ouvrir \(name)",
            de: "\(name) öffnen",
            pt: "Abrir \(name)",
            it: "Apri \(name)",
            ja: "\(name)を開く",
            zh: "打开 \(name)"
        )
    }

    static var showInFinder: String {
        tr(
            en: "Show in Finder",
            es: "Mostrar en el Finder",
            fr: "Afficher dans le Finder",
            de: "Im Finder zeigen",
            pt: "Mostrar no Finder",
            it: "Mostra nel Finder",
            ja: "Finderに表示",
            zh: "在访达中显示"
        )
    }

    static var showContainerInFinder: String {
        tr(
            en: "Show Enclosing Folder",
            es: "Mostrar contenedor en el Finder",
            fr: "Afficher le dossier parent",
            de: "Übergeordneten Ordner zeigen",
            pt: "Mostrar na Pasta",
            it: "Mostra cartella superiore",
            ja: "内包しているフォルダを表示",
            zh: "显示所在文件夹"
        )
    }

    static var openInFinder: String {
        tr(
            en: "Open in Finder",
            es: "Abrir en el Finder",
            fr: "Ouvrir dans le Finder",
            de: "Im Finder öffnen",
            pt: "Abrir no Finder",
            it: "Apri nel Finder",
            ja: "Finderで開く",
            zh: "在访达中打开"
        )
    }

    static var openGeneric: String {
        tr(
            en: "Open",
            es: "Abrir",
            fr: "Ouvrir",
            de: "Öffnen",
            pt: "Abrir",
            it: "Apri",
            ja: "開く",
            zh: "打开"
        )
    }

    static var showSingle: String {
        tr(
            en: "Show",
            es: "Mostrar",
            fr: "Afficher",
            de: "Einblenden",
            pt: "Mostrar",
            it: "Mostra",
            ja: "表示",
            zh: "显示"
        )
    }

    static var hideSingle: String {
        tr(
            en: "Hide",
            es: "Ocultar",
            fr: "Masquer",
            de: "Ausblenden",
            pt: "Ocultar",
            it: "Nascondi",
            ja: "隠す",
            zh: "隐藏"
        )
    }

    static func quitTargetApp(_ name: String) -> String {
        tr(
            en: "Quit \(name)",
            es: "Salir de \(name)",
            fr: "Quitter \(name)",
            de: "\(name) beenden",
            pt: "Encerrar \(name)",
            it: "Esci da \(name)",
            ja: "\(name)を終了",
            zh: "退出 \(name)"
        )
    }

    static var openTrash: String {
        tr(
            en: "Open Trash",
            es: "Abrir Papelera",
            fr: "Ouvrir la corbeille",
            de: "Papierkorb öffnen",
            pt: "Abrir Lixo",
            it: "Apri Cestino",
            ja: "ゴミ箱を開く",
            zh: "打开废纸篓"
        )
    }

    static var emptyTrash: String {
        tr(
            en: "Empty Trash…",
            es: "Vaciar Papelera…",
            fr: "Vider la corbeille…",
            de: "Papierkorb entleeren…",
            pt: "Esvaziar Lixo…",
            it: "Vuota il Cestino…",
            ja: "ゴミ箱を空にする…",
            zh: "清倒废纸篓…"
        )
    }

    static var emptyTrashConfirmTitle: String {
        tr(
            en: "Are you sure you want to permanently erase the items in the Trash?",
            es: "¿Seguro que quieres borrar definitivamente los ítems de la Papelera?",
            fr: "Voulez-vous vraiment effacer définitivement les éléments de la corbeille ?",
            de: "Möchtest du die Objekte im Papierkorb wirklich endgültig löschen?",
            pt: "Tem certeza de que deseja apagar permanentemente os itens no Lixo?",
            it: "Vuoi davvero eliminare definitivamente gli elementi nel Cestino?",
            ja: "ゴミ箱内の項目を完全に消去してもよろしいですか？",
            zh: "确定要永久抹掉废纸篓中的项目吗？"
        )
    }

    static var emptyTrashConfirmMessage: String {
        tr(
            en: "You can't undo this action.",
            es: "Esta acción no se puede deshacer.",
            fr: "Cette action est irréversible.",
            de: "Diese Aktion kann nicht widerrufen werden.",
            pt: "Você não pode desfazer esta ação.",
            it: "Non puoi annullare questa azione.",
            ja: "この操作は取り消せません。",
            zh: "此操作不能撤销。"
        )
    }

    static var emptyTrashConfirmBtn: String {
        tr(
            en: "Empty Trash",
            es: "Vaciar Papelera",
            fr: "Vider la corbeille",
            de: "Papierkorb entleeren",
            pt: "Esvaziar Lixo",
            it: "Vuota il Cestino",
            ja: "ゴミ箱を空にする",
            zh: "清倒废纸篓"
        )
    }

    // MARK: - Alerts & Error Feedback
    static var dragMoveErrorTitle: String {
        tr(
            en: "Could Not Move All Items",
            es: "No se pudieron mover todos los archivos",
            fr: "Impossible de déplacer tous les éléments",
            de: "Nicht alle Objekte konnten bewegt werden",
            pt: "Não foi possível mover todos os itens",
            it: "Impossibile spostare tutti gli elementi",
            ja: "一部の項目を移動できませんでした",
            zh: "无法移动部分项目"
        )
    }

    static var dragCopyErrorTitle: String {
        tr(
            en: "Could Not Copy All Items",
            es: "No se pudieron copiar todos los archivos",
            fr: "Impossible de copier tous les éléments",
            de: "Nicht alle Objekte konnten kopiert werden",
            pt: "Não foi possível copiar todos os itens",
            it: "Impossibile copiare tutti gli elementi",
            ja: "一部の項目をコピーできませんでした",
            zh: "无法拷贝部分项目"
        )
    }

    static var dragTrashErrorTitle: String {
        tr(
            en: "Could Not Move Items to Trash",
            es: "No se pudieron enviar los archivos a la Papelera",
            fr: "Impossible de placer les éléments dans la corbeille",
            de: "Objekte konnten nicht in den Papierkorb gelegt werden",
            pt: "Não foi possível mover os itens para o Lixo",
            it: "Impossibile spostare gli elementi nel Cestino",
            ja: "項目をゴミ箱に入れられませんでした",
            zh: "无法将项目移到废纸篓"
        )
    }

    static var dragOpenErrorTitle: String {
        tr(
            en: "Could Not Open Items",
            es: "No se pudieron abrir los archivos",
            fr: "Impossible d’ouvrir les éléments",
            de: "Objekte konnten nicht geöffnet werden",
            pt: "Não foi possível abrir os itens",
            it: "Impossibile aprire gli elementi",
            ja: "項目を開けませんでした",
            zh: "无法打开项目"
        )
    }

    static var dockAutohidePermTitle: String {
        tr(
            en: "Automation Permission Denied",
            es: "Permiso de Automatización denegado",
            fr: "Autorisation d’automatisation refusée",
            de: "Automatisierungsberechtigung verweigert",
            pt: "Permissão de Automação negada",
            it: "Autorizzazione Automazione negata",
            ja: "オートメーションの許可がありません",
            zh: "自动化权限被拒绝"
        )
    }

    static var dockAutohideScriptErrorTitle: String {
        tr(
            en: "Could Not Toggle Apple's Dock",
            es: "No se pudo cambiar el Dock de Apple",
            fr: "Impossible de modifier le Dock d’Apple",
            de: "Apples System-Dock konnte nicht umgeschaltet werden",
            pt: "Não foi possível alternar o Dock da Apple",
            it: "Impossibile modificare il Dock di Apple",
            ja: "Apple標準のDockを切り替えられませんでした",
            zh: "无法切换 Apple 原生程序坞"
        )
    }

    static var dockAutohidePermMessage: String {
        tr(
            en: "MultiScreenDock could not ask System Events to toggle Apple's Dock smoothly. You can grant Automation permission in System Settings, or apply the preference now by restarting Apple's Dock.",
            es: "MultiScreenDock no pudo cambiar el Dock de Apple suavemente mediante System Events. Puedes conceder permiso en Ajustes del Sistema o aplicarlo ahora reiniciando el proceso del Dock.",
            fr: "MultiScreenDock n’a pas pu modifier le Dock via System Events. Vous pouvez accorder l’accès dans Réglages Système ou redémarrer le Dock maintenant.",
            de: "MultiScreenDock konnte das Apple-Dock nicht über System Events umschalten. Sie können die Berechtigung in den Systemeinstellungen erteilen oder das Dock jetzt neu starten.",
            pt: "O MultiScreenDock não pôde alternar o Dock da Apple via System Events. Você pode conceder permissão nos Ajustes do Sistema ou reiniciar o Dock agora.",
            it: "MultiScreenDock non ha potuto modificare il Dock tramite System Events. Puoi concedere il permesso in Impostazioni di Sistema o riavviare il Dock ora.",
            ja: "System Events経由でApple標準Dockを切り替えられませんでした。システム設定で許可するか、Dockを再起動して今すぐ適用できます。",
            zh: "无法通过 System Events 平滑切换原生程序坞。您可以在系统设置中授予自动化权限，或立即重启原生程序坞以应用更改。"
        )
    }

    static var dockAutohideRestartBtn: String {
        tr(
            en: "Restart Dock Now",
            es: "Reiniciar el Dock ahora",
            fr: "Redémarrer le Dock",
            de: "Dock jetzt neu starten",
            pt: "Reiniciar Dock agora",
            it: "Riavvia il Dock ora",
            ja: "Dockを今すぐ再起動",
            zh: "立即重启程序坞"
        )
    }

    static var openAutomationSettingsBtn: String {
        tr(
            en: "Open System Settings",
            es: "Abrir Ajustes del Sistema",
            fr: "Ouvrir Réglages Système",
            de: "Systemeinstellungen öffnen",
            pt: "Abrir Ajustes do Sistema",
            it: "Apri Impostazioni di Sistema",
            ja: "システム設定を開く",
            zh: "打开系统设置"
        )
    }

    static var cancelBtn: String {
        tr(
            en: "Cancel",
            es: "Cancelar",
            fr: "Annuler",
            de: "Abbrechen",
            pt: "Cancelar",
            it: "Annulla",
            ja: "キャンセル",
            zh: "取消"
        )
    }

    static var okBtn: String {
        tr(
            en: "OK",
            es: "Aceptar",
            fr: "OK",
            de: "OK",
            pt: "OK",
            it: "OK",
            ja: "OK",
            zh: "好"
        )
    }

    static var loginItemErrorTitle: String {
        tr(
            en: "Could Not Update Login Item",
            es: "No se pudo actualizar el inicio automático",
            fr: "Impossible de modifier l’ouverture à la connexion",
            de: "Anmeldeobjekt konnte nicht geändert werden",
            pt: "Não foi possível alterar o item de início",
            it: "Impossibile aggiornare l’elemento di login",
            ja: "ログイン項目を更新できませんでした",
            zh: "无法更新登录项"
        )
    }

    static var loginItemRequiresApprovalBadge: String {
        tr(
            en: " (Approve in System Settings)",
            es: " (Aprobar en Ajustes del Sistema)",
            fr: " (À autoriser dans Réglages Système)",
            de: " (In Systemeinstellungen erlauben)",
            pt: " (Aprovar nos Ajustes do Sistema)",
            it: " (Approva in Impostazioni di Sistema)",
            ja: "（システム設定で許可が必要）",
            zh: "（需在系统设置中批准）"
        )
    }

    static var loginItemRecoveryPendingBadge: String {
        tr(
            en: " (Pending — click to turn off)",
            es: " (Pendiente — clic para desactivar)",
            fr: " (En attente — cliquer pour désactiver)",
            de: " (Ausstehend — zum Deaktivieren klicken)",
            pt: " (Pendente — clique para desativar)",
            it: " (In sospeso — clicca per disattivare)",
            ja: "（保留中・クリックでオフ）",
            zh: "（待恢复 · 点击关闭）"
        )
    }

    static var loginItemRecoveryRequiresApprovalTitle: String {
        tr(
            en: "Launch at Login Is Turned Off in System Settings",
            es: "El inicio automático está desactivado en Ajustes del Sistema",
            fr: "L’ouverture à la connexion est désactivée dans Réglages Système",
            de: "„Bei der Anmeldung öffnen“ ist in den Systemeinstellungen deaktiviert",
            pt: "Iniciar com o Mac está desativado nos Ajustes do Sistema",
            it: "L’apertura al login è disattivata in Impostazioni di Sistema",
            ja: "システム設定で「ログイン時に開く」がオフになっています",
            zh: "“登录时自动打开”已在系统设置中关闭"
        )
    }

    static var loginItemRecoveryRequiresApprovalMessage: String {
        tr(
            en: "MultiScreenDock is set to launch at login, but macOS currently has it turned off or waiting for approval in System Settings → General → Login Items.\n\nIf you want MultiScreenDock to start automatically when you log in, enable it in Login Items settings. If you turned it off intentionally, choose Keep Off.",
            es: "MultiScreenDock está configurado para abrirse al iniciar sesión, pero macOS lo tiene actualmente desactivado o pendiente de aprobación en Ajustes del Sistema → General → Ítems de inicio.\n\nSi quieres que se abra automáticamente al iniciar sesión, actívalo en Ajustes de Inicio. Si lo desactivaste a propósito, elige Mantener desactivado.",
            fr: "MultiScreenDock est configuré pour s’ouvrir à la connexion, mais macOS l’a actuellement désactivé ou mis en attente d’autorisation dans Réglages Système → Général → Ouverture.\n\nSi vous souhaitez qu’il démarre automatiquement à la connexion, activez-le dans les réglages d’ouverture. Si vous l’avez désactivé volontairement, choisissez Laisser désactivé.",
            de: "MultiScreenDock ist so eingestellt, dass es bei der Anmeldung geöffnet wird, aber in macOS ist es derzeit unter Systemeinstellungen → Allgemein → Anmeldeobjekte deaktiviert oder wartet auf Freigabe.\n\nAktiviere MultiScreenDock dort für den automatischen Start, oder wähle „Aus lassen“, wenn du es absichtlich deaktiviert hast.",
            pt: "O MultiScreenDock está configurado para abrir ao iniciar sessão, mas no macOS ele está desativado ou aguardando aprovação em Ajustes do Sistema → Geral → Itens de Início de Sessão.\n\nSe quiser que ele abra automaticamente ao iniciar sessão, ative-o em Itens de Início de Sessão. Se você desativou de propósito, escolha Manter desativado.",
            it: "MultiScreenDock è configurato per aprirsi al login, ma su macOS risulta attualmente disattivato o in attesa di approvazione in Impostazioni di Sistema → Generali → Elementi login.\n\nSe vuoi che si avvii automaticamente al login, abilitalo in Elementi login. Se lo hai disattivato volontariamente, scegli Mantieni disattivato.",
            ja: "MultiScreenDock はログイン時に開く設定になっていますが、macOS の「システム設定 → 一般 → ログイン項目」で現在オフになっているか承認待ちの状態です。\n\n自動起動させたい場合はログイン項目の設定で有効にしてください。意図的にオフにした場合は「オフのままにする」を選んでください。",
            zh: "MultiScreenDock 已设为登录时自动打开，但在 macOS 的“系统设置 → 通用 → 登录项”中目前处于关闭或等待批准状态。\n\n如需开机登录后自动启动，请在登录项设置中重新启用；如果您是有意关闭的，请选择“保持关闭”。"
        )
    }

    static var loginItemRecoveryFailedTitle: String {
        tr(
            en: "Could Not Restore Launch at Login",
            es: "No se pudo restaurar el inicio automático",
            fr: "Impossible de restaurer l’ouverture à la connexion",
            de: "„Bei der Anmeldung öffnen“ konnte nicht wiederhergestellt werden",
            pt: "Não foi possível restaurar o início automático",
            it: "Impossibile ripristinare l’apertura al login",
            ja: "「ログイン時に開く」を復元できませんでした",
            zh: "无法恢复“登录时自动打开”"
        )
    }

    static var loginItemRecoveryFailedMessage: String {
        tr(
            en: "MultiScreenDock is set to launch at login, but macOS could not automatically re-register it.\n\nMake sure MultiScreenDock is in your Applications folder, then choose Try Again (or uncheck and re-check Launch at Login in Preferences). Choose Keep Off if you no longer want automatic startup.",
            es: "MultiScreenDock está configurado para abrirse al iniciar sesión, pero macOS no pudo volver a registrarlo automáticamente.\n\nComprueba que MultiScreenDock esté en la carpeta Aplicaciones y pulsa Reintentar (o desmarca y vuelve a marcar la opción en Preferencias). Elige Mantener desactivado si ya no quieres que se abra al iniciar sesión.",
            fr: "MultiScreenDock est configuré pour s’ouvrir à la connexion, mais macOS n’a pas pu le réenregistrer automatiquement.\n\nVérifiez que MultiScreenDock se trouve dans le dossier Applications, puis cliquez sur Réessayer (ou décochez puis recochez l’option dans Préférences). Choisissez Laisser désactivé si vous ne souhaitez plus le démarrage automatique.",
            de: "MultiScreenDock ist für den automatischen Start bei der Anmeldung eingestellt, konnte von macOS jedoch nicht automatisch erneut registriert werden.\n\nStelle sicher, dass MultiScreenDock im Ordner „Programme“ liegt, und klicke auf „Erneut versuchen“ (oder deaktiviere und aktiviere die Option erneut in den Einstellungen). Wähle „Aus lassen“, wenn kein automatischer Start mehr gewünscht ist.",
            pt: "O MultiScreenDock está configurado para abrir ao iniciar sessão, mas o macOS não conseguiu registrá-lo novamente de forma automática.\n\nVerifique se o MultiScreenDock está na pasta Aplicativos e clique em Tentar Novamente (ou desmarque e marque novamente a opção em Preferências). Escolha Manter desativado se não quiser mais o início automático.",
            it: "MultiScreenDock è configurato per aprirsi al login, ma macOS non è riuscito a registrarlo di nuovo automaticamente.\n\nVerifica che MultiScreenDock sia nella cartella Applicazioni e fai clic su Riprova (oppure deseleziona e riseleziona l’opzione in Preferenze). Scegli Mantieni disattivato se non desideri più l’avvio automatico.",
            ja: "MultiScreenDock はログイン時に開く設定になっていますが、macOS で自動的に再登録できませんでした。\n\nMultiScreenDock が「アプリケーション」フォルダにあることを確認し、「再試行」をクリックしてください（または環境設定で一度オフにしてからオンに戻してください）。自動起動が不要な場合は「オフのままにする」を選んでください。",
            zh: "MultiScreenDock 已设为登录时自动打开，但 macOS 无法自动重新注册该登录项。\n\n请确认 MultiScreenDock 位于“应用程序”文件夹中，然后点按“重试”（或在偏好设置中先取消勾选再重新勾选）。如果不再需要自动启动，请选择“保持关闭”。"
        )
    }

    static var loginItemRetryBtn: String {
        tr(
            en: "Try Again",
            es: "Reintentar",
            fr: "Réessayer",
            de: "Erneut versuchen",
            pt: "Tentar Novamente",
            it: "Riprova",
            ja: "再試行",
            zh: "重试"
        )
    }

    static var loginItemRegisterUnconfirmedMessage: String {
        tr(
            en: "macOS did not confirm Launch at Login registration. Make sure MultiScreenDock is installed in the Applications folder and try again.",
            es: "macOS no confirmó el registro del inicio automático. Comprueba que MultiScreenDock esté instalado en la carpeta Aplicaciones e inténtalo de nuevo.",
            fr: "macOS n’a pas confirmé l’enregistrement de l’ouverture à la connexion. Vérifiez que MultiScreenDock est installé dans le dossier Applications et réessayez.",
            de: "macOS hat die Registrierung des Anmeldeobjekts nicht bestätigt. Stelle sicher, dass MultiScreenDock im Ordner „Programme“ installiert ist, und versuche es erneut.",
            pt: "O macOS não confirmou o registro de início automático. Verifique se o MultiScreenDock está instalado na pasta Aplicativos e tente novamente.",
            it: "macOS non ha confermato la registrazione dell’apertura al login. Verifica che MultiScreenDock sia nella cartella Applicazioni e riprova.",
            ja: "macOS でログイン項目の登録が確認されませんでした。MultiScreenDock が「アプリケーション」フォルダにインストールされていることを確認して、もう一度お試しください。",
            zh: "macOS 未确认登录项注册。请确认 MultiScreenDock 已安装在“应用程序”文件夹中，然后重试。"
        )
    }

    static var loginItemDisableIncompleteMessage: String {
        tr(
            en: "Your preference to keep Launch at Login off was saved, but macOS could not automatically remove the existing Login Item. Open Login Items settings to remove it manually.",
            es: "Se guardó tu preferencia de mantener el inicio automático desactivado, pero macOS no pudo eliminar automáticamente el elemento de inicio existente. Abre los Ajustes de Inicio para quitarlo manualmente.",
            fr: "Votre préférence de désactivation a été enregistrée, mais macOS n’a pas pu supprimer automatiquement l’élément d’ouverture existant. Ouvrez les réglages d’ouverture pour le retirer manuellement.",
            de: "Deine Einstellung, den automatischen Start auszuschalten, wurde gespeichert, aber macOS konnte das vorhandene Anmeldeobjekt nicht automatisch entfernen. Öffne die Anmeldeobjekte, um es manuell zu entfernen.",
            pt: "Sua preferência de manter o início automático desativado foi salva, mas o macOS não conseguiu remover automaticamente o item existente. Abra Itens de Início de Sessão para removê-lo manualmente.",
            it: "La tua preferenza di mantenere disattivata l’apertura al login è stata salvata, ma macOS non è riuscito a rimuovere automaticamente l’elemento esistente. Apri Elementi login per rimuoverlo manualmente.",
            ja: "ログイン時に開かない設定は保存されましたが、既存のログイン項目を macOS が自動的に削除できませんでした。ログイン項目の設定を開いて手動で削除してください。",
            zh: "已保存关闭“登录时自动打开”的偏好设置，但 macOS 无法自动移除现有的登录项。请打开登录项设置手动将其移除。"
        )
    }

    static var loginItemLegacyCleanupTitle: String {
        tr(
            en: "Legacy Login Item Still Present",
            es: "Ítem de inicio antiguo pendiente",
            fr: "Ancien élément d’ouverture encore présent",
            de: "Altes Anmeldeobjekt noch vorhanden",
            pt: "Item de início antigo ainda presente",
            it: "Vecchio elemento di login ancora presente",
            ja: "古いログイン項目が残っています",
            zh: "旧登录项仍然存在"
        )
    }

    static var loginItemLegacyCleanupPendingMessage: String {
        tr(
            en: "MultiScreenDock enabled Launch at Login, but could not remove the older LaunchAgent file automatically. It will retry cleanup automatically, or you can remove ~/Library/LaunchAgents/io.github.fgomsan.multiscreendock.plist manually.",
            es: "MultiScreenDock activó el inicio automático, pero no pudo eliminar automáticamente el archivo LaunchAgent anterior. Reintentará limpiarlo automáticamente, o puedes borrar ~/Library/LaunchAgents/io.github.fgomsan.multiscreendock.plist manualmente.",
            fr: "MultiScreenDock a activé l’ouverture à la connexion, mais n’a pas pu supprimer automatiquement l’ancien fichier LaunchAgent. Le nettoyage sera retenté automatiquement, ou vous pouvez supprimer ~/Library/LaunchAgents/io.github.fgomsan.multiscreendock.plist manuellement.",
            de: "MultiScreenDock hat „Bei der Anmeldung öffnen“ aktiviert, konnte die ältere LaunchAgent-Datei jedoch nicht automatisch entfernen. Die Bereinigung wird automatisch erneut versucht, oder du kannst ~/Library/LaunchAgents/io.github.fgomsan.multiscreendock.plist manuell löschen.",
            pt: "O MultiScreenDock ativou o início automático, mas não conseguiu remover automaticamente o arquivo LaunchAgent antigo. A limpeza será tentada novamente de forma automática, ou você pode remover ~/Library/LaunchAgents/io.github.fgomsan.multiscreendock.plist manualmente.",
            it: "MultiScreenDock ha attivato l’apertura al login, ma non è riuscito a rimuovere automaticamente il vecchio file LaunchAgent. Riproverà la pulizia automaticamente, oppure puoi eliminare manualmente ~/Library/LaunchAgents/io.github.fgomsan.multiscreendock.plist.",
            ja: "MultiScreenDock の「ログイン時に開く」は有効になりましたが、古い LaunchAgent ファイルを自動的に削除できませんでした。自動的に再試行されますが、~/Library/LaunchAgents/io.github.fgomsan.multiscreendock.plist を手動で削除することもできます。",
            zh: "MultiScreenDock 已启用“登录时自动打开”，但无法自动移除旧的 LaunchAgent 文件。应用会自动重试清理，您也可以手动删除 ~/Library/LaunchAgents/io.github.fgomsan.multiscreendock.plist。"
        )
    }

    static var openLoginItemsSettingsBtn: String {
        tr(
            en: "Open Login Items Settings",
            es: "Abrir Ajustes de Inicio",
            fr: "Ouvrir les réglages d’ouverture",
            de: "Anmeldeobjekte öffnen",
            pt: "Abrir Itens de Início de Sessão",
            it: "Apri Elementi login",
            ja: "ログイン項目の設定を開く",
            zh: "打开登录项设置"
        )
    }

    static var loginItemKeepOffBtn: String {
        tr(
            en: "Keep Off",
            es: "Mantener desactivado",
            fr: "Laisser désactivé",
            de: "Aus lassen",
            pt: "Manter desativado",
            it: "Mantieni disattivato",
            ja: "オフのままにする",
            zh: "保持关闭"
        )
    }

    // MARK: - Feedback & Updates (v1.3.5)
    static var suggestImprovement: String {
        tr(
            en: "Suggest an Improvement or Report Bug…",
            es: "Sugerir mejora o informar de un fallo…",
            fr: "Suggérer une amélioration ou signaler un bug…",
            de: "Verbesserung vorschlagen oder Fehler melden…",
            pt: "Sugerir melhoria ou relatar problema…",
            it: "Suggerisci un miglioramento o segnala un bug…",
            ja: "改善の提案・バグを報告…",
            zh: "提出改进建议或反馈问题…"
        )
    }

    static var checkForUpdates: String {
        tr(
            en: "Check for Updates…",
            es: "Buscar actualizaciones…",
            fr: "Rechercher des mises à jour…",
            de: "Nach Updates suchen…",
            pt: "Buscar atualizações…",
            it: "Controlla aggiornamenti…",
            ja: "アップデートを確認…",
            zh: "检查更新…"
        )
    }

    static var autoCheckUpdates: String {
        tr(
            en: "Check for Updates Automatically",
            es: "Comprobar actualizaciones automáticamente",
            fr: "Rechercher automatiquement les mises à jour",
            de: "Automatisch nach Updates suchen",
            pt: "Verificar atualizações automaticamente",
            it: "Controlla automaticamente gli aggiornamenti",
            ja: "アップデートを自動的に確認",
            zh: "自动检查更新"
        )
    }

    static func updateAvailableMenu(_ version: String) -> String {
        tr(
            en: "✨ Update Available (v\(version))…",
            es: "✨ Actualización disponible (v\(version))…",
            fr: "✨ Mise à jour disponible (v\(version))…",
            de: "✨ Update verfügbar (v\(version))…",
            pt: "✨ Atualização disponível (v\(version))…",
            it: "✨ Aggiornamento disponibile (v\(version))…",
            ja: "✨ アップデート利用可能 (v\(version))…",
            zh: "✨ 发现新版本 (v\(version))…"
        )
    }

    static func updateAvailableTitle(_ version: String) -> String {
        tr(
            en: "MultiScreenDock v\(version) Is Available",
            es: "MultiScreenDock v\(version) está disponible",
            fr: "MultiScreenDock v\(version) est disponible",
            de: "MultiScreenDock v\(version) ist verfügbar",
            pt: "MultiScreenDock v\(version) está disponível",
            it: "MultiScreenDock v\(version) è disponibile",
            ja: "MultiScreenDock v\(version) が利用可能です",
            zh: "MultiScreenDock v\(version) 现已推出"
        )
    }

    static func updateCurrentVersionNote(_ current: String) -> String {
        tr(
            en: "You are currently running v\(current).",
            es: "Actualmente estás usando la v\(current).",
            fr: "Vous utilisez actuellement la v\(current).",
            de: "Aktuell ist v\(current) installiert.",
            pt: "Você está usando atualmente a v\(current).",
            it: "Stai attualmente usando la v\(current).",
            ja: "現在のバージョンは v\(current) です。",
            zh: "当前运行版本为 v\(current)。"
        )
    }

    static var updateInstallAndRelaunchBtn: String {
        tr(
            en: "Install & Relaunch",
            es: "Instalar y reiniciar",
            fr: "Installer et relancer",
            de: "Installieren & neu starten",
            pt: "Instalar e reiniciar",
            it: "Installa e riavvia",
            ja: "インストールして再起動",
            zh: "安装并重启"
        )
    }

    static var updateViewOnGitHubBrewBtn: String {
        tr(
            en: "Open Release / Copy Homebrew Upgrade",
            es: "Abrir Release / Copiar comando Homebrew",
            fr: "Ouvrir la version / Copier la commande Homebrew",
            de: "Release öffnen / Homebrew-Befehl kopieren",
            pt: "Abrir Release / Copiar comando Homebrew",
            it: "Apri Release / Copia comando Homebrew",
            ja: "リリースを開く / Homebrewコマンドをコピー",
            zh: "打开下载页 / 复制 Homebrew 更新命令"
        )
    }

    static var updateLaterBtn: String {
        tr(
            en: "Later",
            es: "Más tarde",
            fr: "Plus tard",
            de: "Später",
            pt: "Mais tarde",
            it: "Più tardi",
            ja: "後で",
            zh: "稍后"
        )
    }

    static var upToDateTitle: String {
        tr(
            en: "You’re Up to Date!",
            es: "¡Estás al día!",
            fr: "Vous êtes à jour !",
            de: "Du bist auf dem neuesten Stand!",
            pt: "Tudo atualizado!",
            it: "Sei aggiornato!",
            ja: "最新の状態です！",
            zh: "已是最新版本！"
        )
    }

    static func upToDateMessage(_ version: String) -> String {
        tr(
            en: "MultiScreenDock v\(version) is currently the newest version available.",
            es: "MultiScreenDock v\(version) es la versión más reciente disponible.",
            fr: "MultiScreenDock v\(version) est la version la plus récente disponible.",
            de: "MultiScreenDock v\(version) ist derzeit die neueste verfügbare Version.",
            pt: "MultiScreenDock v\(version) é atualmente a versão mais recente disponível.",
            it: "MultiScreenDock v\(version) è attualmente la versione più recente disponibile.",
            ja: "MultiScreenDock v\(version) は現在利用可能な最新バージョンです。",
            zh: "MultiScreenDock v\(version) 已是当前最新可用版本。"
        )
    }

    static var updateCheckErrorTitle: String {
        tr(
            en: "Could Not Check for Updates",
            es: "No se pudieron comprobar las actualizaciones",
            fr: "Impossible de vérifier les mises à jour",
            de: "Updates konnten nicht geprüft werden",
            pt: "Não foi possível verificar atualizações",
            it: "Impossibile controllare gli aggiornamenti",
            ja: "アップデートを確認できませんでした",
            zh: "无法检查更新"
        )
    }

    static var updateInstallErrorTitle: String {
        tr(
            en: "Automatic Update Could Not Complete",
            es: "No se pudo completar la actualización automática",
            fr: "La mise à jour automatique a échoué",
            de: "Automatisches Update fehlgeschlagen",
            pt: "Não foi possível concluir a atualização automática",
            it: "Aggiornamento automatico non riuscito",
            ja: "自動アップデートを完了できませんでした",
            zh: "自动更新未能完成"
        )
    }

    static var updateInstallFallbackMessage: String {
        tr(
            en: "Opening the official GitHub Release page instead so you can download it directly (or upgrade via Homebrew).",
            es: "Se abrirá la página oficial de GitHub Releases para descargarla directamente (o actualizar con Homebrew).",
            fr: "Ouverture de la page GitHub Releases pour télécharger directement (ou mettre à jour via Homebrew).",
            de: "Die offizielle GitHub-Release-Seite wird geöffnet, damit du das Update direkt laden kannst (oder per Homebrew).",
            pt: "Abrindo a página oficial do GitHub Releases para baixar diretamente (ou atualizar via Homebrew).",
            it: "Apertura della pagina ufficiale GitHub Releases per scaricarlo direttamente (o aggiornare con Homebrew).",
            ja: "直接ダウンロード（またはHomebrewで更新）できるよう公式GitHubリリースページを開きます。",
            zh: "正在打开官方 GitHub Releases 页面以便直接下载（或通过 Homebrew 更新）。"
        )
    }

    // MARK: - Folder Stacks (v1.4.0)
    static var openFolderStack: String {
        tr(
            en: "Open Stack",
            es: "Desplegar carpeta",
            fr: "Ouvrir la pile",
            de: "Stapel öffnen",
            pt: "Abrir Pilha",
            it: "Apri pila",
            ja: "スタックを開く",
            zh: "展开叠放"
        )
    }

    static var stackEmptyFolder: String {
        tr(
            en: "Folder is empty",
            es: "La carpeta está vacía",
            fr: "Le dossier est vide",
            de: "Ordner ist leer",
            pt: "A pasta está vazia",
            it: "La cartella è vuota",
            ja: "フォルダは空です",
            zh: "文件夹为空"
        )
    }

    static var stackUnreadableFolder: String {
        tr(
            en: "Folder cannot be previewed",
            es: "No se puede previsualizar la carpeta",
            fr: "Impossible d'afficher ce dossier",
            de: "Ordner kann nicht angezeigt werden",
            pt: "Não é possível pré-visualizar a pasta",
            it: "Impossibile visualizzare la cartella",
            ja: "フォルダをプレビューできません",
            zh: "无法预览此文件夹"
        )
    }

    static var stackHoverOpensRoot: String {
        tr(
            en: "Open folder stacks on hover",
            es: "Abrir pilas de carpetas al pasar el cursor",
            fr: "Ouvrir les piles de dossiers au survol",
            de: "Ordnerstapel beim Überfahren öffnen",
            pt: "Abrir pilhas de pastas ao passar o cursor",
            it: "Apri le pile di cartelle al passaggio del mouse",
            ja: "ホバーでフォルダスタックを開く",
            zh: "悬停时自动展开文件夹叠放"
        )
    }

    static func stackMoreInFinder(_ count: Int) -> String {
        tr(
            en: "\(count) More in Finder…",
            es: "\(count) más en el Finder…",
            fr: "\(count) de plus dans le Finder…",
            de: "\(count) weitere im Finder…",
            pt: "Mais \(count) no Finder…",
            it: "Altri \(count) nel Finder…",
            ja: "さらに\(count)項目をFinderで表示…",
            zh: "在访达中显示另外 \(count) 项…"
        )
    }

    static var stackBackBtn: String {
        tr(
            en: "Back",
            es: "Atrás",
            fr: "Retour",
            de: "Zurück",
            pt: "Voltar",
            it: "Indietro",
            ja: "戻る",
            zh: "返回"
        )
    }

    static var stackStyleMenu: String {
        tr(
            en: "Folder Stack View",
            es: "Vista al desplegar carpetas",
            fr: "Affichage des piles de dossiers",
            de: "Ordnerstapel-Ansicht",
            pt: "Visualização de Pilhas",
            it: "Vista pile cartelle",
            ja: "フォルダスタックの表示形式",
            zh: "文件夹叠放视图"
        )
    }

    static var stackStyleDockDefault: String {
        tr(
            en: "Match macOS Dock (Default)",
            es: "Igual que el Dock de macOS (Por defecto)",
            fr: "Identique au Dock macOS (Par défaut)",
            de: "Wie macOS-Dock (Standard)",
            pt: "Igual ao Dock do macOS (Padrão)",
            it: "Come il Dock di macOS (Predefinito)",
            ja: "macOSのDockに合わせる（デフォルト）",
            zh: "跟随 macOS 程序坞（默认）"
        )
    }

    static var stackStyleFan: String {
        tr(
            en: "Fan",
            es: "Abanico",
            fr: "Éventail",
            de: "Fächer",
            pt: "Leque",
            it: "Ventaglio",
            ja: "ファン",
            zh: "扇形"
        )
    }

    static var stackStyleGrid: String {
        tr(
            en: "Grid",
            es: "Cuadrícula",
            fr: "Grille",
            de: "Gitter",
            pt: "Grade",
            it: "Griglia",
            ja: "グリッド",
            zh: "网格"
        )
    }

    static var stackStyleList: String {
        tr(
            en: "List",
            es: "Lista",
            fr: "Liste",
            de: "Liste",
            pt: "Lista",
            it: "Elenco",
            ja: "リスト",
            zh: "列表"
        )
    }

    static var openPreferencesWindow: String {
        tr(
            en: "Preferences…",
            es: "Preferencias…",
            fr: "Préférences…",
            de: "Einstellungen…",
            pt: "Preferências…",
            it: "Preferenze…",
            ja: "環境設定…",
            zh: "偏好设置…"
        )
    }

    static var preferencesWindowTitle: String {
        tr(
            en: "MultiScreenDock Preferences",
            es: "Preferencias de MultiScreenDock",
            fr: "Préférences MultiScreenDock",
            de: "MultiScreenDock Einstellungen",
            pt: "Preferências do MultiScreenDock",
            it: "Preferenze di MultiScreenDock",
            ja: "MultiScreenDock 環境設定",
            zh: "MultiScreenDock 偏好设置"
        )
    }

    static var showSecondaryMenuBar: String {
        tr(
            en: "Show Top Menu Bar on Extra Displays",
            es: "Mostrar barra de menús superior en monitores extra",
            fr: "Afficher la barre des menus supérieure sur les écrans supplémentaires",
            de: "Obere Menüleiste auf Zusatzmonitoren anzeigen",
            pt: "Mostrar barra de menus superior nos monitores extras",
            it: "Mostra barra dei menu superiore sui monitor aggiuntivi",
            ja: "追加ディスプレイに上部メニューバーを表示",
            zh: "在扩展显示器顶部显示菜单栏"
        )
    }

    static var prefSectionVisibility: String {
        tr(
            en: "Visibility & Extra Bars",
            es: "Visibilidad y barras extra",
            fr: "Visibilité et barres supplémentaires",
            de: "Sichtbarkeit & Zusatzleisten",
            pt: "Visibilidade e barras extras",
            it: "Visibilità e barre aggiuntive",
            ja: "表示モードと追加バー",
            zh: "显示模式与扩展栏"
        )
    }

    static var prefSectionLayoutAndTheme: String {
        tr(
            en: "Position, Size & Appearance",
            es: "Posición, tamaño y apariencia",
            fr: "Position, taille et apparence",
            de: "Position, Größe & Erscheinungsbild",
            pt: "Posição, tamanho e aparência",
            it: "Posizione, dimensioni e aspetto",
            ja: "位置・サイズ・外観",
            zh: "位置、大小与外观"
        )
    }

    static var prefSectionDisplays: String {
        tr(
            en: "Connected Displays",
            es: "Monitores conectados",
            fr: "Écrans connectés",
            de: "Verbundene Monitore",
            pt: "Monitores conectados",
            it: "Monitor collegati",
            ja: "接続中のディスプレイ",
            zh: "已连接的显示器"
        )
    }

    static var prefSectionNativeIntegration: String {
        tr(
            en: "Native macOS Dock & System Integration",
            es: "Integración con el Dock nativo y el sistema",
            fr: "Intégration au Dock macOS et au système",
            de: "macOS-Dock & Systemintegration",
            pt: "Integração com o Dock do macOS e sistema",
            it: "Integrazione Dock nativo e sistema",
            ja: "ネイティブDockとシステム連携",
            zh: "原生程序坞与系统集成"
        )
    }

    static var menuBarSwitchApp: String {
        tr(
            en: "Running Applications",
            es: "Aplicaciones abiertas",
            fr: "Applications ouvertes",
            de: "Geöffnete Programme",
            pt: "Aplicativos abertos",
            it: "Applicazioni aperte",
            ja: "起動中のアプリケーション",
            zh: "正在运行的应用程序"
        )
    }

    static var menuBarEnableLiveMenus: String {
        tr(
            en: "Enable Live App Menus (File, Edit, View…)…",
            es: "Activar menús en vivo de la app (Archivo, Edición, Ver…)…",
            fr: "Activer les menus d’application en direct (Fichier, Édition…)…",
            de: "Live-App-Menüs aktivieren (Ablage, Bearbeiten, Darstellung…)…",
            pt: "Ativar menus do app ao vivo (Arquivo, Editar, Visualizar…)…",
            it: "Attiva menu app in tempo reale (File, Modifica, Vista…)…",
            ja: "アプリのライブメニュー（ファイル・編集・表示…）を有効化…",
            zh: "启用应用实时菜单（文件、编辑、显示…）…"
        )
    }

    static var reserveDockSpaceForWindows: String {
        tr(
            en: "Keep maximized windows above Always Visible Dock (Accessibility)",
            es: "Evitar que ventanas maximizadas pasen bajo el Dock fijo",
            fr: "Empêcher les fenêtres maximisées de passer sous le Dock fixe",
            de: "Maximierte Fenster nicht unter festes Dock ausdehnen",
            pt: "Impedir que janelas maximizadas passem sob o Dock fixo",
            it: "Impedisci alle finestre massimizzate di andare sotto il Dock fisso",
            ja: "最大化したウィンドウを常時表示Dockの上に収める",
            zh: "防止最大化窗口延伸至固定程序坞下方"
        )
    }

    static var menuBarMoreItems: String {
        tr(
            en: "More…",
            es: "Más…",
            fr: "Plus…",
            de: "Mehr…",
            pt: "Mais…",
            it: "Altro…",
            ja: "その他…",
            zh: "更多…"
        )
    }

    // MARK: - Menu Bar Icon Persistence & Notification Badges (v1.8.0)

    static var showMenuBarIcon: String {
        tr(
            en: "Show Icon in Menu Bar",
            es: "Mostrar icono en la barra de menús",
            fr: "Afficher l’icône dans la barre des menus",
            de: "Symbol in der Menüleiste anzeigen",
            pt: "Mostrar ícone na barra de menus",
            it: "Mostra icona nella barra dei menu",
            ja: "メニューバーにアイコンを表示",
            zh: "在菜单栏中显示图标"
        )
    }

    static var showNotificationBadges: String {
        tr(
            en: "Show Notification Badges (Accessibility)",
            es: "Mostrar badges de notificación (Accesibilidad)",
            fr: "Afficher les badges de notification (Accessibilité)",
            de: "Mitteilungs-Badges anzeigen (Bedienungshilfen)",
            pt: "Mostrar badges de notificação (Acessibilidade)",
            it: "Mostra badge di notifica (Accessibilità)",
            ja: "通知バッジを表示（アクセシビリティ）",
            zh: "显示通知角标（辅助功能）"
        )
    }

    static func notificationBadgeAccessibilityValue(_ badge: String) -> String {
        tr(
            en: "\(badge) notifications",
            es: "\(badge) notificaciones",
            fr: "\(badge) notifications",
            de: "\(badge) Mitteilungen",
            pt: "\(badge) notificações",
            it: "\(badge) notifiche",
            ja: "\(badge) 件の通知",
            zh: "\(badge) 条通知"
        )
    }

    // MARK: - Dock Window Previews on Hover (Issue #14 · v1.12.0)

    static var showWindowPreviewsOnHover: String {
        tr(
            en: "Show Window Previews on Hover",
            es: "Mostrar vista previa de ventanas al pasar el cursor",
            fr: "Afficher l’aperçu des fenêtres au survol",
            de: "Fenstervorschau beim Überfahren anzeigen",
            pt: "Mostrar pré-visualização de janelas ao passar o cursor",
            it: "Mostra anteprima delle finestre al passaggio",
            ja: "ホバーでウィンドウプレビューを表示",
            zh: "悬停时显示窗口预览"
        )
    }

    static var windowPreviewMinimizedBadge: String {
        tr(
            en: "Minimized",
            es: "Minimizada",
            fr: "Réduite",
            de: "Minimiert",
            pt: "Minimizada",
            it: "Ridotta a icona",
            ja: "最小化",
            zh: "已最小化"
        )
    }

    static func windowPreviewDisplayBadge(_ index: Int) -> String {
        tr(
            en: "Display \(index)",
            es: "Pantalla \(index)",
            fr: "Écran \(index)",
            de: "Monitor \(index)",
            pt: "Tela \(index)",
            it: "Schermo \(index)",
            ja: "ディスプレイ \(index)",
            zh: "显示器 \(index)"
        )
    }

    static var windowPreviewCloseAction: String {
        tr(
            en: "Close Window",
            es: "Cerrar ventana",
            fr: "Fermer la fenêtre",
            de: "Fenster schließen",
            pt: "Fechar janela",
            it: "Chiudi finestra",
            ja: "ウィンドウを閉じる",
            zh: "关闭窗口"
        )
    }

    static var windowPreviewMinimizeAction: String {
        tr(
            en: "Minimize / Restore Window",
            es: "Minimizar / Restaurar ventana",
            fr: "Réduire / Restaurer la fenêtre",
            de: "Fenster minimieren / wiederherstellen",
            pt: "Minimizar / Restaurar janela",
            it: "Riduci / Ripristina finestra",
            ja: "ウィンドウを最小化 / 復元",
            zh: "最小化 / 恢复窗口"
        )
    }

    static var windowPreviewEnableThumbnailsHint: String {
        tr(
            en: "Enable live thumbnails (Screen Recording)…",
            es: "Activar miniaturas en vivo (Grabación de pantalla)…",
            fr: "Activer les vignettes en direct (Enregistrement de l’écran)…",
            de: "Live-Vorschauen aktivieren (Bildschirmaufnahme)…",
            pt: "Ativar miniaturas ao vivo (Gravação de Tela)…",
            it: "Attiva miniature live (Registrazione schermo)…",
            ja: "ライブサムネイルを有効化（画面収録）…",
            zh: "启用实时缩略图（屏幕录制）…"
        )
    }

    static var windowPreviewEnableAccessibilityHint: String {
        tr(
            en: "Enable Accessibility to focus individual windows…",
            es: "Activar Accesibilidad para enfocar cada ventana…",
            fr: "Activer Accessibilité pour cibler chaque fenêtre…",
            de: "Bedienungshilfen aktivieren, um einzelne Fenster zu fokussieren…",
            pt: "Ativar Acessibilidade para focar cada janela…",
            it: "Attiva Accessibilità per mettere a fuoco singole finestre…",
            ja: "個別ウィンドウにフォーカスするにはアクセシビリティを有効化…",
            zh: "启用辅助功能以聚焦单个窗口…"
        )
    }

    // MARK: - Accessibility Permission Guidance (Issue #15 · v1.12.1)

    static var accessibilityRequiredTitle: String {
        tr(
            en: "Accessibility Permission Required",
            es: "Se requiere permiso de Accesibilidad",
            fr: "Autorisation d’Accessibilité requise",
            de: "Bedienungshilfen-Berechtigung erforderlich",
            pt: "Permissão de Acessibilidade necessária",
            it: "Autorizzazione Accessibilità richiesta",
            ja: "アクセシビリティ権限が必要です",
            zh: "需要辅助功能权限"
        )
    }

    static func accessibilityRequiredMessage(_ featureName: String) -> String {
        tr(
            en: "To use \"\(featureName)\", enable MultiScreenDock in System Settings → Privacy & Security → Accessibility.\n\nIf MultiScreenDock is already listed (for example after an update), toggle it off and back on, or remove and re-add it. Once granted, this option activates automatically.",
            es: "Para usar «\(featureName)», activa MultiScreenDock en Ajustes del Sistema → Privacidad y seguridad → Accesibilidad.\n\nSi MultiScreenDock ya aparece en la lista (por ejemplo tras una actualización), desactívalo y vuelve a activarlo, o bórralo y añádelo de nuevo. Al concederlo, esta opción se activará automáticamente.",
            fr: "Pour utiliser « \(featureName) », activez MultiScreenDock dans Réglages Système → Confidentialité et sécurité → Accessibilité.\n\nSi MultiScreenDock figure déjà dans la liste (par exemple après une mise à jour), désactivez-le puis réactivez-le. Une fois accordée, l’option s’activera automatiquement.",
            de: "Um „\(featureName)“ zu nutzen, aktiviere MultiScreenDock unter Systemeinstellungen → Datenschutz & Sicherheit → Bedienungshilfen.\n\nFalls MultiScreenDock bereits aufgeführt ist (z. B. nach einem Update), schalte es kurz aus und wieder ein. Danach wird die Option automatisch aktiviert.",
            pt: "Para usar «\(featureName)», ative o MultiScreenDock em Ajustes do Sistema → Privacidade e Segurança → Acessibilidade.\n\nSe o MultiScreenDock já estiver na lista (por exemplo após uma atualização), desative e ative novamente. Assim que concedida, esta opção será ativada automaticamente.",
            it: "Per usare «\(featureName)», abilita MultiScreenDock in Impostazioni di Sistema → Privacy e sicurezza → Accessibilità.\n\nSe MultiScreenDock è già presente nell’elenco (ad esempio dopo un aggiornamento), disattivalo e riattivalo. Una volta concessa, l’opzione si attiverà automaticamente.",
            ja: "「\(featureName)」を使用するには、システム設定 → プライバシーとセキュリティ → アクセシビリティで MultiScreenDock を有効にしてください。\n\nアップデート後など既に一覧にある場合は、一度オフにしてからオンに戻してください。許可されると自動的に有効になります。",
            zh: "要使用“\(featureName)”，请在系统设置 → 隐私与安全性 → 辅助功能中启用 MultiScreenDock。\n\n如果列表中已存在 MultiScreenDock（例如更新后），请先关闭再重新开启。授权后此选项将自动启用。"
        )
    }

    static var openAccessibilitySettings: String {
        tr(
            en: "Open Accessibility Settings",
            es: "Abrir Ajustes de Accesibilidad",
            fr: "Ouvrir les réglages d’Accessibilité",
            de: "Bedienungshilfen öffnen",
            pt: "Abrir Ajustes de Acessibilidade",
            it: "Apri Impostazioni Accessibilità",
            ja: "アクセシビリティ設定を開く",
            zh: "打开辅助功能设置"
        )
    }

    static var laterButton: String {
        tr(
            en: "Later",
            es: "Más tarde",
            fr: "Plus tard",
            de: "Später",
            pt: "Mais tarde",
            it: "Più tardi",
            ja: "あとで",
            zh: "稍后"
        )
    }
}
