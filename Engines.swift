import Foundation
import CryptoKit
import Security
import NaturalLanguage

let prefs = UserDefaults.standard
let providers = ["Apple 翻译","百度翻译","火山翻译","有道翻译","腾讯翻译","DeepL"]
let fields = [[],["App ID","Secret Key"],["Access Key ID","Secret Access Key"],["应用 ID","应用密钥"],["Secret ID","Secret Key"],["API Key"]]
let codes = ["auto","zh","en","ja","ko","fr","de","es","it","ru","pt","ar","th","vi","id","nl"]
let languages = ["自动检测","简体中文","英语","日语","韩语","法语","德语","西班牙语","意大利语","俄语","葡萄牙语","阿拉伯语","泰语","越南语","印尼语","荷兰语"]
func detect(_ text:String)->String {
    let lang = NLLanguageRecognizer.dominantLanguage(for:text)?.rawValue ?? "auto"
    return lang.hasPrefix("zh") ? "zh" : lang
}
struct Failure: LocalizedError {
    let errorDescription:String?
    init(_ s:String){errorDescription = s}
}
enum Vault {
    static func query(_ id:Int)->[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"local.paperling.mac",kSecAttrAccount as String:"provider-\(id)"]
    }
    static func read(_ id:Int)->[String]? {
        var q = query(id)
        q[kSecReturnData as String] = true
        var item:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&item) == errSecSuccess,let d = item as? Data,
              let a = try? JSONDecoder().decode([String].self,from:d),a.count == fields[id].count else{return nil}
        return a
    }
    static func save(_ id:Int,_ a:[String]) throws {
        let q = query(id)
        var status: OSStatus
        if a.isEmpty {
            status = SecItemDelete(q as CFDictionary)
            if status == errSecItemNotFound {return}
        } else {
            let data = [kSecValueData as String:try JSONEncoder().encode(a)]
            status = SecItemUpdate(q as CFDictionary,data as CFDictionary)
            if status == errSecItemNotFound {status = SecItemAdd(q.merging(data){_,b in b} as CFDictionary,nil)}
        }
        if status != errSecSuccess {throw Failure("钥匙串保存失败（\(status)）")}
    }
}
extension Sequence where Element == UInt8 {
    var hex:String {map{String(format:"%02x",$0)}.joined()}
}
func hash256(_ s:String)->String {SHA256.hash(data:Data(s.utf8)).hex}
func form(_ values:[String:String])->Data {
    let safe = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return Data(values.map{$0.key+"="+($0.value.addingPercentEncoding(withAllowedCharacters:safe) ?? "")}.joined(separator:"&").utf8)
}
typealias JSON = [String:Any]
enum Cloud {
    static let session = URLSession(configuration:.ephemeral)
    static func request(_ id:Int,_ q:String,_ from:String,_ to:String,_ keys:[String],now:Date = Date()) throws ->URLRequest {
        guard id>0,keys.count == fields[id].count,keys.allSatisfy({!$0.isEmpty}) else {throw Failure("请在设置中配置引擎密钥")}
        let key = keys[0], secret = keys.last!, salt = UUID().uuidString
        let ts = String(Int(now.timeIntervalSince1970))
        var host = "",path = "/",body = Data(),headers = ["Content-Type":"application/json"]
        func json(_ obj:JSON) throws -> Data {try JSONSerialization.data(withJSONObject:obj,options:[.sortedKeys])}
        switch id {
        case 1:
            host = "fanyi-api.baidu.com"; path = "/api/trans/vip/translate"
            let map = ["ja":"jp","ko":"kor","fr":"fra","es":"spa","ar":"ara","vi":"vie","id":"id","nl":"nl"]
            let sign = Insecure.MD5.hash(data:Data((key+q+salt+secret).utf8)).hex
            body = form(["appid":key,"q":q,"from":map[from] ?? from,"to":map[to] ?? to,"salt":salt,"sign":sign])
        case 3:
            host = "openapi.youdao.com"; path = "/api"
            let short = q.count>20 ? String(q.prefix(10))+String(q.count)+String(q.suffix(10)) : q
            let sign = hash256(key+short+salt+ts+secret)
            body = form(["appKey":key,"q":q,"from":from=="zh" ? "zh-CHS":from,"to":to=="zh" ? "zh-CHS":to,"salt":salt,"curtime":ts,"signType":"v3","sign":sign])
        case 5:
            host = key.hasSuffix(":fx") ? "api-free.deepl.com":"api.deepl.com";path = "/v2/translate"
            headers["Authorization"] = "DeepL-Auth-Key "+key
            var obj:JSON = ["text":[q],"target_lang":to.uppercased()]
            if from != "auto" {obj["source_lang"] = from.uppercased()}
            body = try json(obj)
        default:
            let volc = id==2
            let f = DateFormatter()
            f.locale = Locale(identifier:"en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT:0)
            f.dateFormat = volc ? "yyyyMMdd'T'HHmmss'Z'":"yyyy-MM-dd"
            let date = f.string(from:now),day = volc ? String(date.prefix(8)):date
            let parts = volc ? [day,"cn-north-1","translate","request"]:[day,"tmt","tc3_request"]
            let algo = volc ? "HMAC-SHA256":"TC3-HMAC-SHA256"
            let scope = parts.joined(separator:"/")
            let query = volc ? "Action=TranslateText&Version=2020-06-01":""
            if volc {
                host = "translate.volcengineapi.com";path += "?"+query
                var obj:JSON = ["TextList":[q],"TargetLanguage":to]
                if from != "auto" {obj["SourceLanguage"] = from}
                body = try json(obj)
                headers["X-Date"] = date
            } else {
                host = "tmt.tencentcloudapi.com"
                headers["Content-Type"] = "application/json; charset=utf-8"
                headers["X-TC-Action"] = "TextTranslate";headers["X-TC-Version"] = "2018-03-21"
                headers["X-TC-Region"] = "ap-guangzhou";headers["X-TC-Timestamp"] = ts
                body = try json(["SourceText":q,"Source":from,"Target":to,"ProjectId":0])
            }
            let digest = SHA256.hash(data:body).hex
            if volc {headers["X-Content-Sha256"] = digest}
            headers["Host"] = host
            let names = volc ? ["Content-Type","Host","X-Content-Sha256","X-Date"]:["Content-Type","Host"]
            let signed = names.map{$0.lowercased()}.joined(separator:";")
            let canonical = names.map{$0.lowercased()+":"+headers[$0]!+"\n"}.joined()
            let raw = ["POST","/",query,canonical,signed,digest].joined(separator:"\n")
            let message = [algo,volc ? date:ts,scope,hash256(raw)].joined(separator:"\n")
            var signing = Data(((volc ? "":"TC3")+secret).utf8)
            for component in parts+[message] {
                signing = Data(HMAC<SHA256>.authenticationCode(for:Data(component.utf8),using:SymmetricKey(data:signing)))
            }
            headers["Authorization"] = "\(algo) Credential=\(key)/\(scope), SignedHeaders=\(signed), Signature=\(signing.hex)"
        }
        if id==1 || id==3 {headers["Content-Type"] = "application/x-www-form-urlencoded"}
        var r = URLRequest(url:URL(string:"https://"+host+path)!,timeoutInterval:10)
        r.httpMethod = "POST"; r.httpBody = body;r.allHTTPHeaderFields = headers
        return r
    }
    static func parse(_ id:Int,_ obj:JSON)throws->String {
        let response = obj["Response"] as? JSON ?? obj["ResponseMetadata"] as? JSON ?? [:]
        var result:String?
        switch id {
        case 1:result = (obj["trans_result"] as? [JSON])?.compactMap{$0["dst"] as? String}.joined(separator:"\n")
        case 2:result = (obj["TranslationList"] as? [JSON])?.first?["Translation"] as? String
        case 3:result = (obj["translation"] as? [String])?.first
        case 4:result = response["TargetText"] as? String
        default:result = (obj["translations"] as? [JSON])?.first?["text"] as? String
        }
        guard let result,!result.isEmpty else {
            let code = obj["error_code"] ?? obj["errorCode"] ?? (response["Error"] as? JSON)?["Code"] ?? "无结果"
            throw Failure("翻译失败（\(code)），请检查密钥、额度及语种")
        }
        return result
    }
    static func run(_ id:Int,_ text:String,_ source:String,_ target:String,_ keys:[String]? = nil) async throws -> String {
        guard let k = keys ?? Vault.read(id) else{throw Failure("请先在设置中配置 \(providers[id])")}
        let r = try request(id,text,source,target,k)
        let (data,res) = try await session.data(for:r)
        guard let http = res as? HTTPURLResponse,(200..<300).contains(http.statusCode) else {throw Failure("服务请求失败 HTTP \((res as? HTTPURLResponse)?.statusCode ?? 0)")}
        return try parse(id,try JSONSerialization.jsonObject(with:data) as? JSON ?? [:])
    }
}
