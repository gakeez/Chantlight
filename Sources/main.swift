import AppKit
import CoreAudio
import ServiceManagement

// MARK: - 麦克风检测
// 只读取"哪些进程正在使用音频输入"这一状态，不录音，因此不需要麦克风权限。

struct MicUser {
    let pid: pid_t
    let bundleID: String

    var displayName: String {
        if let app = NSRunningApplication(processIdentifier: pid), let name = app.localizedName {
            return name
        }
        if !bundleID.isEmpty { return bundleID }
        // 命令行程序没有 bundle ID，退回到进程名
        var name = [CChar](repeating: 0, count: 256)
        if proc_name(pid, &name, UInt32(name.count)) > 0 { return String(cString: name) }
        return L("进程 \(pid)", "Process \(pid)")
    }
}

enum MicMonitor {
    /// 系统自身的常驻监听进程（如"嘿 Siri"），不算作"正在语音"。
    static let ignoredBundleIDs: Set<String> = [
        "com.apple.corespeechd",
        "com.apple.CoreSpeech",
        "com.apple.assistantd",
        "com.apple.SpeechRecognitionCore.speechrecognitiond",
    ]

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
    }

    private static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func pid(_ id: AudioObjectID) -> pid_t? {
        var addr = address(kAudioProcessPropertyPID)
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func bundleID(_ id: AudioObjectID) -> String {
        var addr = address(kAudioProcessPropertyBundleID)
        var value: CFString? = nil
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &addr, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return "" }
        return value as String
    }

    /// 当前正在使用音频输入（麦克风）的进程。
    static func currentUsers(includeIgnored: Bool = false) -> [MicUser] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var addr = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        ids = Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))

        let ownPID = ProcessInfo.processInfo.processIdentifier
        var users: [MicUser] = []
        for id in ids {
            guard uint32(id, kAudioProcessPropertyIsRunningInput) == 1 else { continue }
            guard let p = pid(id), p != ownPID else { continue }
            let user = MicUser(pid: p, bundleID: bundleID(id))
            if !includeIgnored && ignoredBundleIDs.contains(user.bundleID) { continue }
            users.append(user)
        }
        return users
    }
}

let dismissNotification = Notification.Name("local.chantlight.dismiss")

// MARK: - 主题

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha)
}

/// 界面语言的来源，按优先级：命令行 --lang zh / --lang en（只对这一次启动有效）、
/// 菜单里选的语言（存在设置项 language 里）、系统首选语言（中文用中文，其余用英文）。
func resolveIsChinese() -> Bool {
    if let i = CommandLine.arguments.firstIndex(of: "--lang"), CommandLine.arguments.count > i + 1 {
        return CommandLine.arguments[i + 1].hasPrefix("zh")
    }
    if let chosen = UserDefaults.standard.string(forKey: "language") {
        return chosen == "zh"
    }
    return (Locale.preferredLanguages.first ?? "zh").hasPrefix("zh")
}

var isChinese = resolveIsChinese()

/// 按界面语言二选一
func L(_ zh: String, _ en: String) -> String { isChinese ? zh : en }

struct Theme {
    let id: String
    let name: String
    let primary: NSColor      // 边线、光晕、胶囊描边
    let secondary: NSColor    // 角标、音波条、流光
    let comet: Bool           // 两道流光绕屏幕追逐
    let sparkles: Bool        // 边缘飘出星屑
    let dash: [NSNumber]?     // 虚线边框（行军蚁式滚动）
    let pulse: Double         // 呼吸周期（秒）
    let sharpHUD: Bool        // 胶囊用硬朗的小圆角
    let tag: String           // 胶囊右侧的小标签
    let captions: [String]
    var serif = false         // 提示语用压扁的特粗宋体（驾驶舱字幕卡的感觉）
    var hexEdge = false       // 屏幕边缘铺一圈蜂巢警示格
    var hexDense = false      // 蜂巢格里红色填充更密
    var corner = ""           // 四角的旋转法阵："rune" 六芒星 / "alchemy" 炼成阵
    var wavy = false          // 贴边细线画成波浪，像蠕动的墨迹
    var brackets = true       // 四角的取景框
    var layout = "capsule"    // 提示语面板的排版：capsule / cockpit / title / council / alarm
}

/// 主题名和提示语跟界面语言走，所以切换语言后要重新生成一遍
func makeThemes() -> [Theme] { [
    Theme(
        id: "arcane", name: L("咏唱 · 紫电", "Arcane · Violet"),
        primary: rgb(0x8B5CFF), secondary: rgb(0x3DF5FF),
        comet: true, sparkles: false, dash: nil, pulse: 2.2, sharpHUD: false,
        tag: "CASTING",
        captions: isChinese
            ? ["咏唱中 · 打断会反噬", "正在与神沟通", "结界展开中", "意念传输中"]
            : ["Chanting · do not interrupt", "Talking to the gods", "Barrier up", "Casting in progress"]),
    Theme(
        id: "wish", name: L("许愿 · 出金", "Wish · Gold"),
        primary: rgb(0xFFC94D), secondary: rgb(0xFFF1C9),
        comet: true, sparkles: true, dash: nil, pulse: 2.6, sharpHUD: false,
        tag: "WISHING",
        captions: isChinese
            ? ["正在许愿", "抽卡中 · 说话会歪", "正在召唤神龙", "赛博上香中"]
            : ["Making a wish", "Rolling gacha · shh", "Summoning the dragon", "Lighting cyber incense"]),
    Theme(
        id: "cyber", name: L("赛博 · 酸绿", "Cyber · Acid"),
        primary: rgb(0xC8FF2E), secondary: rgb(0xFF3D9A),
        comet: true, sparkles: false, dash: [4, 9], pulse: 1.8, sharpHUD: true,
        tag: "LINK//ON",
        captions: isChinese
            ? ["神经连接中", "正在与赛博菩萨连线", "脑机同步中 · 勿扰", "人机对线中"]
            : ["Neural link active", "Dialing the cyber oracle", "Brain sync · DND", "Human vs machine"]),
    Theme(
        id: "boss", name: L("BOSS 战 · 警戒红", "Boss Fight · Red"),
        primary: rgb(0xFF3B4E), secondary: rgb(0xFFE14D),
        comet: false, sparkles: false, dash: [30, 18], pulse: 0.9, sharpHUD: true,
        tag: "WARNING",
        captions: isChinese
            ? ["BOSS 战中 · 请勿组队", "技能读条中", "副本进行中 · 稍后回城", "正在放大招"]
            : ["Boss fight · no invites", "Cast bar loading", "In a raid · BRB", "Ultimate charging"]),
    Theme(
        id: "plug", name: L("出击 · 驾驶舱", "Cockpit · Launch"),
        primary: rgb(0xFF7A00), secondary: rgb(0x52FF8F),
        comet: false, sparkles: false, dash: nil, pulse: 1.4, sharpHUD: true,
        tag: "ACTIVE TIME",
        captions: isChinese
            ? ["同步率 400%", "出击准备完毕", "神经连接中 · 勿扰", "暴走中 · 请勿靠近"]
            : ["Sync rate 400%", "Ready to launch", "Neural link · DND", "Berserk · keep clear"],
        serif: true, hexEdge: true, layout: "cockpit"),
    Theme(
        id: "title", name: L("标题卡 · 黑底白字", "Title Card · Mono"),
        primary: rgb(0xF4F4F4), secondary: rgb(0xFF1F3D),
        comet: false, sparkles: false, dash: nil, pulse: 3.0, sharpHUD: true,
        tag: "EPISODE",
        captions: isChinese
            ? ["语音中 · 请勿打扰", "此刻 · 无法回应", "决战 · 麦克风前", "沉默 · 亦是回答"]
            : ["On voice · do not disturb", "Now · cannot respond", "Showdown · at the mic", "Silence · is an answer"],
        layout: "title"),
    Theme(
        id: "council", name: L("合议 · 三机表决", "Council · Three Votes"),
        primary: rgb(0xFFA31A), secondary: rgb(0x52FF8F),
        comet: false, sparkles: false, dash: nil, pulse: 1.8, sharpHUD: true,
        tag: "TIME",
        captions: isChinese
            ? ["语音审议中", "三机合议中 · 勿扰", "提案表决中", "正在征求神谕"]
            : ["Voice in session", "Council sitting · DND", "Motion to a vote", "Consulting the oracle"],
        layout: "council"),
    Theme(
        id: "alarm", name: L("警报 · 红色蜂巢", "Red Alert · Hive"),
        primary: rgb(0xFF1F3D), secondary: rgb(0xFF7A00),
        comet: false, sparkles: false, dash: nil, pulse: 1.0, sharpHUD: true,
        tag: "EMERGENCY",
        captions: isChinese
            ? ["语音警报发令", "非常事态 · 请勿靠近", "全员一级战斗准备", "通话中 · 禁止接触"]
            : ["Voice alert issued", "Emergency · keep clear", "All hands · battle stations", "On a call · no contact"],
        hexEdge: true, hexDense: true, layout: "alarm"),

    // —— 法术方向 ——
    Theme(
        id: "xian", name: L("修仙 · 符箓", "Cultivation · Talisman"),
        primary: rgb(0xFFC83D), secondary: rgb(0xFF5A3C),
        comet: true, sparkles: false, dash: nil, pulse: 2.6, sharpHUD: true,
        tag: "TRIBULATION",
        captions: isChinese
            ? ["渡劫中 · 请勿靠近", "闭关中 · 勿扰", "正在结丹", "天雷将至 · 速退"]
            : ["Tribulation · keep clear", "In seclusion · DND", "Forming my core", "Thunder incoming · stand back"],
        brackets: false, layout: "talisman"),
    Theme(
        id: "scroll", name: L("学院 · 羊皮纸", "Academy · Parchment"),
        primary: rgb(0xFFB454), secondary: rgb(0xFFE3A3),
        comet: false, sparkles: true, dash: nil, pulse: 3.2, sharpHUD: false,
        tag: "SPELLWORK",
        captions: isChinese
            ? ["正在施咒 · 请勿打扰", "魔杖已举起", "咒语念到一半", "魔药熬制中 · 勿碰"]
            : ["Casting a spell · do not disturb", "Wand raised", "Mid-incantation", "Potion brewing · hands off"],
        brackets: false, layout: "scroll"),
    Theme(
        id: "rune", name: L("法阵 · 符文", "Sigil · Runes"),
        primary: rgb(0x2FE0B5), secondary: rgb(0xB9FFF0),
        comet: false, sparkles: false, dash: [2, 9], pulse: 2.4, sharpHUD: false,
        tag: "SIGIL",
        captions: isChinese
            ? ["法阵展开中 · 勿入", "符文充能中", "正在绘制法阵", "魔力回路接通"]
            : ["Circle active · do not enter", "Runes charging", "Drawing the circle", "Mana circuit online"],
        corner: "rune", brackets: false),
    Theme(
        id: "tarot", name: L("占星 · 塔罗", "Astro · Tarot"),
        primary: rgb(0x4B5BFF), secondary: rgb(0xE9C46A),
        comet: false, sparkles: true, dash: nil, pulse: 3.0, sharpHUD: true,
        tag: "XVII · THE STAR",
        captions: isChinese
            ? ["正在占卜 · 水逆勿扰", "星象解读中", "抽牌中 · 别出声", "命运洗牌中"]
            : ["Reading the stars · shh", "Mercury retrograde · DND", "Drawing a card", "Shuffling fate"],
        brackets: false, layout: "tarot"),
    Theme(
        id: "eldritch", name: L("召唤 · 不可名状", "Summon · Eldritch"),
        primary: rgb(0x7CFF6B), secondary: rgb(0xA45CFF),
        comet: true, sparkles: false, dash: nil, pulse: 3.4, sharpHUD: true,
        tag: "SANITY",
        captions: isChinese
            ? ["正在召唤 · 请勿直视", "SAN 值检定中", "低语接收中", "不可名状 · 勿扰"]
            : ["Summoning · do not look", "Sanity check in progress", "Receiving whispers", "Unspeakable · DND"],
        wavy: true),

    // —— 游戏方向 ——
    Theme(
        id: "castbar", name: L("读条 · 网游施法", "Cast Bar · MMO"),
        primary: rgb(0x3FA7FF), secondary: rgb(0xFFD15C),
        comet: true, sparkles: false, dash: nil, pulse: 2.0, sharpHUD: true,
        tag: "CASTING",
        captions: isChinese
            ? ["吟唱中 · 别打断", "读条中 · 勿扰", "蓝量消耗中", "引导法术中"]
            : ["Casting · do not interrupt", "Cast bar running", "Burning mana", "Channeling"],
        layout: "castbar"),
    Theme(
        id: "pixel", name: L("像素 · 勇者", "Pixel · Hero"),
        primary: rgb(0xFFD83D), secondary: rgb(0x57E1FF),
        comet: false, sparkles: false, dash: [14, 14], pulse: 1.6, sharpHUD: true,
        tag: "TIME",
        captions: isChinese
            ? ["勇者正在咏唱……", "村民请勿搭话", "存档中 · 请勿关机", "遭遇战 · 稍后再聊"]
            : ["Hero is chanting...", "NPCs, do not talk", "Saving · do not power off", "Random encounter · BRB"],
        layout: "pixel"),
    Theme(
        id: "alchemy", name: L("炼金 · 炼成阵", "Alchemy · Circle"),
        primary: rgb(0xE08A3C), secondary: rgb(0x46D6B0),
        comet: true, sparkles: false, dash: nil, pulse: 2.8, sharpHUD: true,
        tag: "TRANSMUTE",
        captions: isChinese
            ? ["炼成中 · 等价交换", "材料已投入", "贤者之石合成中", "蒸馏中 · 勿碰"]
            : ["Transmuting · equal trade", "Ingredients are in", "Refining the stone", "Distilling · hands off"],
        corner: "alchemy", brackets: false),
] }

var themes = makeThemes()

struct Appearance {
    var theme: Theme = themes[0]
    var caption: String? = themes[0].captions[0]
    var thickness: CGFloat = 44
    var captionAtBottom = false
    var captionScale: CGFloat = 2.0 // 提示语胶囊的整体缩放
}

// MARK: - 光效视图

final class GlowView: NSView {
    private var appearanceConfig = Appearance()
    private var topInset: CGFloat = 0
    private var bottomInset: CGFloat = 0
    private var animating = false
    private var elapsed = 0
    var snapshotScale: CGFloat = 2

    private var baseLayer: CALayer?
    private var cometLayer: CAGradientLayer?
    private var lineLayer: CAShapeLayer?
    private var bracketLayer: CAShapeLayer?
    private var hudLayer: CALayer?
    private var hexFillLayer: CAShapeLayer?
    private var blinkLayers: [CALayer] = []
    private var spinLayers: [CALayer] = []   // 慢慢旋转的图层（法阵、星标）
    private var castFill: CALayer?           // 施法条的进度
    private var hudFit: CGFloat = 1 // 提示语太长时整体缩小，保证不超出屏幕
    private var eqBars: [CALayer] = []
    private var timerLayer: CATextLayer?

    private var scale: CGFloat { window?.backingScaleFactor ?? snapshotScale }

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ config: Appearance, topInset: CGFloat, bottomInset: CGFloat) {
        appearanceConfig = config
        self.topInset = topInset
        self.bottomInset = bottomInset
        rebuild()
    }

    override func layout() {
        super.layout()
        rebuild()
    }

    func startAnimating() {
        animating = true
        rebuild()
        playEntrance()
    }

    func stopAnimating() {
        animating = false
        rebuild()
    }

    func setElapsed(_ seconds: Int) {
        guard seconds != elapsed else { return }
        elapsed = seconds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        timerLayer?.string = timerString()
        CATransaction.commit()
    }

    // MARK: 构建图层

    private func rebuild() {
        guard let root = layer, bounds.width > 0, bounds.height > 0 else { return }
        let theme = appearanceConfig.theme
        let w = bounds.width, h = bounds.height, t = appearanceConfig.thickness

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.sublayers = nil
        eqBars = []
        blinkLayers = []
        spinLayers = []
        castFill = nil
        timerLayer = nil

        // 1) 边缘光晕：单色、克制，由遮罩限制在屏幕四周
        let bloom = CALayer()
        bloom.frame = bounds
        bloom.mask = edgeMask(width: w, height: h, thickness: t)

        let base = CALayer()
        base.frame = bounds
        base.backgroundColor = theme.primary.cgColor
        base.opacity = 0.5
        bloom.addSublayer(base)
        baseLayer = base

        // 2) 流光：锥形渐变里藏两颗"彗星"，旋转起来就是绕屏幕追逐的光
        cometLayer = nil
        if theme.comet {
            let comet = CAGradientLayer()
            comet.type = .conic
            comet.startPoint = CGPoint(x: 0.5, y: 0.5)
            comet.endPoint = CGPoint(x: 0.5, y: 0)
            let a = theme.secondary, b = theme.primary.blended(withFraction: 0.35, of: .white) ?? theme.primary
            // 彗星头部只提亮、不用纯白，否则在深色背景上像一团雾
            let headA = a.blended(withFraction: 0.45, of: .white) ?? a
            let headB = b.blended(withFraction: 0.45, of: .white) ?? b
            comet.colors = [
                a.withAlphaComponent(0), a, headA, a.withAlphaComponent(0),
                b.withAlphaComponent(0), b, headB, b.withAlphaComponent(0),
                a.withAlphaComponent(0),
            ].map(\.cgColor)
            comet.locations = [0, 0.19, 0.205, 0.22, 0.5, 0.69, 0.705, 0.72, 1]
            let side = hypot(w, h) // 覆盖对角线的正方形，旋转时四角不露底
            comet.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            comet.position = CGPoint(x: w / 2, y: h / 2)
            bloom.addSublayer(comet)
            cometLayer = comet
        }
        root.addSublayer(bloom)

        // 2b) 蜂巢警示格：沿屏幕四周铺一圈六边形，向内渐隐，部分格子填红并闪烁
        hexFillLayer = nil
        if theme.hexEdge {
            let band = max(t * 1.9, 80)
            let r: CGFloat = 20
            let stepX = 1.5 * r, stepY = 3.0.squareRoot() * r
            let outline = CGMutablePath(), filled = CGMutablePath()
            var column = 0
            var x: CGFloat = 0
            while x <= w + r {
                var y: CGFloat = column % 2 == 0 ? 0 : stepY / 2
                var row = 0
                while y <= h + stepY {
                    if min(x, w - x, y, h - y) < band {
                        let hex = CGMutablePath()
                        for i in 0..<6 {
                            let angle = CGFloat(i) * .pi / 3
                            let point = CGPoint(x: x + cos(angle) * (r - 2), y: y + sin(angle) * (r - 2))
                            if i == 0 { hex.move(to: point) } else { hex.addLine(to: point) }
                        }
                        hex.closeSubpath()
                        outline.addPath(hex)
                        if (column * 7 + row * 13) % (theme.hexDense ? 2 : 6) == 0 { filled.addPath(hex) }
                    }
                    y += stepY
                    row += 1
                }
                x += stepX
                column += 1
            }
            let honeycomb = CALayer()
            honeycomb.frame = bounds
            honeycomb.mask = edgeMask(width: w, height: h, thickness: band)
            let fill = CAShapeLayer()
            fill.frame = bounds
            fill.path = filled
            fill.fillColor = rgb(0xFF1F3D, 0.75).cgColor
            honeycomb.addSublayer(fill)
            hexFillLayer = fill
            let stroke = CAShapeLayer()
            stroke.frame = bounds
            stroke.path = outline
            stroke.fillColor = nil
            stroke.strokeColor = theme.primary.cgColor
            stroke.lineWidth = 1.5
            honeycomb.addSublayer(stroke)
            root.addSublayer(honeycomb)
        }

        // 3) 贴边的锐利细线（或滚动虚线），让光效有"骨架"，不糊成一片
        let line = CAShapeLayer()
        line.frame = bounds
        line.fillColor = nil
        line.strokeColor = theme.primary.cgColor
        if let dash = theme.dash {
            let lw: CGFloat = dash[0].doubleValue > 10 ? 6 : 4
            line.lineWidth = lw
            line.lineDashPattern = dash
            line.path = CGPath(rect: bounds.insetBy(dx: lw / 2, dy: lw / 2), transform: nil)
        } else if theme.wavy {
            line.lineWidth = 3
            line.lineJoin = .round
            line.path = wavyBorder(bounds.insetBy(dx: 9, dy: 9), amplitude: 6, wavelength: 46)
        } else {
            line.lineWidth = 2
            line.path = CGPath(rect: bounds.insetBy(dx: 1, dy: 1), transform: nil)
        }
        line.shadowColor = theme.primary.cgColor
        line.shadowRadius = 6
        line.shadowOpacity = 1
        line.shadowOffset = .zero
        root.addSublayer(line)
        lineLayer = line

        // 4) 四角取景框：游戏 HUD 的感觉。顶部两个放在菜单栏下方，不压住苹果菜单
        let brackets = CAShapeLayer()
        brackets.frame = bounds
        brackets.fillColor = nil
        brackets.strokeColor = theme.secondary.cgColor
        brackets.lineWidth = 3
        brackets.lineCap = .square
        brackets.lineJoin = .miter
        let inset: CGFloat = 16, arm: CGFloat = 34
        let top = h - topInset - inset
        let path = CGMutablePath()
        let corners: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (inset, inset, 1, 1), (w - inset, inset, -1, 1),
            (inset, top, 1, -1), (w - inset, top, -1, -1),
        ]
        for (x, y, sx, sy) in corners {
            path.move(to: CGPoint(x: x + sx * arm, y: y))
            path.addLine(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x, y: y + sy * arm))
        }
        brackets.path = path
        brackets.shadowColor = theme.secondary.cgColor
        brackets.shadowRadius = 5
        brackets.shadowOpacity = 0.9
        brackets.shadowOffset = .zero
        if theme.brackets {
            root.addSublayer(brackets)
            bracketLayer = brackets
        } else {
            bracketLayer = nil
        }

        // 4b) 四角的法阵：慢慢旋转，相邻两个方向相反
        if !theme.corner.isEmpty {
            let r: CGFloat = 78, margin: CGFloat = 30
            let centers = [
                CGPoint(x: margin + r, y: margin + r), CGPoint(x: w - margin - r, y: margin + r),
                CGPoint(x: margin + r, y: h - topInset - margin - r), CGPoint(x: w - margin - r, y: h - topInset - margin - r),
            ]
            for center in centers {
                let circle = magicCircle(radius: r, style: theme.corner, theme: theme)
                circle.position = center
                root.addSublayer(circle)
                spinLayers.append(circle)
            }
        }

        // 5) 星屑：只在显示时发射
        if theme.sparkles && animating, let star = Self.starImage {
            let emitter = CAEmitterLayer()
            emitter.frame = bounds
            emitter.emitterPosition = CGPoint(x: w / 2, y: h / 2)
            emitter.emitterSize = bounds.size
            emitter.emitterShape = .rectangle
            emitter.emitterMode = .outline
            let cell = CAEmitterCell()
            cell.contents = star
            cell.color = theme.secondary.cgColor
            cell.birthRate = Float(max(6, t / 4))
            cell.lifetime = 2.4
            cell.lifetimeRange = 0.9
            cell.velocity = 12
            cell.velocityRange = 12
            cell.emissionRange = .pi * 2
            cell.scale = 0.42
            cell.scaleRange = 0.3
            cell.scaleSpeed = -0.12
            cell.alphaSpeed = -0.4
            cell.spin = 0.5
            cell.spinRange = 1.2
            emitter.emitterCells = [cell]
            root.addSublayer(emitter)
        }

        // 6) 提示语胶囊
        hudLayer = nil
        if let caption = appearanceConfig.caption, !caption.isEmpty {
            let hud = buildHUD(caption: caption, theme: theme)
            hudFit = min(1, (w - 120) / hud.bounds.width)
            hud.transform = CATransform3DMakeScale(hudFit, hudFit, 1)
            let hudHeight = hud.bounds.height * hudFit
            let y = appearanceConfig.captionAtBottom
                ? bottomInset + 20
                : h - topInset - 14 - hudHeight
            hud.position = CGPoint(x: (w / 2).rounded(), y: (y + hudHeight / 2).rounded())
            root.addSublayer(hud)
            hudLayer = hud
        }

        if theme.serif {
            cockpitReadouts(width: w, theme: theme).forEach { root.addSublayer($0) }
        }

        CATransaction.commit()
        if animating { addLoopAnimations() }
    }

    private func edgeMask(width w: CGFloat, height h: CGFloat, thickness t: CGFloat) -> CALayer {
        let mask = CALayer()
        mask.frame = bounds
        let specs: [(CGRect, CGPoint, CGPoint)] = [
            (CGRect(x: 0, y: h - t, width: w, height: t), CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)),
            (CGRect(x: 0, y: 0, width: w, height: t), CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)),
            (CGRect(x: 0, y: 0, width: t, height: h), CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)),
            (CGRect(x: w - t, y: 0, width: t, height: h), CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 0.5)),
        ]
        for (frame, start, end) in specs {
            let edge = CAGradientLayer()
            edge.frame = frame
            edge.startPoint = start
            edge.endPoint = end
            edge.colors = [1.0, 0.42, 0.1, 0.0].map { NSColor(white: 1, alpha: $0).cgColor }
            edge.locations = [0, 0.2, 0.6, 1]
            mask.addSublayer(edge)
        }
        return mask
    }

    /// 新面板各自的计时字体和颜色
    private func customTimerStyle() -> (NSFont, NSColor)? {
        let s = appearanceConfig.captionScale
        switch appearanceConfig.theme.layout {
        case "talisman": return (NSFont(name: "DINCondensed-Bold", size: 26 * s) ?? helvetica(18 * s), rgb(0xB81D18))
        case "scroll": return (helvetica(9.5 * s), rgb(0xF6E7C1))
        case "tarot": return (NSFont(name: "TimesNewRomanPS-BoldMT", size: 17 * s) ?? helvetica(15 * s), rgb(0xE9C46A))
        case "castbar": return (NSFont.monospacedDigitSystemFont(ofSize: 13 * s, weight: .bold), .white)
        case "pixel": return (NSFont.monospacedSystemFont(ofSize: 15 * s, weight: .bold), .white)
        default: return nil
        }
    }

    private func timerString() -> NSAttributedString {
        let s = appearanceConfig.captionScale
        let layout = appearanceConfig.theme.layout
        if let (font, color) = customTimerStyle() {
            return NSAttributedString(
                string: String(format: "%02d:%02d", elapsed / 60, elapsed % 60),
                attributes: [.font: font, .foregroundColor: color, .kern: 0.8 * s])
        }
        if layout == "title" || layout == "council" || layout == "alarm" {
            let font: NSFont, color: NSColor
            switch layout {
            case "title":
                font = NSFont(name: "TimesNewRomanPS-BoldMT", size: 15 * s) ?? helvetica(14 * s)
                color = .white
            case "council":
                font = NSFont(name: "DINCondensed-Bold", size: 30 * s) ?? helvetica(22 * s)
                color = appearanceConfig.theme.primary
            default:
                font = helvetica(11 * s)
                color = .black
            }
            return NSAttributedString(
                string: String(format: "%02d:%02d", elapsed / 60, elapsed % 60),
                attributes: [.font: font, .foregroundColor: color, .kern: 1.2 * s])
        }
        if appearanceConfig.theme.serif {
            // 驾驶舱主题：仪表式的窄体大数字，带秒后两位的占位，像活动时间倒计时
            return NSAttributedString(
                string: String(format: "%02d:%02d", elapsed / 60, elapsed % 60),
                attributes: [
                    .font: NSFont(name: "DINCondensed-Bold", size: 40 * s)
                        ?? NSFont.monospacedDigitSystemFont(ofSize: 30 * s, weight: .bold),
                    .foregroundColor: appearanceConfig.theme.primary,
                    .kern: 1.5 * s,
                ])
        }
        return NSAttributedString(
            string: String(format: "%02d:%02d", elapsed / 60, elapsed % 60),
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 14 * s, weight: .bold),
                .foregroundColor: NSColor(white: 1, alpha: 0.95),
            ])
    }

    private func textLayer(_ string: NSAttributedString) -> CATextLayer {
        let size = string.size()
        let text = CATextLayer()
        text.string = string
        text.contentsScale = scale
        text.bounds = CGRect(x: 0, y: 0, width: ceil(size.width) + 2, height: ceil(size.height))
        text.anchorPoint = .zero
        return text
    }

    private func mincho(_ size: CGFloat) -> NSFont {
        NSFont(name: "STSongti-SC-Black", size: size) ?? NSFont(name: "HiraMinProN-W6", size: size)
            ?? NSFont.systemFont(ofSize: size, weight: .heavy)
    }

    private func helvetica(_ size: CGFloat) -> NSFont {
        NSFont(name: "Helvetica-Bold", size: size) ?? NSFont.systemFont(ofSize: size, weight: .bold)
    }

    /// 驾驶舱主题专用面板：黑底、直角、反白警告块、压扁的特粗明朝体大字、
    /// 全大写 Helvetica 小字、警戒斜纹、仪表数字。
    private func buildCockpitHUD(caption: String, theme: Theme) -> CALayer {
        let s = appearanceConfig.captionScale
        let orange = theme.primary
        let red = rgb(0xFF1F3D)
        let pad = 9 * s
        let height = (66 * s).rounded()
        let inner = height - 2 * pad

        let hud = CALayer()
        hud.backgroundColor = NSColor(srgbRed: 0.02, green: 0.01, blue: 0, alpha: 0.93).cgColor
        hud.borderWidth = max(2, 1.6 * s)
        hud.borderColor = orange.cgColor
        hud.shadowColor = orange.cgColor
        hud.shadowRadius = 12 * s
        hud.shadowOpacity = 0.8
        hud.shadowOffset = .zero

        // 左侧：红底黑字的竖排「警告」，闪烁
        let blockWidth = 26 * s
        let block = CALayer()
        block.frame = CGRect(x: pad, y: pad, width: blockWidth, height: inner)
        block.backgroundColor = red.cgColor
        for (i, char) in ["警", "告"].enumerated() {
            let glyph = textLayer(NSAttributedString(
                string: char, attributes: [.font: mincho(19 * s), .foregroundColor: NSColor.black]))
            glyph.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            glyph.position = CGPoint(x: blockWidth / 2 + s, y: inner * (i == 0 ? 0.72 : 0.28))
            block.addSublayer(glyph)
        }
        hud.addSublayer(block)
        blinkLayers.append(block)
        var x = pad + blockWidth + 11 * s

        // 中间：上方一行小字，主体是压扁拉高的大字，底部警戒斜纹
        let captionString = NSMutableAttributedString(
            string: caption, attributes: [.font: mincho(28 * s), .foregroundColor: NSColor.white])
        if let latin = NSFont(name: "TimesNewRomanPS-BoldMT", size: 31 * s) {
            let text = caption as NSString
            for i in 0..<text.length where text.character(at: i) < 0x80 && text.character(at: i) != 0x20 {
                captionString.addAttribute(.font, value: latin, range: NSRange(location: i, length: 1))
            }
        }
        let captionText = textLayer(captionString)
        let squeezeX: CGFloat = 0.7, stretchY: CGFloat = 1.12
        let captionWidth = captionText.bounds.width * squeezeX

        func small(_ string: String, _ color: NSColor, size: CGFloat = 7.5) -> CATextLayer {
            textLayer(NSAttributedString(string: string, attributes: [
                .font: helvetica(size * s), .foregroundColor: color, .kern: 1.4 * s,
            ]))
        }
        let topLeft = small("VOICE LINK : ESTABLISHED", orange)
        let topRight = small("SOUND ONLY", red)
        let columnWidth = max(captionWidth, topLeft.bounds.width + 14 * s + topRight.bounds.width)

        let topY = height - pad - topLeft.bounds.height
        topLeft.position = CGPoint(x: x, y: topY)
        topRight.position = CGPoint(x: x + columnWidth - topRight.bounds.width, y: topY)
        hud.addSublayer(topLeft)
        hud.addSublayer(topRight)
        let rule = CALayer()
        rule.frame = CGRect(x: x, y: topY - 2.5 * s, width: columnWidth, height: max(1, 0.8 * s))
        rule.backgroundColor = orange.cgColor
        hud.addSublayer(rule)

        let stripeHeight = 5 * s
        let stripes = CAShapeLayer()
        stripes.frame = CGRect(x: x, y: pad, width: columnWidth, height: stripeHeight)
        stripes.masksToBounds = true
        let stripePath = CGMutablePath()
        let period = 9 * s
        var sx: CGFloat = -stripeHeight
        while sx < columnWidth {
            stripePath.move(to: CGPoint(x: sx, y: 0))
            stripePath.addLine(to: CGPoint(x: sx + period / 2, y: 0))
            stripePath.addLine(to: CGPoint(x: sx + period / 2 + stripeHeight, y: stripeHeight))
            stripePath.addLine(to: CGPoint(x: sx + stripeHeight, y: stripeHeight))
            stripePath.closeSubpath()
            sx += period
        }
        stripes.path = stripePath
        stripes.fillColor = orange.cgColor
        hud.addSublayer(stripes)

        captionText.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        let captionBottom = pad + stripeHeight, captionTop = topY - 3 * s
        let captionY = (captionBottom + captionTop) / 2 + 1.5 * s
        captionText.position = CGPoint(x: x + captionWidth / 2, y: captionY)
        captionText.setAffineTransform(CGAffineTransform(scaleX: squeezeX, y: stretchY))
        hud.addSublayer(captionText)

        // 大字右边如果有空位，放一组绿色电平条（方头、分段感）
        let barWidth = 4 * s, barGap = 3 * s, barCount = 7
        let meterWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barGap
        if columnWidth - captionWidth > meterWidth + 12 * s {
            let rest: [CGFloat] = [0.35, 0.7, 1.0, 0.55, 0.85, 0.45, 0.25]
            var bx = x + columnWidth - meterWidth
            for i in 0..<barCount {
                let bar = CALayer()
                bar.bounds = CGRect(x: 0, y: 0, width: barWidth, height: 22 * s)
                bar.position = CGPoint(x: bx + barWidth / 2, y: captionY)
                bar.backgroundColor = theme.secondary.cgColor
                bar.transform = CATransform3DMakeScale(1, rest[i], 1)
                hud.addSublayer(bar)
                eqBars.append(bar)
                bx += barWidth + barGap
            }
        }
        x += columnWidth + 11 * s

        // 分隔线
        let divider = CALayer()
        divider.frame = CGRect(x: x, y: pad, width: max(2, 1.4 * s), height: inner)
        divider.backgroundColor = orange.cgColor
        hud.addSublayer(divider)
        x += divider.frame.width + 10 * s

        // 右侧：活动时间
        let labelCN = textLayer(NSAttributedString(
            string: "活动时间", attributes: [.font: mincho(11 * s), .foregroundColor: NSColor.white]))
        let labelEN = small("ACTIVE TIME", orange, size: 6.5)
        let timer = textLayer(timerString())
        timer.bounds.size.width += 8 * s
        timerLayer = timer
        let rightWidth = max(timer.bounds.width, labelCN.bounds.width * 0.8 + 6 * s + labelEN.bounds.width)
        labelCN.anchorPoint = CGPoint(x: 0, y: 0)
        labelCN.setAffineTransform(CGAffineTransform(scaleX: 0.8, y: 1))
        labelCN.position = CGPoint(x: x, y: height - pad - labelCN.bounds.height + s)
        labelEN.position = CGPoint(x: x + labelCN.bounds.width * 0.8 + 6 * s, y: height - pad - labelEN.bounds.height - s)
        timer.position = CGPoint(x: x, y: pad - 7 * s) // DIN Condensed 的基线下方留白很大，往下压一点
        hud.addSublayer(labelCN)
        hud.addSublayer(labelEN)
        hud.addSublayer(timer)
        x += rightWidth + pad

        hud.bounds = CGRect(x: 0, y: 0, width: x.rounded(), height: height)
        hud.shadowPath = CGPath(rect: hud.bounds, transform: nil)
        return hud
    }

    /// 驾驶舱主题：屏幕下方两角的小字读数
    private func cockpitReadouts(width w: CGFloat, theme: Theme) -> [CALayer] {
        let size = 9.5 * max(1, appearanceConfig.captionScale * 0.6)
        func block(_ lines: [String], _ color: NSColor, right: Bool) -> CATextLayer {
            let style = NSMutableParagraphStyle()
            style.alignment = right ? .right : .left
            style.lineSpacing = size * 0.25
            let layer = textLayer(NSAttributedString(string: lines.joined(separator: "\n"), attributes: [
                .font: helvetica(size), .foregroundColor: color, .kern: size * 0.16, .paragraphStyle: style,
            ]))
            layer.isWrapped = true
            layer.alignmentMode = right ? .right : .left
            let inset: CGFloat = 30
            layer.position = CGPoint(x: right ? w - inset - layer.bounds.width : inset, y: 28 + bottomInset)
            return layer
        }
        return [
            block(["VOICE LINK ...... ESTABLISHED", "INPUT ........... MICROPHONE", "STATUS .......... DO NOT DISTURB"],
                  theme.primary, right: false),
            block(["PATTERN : VOICE", "HARMONICS : NORMAL", "SYNC RATIO : 400.0%"], theme.secondary, right: true),
        ]
    }

    /// 特粗宋体；其中的数字和字母换成粗衬线体，分量才对得上
    private func minchoString(_ text: String, _ size: CGFloat, _ color: NSColor) -> NSAttributedString {
        let string = NSMutableAttributedString(
            string: text, attributes: [.font: mincho(size), .foregroundColor: color])
        if let latin = NSFont(name: "TimesNewRomanPS-BoldMT", size: size * 1.1) {
            let ns = text as NSString
            for i in 0..<ns.length where ns.character(at: i) < 0x80 && ns.character(at: i) != 0x20 {
                string.addAttribute(.font, value: latin, range: NSRange(location: i, length: 1))
            }
        }
        return string
    }

    private func smallCaps(_ text: String, _ color: NSColor, _ size: CGFloat, kern: CGFloat = 1.4) -> CATextLayer {
        let s = appearanceConfig.captionScale
        return textLayer(NSAttributedString(string: text, attributes: [
            .font: helvetica(size * s), .foregroundColor: color, .kern: kern * s,
        ]))
    }

    /// 标题卡：纯黑底、白色特粗宋体，小字在左上、大字在右下，错开成 L 形
    private func buildTitleHUD(caption: String, theme: Theme) -> CALayer {
        let s = appearanceConfig.captionScale
        let pad = 13 * s
        let parts = caption.components(separatedBy: " · ")
        let first = parts.count > 1 ? parts[0] : L("语音", "Voice")
        let second = parts.count > 1 ? parts[1...].joined(separator: " · ") : caption

        let small = textLayer(minchoString(first, 22 * s, .white))
        let big = textLayer(minchoString(second, 42 * s, .white))
        let smallSqueeze: CGFloat = 0.76, bigSqueeze: CGFloat = 0.7, bigStretch: CGFloat = 1.14
        let smallWidth = small.bounds.width * smallSqueeze
        let bigWidth = big.bounds.width * bigSqueeze
        let note = smallCaps("DO NOT DISTURB", NSColor(white: 1, alpha: 0.9), 6.5, kern: 2)
        let label = smallCaps(theme.tag + ":", NSColor(white: 1, alpha: 0.9), 7.5, kern: 2)
        let timer = textLayer(timerString())
        timer.bounds.size.width += 6 * s
        timerLayer = timer

        let indent = 34 * s // 大字相对小字向右错开
        let width = (pad + max(indent + bigWidth, smallWidth, label.bounds.width + timer.bounds.width + 16 * s + note.bounds.width) + pad).rounded()
        let height = (114 * s).rounded()

        let hud = CALayer()
        hud.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        hud.backgroundColor = NSColor(white: 0, alpha: 0.96).cgColor
        hud.borderWidth = 1
        hud.borderColor = NSColor(white: 1, alpha: 0.28).cgColor
        hud.shadowColor = NSColor.black.cgColor
        hud.shadowRadius = 14 * s
        hud.shadowOpacity = 0.6
        hud.shadowOffset = .zero
        hud.shadowPath = CGPath(rect: hud.bounds, transform: nil)

        small.anchorPoint = CGPoint(x: 0, y: 1)
        small.position = CGPoint(x: pad, y: height - pad + 3 * s)
        small.setAffineTransform(CGAffineTransform(scaleX: smallSqueeze, y: 1))
        hud.addSublayer(small)

        note.position = CGPoint(x: width - pad - note.bounds.width, y: pad - 2.5 * s)
        hud.addSublayer(note)

        big.anchorPoint = CGPoint(x: 1, y: 0)
        big.position = CGPoint(x: width - pad, y: pad + 9 * s)
        big.setAffineTransform(CGAffineTransform(scaleX: bigSqueeze, y: bigStretch))
        hud.addSublayer(big)

        label.position = CGPoint(x: pad, y: pad - 3 * s)
        timer.position = CGPoint(x: pad + label.bounds.width + 2 * s, y: pad - 6.5 * s)
        hud.addSublayer(label)
        hud.addSublayer(timer)
        return hud
    }

    /// 三机表决：左边是议题，中间三台机器各自亮出结论，右边计时
    private func buildCouncilHUD(caption: String, theme: Theme) -> CALayer {
        let s = appearanceConfig.captionScale
        let orange = theme.primary, green = theme.secondary
        let pad = 9 * s
        let height = (68 * s).rounded()
        let inner = height - 2 * pad

        let hud = CALayer()
        hud.backgroundColor = NSColor(srgbRed: 0.02, green: 0.015, blue: 0, alpha: 0.93).cgColor
        hud.borderWidth = max(2, 1.6 * s)
        hud.borderColor = orange.cgColor
        hud.shadowColor = orange.cgColor
        hud.shadowRadius = 12 * s
        hud.shadowOpacity = 0.75
        hud.shadowOffset = .zero
        var x = pad + 2 * s

        // 议题
        let motion = smallCaps("MOTION : VOICE SESSION", orange, 7)
        let result = smallCaps("RESULT : 2 / 3   PENDING", green, 6.5)
        let title = textLayer(minchoString(caption, 27 * s, .white))
        let squeeze: CGFloat = 0.72
        let titleWidth = title.bounds.width * squeeze
        let columnWidth = max(titleWidth, motion.bounds.width, result.bounds.width)
        let topY = height - pad - motion.bounds.height
        motion.position = CGPoint(x: x, y: topY)
        result.position = CGPoint(x: x, y: pad)
        let rule = CALayer()
        rule.frame = CGRect(x: x, y: topY - 2.5 * s, width: columnWidth, height: max(1, 0.8 * s))
        rule.backgroundColor = orange.cgColor
        title.anchorPoint = CGPoint(x: 0, y: 0.5)
        title.position = CGPoint(x: x, y: (pad + result.bounds.height + topY - 2.5 * s) / 2 + s)
        title.setAffineTransform(CGAffineTransform(scaleX: squeeze, y: 1.1))
        [motion, result, rule, title].forEach { hud.addSublayer($0) }
        x += columnWidth + 12 * s

        // 三台机器
        let nodes: [(name: String, verdict: String, color: NSColor, pending: Bool)] = [
            ("OPUS·1", L("可决", "AYE"), green, false),
            ("SONNET·2", L("可决", "AYE"), green, false),
            ("HAIKU·3", L("审议", "TBD"), orange, true),
        ]
        let boxWidth = 46 * s
        for node in nodes {
            let box = CALayer()
            box.frame = CGRect(x: x, y: pad, width: boxWidth, height: inner)
            box.backgroundColor = node.color.cgColor
            let name = smallCaps(node.name, .black, 5.8, kern: 0.6)
            name.position = CGPoint(x: (boxWidth - name.bounds.width) / 2 + s, y: inner - name.bounds.height - 3 * s)
            let bar = CALayer()
            bar.frame = CGRect(x: 4 * s, y: inner - name.bounds.height - 5.5 * s, width: boxWidth - 8 * s, height: max(1, s))
            bar.backgroundColor = NSColor.black.cgColor
            let verdict = textLayer(minchoString(node.verdict, 18 * s, .black))
            verdict.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            verdict.position = CGPoint(x: boxWidth / 2, y: (inner - name.bounds.height - 6 * s) / 2 + s)
            verdict.setAffineTransform(CGAffineTransform(scaleX: 0.8, y: 1.1))
            [name, bar, verdict].forEach { box.addSublayer($0) }
            hud.addSublayer(box)
            if node.pending { blinkLayers.append(box) }
            x += boxWidth + 5 * s
        }
        x += 7 * s

        // 计时
        let divider = CALayer()
        divider.frame = CGRect(x: x, y: pad, width: max(2, 1.4 * s), height: inner)
        divider.backgroundColor = orange.cgColor
        hud.addSublayer(divider)
        x += divider.frame.width + 10 * s
        let tag = smallCaps(theme.tag, orange, 6.5)
        let timer = textLayer(timerString())
        timer.bounds.size.width += 8 * s
        timerLayer = timer
        tag.position = CGPoint(x: x, y: height - pad - tag.bounds.height)
        timer.position = CGPoint(x: x, y: pad - 4 * s)
        hud.addSublayer(tag)
        hud.addSublayer(timer)
        x += max(tag.bounds.width, timer.bounds.width) + pad

        hud.bounds = CGRect(x: 0, y: 0, width: x.rounded(), height: height)
        hud.shadowPath = CGPath(rect: hud.bounds, transform: nil)
        return hud
    }

    /// 红色警报：拉长的红色六边形里写黑字，两侧各一个闪烁的「警」「报」六边形
    private func buildAlarmHUD(caption: String, theme: Theme) -> CALayer {
        let s = appearanceConfig.captionScale
        let red = theme.primary
        let height = (76 * s).rounded()
        let radius = height / 3.0.squareRoot()     // 平顶正六边形：高 = √3 × 半径
        let tip = radius / 2                        // 两端尖角的水平深度
        let gap = 6 * s

        let title = textLayer(minchoString(caption, 30 * s, .black))
        let squeeze: CGFloat = 0.72
        let titleWidth = title.bounds.width * squeeze
        let top = smallCaps(theme.tag, .black, 9.5, kern: 4)
        let timer = textLayer(timerString())
        timer.bounds.size.width += 6 * s
        timerLayer = timer
        let bodyWidth = max(titleWidth, top.bounds.width) + 2 * (tip + 6 * s)
        let sideWidth = radius * 2
        let width = (sideWidth * 2 + gap * 2 + bodyWidth).rounded()

        let hud = CALayer()
        hud.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        hud.shadowColor = red.cgColor
        hud.shadowRadius = 14 * s
        hud.shadowOpacity = 0.9
        hud.shadowOffset = .zero

        func hexagon(x: CGFloat, width w: CGFloat) -> CAShapeLayer {
            let shape = CAShapeLayer()
            shape.frame = CGRect(x: x, y: 0, width: w, height: height)
            let path = CGMutablePath()
            path.addLines(between: [
                CGPoint(x: tip, y: 0), CGPoint(x: w - tip, y: 0), CGPoint(x: w, y: height / 2),
                CGPoint(x: w - tip, y: height), CGPoint(x: tip, y: height), CGPoint(x: 0, y: height / 2),
            ])
            path.closeSubpath()
            shape.path = path
            shape.fillColor = red.cgColor
            return shape
        }

        for (i, char) in ["警", "报"].enumerated() {
            let side = hexagon(x: i == 0 ? 0 : width - sideWidth, width: sideWidth)
            let glyph = textLayer(minchoString(char, 32 * s, .black))
            glyph.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            glyph.position = CGPoint(x: sideWidth / 2 + s, y: height / 2)
            side.addSublayer(glyph)
            hud.addSublayer(side)
            blinkLayers.append(side)
        }

        let body = hexagon(x: sideWidth + gap, width: bodyWidth)
        top.position = CGPoint(x: (bodyWidth - top.bounds.width) / 2 + 2 * s, y: height - top.bounds.height - 7 * s)
        title.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        title.position = CGPoint(x: bodyWidth / 2, y: height / 2 - s)
        title.setAffineTransform(CGAffineTransform(scaleX: squeeze, y: 1.1))
        timer.position = CGPoint(x: (bodyWidth - timer.bounds.width) / 2 + 3 * s, y: 5 * s)
        [top, title, timer].forEach { body.addSublayer($0) }
        hud.addSublayer(body)
        return hud
    }

    // MARK: 法术和游戏方向的面板

    /// 波浪形的边线：沿矩形四边走一圈，用正弦往里外摆
    private func wavyBorder(_ rect: CGRect, amplitude: CGFloat, wavelength: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
        ]
        var first = true
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            let length = hypot(b.x - a.x, b.y - a.y)
            // 每条边放整数个波，四个角正好落在零点上，接得上
            let waves = max(1, (length / wavelength).rounded())
            let ux = (b.x - a.x) / length, uy = (b.y - a.y) / length
            let steps = Int(length / 4)
            for step in 0..<steps {
                let d = CGFloat(step) / CGFloat(steps) * length
                let offset = amplitude * sin(d / length * waves * 2 * .pi)
                let point = CGPoint(x: a.x + ux * d - uy * offset, y: a.y + uy * d + ux * offset)
                if first { path.move(to: point); first = false } else { path.addLine(to: point) }
            }
        }
        path.closeSubpath()
        return path
    }

    /// 四角的法阵。rune：双环 + 刻度 + 六芒星；alchemy：双环 + 三角 + 内接圆 + 方框
    private func magicCircle(radius r: CGFloat, style: String, theme: Theme) -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
        let c = CGPoint(x: r, y: r)
        let path = CGMutablePath()
        func ring(_ radius: CGFloat) {
            path.addEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
        }
        func polygon(_ sides: Int, _ radius: CGFloat, rotation: CGFloat = .pi / 2) {
            for i in 0..<sides {
                let angle = rotation + CGFloat(i) * 2 * .pi / CGFloat(sides)
                let point = CGPoint(x: c.x + cos(angle) * radius, y: c.y + sin(angle) * radius)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
        ring(r - 2)
        ring(r * 0.82)
        let ticks = style == "rune" ? 24 : 12
        for i in 0..<ticks {
            let angle = CGFloat(i) * 2 * .pi / CGFloat(ticks)
            let inner = r * (i % 3 == 0 ? 0.84 : 0.9)
            path.move(to: CGPoint(x: c.x + cos(angle) * inner, y: c.y + sin(angle) * inner))
            path.addLine(to: CGPoint(x: c.x + cos(angle) * (r - 3), y: c.y + sin(angle) * (r - 3)))
        }
        if style == "rune" {
            polygon(3, r * 0.8)
            polygon(3, r * 0.8, rotation: -.pi / 2)
            ring(r * 0.4)
            ring(r * 0.12)
        } else {
            polygon(3, r * 0.8)
            ring(r * 0.4)
            polygon(4, r * 0.4, rotation: .pi / 4)
            for i in 0..<3 {
                let angle = .pi / 2 + CGFloat(i) * 2 * .pi / 3
                let p = CGPoint(x: c.x + cos(angle) * r * 0.8, y: c.y + sin(angle) * r * 0.8)
                path.addEllipse(in: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
            }
        }
        shape.path = path
        shape.fillColor = nil
        // 用饱和的主色描线，浅色背景上才看得清
        shape.strokeColor = (style == "rune" ? theme.primary : theme.secondary).cgColor
        shape.lineWidth = 2.5
        shape.opacity = 0.95
        shape.shadowColor = theme.primary.cgColor
        shape.shadowRadius = 8
        shape.shadowOpacity = 1
        shape.shadowOffset = .zero
        return shape
    }

    /// 修仙 · 符箓：黄符纸、朱砂红字，左边一枚「敕」印
    private func buildTalismanHUD(caption: String, theme: Theme) -> CALayer {
        let s = appearanceConfig.captionScale
        let red = rgb(0xB81D18), paper = rgb(0xF6D55C)
        let height = (60 * s).rounded(), pad = 12 * s
        let title = textLayer(minchoString(caption, 27 * s, red))
        let squeeze: CGFloat = 0.84
        let titleWidth = title.bounds.width * squeeze
        let tag = smallCaps(theme.tag, red, 6.5, kern: 2.6)
        let timer = textLayer(timerString())
        timer.bounds.size.width += 6 * s
        timerLayer = timer
        let seal = 38 * s
        let middle = max(titleWidth, tag.bounds.width)
        let width = (pad + seal + 12 * s + middle + 14 * s + 1.5 * s + 12 * s + timer.bounds.width + pad).rounded()

        let hud = CALayer()
        hud.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        hud.backgroundColor = paper.cgColor
        hud.borderWidth = max(2, 1.8 * s)
        hud.borderColor = red.cgColor
        hud.shadowColor = theme.primary.cgColor
        hud.shadowRadius = 16 * s
        hud.shadowOpacity = 0.95
        hud.shadowOffset = .zero
        hud.shadowPath = CGPath(rect: hud.bounds, transform: nil)
        let frame = CALayer()
        frame.frame = hud.bounds.insetBy(dx: 4.5 * s, dy: 4.5 * s)
        frame.borderWidth = max(1, 0.7 * s)
        frame.borderColor = red.withAlphaComponent(0.65).cgColor
        hud.addSublayer(frame)

        let stamp = CALayer()
        stamp.frame = CGRect(x: pad, y: (height - seal) / 2, width: seal, height: seal)
        stamp.backgroundColor = red.cgColor
        stamp.cornerRadius = 3 * s
        let glyph = textLayer(minchoString("敕", 25 * s, paper))
        glyph.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        glyph.position = CGPoint(x: seal / 2 + s, y: seal / 2)
        stamp.addSublayer(glyph)
        hud.addSublayer(stamp)

        var x = pad + seal + 12 * s
        tag.position = CGPoint(x: x + s, y: height - tag.bounds.height - 9 * s)
        title.anchorPoint = CGPoint(x: 0, y: 0.5)
        title.position = CGPoint(x: x, y: height / 2 - 5 * s)
        title.setAffineTransform(CGAffineTransform(scaleX: squeeze, y: 1.08))
        hud.addSublayer(tag)
        hud.addSublayer(title)
        x += middle + 14 * s

        let divider = CALayer()
        divider.frame = CGRect(x: x, y: 10 * s, width: max(1.5, 1.5 * s), height: height - 20 * s)
        divider.backgroundColor = red.cgColor
        hud.addSublayer(divider)
        x += divider.frame.width + 12 * s
        timer.position = CGPoint(x: x, y: (height - timer.bounds.height) / 2 - s)
        hud.addSublayer(timer)
        return hud
    }

    /// 学院 · 羊皮纸：两头带卷轴的羊皮卷，墨色手写体，右边一枚蜡封里是计时
    private func buildScrollHUD(caption: String, theme: Theme) -> CALayer {
        let s = appearanceConfig.captionScale
        let ink = rgb(0x3A2212), paper = rgb(0xEBD8AA), wood = rgb(0xA97B3F), wax = rgb(0x9E1B1B)
        let height = (58 * s).rounded(), rollWidth = 15 * s, pad = 16 * s

        let kai = NSFont(name: "STKaitiSC-Black", size: 27 * s) ?? NSFont(name: "STKaitiSC-Bold", size: 27 * s) ?? mincho(25 * s)
        let string = NSMutableAttributedString(string: caption, attributes: [.font: kai, .foregroundColor: ink])
        if let latin = NSFont(name: "Baskerville-BoldItalic", size: 27 * s) {
            let text = caption as NSString
            for i in 0..<text.length where text.character(at: i) < 0x80 && text.character(at: i) != 0x20 {
                string.addAttribute(.font, value: latin, range: NSRange(location: i, length: 1))
            }
        }
        let title = textLayer(string)
        let tag = smallCaps(theme.tag, ink.withAlphaComponent(0.6), 6, kern: 3)
        let timer = textLayer(timerString())
        timerLayer = timer
        let seal = 40 * s
        let middle = max(title.bounds.width, tag.bounds.width)
        let width = (rollWidth + pad + middle + 14 * s + seal + pad + rollWidth).rounded()

        let hud = CALayer()
        hud.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        hud.shadowColor = theme.primary.cgColor
        hud.shadowRadius = 16 * s
        hud.shadowOpacity = 0.9
        hud.shadowOffset = .zero

        let sheet = CAGradientLayer()
        sheet.frame = CGRect(x: rollWidth / 2, y: 4 * s, width: width - rollWidth, height: height - 8 * s)
        sheet.colors = [rgb(0xDCC48F).cgColor, paper.cgColor, paper.cgColor, rgb(0xDCC48F).cgColor]
        sheet.locations = [0, 0.18, 0.82, 1]
        sheet.borderWidth = max(1, 0.8 * s)
        sheet.borderColor = ink.withAlphaComponent(0.35).cgColor
        hud.addSublayer(sheet)
        for x in [0, width - rollWidth] {
            let roll = CAGradientLayer()
            roll.frame = CGRect(x: x, y: 0, width: rollWidth, height: height)
            roll.startPoint = CGPoint(x: 0, y: 0.5)
            roll.endPoint = CGPoint(x: 1, y: 0.5)
            roll.colors = [rgb(0x7A5526).cgColor, wood.cgColor, rgb(0xD9B36C).cgColor, wood.cgColor, rgb(0x7A5526).cgColor]
            roll.cornerRadius = rollWidth / 2
            roll.borderWidth = max(1, 0.8 * s)
            roll.borderColor = ink.withAlphaComponent(0.55).cgColor
            hud.addSublayer(roll)
        }

        var x = rollWidth + pad
        tag.position = CGPoint(x: x + s, y: height - tag.bounds.height - 9 * s)
        title.position = CGPoint(x: x, y: (height - title.bounds.height) / 2 - 4 * s)
        hud.addSublayer(tag)
        hud.addSublayer(title)
        x += middle + 14 * s

        let sealLayer = CALayer()
        sealLayer.frame = CGRect(x: x, y: (height - seal) / 2, width: seal, height: seal)
        sealLayer.cornerRadius = seal / 2
        sealLayer.backgroundColor = wax.cgColor
        sealLayer.borderWidth = max(2, 2 * s)
        sealLayer.borderColor = rgb(0x6E0F0F).cgColor
        let ring = CALayer()
        ring.frame = sealLayer.bounds.insetBy(dx: 4.5 * s, dy: 4.5 * s)
        ring.cornerRadius = ring.bounds.width / 2
        ring.borderWidth = max(1, 0.8 * s)
        ring.borderColor = rgb(0xF6E7C1, 0.55).cgColor
        sealLayer.addSublayer(ring)
        timer.position = CGPoint(x: (seal - timer.bounds.width) / 2 + s, y: (seal - timer.bounds.height) / 2)
        sealLayer.addSublayer(timer)
        hud.addSublayer(sealLayer)
        return hud
    }

    /// 占星 · 塔罗：深蓝底、金色双线框的牌面，左边一颗慢慢转的星
    private func buildTarotHUD(caption: String, theme: Theme) -> CALayer {
        let s = appearanceConfig.captionScale
        let gold = rgb(0xE9C46A), navy = rgb(0x0C1136, 0.95)
        let height = (60 * s).rounded(), pad = 18 * s
        let title = textLayer(minchoString(caption, 26 * s, gold))
        let squeeze: CGFloat = 0.88
        let titleWidth = title.bounds.width * squeeze
        let tag = smallCaps(theme.tag, gold.withAlphaComponent(0.85), 6.5, kern: 3)
        let timer = textLayer(timerString())
        timer.bounds.size.width += 4 * s
        timerLayer = timer
        let star = textLayer(NSAttributedString(string: "✦", attributes: [
            .font: NSFont.systemFont(ofSize: 24 * s, weight: .bold), .foregroundColor: gold,
        ]))
        let middle = max(titleWidth, tag.bounds.width)
        let width = (pad + star.bounds.width + 12 * s + middle + 14 * s + 1 + 12 * s + timer.bounds.width + pad).rounded()

        let hud = CALayer()
        hud.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        hud.backgroundColor = navy.cgColor
        hud.cornerRadius = 7 * s
        hud.borderWidth = max(1.5, 1.6 * s)
        hud.borderColor = gold.cgColor
        hud.shadowColor = theme.primary.cgColor
        hud.shadowRadius = 18 * s
        hud.shadowOpacity = 1
        hud.shadowOffset = .zero
        hud.shadowPath = CGPath(roundedRect: hud.bounds, cornerWidth: 7 * s, cornerHeight: 7 * s, transform: nil)
        let frame = CALayer()
        frame.frame = hud.bounds.insetBy(dx: 5 * s, dy: 5 * s)
        frame.cornerRadius = 3.5 * s
        frame.borderWidth = max(1, 0.7 * s)
        frame.borderColor = gold.withAlphaComponent(0.55).cgColor
        hud.addSublayer(frame)

        var x = pad
        star.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        star.position = CGPoint(x: x + star.bounds.width / 2, y: height / 2)
        hud.addSublayer(star)
        spinLayers.append(star)
        x += star.bounds.width + 12 * s
        tag.position = CGPoint(x: x + s, y: height - tag.bounds.height - 10 * s)
        title.anchorPoint = CGPoint(x: 0, y: 0.5)
        title.position = CGPoint(x: x, y: height / 2 - 5 * s)
        title.setAffineTransform(CGAffineTransform(scaleX: squeeze, y: 1.06))
        hud.addSublayer(tag)
        hud.addSublayer(title)
        x += middle + 14 * s
        let divider = CALayer()
        divider.frame = CGRect(x: x, y: 13 * s, width: 1, height: height - 26 * s)
        divider.backgroundColor = gold.withAlphaComponent(0.6).cgColor
        hud.addSublayer(divider)
        x += 1 + 12 * s
        timer.position = CGPoint(x: x, y: (height - timer.bounds.height) / 2)
        hud.addSublayer(timer)
        return hud
    }

    /// 读条 · 网游施法：左边技能图标，右边一根会走的施法条，提示语压在条上
    private func buildCastBarHUD(caption: String, theme: Theme) -> CALayer {
        let s = appearanceConfig.captionScale
        let blue = theme.primary, gold = theme.secondary
        let height = (52 * s).rounded(), icon = 40 * s, pad = 6 * s, barHeight = 30 * s

        let title = textLayer(NSAttributedString(string: caption, attributes: [
            .font: NSFont.systemFont(ofSize: 18 * s, weight: .heavy), .foregroundColor: NSColor.white, .kern: 0.6 * s,
        ]))
        title.shadowColor = NSColor.black.cgColor
        title.shadowRadius = 2 * s
        title.shadowOpacity = 1
        title.shadowOffset = CGSize(width: 0, height: -s)
        let timer = textLayer(timerString())
        timerLayer = timer
        let barWidth = max(title.bounds.width + timer.bounds.width + 64 * s, 300 * s)
        let width = (pad + icon + 8 * s + barWidth + pad + 5 * s).rounded()

        let hud = CALayer()
        hud.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        hud.backgroundColor = NSColor(srgbRed: 0.03, green: 0.04, blue: 0.08, alpha: 0.9).cgColor
        hud.cornerRadius = 6 * s
        hud.borderWidth = max(1.5, 1.5 * s)
        hud.borderColor = gold.cgColor
        hud.shadowColor = blue.cgColor
        hud.shadowRadius = 16 * s
        hud.shadowOpacity = 0.95
        hud.shadowOffset = .zero
        hud.shadowPath = CGPath(roundedRect: hud.bounds, cornerWidth: 6 * s, cornerHeight: 6 * s, transform: nil)

        // 技能图标：小方块里几根音波条
        let slot = CALayer()
        slot.frame = CGRect(x: pad, y: (height - icon) / 2, width: icon, height: icon)
        slot.backgroundColor = rgb(0x10233F).cgColor
        slot.cornerRadius = 4 * s
        slot.borderWidth = max(1, 1.2 * s)
        slot.borderColor = gold.cgColor
        let rest: [CGFloat] = [0.5, 0.9, 0.65, 1.0]
        let barW = 3.5 * s, gap = 3 * s
        let total = CGFloat(rest.count) * barW + CGFloat(rest.count - 1) * gap
        for (i, value) in rest.enumerated() {
            let bar = CALayer()
            bar.bounds = CGRect(x: 0, y: 0, width: barW, height: 20 * s)
            bar.position = CGPoint(x: (icon - total) / 2 + barW / 2 + CGFloat(i) * (barW + gap), y: icon / 2)
            bar.cornerRadius = barW / 2
            bar.backgroundColor = gold.cgColor
            bar.transform = CATransform3DMakeScale(1, value, 1)
            slot.addSublayer(bar)
            eqBars.append(bar)
        }
        hud.addSublayer(slot)

        // 施法条
        let track = CALayer()
        track.frame = CGRect(x: pad + icon + 8 * s, y: (height - barHeight) / 2, width: barWidth, height: barHeight)
        track.backgroundColor = rgb(0x0A1424).cgColor
        track.cornerRadius = 3 * s
        track.borderWidth = max(1, 0.8 * s)
        track.borderColor = NSColor(white: 1, alpha: 0.28).cgColor
        track.masksToBounds = true
        let fill = CAGradientLayer()
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.bounds = CGRect(x: 0, y: 0, width: barWidth, height: barHeight)
        fill.position = CGPoint(x: 0, y: barHeight / 2)
        fill.startPoint = CGPoint(x: 0, y: 0.5)
        fill.endPoint = CGPoint(x: 1, y: 0.5)
        let deep = blue.blended(withFraction: 0.45, of: .black) ?? blue
        let bright = blue.blended(withFraction: 0.6, of: .white) ?? blue
        fill.colors = [deep.cgColor, blue.cgColor, bright.cgColor]
        fill.locations = [0, 0.8, 1]
        fill.transform = CATransform3DMakeScale(0.64, 1, 1)
        track.addSublayer(fill)
        castFill = fill
        let gloss = CALayer()
        gloss.frame = CGRect(x: 0, y: barHeight * 0.55, width: barWidth, height: barHeight * 0.45)
        gloss.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
        track.addSublayer(gloss)
        title.position = CGPoint(x: 12 * s, y: (barHeight - title.bounds.height) / 2)
        timer.position = CGPoint(x: barWidth - timer.bounds.width - 10 * s, y: (barHeight - timer.bounds.height) / 2)
        track.addSublayer(title)
        track.addSublayer(timer)
        hud.addSublayer(track)
        return hud
    }

    /// 像素 · 勇者：老式 RPG 对话框，黑底白色双线框，右下角闪烁的 ▼
    private func buildPixelHUD(caption: String, theme: Theme) -> CALayer {
        let s = appearanceConfig.captionScale
        let height = (60 * s).rounded(), pad = 18 * s
        let mono = NSFont.monospacedSystemFont(ofSize: 20 * s, weight: .bold)
        let title = textLayer(NSAttributedString(string: caption, attributes: [
            .font: mono, .foregroundColor: NSColor.white, .kern: 1.2 * s,
        ]))
        let cursor = textLayer(NSAttributedString(string: "▶", attributes: [
            .font: NSFont.systemFont(ofSize: 13 * s, weight: .bold), .foregroundColor: theme.primary,
        ]))
        let tag = textLayer(NSAttributedString(string: theme.tag, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 9 * s, weight: .bold), .foregroundColor: theme.secondary, .kern: 2 * s,
        ]))
        let timer = textLayer(timerString())
        timerLayer = timer
        let more = textLayer(NSAttributedString(string: "▼", attributes: [
            .font: NSFont.systemFont(ofSize: 9 * s, weight: .bold), .foregroundColor: NSColor.white,
        ]))
        let right = max(tag.bounds.width, timer.bounds.width)
        let width = (pad + cursor.bounds.width + 9 * s + title.bounds.width + 22 * s + right + pad + 6 * s).rounded()

        let hud = CALayer()
        hud.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        hud.backgroundColor = NSColor.black.cgColor
        hud.borderWidth = max(3, 3 * s)
        hud.borderColor = NSColor.white.cgColor
        hud.shadowColor = theme.primary.cgColor
        hud.shadowRadius = 14 * s
        hud.shadowOpacity = 0.9
        hud.shadowOffset = .zero
        hud.shadowPath = CGPath(rect: hud.bounds, transform: nil)
        let frame = CALayer()
        frame.frame = hud.bounds.insetBy(dx: 6 * s, dy: 6 * s)
        frame.borderWidth = max(1, 1.2 * s)
        frame.borderColor = NSColor.white.cgColor
        hud.addSublayer(frame)

        var x = pad
        cursor.position = CGPoint(x: x, y: (height - cursor.bounds.height) / 2)
        hud.addSublayer(cursor)
        x += cursor.bounds.width + 9 * s
        title.position = CGPoint(x: x, y: (height - title.bounds.height) / 2)
        hud.addSublayer(title)
        x += title.bounds.width + 22 * s
        let stack = tag.bounds.height + timer.bounds.height - s
        let y0 = (height - stack) / 2
        timer.position = CGPoint(x: x, y: y0)
        tag.position = CGPoint(x: x, y: y0 + timer.bounds.height - s)
        hud.addSublayer(timer)
        hud.addSublayer(tag)
        more.position = CGPoint(x: width - pad - more.bounds.width + 6 * s, y: 8.5 * s)
        hud.addSublayer(more)
        blinkLayers.append(more)
        return hud
    }


    private func buildHUD(caption: String, theme: Theme) -> CALayer {
        switch theme.layout {
        case "cockpit": return buildCockpitHUD(caption: caption, theme: theme)
        case "title": return buildTitleHUD(caption: caption, theme: theme)
        case "council": return buildCouncilHUD(caption: caption, theme: theme)
        case "alarm": return buildAlarmHUD(caption: caption, theme: theme)
        case "talisman": return buildTalismanHUD(caption: caption, theme: theme)
        case "scroll": return buildScrollHUD(caption: caption, theme: theme)
        case "tarot": return buildTarotHUD(caption: caption, theme: theme)
        case "castbar": return buildCastBarHUD(caption: caption, theme: theme)
        case "pixel": return buildPixelHUD(caption: caption, theme: theme)
        default: break
        }
        let s = appearanceConfig.captionScale // 所有尺寸按同一比例放大
        let height: CGFloat = (46 * s).rounded()
        let padX: CGFloat = 18 * s

        let captionFont = theme.serif
            ? NSFont(name: "STSongti-SC-Black", size: 23 * s) ?? NSFont(name: "HiraMinProN-W6", size: 23 * s)
                ?? NSFont.systemFont(ofSize: 20 * s, weight: .heavy)
            : NSFont.systemFont(ofSize: 20 * s, weight: .heavy)
        let tagFont = theme.serif
            ? NSFont(name: "Helvetica-Bold", size: 9 * s) ?? NSFont.monospacedSystemFont(ofSize: 9 * s, weight: .bold)
            : NSFont.monospacedSystemFont(ofSize: 9 * s, weight: .bold)
        let captionString = NSMutableAttributedString(
            string: caption,
            attributes: [
                .font: captionFont,
                .foregroundColor: NSColor.white,
                .kern: (theme.serif ? 0 : 1.0) * s,
            ])
        if theme.serif, let latin = NSFont(name: "TimesNewRomanPS-BoldMT", size: 25 * s) {
            // 宋体自带的数字和字母太细，换成粗衬线体，和汉字的分量对齐
            let text = caption as NSString
            for i in 0..<text.length where text.character(at: i) < 0x80 && text.character(at: i) != 0x20 {
                captionString.addAttribute(.font, value: latin, range: NSRange(location: i, length: 1))
            }
        }
        let captionText = textLayer(captionString)
        // 驾驶舱主题：把字横向压扁，像片头字幕卡
        let squeeze: CGFloat = theme.serif ? 0.8 : 1
        let captionWidth = captionText.bounds.width * squeeze
        let tagText = textLayer(NSAttributedString(
            string: theme.tag,
            attributes: [
                .font: tagFont,
                .foregroundColor: theme.primary,
                .kern: 1.8 * s,
            ]))
        let timer = textLayer(timerString())
        timerLayer = timer

        let barWidth: CGFloat = 3.5 * s, barGap: CGFloat = 3 * s, barCount = 5
        let eqWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barGap
        let rightWidth = max(tagText.bounds.width, timer.bounds.width + 10 * s)
        let gap = 13 * s
        let width = (padX + eqWidth + gap + captionWidth + gap + 1 + gap + rightWidth + padX - 4 * s).rounded()

        let hud = CALayer()
        hud.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let radius: CGFloat = theme.serif ? 0 : (theme.sharpHUD ? 8 * s : height / 2)
        hud.cornerRadius = radius
        hud.backgroundColor = NSColor(srgbRed: 0.04, green: 0.04, blue: 0.07, alpha: 0.86).cgColor
        hud.borderWidth = max(1.5, 1.2 * s)
        hud.borderColor = theme.primary.cgColor
        hud.shadowColor = theme.primary.cgColor
        hud.shadowRadius = 16 * s
        hud.shadowOpacity = 0.9
        hud.shadowOffset = .zero
        hud.shadowPath = CGPath(roundedRect: hud.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // 音波条
        var x = padX
        let rest: [CGFloat] = [0.45, 0.85, 0.6, 1.0, 0.4]
        for i in 0..<barCount {
            let bar = CALayer()
            bar.bounds = CGRect(x: 0, y: 0, width: barWidth, height: 20 * s)
            bar.position = CGPoint(x: x + barWidth / 2, y: height / 2)
            bar.cornerRadius = barWidth / 2
            bar.backgroundColor = theme.secondary.cgColor
            bar.transform = CATransform3DMakeScale(1, rest[i], 1)
            hud.addSublayer(bar)
            eqBars.append(bar)
            x += barWidth + barGap
        }
        x += gap - barGap

        // 提示语：略带倾斜，像游戏里的技能名
        captionText.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        captionText.position = CGPoint(
            x: x + captionWidth / 2, y: height / 2)
        captionText.setAffineTransform(theme.serif
            ? CGAffineTransform(scaleX: squeeze, y: 1)
            : CGAffineTransform(a: 1, b: 0, c: 0.14, d: 1, tx: 0, ty: 0))
        hud.addSublayer(captionText)
        x += captionWidth + gap

        let divider = CALayer()
        divider.frame = CGRect(x: x, y: 11 * s, width: 1, height: height - 22 * s)
        divider.backgroundColor = NSColor(white: 1, alpha: 0.22).cgColor
        hud.addSublayer(divider)
        x += 1 + gap

        // 右侧：小标签在上，计时在下
        let stack = tagText.bounds.height + timer.bounds.height - 2 * s
        let y0 = ((height - stack) / 2).rounded()
        timer.position = CGPoint(x: x, y: y0)
        tagText.position = CGPoint(x: x, y: y0 + timer.bounds.height - 2 * s)
        hud.addSublayer(timer)
        hud.addSublayer(tagText)

        return hud
    }

    // MARK: 动画

    private func loop(_ keyPath: String, from: Any, to: Any, duration: Double, autoreverses: Bool, ease: Bool = true) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.autoreverses = autoreverses
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: ease ? .easeInEaseOut : .linear)
        return animation
    }

    private func addLoopAnimations() {
        let theme = appearanceConfig.theme
        baseLayer?.add(loop("opacity", from: 0.62, to: 0.24, duration: theme.pulse, autoreverses: true), forKey: "breathe")
        cometLayer?.add(loop("transform.rotation.z", from: 0, to: 2 * Double.pi, duration: 7, autoreverses: false, ease: false), forKey: "spin")
        if let dash = theme.dash, let line = lineLayer {
            let period = dash.reduce(0) { $0 + $1.doubleValue }
            line.add(loop("lineDashPhase", from: 0, to: -period, duration: period / 40, autoreverses: false, ease: false), forKey: "march")
        }
        for layer in blinkLayers {
            // 硬切的闪烁，不做渐变，像老式终端
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = [1, 1, 0.12, 0.12]
            blink.keyTimes = [0, 0.6, 0.6, 1]
            blink.calculationMode = .discrete
            blink.duration = 0.9
            blink.repeatCount = .infinity
            layer.add(blink, forKey: "blink")
        }
        hexFillLayer?.add(loop("opacity", from: 1, to: 0.15, duration: theme.pulse / 2, autoreverses: true), forKey: "alert")
        bracketLayer?.add(loop("opacity", from: 1, to: 0.5, duration: theme.pulse / 2, autoreverses: true), forKey: "blink")
        for (i, layer) in spinLayers.enumerated() {
            let direction: Double = i % 2 == 0 ? 1 : -1
            layer.add(loop("transform.rotation.z", from: 0, to: direction * 2 * Double.pi, duration: 22, autoreverses: false, ease: false), forKey: "spin")
        }
        // 施法条：3 秒读满一次，循环
        castFill?.add(loop("transform.scale.x", from: 0.02, to: 1, duration: 3, autoreverses: false, ease: false), forKey: "cast")
        let durations = [0.42, 0.31, 0.5, 0.36, 0.45]
        for (i, bar) in eqBars.enumerated() {
            bar.add(loop("transform.scale.y", from: 0.22, to: 1.0, duration: durations[i % durations.count], autoreverses: true), forKey: "eq")
        }
    }

    private func playEntrance() {
        guard let hud = hudLayer else { return }
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = 0.55 * hudFit
        spring.toValue = hudFit
        spring.damping = 11
        spring.initialVelocity = 4
        spring.duration = spring.settlingDuration
        hud.add(spring, forKey: "pop")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.25
        hud.add(fade, forKey: "fade")
    }

    /// 四角星 ✦
    private static let starImage: CGImage? = {
        let size: CGFloat = 28
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let path = NSBezierPath()
            for i in 0..<8 {
                let angle = CGFloat(i) * .pi / 4
                let radius = i % 2 == 0 ? size / 2 : size * 0.09
                let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                if i == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            path.close()
            NSColor.white.setFill()
            path.fill()
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }()
}

// MARK: - 覆盖窗口（每块屏幕一个，鼠标穿透）

final class OverlayController {
    private var windows: [(window: NSWindow, screen: NSScreen)] = []
    private(set) var isVisible = false
    private var config = Appearance()

    init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        rebuild()
    }

    @objc private func screensChanged() { rebuild() }

    /// 设置（显示在哪块屏幕、共享时是否隐藏）改动后重建窗口
    func reload() { rebuild() }

    /// 显示器的持久标识：重启、重新插拔后不变
    static func identifier(of screen: NSScreen) -> String {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
        else { return screen.localizedName }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// 按设置项 glowScreen 选出要亮的屏幕："all" 全部、"main" 带菜单栏的主屏幕、其余是某块显示器的标识。
    /// 选中的那块不在（比如拔掉了）就退回全部，不能让光效消失。
    static func targetScreens() -> [NSScreen] {
        let all = NSScreen.screens
        let choice = UserDefaults.standard.string(forKey: "glowScreen") ?? "all"
        if choice == "main", let first = all.first { return [first] }
        if choice != "all", let match = all.first(where: { identifier(of: $0) == choice }) { return [match] }
        return all
    }

    func configure(_ config: Appearance) {
        self.config = config
        for (window, screen) in windows { apply(to: window, screen: screen) }
    }

    func setElapsed(_ seconds: Int) {
        for (window, _) in windows { (window.contentView as? GlowView)?.setElapsed(seconds) }
    }

    private func apply(to window: NSWindow, screen: NSScreen) {
        // 顶部避开菜单栏和刘海，底部避开程序坞
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        let top = max(menuBar, screen.safeAreaInsets.top)
        let bottom = screen.visibleFrame.minY - screen.frame.minY
        (window.contentView as? GlowView)?.configure(config, topInset: top, bottomInset: bottom)
    }

    private func rebuild() {
        windows.forEach { $0.window.orderOut(nil) }
        // 默认不让光效进入屏幕共享、录屏和截图（自己屏幕上照常显示）
        let hidden = UserDefaults.standard.object(forKey: "hideFromCapture") as? Bool ?? true
        windows = Self.targetScreens().map { screen in
            let window = NSWindow(
                contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.setFrame(screen.frame, display: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true // 鼠标点击直接穿透到下面的窗口
            window.isReleasedWhenClosed = false
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.sharingType = hidden ? .none : .readOnly
            window.alphaValue = 0
            window.contentView = GlowView(frame: NSRect(origin: .zero, size: screen.frame.size))
            apply(to: window, screen: screen)
            return (window, screen)
        }
        if isVisible {
            isVisible = false
            setVisible(true)
        }
    }

    func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        for (window, screen) in windows {
            guard let view = window.contentView as? GlowView else { continue }
            if visible {
                apply(to: window, screen: screen)
                view.startAnimating()
                window.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.5
                    window.animator().alphaValue = 1
                }
            } else {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.35
                    window.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    guard let self, !self.isVisible else { return }
                    view.stopAnimating()
                    window.orderOut(nil)
                })
            }
        }
    }
}

// MARK: - 菜单栏应用

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private var statusItem: NSStatusItem!
    private var overlay: OverlayController!
    private var timer: Timer?
    private var users: [MicUser] = []
    private var lastActiveAt: Date?
    private var previewUntil: Date?
    private var sessionStart: Date?
    /// 用户手动关掉了这一次的光效：麦克风停用前不再显示，下次语音照常触发
    private var dismissed = false
    private var sessionTheme = themes[0]
    private var iconKey = ""
    private var sessionCaption: String?
    private let forcePreview = CommandLine.arguments.contains("--preview")

    private var intensities: [(title: String, thickness: CGFloat)] { [
        (L("柔和", "Soft"), 26), (L("标准", "Standard"), 44), (L("醒目", "Bold"), 72),
    ] }
    private let holdOptions: [Int] = [0, 3, 10, 20, 30, 60]
    private var captionSizes: [(title: String, scale: CGFloat)] { [
        (L("标准", "Standard"), 1.0), (L("大", "Large"), 1.5), (L("特大", "Extra large"), 2.0), (L("巨大", "Huge"), 2.6),
    ] }

    private var intensityIndex: Int {
        get { min(max(defaults.integer(forKey: "intensity"), 0), intensities.count - 1) }
        set { defaults.set(newValue, forKey: "intensity") }
    }
    private var captionSizeIndex: Int {
        get { min(max(defaults.integer(forKey: "captionSize"), 0), captionSizes.count - 1) }
        set { defaults.set(newValue, forKey: "captionSize") }
    }
    private var holdSeconds: Int {
        get { defaults.integer(forKey: "holdSeconds") }
        set { defaults.set(newValue, forKey: "holdSeconds") }
    }
    private var paused: Bool {
        get { defaults.bool(forKey: "paused") }
        set { defaults.set(newValue, forKey: "paused") }
    }
    /// 主题 id，或 "random"（每次语音随机一个）
    private var themeID: String {
        get { defaults.string(forKey: "themeID") ?? themes[0].id }
        set { defaults.set(newValue, forKey: "themeID") }
    }
    /// "random"（跟随主题随机）、"fixed"（固定一句）、"none"（不显示）
    private var captionMode: String {
        get { defaults.string(forKey: "captionMode") ?? "random" }
        set { defaults.set(newValue, forKey: "captionMode") }
    }
    private var captionText: String {
        get { defaults.string(forKey: "captionText") ?? "" }
        set { defaults.set(newValue, forKey: "captionText") }
    }
    private var captionAtBottom: Bool {
        get { defaults.bool(forKey: "captionAtBottom") }
        set { defaults.set(newValue, forKey: "captionAtBottom") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["intensity": 1, "holdSeconds": 0, "captionSize": 2])

        overlay = OverlayController()
        pickAppearance()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // 也可以从命令行关闭：Chantlight --dismiss（方便绑定快捷键）
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(dismiss), name: dismissNotification, object: nil)

        let timer = Timer(timeInterval: 0.25, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    /// 按当前设置选出本次要用的主题和提示语（随机项在这里抽）
    private func pickAppearance() {
        sessionTheme = themes.first { $0.id == themeID } ?? themes.randomElement()!
        switch captionMode {
        case "none": sessionCaption = nil
        case "fixed": sessionCaption = captionText.isEmpty ? sessionTheme.captions[0] : captionText
        default: sessionCaption = sessionTheme.captions.randomElement()
        }
        overlay.configure(Appearance(
            theme: sessionTheme, caption: sessionCaption,
            thickness: intensities[intensityIndex].thickness, captionAtBottom: captionAtBottom,
            captionScale: captionSizes[captionSizeIndex].scale))
    }

    @objc private func tick() {
        let now = Date()
        users = MicMonitor.currentUsers()
        if !users.isEmpty { lastActiveAt = now }

        let live = !users.isEmpty
        if dismissed && !live {
            // 这一次语音结束了，解除"手动关闭"，也不再补保持时间
            dismissed = false
            lastActiveAt = nil
        }
        let holding = lastActiveAt.map { now.timeIntervalSince($0) < Double(holdSeconds) } ?? false
        let previewing = forcePreview || (previewUntil.map { $0 > now } ?? false)
        let show = previewing || (!paused && !dismissed && (live || holding))

        if show && !overlay.isVisible {
            // 新的一次语音：重新计时，随机项重新抽
            sessionStart = now
            pickAppearance()
            overlay.setElapsed(0)
        }
        overlay.setVisible(show)
        if show, let start = sessionStart {
            overlay.setElapsed(Int(now.timeIntervalSince(start)))
        }

        // 自己的标志：待机是线框，亮灯时变成当前主题色的实心徽章，暂停时画斜线
        let state: Logo.State = paused ? .paused : (show ? .active : .idle)
        let key = "\(state)-\(sessionTheme.id)"
        if key != iconKey {
            iconKey = key
            let image = Logo.menuBar(state, color: sessionTheme.primary)
            image.accessibilityDescription = L("声人勿近", "Chantlight")
            statusItem.button?.image = image
        }
    }

    // 每次打开菜单时重建，保证状态是最新的
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status: String
        if paused {
            status = L("已暂停检测", "Detection paused")
        } else if dismissed {
            status = L("本次光效已关闭，下次语音恢复", "Dismissed for this session")
        } else if !users.isEmpty {
            let names = Array(Set(users.map(\.displayName))).sorted().joined(separator: L("、", ", "))
            status = L("正在使用麦克风：\(names)", "Microphone in use: \(names)")
        } else if overlay.isVisible {
            status = L("麦克风刚关闭，光效保持中", "Mic just closed, holding the glow")
        } else {
            status = L("麦克风未使用", "Microphone not in use")
        }
        menu.addItem(header(status))
        if overlay.isVisible {
            menu.addItem(item(L("立即关闭光效", "Dismiss Now"), #selector(dismiss)))
        }
        menu.addItem(.separator())

        menu.addItem(item(L("预览（5 秒）", "Preview (5 s)"), #selector(preview)))

        // 主题
        let themeMenu = NSMenu()
        for theme in themes {
            let entry = item(theme.name, #selector(pickTheme(_:)))
            entry.representedObject = theme.id
            entry.state = theme.id == themeID ? .on : .off
            themeMenu.addItem(entry)
        }
        themeMenu.addItem(.separator())
        let randomTheme = item(L("每次语音随机一个", "Random Each Session"), #selector(pickTheme(_:)))
        randomTheme.representedObject = "random"
        randomTheme.state = themeID == "random" ? .on : .off
        themeMenu.addItem(randomTheme)
        menu.addItem(submenu(L("主题", "Theme"), themeMenu))

        // 提示语
        let captionMenu = NSMenu()
        let randomCaption = item(L("随机（跟随主题）", "Random (Follow Theme)"), #selector(pickRandomCaption))
        randomCaption.state = captionMode == "random" ? .on : .off
        captionMenu.addItem(randomCaption)
        captionMenu.addItem(.separator())
        // 每个主题一个子菜单；选了哪个主题下的句子，主题也跟着切过去
        for theme in themes {
            let sub = NSMenu()
            var holdsCurrent = false
            for caption in theme.captions {
                let entry = item(caption, #selector(pickCaption(_:)))
                entry.representedObject = caption
                let current = captionMode == "fixed" && captionText == caption
                entry.state = current ? .on : .off
                holdsCurrent = holdsCurrent || current
                sub.addItem(entry)
            }
            let parent = submenu(theme.name, sub)
            parent.state = holdsCurrent ? .on : .off
            captionMenu.addItem(parent)
        }
        captionMenu.addItem(.separator())
        let isCustom = captionMode == "fixed" && !themes.contains { $0.captions.contains(captionText) }
        let custom = item(isCustom ? L("自定义：\(captionText)", "Custom: \(captionText)") : L("自定义…", "Custom…"), #selector(customCaption))
        custom.state = isCustom ? .on : .off
        captionMenu.addItem(custom)
        let none = item(L("不显示提示语", "No Caption"), #selector(hideCaption))
        none.state = captionMode == "none" ? .on : .off
        captionMenu.addItem(none)
        menu.addItem(submenu(L("提示语", "Caption"), captionMenu))

        let positionMenu = NSMenu()
        for (title, bottom) in [(L("屏幕顶部", "Top of Screen"), false), (L("屏幕底部", "Bottom of Screen"), true)] {
            let entry = item(title, #selector(pickPosition(_:)))
            entry.tag = bottom ? 1 : 0
            entry.state = captionAtBottom == bottom ? .on : .off
            positionMenu.addItem(entry)
        }
        menu.addItem(submenu(L("提示语位置", "Caption Position"), positionMenu))

        // 显示在哪块屏幕
        let screenMenu = NSMenu()
        let screenChoice = defaults.string(forKey: "glowScreen") ?? "all"
        let screens = NSScreen.screens
        let known = screens.map { OverlayController.identifier(of: $0) }
        // 选过的那块屏幕现在不在：实际退回了全部屏幕，菜单也照实打勾
        let effective = screenChoice == "all" || screenChoice == "main" || known.contains(screenChoice) ? screenChoice : "all"
        for (title, code) in [(L("所有屏幕", "All Screens"), "all"), (L("仅主屏幕（有菜单栏的那块）", "Main Screen Only (with the menu bar)"), "main")] {
            let entry = item(title, #selector(pickScreen(_:)))
            entry.representedObject = code
            entry.state = effective == code ? .on : .off
            screenMenu.addItem(entry)
        }
        if screens.count > 1 {
            screenMenu.addItem(.separator())
            for (i, screen) in screens.enumerated() {
                let entry = item(L("仅 \(screen.localizedName)", "\(screen.localizedName) Only"), #selector(pickScreen(_:)))
                entry.representedObject = known[i]
                entry.state = effective == known[i] ? .on : .off
                screenMenu.addItem(entry)
            }
        }
        menu.addItem(submenu(L("显示屏幕", "Show On"), screenMenu))

        let hideItem = item(L("屏幕共享和录屏时隐藏", "Hide from Screen Sharing and Recording"), #selector(toggleHideFromCapture))
        hideItem.state = (defaults.object(forKey: "hideFromCapture") as? Bool ?? true) ? .on : .off
        menu.addItem(hideItem)

        let sizeMenu = NSMenu()
        for (i, option) in captionSizes.enumerated() {
            let entry = item(option.title, #selector(pickCaptionSize(_:)))
            entry.tag = i
            entry.state = i == captionSizeIndex ? .on : .off
            sizeMenu.addItem(entry)
        }
        menu.addItem(submenu(L("提示语大小", "Caption Size"), sizeMenu))

        let intensityMenu = NSMenu()
        for (i, option) in intensities.enumerated() {
            let entry = item(option.title, #selector(pickIntensity(_:)))
            entry.tag = i
            entry.state = i == intensityIndex ? .on : .off
            intensityMenu.addItem(entry)
        }
        menu.addItem(submenu(L("光效强度", "Glow Intensity"), intensityMenu))

        let holdMenu = NSMenu()
        for seconds in holdOptions {
            let entry = item(seconds == 0 ? L("立即消失", "Off Immediately") : L("\(seconds) 秒", "\(seconds) s"), #selector(pickHold(_:)))
            entry.tag = seconds
            entry.state = seconds == holdSeconds ? .on : .off
            holdMenu.addItem(entry)
        }
        menu.addItem(submenu(L("麦克风关闭后保持", "Hold After Mic Closes"), holdMenu))

        menu.addItem(.separator())
        let pauseItem = item(L("暂停检测", "Pause Detection"), #selector(togglePause))
        pauseItem.state = paused ? .on : .off
        menu.addItem(pauseItem)

        // 语言：标题两种语言都写上，换错了也能找回来
        let languageMenu = NSMenu()
        let chosenLanguage = defaults.string(forKey: "language") ?? "system"
        for (title, code) in [(L("跟随系统", "Follow System"), "system"), ("中文", "zh"), ("English", "en")] {
            let entry = item(title, #selector(pickLanguage(_:)))
            entry.representedObject = code
            entry.state = code == chosenLanguage ? .on : .off
            languageMenu.addItem(entry)
        }
        menu.addItem(submenu("语言 / Language", languageMenu))

        let loginItem = item(L("登录时自动启动", "Launch at Login"), #selector(toggleLogin))
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())
        menu.addItem(item(L("退出声人勿近", "Quit Chantlight"), #selector(quit)))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        return entry
    }

    private func header(_ title: String) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.isEnabled = false
        return entry
    }

    private func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.submenu = menu
        return entry
    }

    /// 设置改动后：立刻套用并预览几秒
    private func applyAndPreview() {
        pickAppearance()
        preview()
    }

    /// 只关掉当前这一次；麦克风还开着也不再显示，下次语音照常触发
    @objc private func dismiss() {
        previewUntil = nil
        lastActiveAt = nil
        dismissed = !MicMonitor.currentUsers().isEmpty
        tick()
    }

    @objc private func preview() {
        dismissed = false
        previewUntil = Date().addingTimeInterval(5)
        tick()
    }

    @objc private func pickTheme(_ sender: NSMenuItem) {
        themeID = sender.representedObject as? String ?? themes[0].id
        // 固定的提示语如果是别的主题的预设句，换主题后改回"跟随主题"，免得文字和风格对不上
        // （自己写的自定义提示语不动）
        if captionMode == "fixed",
           let owner = themes.first(where: { $0.captions.contains(captionText) }), owner.id != themeID {
            captionMode = "random"
        }
        applyAndPreview()
    }

    @objc private func pickLanguage(_ sender: NSMenuItem) {
        let code = sender.representedObject as? String ?? "system"
        if code == "system" {
            defaults.removeObject(forKey: "language")
        } else {
            defaults.set(code, forKey: "language")
        }
        let oldThemes = themes
        isChinese = resolveIsChinese()
        themes = makeThemes()
        // 固定的内置提示语换成新语言里对应的那一句；自己写的自定义提示语不动
        if captionMode == "fixed" {
            for (t, theme) in oldThemes.enumerated() {
                if let c = theme.captions.firstIndex(of: captionText) {
                    captionText = themes[t].captions[c]
                    break
                }
            }
        }
        iconKey = ""
        applyAndPreview()
    }

    @objc private func pickRandomCaption() {
        captionMode = "random"
        applyAndPreview()
    }

    @objc private func pickCaption(_ sender: NSMenuItem) {
        captionMode = "fixed"
        captionText = sender.representedObject as? String ?? ""
        // 提示语是按主题分组的：选了哪个主题下的句子，主题也跟着切过去
        if let owner = themes.first(where: { $0.captions.contains(captionText) }) {
            themeID = owner.id
        }
        applyAndPreview()
    }

    @objc private func hideCaption() {
        captionMode = "none"
        applyAndPreview()
    }

    @objc private func customCaption() {
        let alert = NSAlert()
        alert.messageText = L("自定义提示语", "Custom Caption")
        alert.informativeText = L("建议 12 个字以内，路过的人一眼能看完。", "Keep it under about 24 characters so a passer-by can read it at a glance.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = captionMode == "fixed" ? captionText : ""
        field.placeholderString = L("例如：正在许愿", "For example: Making a wish")
        alert.accessoryView = field
        alert.addButton(withTitle: L("好", "OK"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        captionMode = "fixed"
        captionText = text
        applyAndPreview()
    }

    @objc private func pickScreen(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? String ?? "all", forKey: "glowScreen")
        overlay.reload()
        applyAndPreview()
    }

    @objc private func toggleHideFromCapture() {
        let current = defaults.object(forKey: "hideFromCapture") as? Bool ?? true
        defaults.set(!current, forKey: "hideFromCapture")
        overlay.reload()
        applyAndPreview()
    }

    @objc private func pickPosition(_ sender: NSMenuItem) {
        captionAtBottom = sender.tag == 1
        applyAndPreview()
    }

    @objc private func pickCaptionSize(_ sender: NSMenuItem) {
        captionSizeIndex = sender.tag
        applyAndPreview()
    }

    @objc private func pickIntensity(_ sender: NSMenuItem) {
        intensityIndex = sender.tag
        applyAndPreview()
    }

    @objc private func pickHold(_ sender: NSMenuItem) {
        holdSeconds = sender.tag
    }

    @objc private func togglePause() {
        paused.toggle()
        if paused { lastActiveAt = nil }
        tick()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = L("无法更改登录启动设置", "Could not change the launch-at-login setting")
            alert.informativeText = L("请先把「声人勿近」（Chantlight）拖到「应用程序」文件夹再试。", "Move Chantlight into the Applications folder and try again.") + "\n\n\(error.localizedDescription)"
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

// MARK: - 入口

// MARK: - 标志

/// Chantlight 的标志：一块亮着光环的屏幕，里面是三根音波条。
enum Logo {
    enum State { case idle, active, paused }

    private static func bars(in rect: CGRect) -> NSBezierPath {
        // 三根音波条：矮、高、中，宽度和间距按外框比例算
        let w = rect.width * 0.105, gap = rect.width * 0.2
        let heights: [CGFloat] = [0.28, 0.56, 0.4]
        let path = NSBezierPath()
        for (i, h) in heights.enumerated() {
            let height = rect.height * h
            let x = rect.midX + CGFloat(i - 1) * gap - w / 2
            path.appendRoundedRect(CGRect(x: x, y: rect.midY - height / 2, width: w, height: height),
                                   xRadius: w / 2, yRadius: w / 2)
        }
        return path
    }

    /// 菜单栏图标（20×18 点）
    static func menuBar(_ state: State, color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            let frame = CGRect(x: 1.5, y: 2.5, width: 17, height: 13)
            switch state {
            case .idle:
                NSColor.black.set()
                let ring = NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4)
                ring.lineWidth = 1.5
                ring.stroke()
                bars(in: frame).fill()
            case .paused:
                NSColor.black.withAlphaComponent(0.55).set()
                let ring = NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4)
                ring.lineWidth = 1.5
                ring.stroke()
                NSColor.black.set()
                let slash = NSBezierPath()
                slash.move(to: CGPoint(x: 4, y: 2))
                slash.line(to: CGPoint(x: 16, y: 16))
                slash.lineWidth = 1.6
                slash.lineCapStyle = .round
                slash.stroke()
            case .active:
                // 太暗的主题色在深色菜单栏上看不见，换成白色
                let c = color.usingColorSpace(.sRGB) ?? color
                let luma = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
                let fill = luma < 0.25 ? NSColor.white : c
                let fl = luma < 0.25 ? 1 : luma
                let badge = frame.insetBy(dx: -0.75, dy: -0.75)
                fill.set()
                NSBezierPath(roundedRect: badge, xRadius: 4.5, yRadius: 4.5).fill()
                (fl > 0.45 ? NSColor(white: 0.05, alpha: 1) : NSColor.white).set()
                bars(in: frame).fill()
            }
            return true
        }
        image.isTemplate = state != .active
        return image
    }

    /// 应用图标（1024×1024 像素）
    static func appIcon() -> NSBitmapImageRep {
        let size = 1024
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: size, height: size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let ctx = NSGraphicsContext.current!.cgContext

        // 底板：深色圆角方块
        let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
        let platePath = NSBezierPath(roundedRect: plate, xRadius: 186, yRadius: 186)
        NSGradient(colors: [rgb(0x1D1640), rgb(0x0B0818)])!.draw(in: platePath, angle: -90)

        // 光环：屏幕形状的圆角框，紫到青的渐变，外面一圈光晕
        let frame = CGRect(x: 232, y: 312, width: 560, height: 400)
        let ring = CGPath(roundedRect: frame, cornerWidth: 120, cornerHeight: 120, transform: nil)
        ctx.saveGState()
        platePath.addClip()
        for (blur, alpha) in [(90.0, 0.9), (36.0, 0.9)] {
            ctx.setShadow(offset: .zero, blur: blur, color: rgb(0x8B5CFF).withAlphaComponent(alpha).cgColor)
            ctx.setStrokeColor(rgb(0x8B5CFF).cgColor)
            ctx.setLineWidth(44)
            ctx.addPath(ring)
            ctx.strokePath()
        }
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(ring)
        ctx.setLineWidth(44)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [rgb(0xA98BFF).cgColor, rgb(0x8B5CFF).cgColor, rgb(0x3DF5FF).cgColor] as CFArray,
                                  locations: [0, 0.45, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: frame.minX, y: frame.maxY),
                               end: CGPoint(x: frame.maxX, y: frame.minY), options: [])
        ctx.restoreGState()

        // 音波条
        ctx.setShadow(offset: .zero, blur: 30, color: rgb(0x3DF5FF).withAlphaComponent(0.7).cgColor)
        NSColor.white.set()
        bars(in: frame).fill()

        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// 把三种状态的菜单栏图标放大画在深浅两条底色上，用来检查效果
    static func sheet() -> NSBitmapImageRep {
        let scale: CGFloat = 8, cell: CGFloat = 40
        let items: [(State, NSColor)] = [(.idle, .white), (.paused, .white)] + themes.map { (.active, $0.primary) }
        let w = Int(cell * CGFloat(items.count) * scale), h = Int(cell * 2 * scale)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: CGFloat(w) / scale, height: CGFloat(h) / scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for (row, dark) in [true, false].enumerated() {
            (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1)).set()
            CGRect(x: 0, y: CGFloat(row) * cell, width: rep.size.width, height: cell).fill()
            for (i, item) in items.enumerated() {
                let image = menuBar(item.0, color: item.1)
                let rect = CGRect(x: CGFloat(i) * cell + 10, y: CGFloat(row) * cell + 11, width: 20, height: 18)
                if image.isTemplate {
                    // 模板图标：系统会按菜单栏深浅染色，这里手动染
                    let tinted = NSImage(size: image.size, flipped: false) { r in
                        image.draw(in: r)
                        (dark ? NSColor.white : NSColor.black).set()
                        r.fill(using: .sourceIn)
                        return true
                    }
                    tinted.draw(in: rect)
                } else {
                    image.draw(in: rect)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}

func argument(after flag: String) -> String? {
    guard let i = CommandLine.arguments.firstIndex(of: flag), CommandLine.arguments.count > i + 1 else { return nil }
    return CommandLine.arguments[i + 1]
}

// 用法：--logo <目录>，导出应用图标 AppIcon.png 和菜单栏图标检查图 menubar.png
if let dir = argument(after: "--logo") {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try? Logo.appIcon().representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/AppIcon.png"))
    try? Logo.sheet().representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/menubar.png"))
    exit(0)
}

if CommandLine.arguments.contains("--dismiss") {
    // 通知正在运行的 Chantlight 关掉当前这一次光效
    DistributedNotificationCenter.default().postNotificationName(
        dismissNotification, object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

if CommandLine.arguments.contains("--status") {
    // 诊断模式：打印当前使用麦克风的进程后退出
    let all = MicMonitor.currentUsers(includeIgnored: true)
    if all.isEmpty {
        print(L("麦克风未使用", "Microphone not in use"))
    } else {
        for user in all {
            let ignored = MicMonitor.ignoredBundleIDs.contains(user.bundleID) ? L("（已忽略）", " (ignored)") : ""
            print("pid=\(user.pid) bundle=\(user.bundleID) name=\(user.displayName)\(ignored)")
        }
    }
    exit(0)
}

if let path = argument(after: "--snapshot") {
    // 诊断模式：把某个主题离屏渲染成 PNG（深浅各半的背景），用于检查外观
    // 用法：--snapshot out.png [--theme <主题 id>] [--bottom]
    let theme = themes.first { $0.id == argument(after: "--theme") } ?? themes[0]
    let size = NSSize(width: 1440, height: 900)
    let scale: CGFloat = 2
    let view = GlowView(frame: NSRect(origin: .zero, size: size))
    view.snapshotScale = scale
    view.configure(
        Appearance(theme: theme, caption: argument(after: "--caption") ?? theme.captions[0], thickness: 44,
                   captionAtBottom: CommandLine.arguments.contains("--bottom"),
                   captionScale: CGFloat(Double(argument(after: "--scale") ?? "") ?? 2.0)),
        topInset: 25, bottomInset: 70)
    view.setElapsed(83)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    ctx.scaleBy(x: scale, y: scale)
    ctx.setFillColor(NSColor(white: 0.11, alpha: 1).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
    ctx.setFillColor(NSColor(white: 0.96, alpha: 1).cgColor)
    ctx.fill(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
    view.layer!.render(in: ctx)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    exit(0)
}


// MARK: - 演示素材：一块画出来的桌面（只用于生成演示视频的画面，不参与正常运行）

enum DemoDesktop {
    static let W: CGFloat = 1920, H: CGFloat = 1080

    static func text(_ s: String, _ size: CGFloat, _ color: NSColor, weight: NSFont.Weight = .regular,
                     x: CGFloat, top: CGFloat, scale: CGFloat, align: Int = 0) -> CATextLayer {
        let a = NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
        ])
        let sz = a.size()
        let layer = CATextLayer()
        layer.string = a
        layer.contentsScale = scale
        let w = ceil(sz.width) + 2, h = ceil(sz.height)
        let ox = align == 1 ? x - w / 2 : (align == 2 ? x - w : x)
        layer.frame = CGRect(x: ox, y: H - top - h, width: w, height: h)
        return layer
    }

    static func rect(x: CGFloat, top: CGFloat, w: CGFloat, h: CGFloat, _ color: NSColor, radius: CGFloat = 0) -> CALayer {
        let layer = CALayer()
        layer.frame = CGRect(x: x, y: H - top - h, width: w, height: h)
        layer.backgroundColor = color.cgColor
        layer.cornerRadius = radius
        return layer
    }

    static func symbol(_ name: String, _ size: CGFloat, _ color: NSColor, cx: CGFloat, cy: CGFloat) -> CALayer {
        let layer = CALayer()
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            .applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return layer }
        var big = CGRect(x: 0, y: 0, width: image.size.width * 4, height: image.size.height * 4)
        layer.contents = image.cgImage(forProposedRect: &big, context: nil, hints: nil)
        layer.frame = CGRect(x: cx - image.size.width / 2, y: H - cy - image.size.height / 2,
                             width: image.size.width, height: image.size.height)
        return layer
    }

    /// 返回桌面图层，以及演示里光标要去的几个点（x, 距顶部的 y）
    static func build(voice: Bool, menu: Int, current: String, hover: String?, scale: CGFloat) -> (CALayer, [String: [CGFloat]]) {
        var points: [String: [CGFloat]] = [:]
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: W, height: H)

        // 壁纸
        let wall = CAGradientLayer()
        wall.frame = root.bounds
        wall.colors = [rgb(0x2B2560), rgb(0x1E3B63), rgb(0x12454B)].map(\.cgColor)
        wall.startPoint = CGPoint(x: 0, y: 1)
        wall.endPoint = CGPoint(x: 1, y: 0)
        root.addSublayer(wall)
        for (cx, cy, r, color) in [(380.0, 760.0, 620.0, rgb(0xFF5FA8, 0.30)), (1560.0, 300.0, 700.0, rgb(0x46E0D0, 0.26))] {
            let blob = CAGradientLayer()
            blob.type = .radial
            blob.frame = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
            blob.colors = [color.cgColor, color.withAlphaComponent(0).cgColor]
            blob.startPoint = CGPoint(x: 0.5, y: 0.5)
            blob.endPoint = CGPoint(x: 1, y: 1)
            root.addSublayer(blob)
        }

        // 菜单栏
        root.addSublayer(rect(x: 0, top: 0, w: W, h: 28, NSColor(white: 0, alpha: 0.38)))
        root.addSublayer(text("语音助手", 14, .white, weight: .bold, x: 22, top: 5, scale: scale))
        root.addSublayer(text("文件      编辑      显示      窗口      帮助", 14, NSColor(white: 1, alpha: 0.92), x: 104, top: 5, scale: scale))
        root.addSublayer(text("1月1日 周五  10:42", 14, .white, x: 1900, top: 5, scale: scale, align: 2))
        root.addSublayer(symbol("battery.75percent", 15, .white, cx: 1738, cy: 14))
        root.addSublayer(symbol("wifi", 14, .white, cx: 1700, cy: 14))
        let micX: CGFloat = 1662
        root.addSublayer(symbol(voice ? "mic.fill" : "mic", 14, .white, cx: micX, cy: 14))
        points["mic"] = [micX, 14]
        if voice { // 系统自带的麦克风指示：一个小橙点
            root.addSublayer(rect(x: 1626, top: 11, w: 6, h: 6, rgb(0xFF9F0A), radius: 3))
        }
        points["dot"] = [1629, 14]

        // 应用窗口
        let wx: CGFloat = 330, wt: CGFloat = 170, ww: CGFloat = 1260, wh: CGFloat = 760
        let shadow = rect(x: wx, top: wt, w: ww, h: wh, rgb(0xFBFAF7), radius: 14)
        shadow.shadowColor = NSColor.black.cgColor
        shadow.shadowOpacity = 0.45
        shadow.shadowRadius = 40
        shadow.shadowOffset = CGSize(width: 0, height: -18)
        root.addSublayer(shadow)
        let window = CALayer()
        window.frame = shadow.frame
        window.cornerRadius = 14
        window.masksToBounds = true
        window.backgroundColor = rgb(0xFBFAF7).cgColor
        root.addSublayer(window)
        func local(_ layer: CALayer) { // 把按屏幕坐标建的图层放进窗口
            layer.frame.origin.x -= wx
            layer.frame.origin.y -= H - wt - wh
            window.addSublayer(layer)
        }
        local(rect(x: wx, top: wt, w: 260, h: wh, rgb(0xF0ECE4)))
        local(rect(x: wx + 260, top: wt, w: 1, h: wh, rgb(0xDDD8CE)))
        for (i, color) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
            local(rect(x: wx + 20 + CGFloat(i) * 22, top: wt + 18, w: 13, h: 13, rgb(UInt32(color)), radius: 6.5))
        }
        local(text("对话", 12.5, rgb(0x8A857B), weight: .semibold, x: wx + 24, top: wt + 62, scale: scale))
        let chats = ["周报润色（语音）", "给老板的回复怎么写", "午饭吃什么", "重构那坨祖传代码", "年终总结第 7 版"]
        for (i, chat) in chats.enumerated() {
            let top = wt + 90 + CGFloat(i) * 42
            if i == 0 { local(rect(x: wx + 12, top: top - 8, w: 236, h: 36, rgb(0xE2DCD0), radius: 8)) }
            local(text(chat, 15, rgb(0x2B2A27), weight: i == 0 ? .semibold : .regular, x: wx + 26, top: top, scale: scale))
        }

        let cx = wx + 260 + (ww - 260) / 2 // 主区域中线
        local(text("周报润色（语音）", 15, rgb(0x6F6A60), weight: .medium, x: cx, top: wt + 18, scale: scale, align: 1))
        let orbTop = wt + 120, orbR: CGFloat = 92
        let orb = CAGradientLayer()
        orb.frame = CGRect(x: cx - orbR, y: H - orbTop - orbR * 2, width: orbR * 2, height: orbR * 2)
        orb.cornerRadius = orbR
        orb.colors = (voice ? [rgb(0xF08A5D), rgb(0xD9623B)] : [rgb(0xDAD5CB), rgb(0xC9C3B7)]).map(\.cgColor)
        local(orb)
        let heights: [CGFloat] = voice ? [26, 52, 84, 60, 96, 44, 70, 30] : [10, 10, 10, 10, 10, 10, 10, 10]
        for (i, h) in heights.enumerated() {
            let bx = cx - 66 + CGFloat(i) * 18
            local(rect(x: bx, top: orbTop + orbR - h / 2, w: 8, h: h, .white, radius: 4))
        }
        points["wave"] = [cx, orbTop + orbR]
        local(text(voice ? "正在聆听…" : "点击开始语音", 26, rgb(0x2B2A27), weight: .semibold, x: cx, top: orbTop + 214, scale: scale, align: 1))

        if voice {
            let you = "帮我把周报写得像是我这周很忙"
            local(rect(x: cx + 390 - 372, top: wt + 412, w: 372, h: 50, rgb(0xE9E3D6), radius: 18))
            local(text(you, 19, rgb(0x2B2A27), x: cx + 390 - 186, top: wt + 425, scale: scale, align: 1))
            local(text("好的，正在为你的周报注入灵魂……", 19, rgb(0x2B2A27), x: cx - 390, top: wt + 492, scale: scale))
        } else {
            local(text("说完了。周报已经看起来很忙了。", 19, rgb(0x8A857B), x: cx, top: wt + 440, scale: scale, align: 1))
        }
        let buttonTop = wt + 640
        local(rect(x: cx - 100, top: buttonTop, w: 200, h: 54, voice ? rgb(0xD9412E) : rgb(0x2B2A27), radius: 27))
        local(text(voice ? "结束语音" : "开始语音", 19, .white, weight: .semibold, x: cx, top: buttonTop + 14, scale: scale, align: 1))
        points["button"] = [cx, buttonTop + 27]

        // Chantlight 的菜单
        if menu >= 1 {
            var rows: [(String, Bool)] = [ // 文字，是否有子菜单
                ("正在使用麦克风：语音助手", false), ("立即关闭光效", false), ("-", false), ("预览（5 秒）", false),
                ("主题", true), ("提示语", true), ("提示语位置", true), ("提示语大小", true), ("光效强度", true),
                ("麦克风关闭后保持", true), ("-", false), ("暂停检测", false), ("登录时自动启动", false), ("-", false),
                ("退出声人勿近", false),
            ]
            if !voice { rows.remove(at: 1) }
            let mw: CGFloat = 270, mx = micX - 16, rowH: CGFloat = 26
            let mh = rows.reduce(CGFloat(10)) { $0 + ($1.0 == "-" ? 11 : rowH) }
            let panel = rect(x: mx, top: 32, w: mw, h: mh, rgb(0x2A2833, 0.97), radius: 9)
            panel.borderWidth = 0.5
            panel.borderColor = NSColor(white: 1, alpha: 0.22).cgColor
            panel.shadowColor = NSColor.black.cgColor
            panel.shadowOpacity = 0.5
            panel.shadowRadius = 18
            panel.shadowOffset = CGSize(width: 0, height: -8)
            root.addSublayer(panel)
            var top: CGFloat = 37
            var themeTop: CGFloat = 0
            for (i, row) in rows.enumerated() {
                if row.0 == "-" {
                    root.addSublayer(rect(x: mx + 12, top: top + 5, w: mw - 24, h: 1, NSColor(white: 1, alpha: 0.16)))
                    top += 11
                    continue
                }
                let isTheme = row.0 == "主题"
                if isTheme {
                    themeTop = top
                    points["themeRow"] = [mx + 60, top + rowH / 2]
                    if menu >= 2 { root.addSublayer(rect(x: mx + 5, top: top, w: mw - 10, h: rowH, rgb(0x3478F6), radius: 5)) }
                }
                let dim = i == 0
                root.addSublayer(text(row.0, 14, NSColor(white: 1, alpha: dim ? 0.45 : 0.95), x: mx + 18, top: top + 4, scale: scale))
                if row.1 { root.addSublayer(text("›", 15, NSColor(white: 1, alpha: 0.7), x: mx + mw - 16, top: top + 2, scale: scale, align: 2)) }
                top += rowH
            }
            if menu >= 2 {
                let sw: CGFloat = 230, sx = mx - sw + 4
                let sh = CGFloat(themes.count + 1) * rowH + 21
                let sub = rect(x: sx, top: themeTop - 5, w: sw, h: sh, rgb(0x2A2833, 0.97), radius: 9)
                sub.borderWidth = 0.5
                sub.borderColor = NSColor(white: 1, alpha: 0.22).cgColor
                sub.shadowColor = NSColor.black.cgColor
                sub.shadowOpacity = 0.5
                sub.shadowRadius = 18
                sub.shadowOffset = CGSize(width: 0, height: -8)
                root.addSublayer(sub)
                var st = themeTop
                for theme in themes {
                    if theme.id == hover { root.addSublayer(rect(x: sx + 5, top: st, w: sw - 10, h: rowH, rgb(0x3478F6), radius: 5)) }
                    if theme.id == current { root.addSublayer(text("✓", 13, .white, weight: .bold, x: sx + 12, top: st + 4, scale: scale)) }
                    root.addSublayer(text(theme.name, 14, NSColor(white: 1, alpha: 0.95), x: sx + 32, top: st + 4, scale: scale))
                    points["theme:" + theme.id] = [sx + 110, st + rowH / 2]
                    st += rowH
                }
                root.addSublayer(rect(x: sx + 12, top: st + 5, w: sw - 24, h: 1, NSColor(white: 1, alpha: 0.16)))
                root.addSublayer(text("每次语音随机一个", 14, NSColor(white: 1, alpha: 0.95), x: sx + 32, top: st + 15, scale: scale))
            }
        }
        return (root, points)
    }
}

if let path = argument(after: "--demo") {
    // 生成演示画面：--demo out.png --theme <id|none> [--idle] [--menu 1|2] [--hover <id>] [--caption 文字] [--elapsed 秒]
    let themeArg = argument(after: "--theme") ?? "none"
    let theme = themes.first { $0.id == themeArg }
    let scale: CGFloat = 2
    let size = NSSize(width: DemoDesktop.W, height: DemoDesktop.H)
    let (desktop, points) = DemoDesktop.build(
        voice: !CommandLine.arguments.contains("--idle"), menu: Int(argument(after: "--menu") ?? "0") ?? 0,
        current: themeArg, hover: argument(after: "--hover"), scale: scale)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    ctx.scaleBy(x: scale, y: scale)
    if !CommandLine.arguments.contains("--overlay") { desktop.render(in: ctx) }
    if let theme {
        let view = GlowView(frame: NSRect(origin: .zero, size: size))
        view.snapshotScale = scale
        view.configure(
            Appearance(theme: theme, caption: argument(after: "--caption") ?? theme.captions[0],
                       thickness: CGFloat(Double(argument(after: "--thickness") ?? "44") ?? 44),
                       captionAtBottom: false, captionScale: 2.0),
            topInset: 28, bottomInset: 0)
        view.setElapsed(Int(argument(after: "--elapsed") ?? "83") ?? 83)
        view.layer!.render(in: ctx)
    }
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    let json = points.map { "\"\($0.key)\":[\(Int($0.value[0])),\(Int($0.value[1]))]" }.sorted().joined(separator: ",")
    print("{\(json)}")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
