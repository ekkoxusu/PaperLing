use serde_json::Value;
use std::{
    ptr,
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};
use windows::{
    core::{HSTRING, PWSTR},
    Graphics::Imaging::*,
    Media::Ocr::OcrEngine,
    Storage::Streams::DataWriter,
    Win32::{Media::Speech::*, Security::Credentials::*, System::Com::*, UI::Accessibility::*},
};

fn name(id: usize) -> HSTRING {
    HSTRING::from(format!("PaperLing/translation/{id}"))
}
pub fn load(id: usize) -> Option<Vec<String>> {
    unsafe {
        let mut p = ptr::null_mut();
        CredReadW(&name(id), CRED_TYPE_GENERIC, 0, &mut p).ok()?;
        let v = if (*p).CredentialBlobSize > 0 && !(*p).CredentialBlob.is_null() {
            serde_json::from_slice(std::slice::from_raw_parts(
                (*p).CredentialBlob,
                (*p).CredentialBlobSize as usize,
            ))
            .ok()
        } else {
            None
        };
        CredFree(p.cast());
        v
    }
}
pub fn save(id: usize, keys: &[String]) -> bool {
    unsafe {
        let target = name(id);
        if keys.is_empty() {
            return CredDeleteW(&target, CRED_TYPE_GENERIC, 0).is_ok();
        }
        let mut bytes = serde_json::to_vec(keys).unwrap();
        let user = HSTRING::from("PaperLing");
        let cred = CREDENTIALW {
            Type: CRED_TYPE_GENERIC,
            TargetName: PWSTR(target.as_ptr().cast_mut()),
            UserName: PWSTR(user.as_ptr().cast_mut()),
            CredentialBlob: bytes.as_mut_ptr(),
            CredentialBlobSize: bytes.len() as u32,
            Persist: CRED_PERSIST_LOCAL_MACHINE,
            ..Default::default()
        };
        CredWriteW(&cred, 0).is_ok()
    }
}
pub fn selection() -> windows::core::Result<String> {
    unsafe {
        let _apartment = Apartment::enter()?;
        let automation: IUIAutomation =
            CoCreateInstance(&CUIAutomation, None, CLSCTX_INPROC_SERVER)?;
        let elem = automation.GetFocusedElement()?;
        if elem.CurrentIsPassword()?.as_bool() {
            return Ok(String::new());
        }
        let p: IUIAutomationTextPattern = elem.GetCurrentPatternAs(UIA_TextPatternId)?;
        Ok(p.GetSelection()?.GetElement(0)?.GetText(32000)?.to_string())
    }
}
pub fn speak(text: String) {
    std::thread::spawn(move || unsafe {
        let Ok(_apartment) = Apartment::enter() else {
            return;
        };
        if let Ok(voice) = CoCreateInstance::<_, ISpVoice>(&SpVoice, None, CLSCTX_ALL) {
            let _ = voice.Speak(&HSTRING::from(text), 16, None);
        }
    });
}
pub fn read_image() -> Result<String, String> {
    let _apartment = Apartment::enter().map_err(|_| "无法启动系统 OCR")?;
    let mut clipboard = arboard::Clipboard::new().map_err(|_| "无法打开剪贴板")?;
    let img = clipboard
        .get_image()
        .map_err(|_| "请先按 Win + Shift + S 框选截图")?;
    let mut data = img.bytes.into_owned();
    for px in data.chunks_exact_mut(4) {
        px.swap(0, 2)
    }
    let run = || -> windows::core::Result<String> {
        let writer = DataWriter::new()?;
        writer.WriteBytes(&data)?;
        let bitmap = SoftwareBitmap::CreateCopyFromBuffer(
            &writer.DetachBuffer()?,
            BitmapPixelFormat::Bgra8,
            img.width as i32,
            img.height as i32,
        )?;
        let text = OcrEngine::TryCreateFromUserProfileLanguages()?
            .RecognizeAsync(&bitmap)?
            .get()?
            .Text()?
            .to_string();
        Ok(text)
    };
    run().map_err(|_| "本机识别失败，请检查 Windows OCR 语言包或缩小截图".into())
}
pub fn launch(on: Option<bool>) -> std::io::Result<bool> {
    use winreg::{enums::HKEY_CURRENT_USER, RegKey};
    let (key, _) = RegKey::predef(HKEY_CURRENT_USER)
        .create_subkey(r"Software\Microsoft\Windows\CurrentVersion\Run")?;
    if let Some(enabled) = on {
        if enabled {
            key.set_value(
                "PaperLing",
                &format!("\"{}\" --tray", std::env::current_exe()?.display()),
            )?
        } else {
            key.delete_value("PaperLing")?
        }
    }
    Ok(key.get_value::<String, _>("PaperLing").is_ok())
}
pub fn detect(s: &str) -> &'static str {
    use whatlang::Lang::*;
    if s.chars().any(|c| ('\u{3040}'..='\u{30ff}').contains(&c)) {
        return "ja";
    }
    match whatlang::detect_lang(s) {
        Some(Cmn) => "zh",
        Some(Jpn) => "ja",
        Some(Kor) => "ko",
        Some(Fra) => "fr",
        Some(Deu) => "de",
        Some(Spa) => "es",
        Some(Ita) => "it",
        Some(Rus) => "ru",
        Some(Por) => "pt",
        Some(Ara) => "ar",
        Some(Tha) => "th",
        Some(Vie) => "vi",
        Some(Ind) => "id",
        Some(Nld) => "nl",
        _ if s.chars().any(|c| ('\u{4e00}'..='\u{9fff}').contains(&c)) => "zh",
        _ => "en",
    }
}
pub fn translate(
    id: usize,
    text: &str,
    from: &str,
    to: &str,
    keys: Option<Vec<String>>,
    cancel: &AtomicBool,
) -> Result<String, String> {
    let keys = keys.or_else(|| load(id)).ok_or("请先在设置中配置该引擎")?;
    let spec = paperling_core::request(id, text, from, to, &keys)?;
    let tls = native_tls::TlsConnector::new().map_err(|_| "系统 TLS 初始化失败")?;
    let agent = ureq::AgentBuilder::new()
        .tls_connector(std::sync::Arc::new(tls))
        .redirects(0)
        .timeout(Duration::from_secs(10))
        .build();
    let mut req = agent.post(spec["url"].as_str().unwrap());
    for (k, v) in spec["headers"].as_object().unwrap() {
        req = req.set(k, v.as_str().unwrap())
    }
    if cancel.load(Ordering::Relaxed) {
        return Err("已取消".into());
    }
    let response = req
        .send_bytes(spec["body"].as_str().unwrap().as_bytes())
        .map_err(|e| match e {
            ureq::Error::Status(status, _) => format!("服务请求失败 HTTP {status}"),
            _ => "连接失败，请检查网络".to_string(),
        })?;
    let json: Value =
        serde_json::from_reader(response.into_reader()).map_err(|_| "响应格式无效")?;
    paperling_core::parse(id, &json)
}

// After invoking the system snipper, wait for a change notification only.
// Reading pixels is a separate explicit user action.
pub fn capture_changed(cancel: &AtomicBool) -> bool {
    use windows::core::w;
    use windows::Win32::{
        System::DataExchange::GetClipboardSequenceNumber,
        UI::{Shell::ShellExecuteW, WindowsAndMessaging::SW_SHOWNORMAL},
    };
    unsafe {
        let prior = GetClipboardSequenceNumber();
        let ok = ShellExecuteW(
            None,
            w!("open"),
            w!("ms-screenclip:"),
            None,
            None,
            SW_SHOWNORMAL,
        );
        if ok.0 as isize <= 32 {
            return false;
        }
        for _ in 0..300 {
            if cancel.load(Ordering::Relaxed) {
                return false;
            }
            std::thread::sleep(Duration::from_millis(100));
            if GetClipboardSequenceNumber() != prior {
                return true;
            }
        }
        false
    }
}
struct Apartment;
impl Apartment {
    fn enter() -> windows::core::Result<Self> {
        unsafe {
            windows::Win32::System::WinRT::RoInitialize(
                windows::Win32::System::WinRT::RO_INIT_MULTITHREADED,
            )?;
        }
        Ok(Self)
    }
}
impl Drop for Apartment {
    fn drop(&mut self) {
        unsafe { windows::Win32::System::WinRT::RoUninitialize() }
    }
}

use windows::Win32::{
    Foundation::HWND,
    UI::WindowsAndMessaging::{IsWindowVisible, ShowWindowAsync, SW_SHOWNOACTIVATE},
};
static ROOT: std::sync::atomic::AtomicIsize = std::sync::atomic::AtomicIsize::new(0);

pub fn set_window(cc: &eframe::CreationContext<'_>) {
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    if let RawWindowHandle::Win32(w) = cc.window_handle().expect("native window").as_raw() {
        ROOT.store(w.hwnd.get(), Ordering::Release)
    }
}
pub fn visible() -> bool {
    let hwnd = HWND(ROOT.load(Ordering::Acquire) as *mut _);
    unsafe { IsWindowVisible(hwnd).as_bool() }
}
pub fn wake() {
    // Hidden HWNDs can stop receiving redraws. Wake without activating so the
    // source app retains focus until UI Automation has collected its selection.
    let hwnd = HWND(ROOT.load(Ordering::Acquire) as *mut _);
    if !hwnd.0.is_null() && !visible() {
        unsafe {
            let _ = ShowWindowAsync(hwnd, SW_SHOWNOACTIVATE);
        }
    }
}
