import Foundation

struct SetupGuide {
    let action: String
    let url: URL
    let instruction: String

    init(_ action: String, _ address: String, _ instruction: String) {
        self.action = action
        self.url = URL(string: address)!
        self.instruction = instruction
    }

    // Only static instructions and field names can enter the clipboard.
    func prompt(for id: Int) -> String {
        let intro = "请参考官方页面（\(url.absoluteString)），用中文一步步指导我在 Mac 版纸译中配置\(providers[id])"
        if id == 0 {
            return intro + "，从系统设置下载所需的翻译语言包并验证英译中，无需 API 密钥。"
        }
        let names = fields[id].joined(separator: " 和 ")
        return intro + "，\(instruction)，说明在哪里获取 \(names) 以及如何在纸译中填写、测试连接并保存，请勿索取或展示真实密钥。"
    }

    static let all = [
        SetupGuide("语言包指南", "https://support.apple.com/zh-cn/guide/mac-help/mchldd8b3c15/mac",
                   "无需密钥，首次使用请下载对应语言包"),
        SetupGuide("开通百度翻译", "https://api.fanyi.baidu.com/product/11",
                   "开通通用文本翻译 API 并进入管理控制台"),
        SetupGuide("火山开通指南", "https://docs.volcengine.com/docs/machine-translation/36-open-service?lang=zh",
                   "开通机器翻译并创建仅有翻译权限的访问密钥"),
        SetupGuide("有道控制台", "https://ai.youdao.com/console/",
                   "创建应用并关联文本翻译服务（API）"),
        SetupGuide("腾讯云控制台", "https://console.cloud.tencent.com/tmt",
                   "先确认账号支持 TextTranslate 文本翻译，再创建仅有翻译权限的子用户密钥"),
        SetupGuide("DeepL 密钥页", "https://www.deepl.com/your-account/keys",
                   "确认已开通 DeepL API 套餐并创建密钥")
    ]
}
