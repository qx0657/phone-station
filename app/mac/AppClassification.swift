import Foundation

struct AIAppInfo: Codable, Equatable {
    let label: String
    let package: String
    let system: Bool
}

enum AppCategory: String, CaseIterable, Codable {
    case social = "社交通讯", ai = "人工智能", shopping = "购物", finance = "支付理财", travel = "出行地图"
    case lifestyle = "美食生活", video = "视频", music = "音乐音频", reading = "阅读资讯", notes = "效率笔记"
    case tools = "工具", games = "游戏", photography = "摄影图像"

    static func local(_ app: AIAppInfo) -> AppCategory? {
        guard !app.system else { return nil }
        return byPackage[app.package] ?? byLabel[app.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }

    // Exact package IDs are case sensitive. Names are aliases, never prefixes or substrings.
    private static let rules: [(AppCategory, String, [String])] = [
        (.social, "com.tencent.mm", ["微信", "WeChat"]),
        (.social, "com.tencent.mobileqq", ["QQ"]),
        (.social, "com.tencent.wework", ["企业微信", "WeCom"]),
        (.social, "com.sina.weibo", ["微博"]),
        (.social, "com.alibaba.android.rimet", ["钉钉", "DingTalk"]),
        (.social, "com.ss.android.lark", ["飞书"]),
        (.social, "org.telegram.messenger", ["Telegram"]),
        (.social, "com.whatsapp", ["WhatsApp"]),
        (.social, "com.discord", ["Discord"]),
        (.social, "com.instagram.android", ["Instagram"]),
        (.social, "com.facebook.katana", ["Facebook"]),
        (.social, "com.facebook.orca", ["Facebook Messenger"]),
        (.social, "com.whatsapp.w4b", ["WhatsApp Business"]),
        (.social, "com.tencent.tim", ["TIM"]),
        (.ai, "com.larus.nova", ["豆包"]),
        (.ai, "com.aliyun.tongyi", ["通义千问"]),
        (.ai, "com.baidu.newapp", ["文心一言", "文小言"]),
        (.ai, "com.moonshot.kimichat", ["Kimi"]),
        (.ai, "com.deepseek.chat", ["DeepSeek"]),
        (.ai, "com.zhipuai.qingyan", ["智谱清言"]),
        (.ai, "com.tencent.hunyuan.app.chat", ["腾讯元宝"]),
        (.ai, "com.iflytek.spark", ["讯飞星火"]),
        (.ai, "com.singularity.tiangong", ["天工"]),
        (.ai, "com.xproducer.yingshiai", ["海螺 AI", "海螺AI"]),
        (.ai, "com.bytedance.dreamina", ["即梦", "即梦AI", "Dreamina"]),
        (.ai, "com.lemon.dreamina", []),
        (.ai, "kling.ai.video.chat", ["可灵", "可灵AI"]),
        (.ai, "com.qihoo.namiso", ["纳米 AI 搜索", "纳米AI搜索"]),
        (.ai, "com.metaso", ["秘塔 AI 搜索", "秘塔AI搜索"]),
        (.ai, "com.openai.chatgpt", ["ChatGPT"]),
        (.ai, "com.anthropic.claude", ["Claude"]),
        (.ai, "com.google.android.apps.bard", ["Gemini"]),
        (.ai, "com.microsoft.copilot", ["Microsoft Copilot"]),
        (.ai, "ai.perplexity.app.android", ["Perplexity"]),
        (.ai, "com.poe.android", ["Poe"]),
        (.ai, "ai.x.grok", ["Grok"]),
        (.ai, "ai.x.grok.bot", ["Grok Bot", "Grokbot"]),
        (.ai, "ai.character.app", ["Character.AI", "Character AI"]),
        (.shopping, "com.taobao.taobao", ["淘宝"]),
        (.shopping, "com.tmall.wireless", ["天猫", "手机天猫"]),
        (.shopping, "com.jingdong.app.mall", ["京东"]),
        (.shopping, "com.xunmeng.pinduoduo", ["拼多多"]),
        (.shopping, "com.taobao.idlefish", ["闲鱼"]),
        (.shopping, "com.shizhuang.duapp", ["得物"]),
        (.shopping, "com.achievo.vipshop", ["唯品会"]),
        (.shopping, "com.taobao.litetao", ["淘特", "淘宝特价版"]),
        (.finance, "com.eg.android.AlipayGphone", ["支付宝", "Alipay"]),
        (.finance, "com.unionpay", ["云闪付"]),
        (.finance, "com.jd.jrapp", ["京东金融"]),
        (.travel, "com.autonavi.minimap", ["高德", "高德地图"]),
        (.travel, "com.baidu.BaiduMap", ["百度地图"]),
        (.travel, "com.sdu.didi.psnger", ["滴滴", "滴滴出行"]),
        (.travel, "com.MobileTicket", ["铁路12306"]),
        (.travel, "ctrip.android.view", ["携程", "携程旅行"]),
        (.travel, "com.Qunar", ["去哪儿", "去哪儿旅行"]),
        (.lifestyle, "com.sankuai.meituan", ["美团"]),
        (.lifestyle, "com.sankuai.meituan.takeoutnew", ["美团外卖"]),
        (.lifestyle, "me.ele", ["饿了么"]),
        (.lifestyle, "com.dianping.v1", ["大众点评"]),
        (.video, "com.ss.android.ugc.aweme", ["抖音"]),
        (.video, "com.ss.android.ugc.aweme.lite", ["抖音极速版"]),
        (.video, "com.smile.gifmaker", ["快手"]),
        (.video, "com.kuaishou.nebula", ["快手极速版"]),
        (.video, "tv.danmaku.bili", ["哔哩哔哩", "bilibili"]),
        (.video, "com.tencent.qqlive", ["腾讯视频"]),
        (.video, "com.qiyi.video", ["爱奇艺"]),
        (.video, "com.youku.phone", ["优酷", "优酷视频"]),
        (.video, "com.lemon.lv", ["剪映"]),
        (.music, "com.netease.cloudmusic", ["网易云音乐"]),
        (.music, "com.tencent.qqmusic", ["QQ音乐"]),
        (.music, "com.kugou.android", ["酷狗", "酷狗音乐"]),
        (.music, "com.ximalaya.ting.android", ["喜马拉雅"]),
        (.reading, "com.ss.android.article.news", ["今日头条"]),
        (.reading, "com.ss.android.article.lite", ["今日头条极速版"]),
        (.reading, "com.tencent.weread", ["微信读书"]),
        (.reading, "com.dragon.read", ["番茄免费小说"]),
        (.reading, "com.kmxs.reader", ["七猫免费小说"]),
        (.reading, "com.chaozh.iReaderFree", ["掌阅"]),
        (.reading, "com.qidian.QDReader", ["起点读书"]),
        (.notes, "notion.id", ["Notion"]),
        (.notes, "com.yinxiang", ["印象笔记"]),
        (.notes, "com.youdao.note", ["有道云笔记"]),
        (.notes, "md.obsidian", ["Obsidian"]),
        (.notes, "com.flomo.app", ["flomo", "flomo浮墨笔记"]),
        (.tools, "com.baidu.netdisk", ["百度网盘"]),
        (.tools, "com.alicloud.databox", ["阿里云盘"]),
        (.tools, "cn.wps.moffice_eng", ["WPS", "WPS Office"]),
        (.photography, "com.niksoftware.snapseed", ["Snapseed"]),
        (.photography, "com.mt.mtxx.mtxx", ["美图秀秀"]),
        (.photography, "com.adobe.lrmobile", ["Lightroom", "Adobe Lightroom"]),
        (.photography, "com.vsco.cam", ["VSCO"])
    ]

    private static let byPackage = Dictionary(uniqueKeysWithValues: rules.map { ($0.1, $0.0) })
    // WorkBuddy has no single verified package. Match the complete product name only.
    private static let byLabel: [String: AppCategory] = {
        var map = Dictionary(uniqueKeysWithValues: rules.flatMap { category, _, names in
            names.map { ($0.lowercased(), category) }
        })
        map["workbuddy"] = .ai
        return map
    }()
}
