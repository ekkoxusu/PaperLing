import Foundation
let samples:[JSON] = [[:],["trans_result":[["dst":"你好"]]],["TranslationList":[["Translation":"你好"]]],["translation":["你好"]],["Response":["TargetText":"你好"]],["translations":[["text":"你好"]]]]
for i in 1...5 {
    let r = try Cloud.request(i,"a&b +世界","auto","zh",Array(repeating:"fixture",count:fields[i].count))
    precondition(r.httpMethod=="POST" && r.url!.scheme=="https" && !r.url!.absoluteString.contains("fixture"))
    let v = try Cloud.parse(i,samples[i])
    precondition(v=="你好")
    precondition((try? Cloud.parse(i,[:])) == nil)
    if i==1 || i==3 {precondition(String(decoding:r.httpBody!,as:UTF8.self).contains("a%26b%20%2B"))}
}
precondition(detect("明天见。")=="zh")
precondition(detect("See you tomorrow.")=="en")
print("5 provider fixtures and language detection passed")
precondition(SetupGuide.all.count == providers.count)
for (id,guide) in SetupGuide.all.enumerated() {
    let prompt = guide.prompt(for:id)
    precondition(guide.url.scheme=="https" && prompt.contains(guide.url.absoluteString))
    precondition(prompt.contains(providers[id]) && !prompt.contains("\n"))
    precondition(fields[id].allSatisfy {prompt.contains($0)})
    precondition(id == 0 || prompt.contains("请勿索取"))
}
print("Six configuration prompts passed")
