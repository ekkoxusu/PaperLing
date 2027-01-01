import Foundation
import Security
import NaturalLanguage

let prefs = UserDefaults.standard
typealias JSON = [String:Any]
enum Core {
    static func call<T>(_ args:JSON) throws -> T {
        let data = try JSONSerialization.data(withJSONObject:args)
        guard let ptr = String(decoding:data,as:UTF8.self).withCString({paperling_call($0)}) else {throw Failure("核心不可用")}
        defer {paperling_free(ptr)}
        let reply = try JSONSerialization.jsonObject(with:Data(String(cString:ptr).utf8)) as? JSON
        guard let value = reply?["value"] as? T else {throw Failure(reply?["error"] as? String ?? "核心返回异常")}
        return value
    }
    static let catalog:JSON = try! call(["op":"catalog"])
}
let providers = Core.catalog["providers"] as! [String]
let fields = Core.catalog["fields"] as! [[String]]
let codes = Core.catalog["codes"] as! [String]
let languages = Core.catalog["languages"] as! [String]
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
enum Cloud {
    static let session = URLSession(configuration:.ephemeral)
    static func request(_ id:Int,_ q:String,_ from:String,_ to:String,_ keys:[String]) throws ->URLRequest {
        let spec:JSON = try Core.call(["op":"request","id":id,"text":q,"from":from,"to":to,"keys":keys])
        guard let address = spec["url"] as? String,let url = URL(string:address),
              let headers = spec["headers"] as? [String:String],let body = spec["body"] as? String else {throw Failure("翻译请求无效")}
        var r = URLRequest(url:url,timeoutInterval:10)
        r.httpMethod = "POST"; r.httpBody = Data(body.utf8);r.allHTTPHeaderFields = headers
        return r
    }
    static func parse(_ id:Int,_ obj:JSON)throws->String {
        try Core.call(["op":"parse","id":id,"response":obj])
    }
    static func run(_ id:Int,_ text:String,_ source:String,_ target:String,_ keys:[String]? = nil) async throws -> String {
        guard let k = keys ?? Vault.read(id) else{throw Failure("请先在设置中配置 \(providers[id])")}
        let r = try request(id,text,source,target,k)
        let (data,res) = try await session.data(for:r)
        guard let http = res as? HTTPURLResponse,(200..<300).contains(http.statusCode) else {throw Failure("服务请求失败 HTTP \((res as? HTTPURLResponse)?.statusCode ?? 0)")}
        return try parse(id,try JSONSerialization.jsonObject(with:data) as? JSON ?? [:])
    }
}
