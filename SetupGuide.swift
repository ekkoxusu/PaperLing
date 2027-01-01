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

    static let all = (Core.catalog["guides"] as! [[String:String]]).map {
        SetupGuide($0["action"]!, $0["url"]!, $0["instruction"]!)
    }
}
