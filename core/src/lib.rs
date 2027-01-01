//! Shared protocol, language routing and history policy. No disk, keychain or network access.
use chrono::{DateTime, Utc};
use hmac::{Hmac, Mac};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    ffi::{c_char, CStr, CString},
    sync::OnceLock,
    time::{SystemTime, UNIX_EPOCH},
};
pub fn catalog() -> &'static Value {
    static DATA: OnceLock<Value> = OnceLock::new();
    DATA.get_or_init(|| serde_json::from_str(include_str!("../catalog.json")).unwrap())
}
pub fn plan(engine: usize, order: &[usize], fallback: bool) -> Vec<usize> {
    let mut ids = vec![engine];
    if fallback && engine != 0 {
        for &id in order {
            if (1..=5).contains(&id) && !ids.contains(&id) {
                ids.push(id)
            }
        }
    }
    ids
}
pub fn target(lang: &str, default: usize) -> usize {
    if default == 1 && lang.starts_with("zh") {
        2
    } else if default >= 1 && default < catalog()["codes"].as_array().unwrap().len() {
        default
    } else {
        1
    }
}
pub fn remember(mut items: Vec<Value>, item: Value) -> Vec<Value> {
    items.retain(|i| i["input"] != item["input"]);
    items.truncate(19);
    items.insert(0, item);
    items
}
fn hash(s: &str) -> String {
    hex::encode(Sha256::digest(s.as_bytes()))
}
fn mac(key: &[u8], text: &str) -> Vec<u8> {
    let mut h = Hmac::<Sha256>::new_from_slice(key).unwrap();
    h.update(text.as_bytes());
    h.finalize().into_bytes().to_vec()
}
fn code(id: usize, s: &str) -> &str {
    match (id, s) {
        (1, "ja") => "jp",
        (1, "ko") => "kor",
        (1, "fr") => "fra",
        (1, "es") => "spa",
        (1, "ar") => "ara",
        (1, "vi") => "vie",
        (3, "zh") => "zh-CHS",
        _ => s,
    }
}
pub fn request(id: usize, q: &str, from: &str, to: &str, keys: &[String]) -> Result<Value, String> {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|_| "系统时间异常")?;
    build(
        id,
        q,
        from,
        to,
        keys,
        now.as_secs() as i64,
        &now.as_nanos().to_string(),
    )
}
fn build(
    id: usize,
    q: &str,
    from: &str,
    to: &str,
    keys: &[String],
    ts: i64,
    salt: &str,
) -> Result<Value, String> {
    if !(1..=5).contains(&id)
        || keys.len() != if id == 5 { 1 } else { 2 }
        || keys
            .iter()
            .any(|k| k.trim().is_empty() || k.contains(['\n', '\r']))
    {
        return Err("请先配置引擎密钥".into());
    }
    let key = &keys[0];
    let secret = keys.last().unwrap();
    let mut headers = json!({"Content-Type":"application/json"});
    let (url, body) = match id {
        1 | 3 => {
            headers["Content-Type"] = json!("application/x-www-form-urlencoded");
            let mut form = form_urlencoded::Serializer::new(String::new());
            form.append_pair("q", q)
                .append_pair("from", code(id, from))
                .append_pair("to", code(id, to))
                .append_pair("salt", salt);
            let url = if id == 1 {
                let sign = hex::encode(md5::Md5::digest(format!("{key}{q}{salt}{secret}")));
                form.append_pair("appid", key).append_pair("sign", &sign);
                "https://fanyi-api.baidu.com/api/trans/vip/translate"
            } else {
                let n = q.chars().count();
                let short = if n > 20 {
                    format!(
                        "{}{n}{}",
                        q.chars().take(10).collect::<String>(),
                        q.chars().skip(n - 10).collect::<String>()
                    )
                } else {
                    q.into()
                };
                let sign = hash(&format!("{key}{short}{salt}{ts}{secret}"));
                form.append_pair("appKey", key)
                    .append_pair("sign", &sign)
                    .append_pair("signType", "v3")
                    .append_pair("curtime", &ts.to_string());
                "https://openapi.youdao.com/api"
            };
            (url.to_string(), form.finish().replace("+", "%20"))
        }
        5 => {
            let host = if key.ends_with(":fx") {
                "api-free.deepl.com"
            } else {
                "api.deepl.com"
            };
            headers["Authorization"] = json!(format!("DeepL-Auth-Key {key}"));
            let mut obj = json!({"text":[q],"target_lang":to.to_uppercase()});
            if from != "auto" {
                obj["source_lang"] = json!(from.to_uppercase())
            }
            (format!("https://{host}/v2/translate"), obj.to_string())
        }
        _ => {
            let volc = id == 2;
            let date = DateTime::<Utc>::from_timestamp(ts, 0).ok_or("时间无效")?;
            let (algo, host, query, stamp, scope, mut signing, body) = if volc {
                let stamp = date.format("%Y%m%dT%H%M%SZ").to_string();
                headers["X-Date"] = json!(stamp);
                let mut obj = json!({"TextList":[q],"TargetLanguage":to});
                if from != "auto" {
                    obj["SourceLanguage"] = json!(from)
                }
                (
                    "HMAC-SHA256",
                    "translate.volcengineapi.com",
                    "Action=TranslateText&Version=2020-06-01",
                    stamp,
                    format!("{}/cn-north-1/translate/request", date.format("%Y%m%d")),
                    secret.as_bytes().to_vec(),
                    obj.to_string(),
                )
            } else {
                headers = json!({"Content-Type":"application/json; charset=utf-8","X-TC-Action":"TextTranslate","X-TC-Version":"2018-03-21","X-TC-Region":"ap-guangzhou","X-TC-Timestamp":ts.to_string()});
                (
                    "TC3-HMAC-SHA256",
                    "tmt.tencentcloudapi.com",
                    "",
                    ts.to_string(),
                    format!("{}/tmt/tc3_request", date.format("%Y-%m-%d")),
                    format!("TC3{secret}").into_bytes(),
                    json!({"SourceText":q,"Source":from,"Target":to,"ProjectId":0}).to_string(),
                )
            };
            let digest = hash(&body);
            let mut names = vec!["Content-Type", "Host"];
            headers["Host"] = json!(host);
            if volc {
                headers["X-Content-Sha256"] = json!(digest);
                names.extend(["X-Content-Sha256", "X-Date"])
            }
            let signed = names.join(";").to_lowercase();
            let canonical = names
                .iter()
                .map(|n| format!("{}:{}\n", n.to_lowercase(), headers[*n].as_str().unwrap()))
                .collect::<String>();
            let raw = format!("POST\n/\n{query}\n{canonical}\n{signed}\n{digest}");
            let message = format!("{algo}\n{stamp}\n{scope}\n{}", hash(&raw));
            for part in scope.split('/') {
                signing = mac(&signing, part)
            }
            let sig = hex::encode(mac(&signing, &message));
            headers["Authorization"] = json!(format!(
                "{algo} Credential={key}/{scope}, SignedHeaders={signed}, Signature={sig}"
            ));
            let sep = if volc { "?" } else { "" };
            (format!("https://{host}/{sep}{query}"), body)
        }
    };
    Ok(json!({"url":url,"body":body,"headers":headers}))
}
pub fn parse(id: usize, obj: &Value) -> Result<String, String> {
    let s = match id {
        1 => obj["trans_result"].as_array().map(|rows| {
            rows.iter()
                .filter_map(|row| row["dst"].as_str())
                .collect::<Vec<_>>()
                .join("\n")
        }),
        2 => obj["TranslationList"][0]["Translation"]
            .as_str()
            .map(String::from),
        3 => obj["translation"][0].as_str().map(String::from),
        4 => obj["Response"]["TargetText"].as_str().map(String::from),
        5 => obj["translations"][0]["text"].as_str().map(String::from),
        _ => None,
    };
    s.filter(|s| !s.is_empty()).ok_or_else(|| {
        let code = [
            &obj["error_code"],
            &obj["errorCode"],
            &obj["Response"]["Error"]["Code"],
            &obj["ResponseMetadata"]["Error"]["Code"],
        ]
        .into_iter()
        .find(|s| !s.is_null())
        .map_or_else(|| "无结果".into(), |s| s.to_string());
        format!("翻译失败（{code}），请检查密钥、额度及语种")
    })
}

fn dispatch(v: Value) -> Result<Value, String> {
    let id = v["id"].as_u64().unwrap_or_default() as usize;
    let str_at = |key: &str| v[key].as_str().unwrap_or_default();
    match str_at("op") {
        "catalog" => Ok(catalog().clone()),
        "plan" => Ok(json!(plan(
            id,
            &serde_json::from_value::<Vec<usize>>(v["order"].clone()).map_err(|_| "顺序无效")?,
            v["fallback"] == true
        ))),
        "target" => Ok(json!(target(str_at("lang"), id))),
        "remember" => Ok(json!(remember(
            v["items"].as_array().cloned().unwrap_or_default(),
            v["item"].clone()
        ))),
        "request" => request(
            id,
            str_at("text"),
            str_at("from"),
            str_at("to"),
            &serde_json::from_value::<Vec<String>>(v["keys"].clone()).map_err(|_| "密钥无效")?,
        ),
        "parse" => parse(id, &v["response"]).map(Value::String),
        _ => Err("未知操作".into()),
    }
}
/// # Safety
/// Input must be a valid NUL terminated string for the duration of this call.
#[no_mangle]
pub unsafe extern "C" fn paperling_call(ptr: *const c_char) -> *mut c_char {
    if ptr.is_null() {
        return std::ptr::null_mut();
    }
    let result = std::panic::catch_unwind(|| {
        let data = unsafe { CStr::from_ptr(ptr) }.to_bytes();
        serde_json::from_slice(data)
            .map_err(|_| "请求无效".to_string())
            .and_then(dispatch)
    });
    let out = match result {
        Ok(Ok(v)) => json!({"value":v}),
        Ok(Err(e)) => json!({"error":e}),
        _ => json!({"error":"核心错误"}),
    };
    CString::new(out.to_string()).unwrap().into_raw()
}
/// # Safety
/// Pass a pointer returned by paperling_call exactly once.
#[no_mangle]
pub unsafe extern "C" fn paperling_free(p: *mut c_char) {
    if !p.is_null() {
        drop(unsafe { CString::from_raw(p) })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn all_providers() {
        for (id, obj) in [
            (1, json!({"trans_result":[{"dst":"你好"}]})),
            (2, json!({"TranslationList":[{"Translation":"你好"}]})),
            (3, json!({"translation":["你好"]})),
            (4, json!({"Response":{"TargetText":"你好"}})),
            (5, json!({"translations":[{"text":"你好"}]})),
        ] {
            let req = build(
                id,
                "中&+ 文",
                "auto",
                "zh",
                &vec!["sample".into(); if id == 5 { 1 } else { 2 }],
                1700000000,
                "7",
            )
            .unwrap();
            assert!(req["url"].as_str().unwrap().starts_with("https://"));
            assert!(!req["url"].as_str().unwrap().contains("sample"));
            assert!(parse(id, &json!({})).is_err());
            assert!(request(id, "Hello", "auto", "zh", &[]).is_err());
            assert_eq!(parse(id, &obj).unwrap(), "你好");
        }
    }
    #[test]
    fn routing() {
        assert_eq!(target("zh-Hans", 1), 2);
        assert_eq!(target("en", 1), 1);
        assert_eq!(target("zh", 3), 3);
        assert_eq!(plan(0, &[1, 2], true), vec![0]);
        assert_eq!(plan(1, &[2, 4], false), vec![1]);
        assert_eq!(plan(2, &[2, 0, 3, 1, 3, 6], true), vec![2, 3, 1]);
    }
    #[test]
    fn history() {
        let mut v = vec![];
        for i in 0..30 {
            v = remember(v, json!({"input":i,"output":"ok"}))
        }
        v = remember(v, json!({"input":18,"output":"new"}));
        assert_eq!(v.len(), 20);
        assert_eq!(v[0]["output"], "new");
        assert_eq!(v[19]["input"], 10);
    }
    #[test]
    fn config() {
        let c = catalog();
        for key in ["fields", "guides", "providers"] {
            assert_eq!(c[key].as_array().unwrap().len(), 6)
        }
        assert_eq!(
            c["codes"].as_array().unwrap().len(),
            c["languages"].as_array().unwrap().len()
        );
    }
}
