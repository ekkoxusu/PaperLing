use crate::platform::*;
use eframe::egui::{self as eg, Color32, Context, Key, Ui, ViewportCommand as Cmd};
use global_hotkey::{hotkey::HotKey, GlobalHotKeyEvent, GlobalHotKeyManager, HotKeyState};
use paperling_core::{catalog, plan, remember, target};
use serde_json::{json, Value};
use std::{
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc::{channel, Receiver, Sender},
        Arc,
    },
    thread,
    time::{Duration, Instant},
};
use tray_icon::{
    menu::{Menu, MenuEvent, MenuItem},
    Icon, TrayIcon, TrayIconBuilder,
};
use winreg::{enums::HKEY_CURRENT_USER, RegKey};

const ICON: &[u8] = include_bytes!("../icon.png");
const DEFAULTS: [&str; 3] = ["Ctrl+Alt+Space", "Ctrl+Alt+D", "Ctrl+Alt+S"];
const NAMES: [&str; 3] = ["翻译", "划词翻译", "截图翻译"];
const ACCENT: Color32 = Color32::from_rgb(208, 67, 21);
fn name(i: usize) -> &'static str {
    catalog()["providers"][i].as_str().unwrap()
}
fn lang(i: usize) -> &'static str {
    catalog()["languages"][i].as_str().unwrap()
}
fn code(i: usize) -> &'static str {
    catalog()["codes"][i].as_str().unwrap()
}
fn index(i: Option<u64>, limit: usize) -> usize {
    i.map(|n| n as usize)
        .filter(|&n| n > 0 && n < limit)
        .unwrap_or(1)
}
fn pick(
    ui: &mut Ui,
    id: &str,
    selected: &mut usize,
    options: std::ops::Range<usize>,
    label: fn(usize) -> &'static str,
) -> bool {
    let old = *selected;
    eg::ComboBox::from_id_salt(id)
        .width(106.)
        .selected_text(label(old))
        .show_ui(ui, |ui| {
            for i in options {
                ui.selectable_value(selected, i, label(i));
            }
        });
    old != *selected
}
enum Msg {
    Action(String),
    Snipped(u64, bool),
    Read(u64, String),
    Result(u64, Result<(usize, String), String>),
    Test(usize, Result<String, String>),
}
struct App {
    smoke: Option<u32>,
    _tray: TrayIcon,
    manager: GlobalHotKeyManager,
    registered: Vec<(HotKey, usize)>,
    hotkeys: [String; 3],
    tx: Sender<Msg>,
    rx: Receiver<Msg>,
    ctx: Context,
    cfg: Value,
    registry: RegKey,
    history: Vec<Value>,
    order: Vec<usize>,
    settings: usize,
    keys: Vec<String>,
    launch: bool,
    page: String,
    input: String,
    output: String,
    status: String,
    query: String,
    engine: usize,
    from: usize,
    to: usize,
    manual: bool,
    pending: Option<Instant>,
    generation: u64,
    cancel: Arc<AtomicBool>,
    visible: bool,
    pin: bool,
    focus: bool,
    ime: bool,
    quit: bool,
    had_focus: bool,
}
fn send(ctx: &Context, tx: &Sender<Msg>, m: Msg) {
    let wake_window = matches!(&m, Msg::Action(_) | Msg::Read(..) | Msg::Snipped(..));
    let _ = tx.send(m);
    if wake_window {
        wake()
    }
    ctx.request_repaint();
}
impl App {
    fn new(ctx: &Context) -> Self {
        let mut fonts = eg::FontDefinitions::default();
        for path in ["msyh.ttc", "msyh.ttf", "simhei.ttf", "simsun.ttc"] {
            let root = std::env::var("WINDIR").unwrap_or_else(|_| "C:\\Windows".into());
            if let Ok(data) = std::fs::read(format!("{root}\\Fonts\\{path}")) {
                fonts
                    .font_data
                    .insert("CJK".into(), eg::FontData::from_owned(data).into());
                for f in [eg::FontFamily::Proportional, eg::FontFamily::Monospace] {
                    fonts.families.get_mut(&f).unwrap().push("CJK".into());
                }
                break;
            }
        }
        ctx.set_fonts(fonts);
        ctx.set_visuals(eg::Visuals::light());
        ctx.style_mut(|s| {
            s.spacing.item_spacing = eg::vec2(10., 10.);
            s.spacing.button_padding = eg::vec2(10., 6.);
            s.visuals.selection.bg_fill = Color32::from_rgb(254, 219, 195);
            s.visuals.selection.stroke.color = Color32::BLACK;
            for font in s.text_styles.values_mut() {
                font.size += 2.
            }
        });
        let menu = Menu::new();
        for (id, title) in [
            ("home", "翻译"),
            ("select", "划词翻译"),
            ("capture", "截图翻译"),
            ("history", "历史记录"),
            ("settings", "设置"),
            ("quit", "退出纸译"),
        ] {
            menu.append(&MenuItem::with_id(id, title, true, None))
                .unwrap();
        }
        let img = image::load_from_memory(ICON).unwrap().into_rgba8();
        let tray = TrayIconBuilder::new()
            .with_tooltip("纸译 PaperLing")
            .with_menu(Box::new(menu))
            .with_icon(Icon::from_rgba(img.into_raw(), 256, 256).unwrap())
            .build()
            .unwrap();
        let (tx, rx) = channel();
        let (sender, c) = (tx.clone(), ctx.clone());
        MenuEvent::set_event_handler(Some(move |e: MenuEvent| {
            send(&c, &sender, Msg::Action(e.id.0))
        }));
        let (sender, c) = (tx.clone(), ctx.clone());
        GlobalHotKeyEvent::set_event_handler(Some(move |e: GlobalHotKeyEvent| {
            if e.state == HotKeyState::Pressed {
                send(&c, &sender, Msg::Action(e.id.to_string()))
            }
        }));
        let (registry, _) = RegKey::predef(HKEY_CURRENT_USER)
            .create_subkey(r"Software\PaperLing")
            .unwrap();
        let cfg: Value = registry
            .get_value::<String, _>("Preferences")
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .filter(|v: &Value| v.is_object())
            .unwrap_or(json!({}));
        let history = cfg["recent"].as_array().cloned().unwrap_or_default();
        let order = plan(1, &[], false);
        let mut order: Vec<usize> = serde_json::from_value(cfg["order"].clone()).unwrap_or(order);
        let mut sorted = order.clone();
        sorted.sort();
        if sorted != [1, 2, 3, 4, 5] {
            order = (1..=5).collect()
        }
        let hotkeys = serde_json::from_value(cfg["hotkeys"].clone())
            .unwrap_or_else(|_| DEFAULTS.map(String::from));
        let engine = index(cfg["engine"].as_u64(), 6);
        let to = index(cfg["to"].as_u64(), 16);
        let mut a = Self {
            smoke: std::env::args().any(|a| a == "--ui-smoke").then_some(0),
            _tray: tray,
            manager: GlobalHotKeyManager::new().unwrap(),
            registered: vec![],
            hotkeys,
            tx,
            rx,
            ctx: ctx.clone(),
            cfg,
            registry,
            history,
            order,
            settings: engine,
            keys: vec![String::new(); 2],
            launch: launch(None).unwrap_or(false),
            page: "home".into(),
            input: String::new(),
            output: String::new(),
            query: String::new(),
            status: String::new(),
            engine,
            from: 0,
            to,
            manual: false,
            pending: None,
            generation: 0,
            cancel: Arc::default(),
            visible: true,
            pin: false,
            focus: true,
            ime: false,
            quit: false,
            had_focus: false,
        };
        a.bind();
        if std::env::args().any(|s| s == "--tray") {
            a.hide()
        } else if load(engine).is_none() {
            a.page = "settings".into();
            a.status = "首次使用请先配置一个翻译引擎".into()
        }
        a
    }
    fn persist(&mut self) {
        self.cfg["recent"] = json!(self.history);
        self.cfg["order"] = json!(self.order);
        if self
            .registry
            .set_value("Preferences", &self.cfg.to_string())
            .is_err()
        {
            self.status = "无法写入本机设置".into()
        }
    }
    fn bind(&mut self) {
        for (k, _) in self.registered.drain(..) {
            let _ = self.manager.unregister(k);
        }
        for (i, label) in self.hotkeys.iter().enumerate() {
            if let Ok(k) = label.parse::<HotKey>() {
                if self.manager.register(k).is_ok() {
                    self.registered.push((k, i));
                    continue;
                }
            }
            self.status = format!("快捷键 {label} 格式有误或已占用");
            if let Ok(previous) = serde_json::from_value::<[String; 3]>(self.cfg["hotkeys"].clone())
            {
                for (k, _) in self.registered.drain(..) {
                    let _ = self.manager.unregister(k);
                }
                for (i, old) in previous.iter().enumerate() {
                    if let Ok(k) = old.parse::<HotKey>() {
                        if self.manager.register(k).is_ok() {
                            self.registered.push((k, i))
                        }
                    }
                }
            }
            return;
        }
        self.cfg["hotkeys"] = json!(self.hotkeys);
        self.persist()
    }
    fn invalidate(&mut self) {
        self.generation += 1;
        self.cancel.store(true, Ordering::Relaxed);
        self.pending = None;
        self.status.clear()
    }
    fn hide(&mut self) {
        self.invalidate();
        self.visible = false;
        self.had_focus = false;
        self.ctx.send_viewport_cmd(Cmd::Visible(false));
    }
    fn show(&mut self, page: &str) {
        self.visible = true;
        self.had_focus = false;
        self.page = page.into();
        self.focus = page == "home";
        self.ime = false;
        self.ctx.send_viewport_cmd(Cmd::Visible(true));
        self.ctx.send_viewport_cmd(Cmd::Minimized(false));
        self.ctx.send_viewport_cmd(Cmd::Focus);
    }
    fn reset(&mut self) {
        self.invalidate();
        self.from = 0;
        self.to = index(self.cfg["to"].as_u64(), 16);
        self.manual = false;
        self.input.clear();
        self.output.clear();
        self.pin = false;
        self.engine = index(self.cfg["engine"].as_u64(), 6)
    }
    fn action(&mut self, id: String) {
        let action = self
            .registered
            .iter()
            .find(|(k, _)| k.id().to_string() == id)
            .map(|(_, i)| ["toggle", "select", "capture"][*i])
            .unwrap_or(&id);
        match action {
            "quit" => {
                self.quit = true;
                self.ctx.send_viewport_cmd(Cmd::Close)
            }
            "toggle" if self.visible && self.page == "home" => self.hide(),
            "toggle" | "select" => {
                self.reset();
                let (tx, ctx, g) = (self.tx.clone(), self.ctx.clone(), self.generation);
                if self.visible {
                    self.show("home");
                    return;
                }
                thread::spawn(move || {
                    send(&ctx, &tx, Msg::Read(g, selection().unwrap_or_default()))
                });
            }
            "capture" => {
                self.reset();
                self.hide();
                self.cancel = Arc::default();
                let (tx, c, g, token) = (
                    self.tx.clone(),
                    self.ctx.clone(),
                    self.generation,
                    self.cancel.clone(),
                );
                thread::spawn(move || {
                    thread::sleep(Duration::from_millis(160));
                    if token.load(Ordering::Relaxed) {
                        return;
                    }
                    let changed = capture_changed(&token);
                    if !token.load(Ordering::Relaxed) {
                        send(&c, &tx, Msg::Snipped(g, changed))
                    }
                });
            }
            "home" => {
                self.reset();
                self.show("home")
            }
            "settings" | "history" => {
                self.invalidate();
                self.show(action)
            }
            _ => {}
        }
    }
    fn schedule(&mut self, now: bool) {
        self.invalidate();
        self.output.clear();
        if self.input.trim().is_empty() {
            return;
        }
        let delay = Duration::from_millis(if now { 0 } else { 300 });
        self.pending = Some(Instant::now() + delay);
        self.ctx.request_repaint_after(delay)
    }
    fn start(&mut self) {
        self.pending = None;
        let q = self.input.trim().to_owned();
        let language = if self.from == 0 {
            detect(&q)
        } else {
            code(self.from)
        };
        if !self.manual {
            self.to = target(language, index(self.cfg["to"].as_u64(), 16))
        }
        let (from, to) = (code(self.from), code(self.to));
        let ids = plan(self.engine, &self.order, self.cfg["fallback"] == true);
        let (tx, ctx, g) = (self.tx.clone(), self.ctx.clone(), self.generation);
        self.status = "翻译中…".into();
        self.cancel = Arc::default();
        let token = self.cancel.clone();
        thread::spawn(move || {
            let mut last = "请先配置翻译引擎".to_string();
            for id in ids {
                if token.load(Ordering::Relaxed) {
                    return;
                }
                let Some(keys) = load(id) else { continue };
                match translate(id, &q, from, to, Some(keys), &token) {
                    Ok(s) => {
                        send(&ctx, &tx, Msg::Result(g, Ok((id, s))));
                        return;
                    }
                    Err(e) => last = e,
                }
            }
            send(&ctx, &tx, Msg::Result(g, Err(last)))
        });
    }
    fn receive(&mut self) {
        while let Ok(m) = self.rx.try_recv() {
            match m {
                Msg::Action(id) => self.action(id),
                Msg::Snipped(g, changed) if self.generation == g => {
                    self.show("capture");
                    if !changed {
                        self.status = "未检测到新截图，请先按 Win + Shift + S 截图".into()
                    }
                }
                Msg::Read(g, s) if g == self.generation => {
                    self.show("home");
                    self.input = s;
                    self.schedule(true)
                }
                Msg::Result(g, res) if g == self.generation => match res {
                    Ok((id, s)) => {
                        self.output = s;
                        self.status.clear();
                        self.engine = id;
                        if self.cfg["noHistory"] != true {
                            self.history = remember(
                                std::mem::take(&mut self.history),
                                json!({"input":self.input.trim(),"output":self.output}),
                            );
                            self.persist()
                        }
                    }
                    Err(e) => self.status = e,
                },
                Msg::Test(id, res) if self.page == "settings" && self.settings == id => {
                    self.status = res.map(|s| format!("连接成功 · {s}")).unwrap_or_else(|e| e)
                }
                _ => {}
            }
        }
    }
    fn swap(&mut self) {
        let old = if self.from == 0 {
            (1..16)
                .find(|&i| code(i) == detect(&self.input))
                .unwrap_or(2)
        } else {
            self.from
        };
        self.from = self.to;
        self.to = old;
        self.manual = true;
        if !self.output.is_empty() {
            self.input = self.output.clone()
        }
        self.schedule(true)
    }
    fn home(&mut self, ui: &mut Ui) {
        let mut changed = false;
        ui.horizontal(|ui| {
            changed |= pick(ui, "from", &mut self.from, 0..16, lang);
            if ui.button("⇄").clicked() {
                self.swap()
            }
            if pick(ui, "to", &mut self.to, 1..16, lang) {
                self.manual = true;
                changed = true
            }
            if pick(ui, "engine", &mut self.engine, 1..6, name) {
                self.cfg["engine"] = json!(self.engine);
                self.persist();
                changed = true
            }
            ui.checkbox(&mut self.pin, "固定");
            if ui.button("历史").clicked() {
                self.action("history".into())
            }
            if ui.button("设置").clicked() {
                self.action("settings".into())
            }
        });
        let mut committed = false;
        ui.input(|i| {
            for event in &i.events {
                if let eg::Event::Ime(e) = event {
                    match e {
                        eg::ImeEvent::Preedit(_) => self.ime = true,
                        eg::ImeEvent::Commit(_) => {
                            self.ime = false;
                            committed = true
                        }
                        eg::ImeEvent::Disabled => self.ime = false,
                        _ => {}
                    }
                }
            }
        });
        let mut enter = false;
        if !self.ime && !committed {
            enter = ui.input_mut(|i| i.consume_key(eg::Modifiers::NONE, Key::Enter));
            if ui.input_mut(|i| i.consume_key(eg::Modifiers::CTRL, Key::Enter))
                && !self.output.is_empty()
            {
                ui.ctx().copy_text(self.output.clone());
                self.hide();
                return;
            }
            if ui.input_mut(|i| i.consume_key(eg::Modifiers::CTRL, Key::R)) {
                self.swap()
            }
            if self.input.is_empty() && ui.input(|i| i.key_pressed(Key::ArrowUp)) {
                if let Some(s) = self.history.first() {
                    self.input = s["input"].as_str().unwrap_or_default().into();
                    changed = true
                }
            }
        }
        let r = eg::ScrollArea::vertical()
            .id_salt("input")
            .max_height(120.)
            .show(ui, |ui| {
                ui.add(
                    eg::TextEdit::multiline(&mut self.input)
                        .hint_text("输入或粘贴文本")
                        .font(eg::FontId::proportional(19.))
                        .desired_width(f32::INFINITY)
                        .desired_rows(2),
                )
            })
            .inner;
        if self.focus {
            r.request_focus();
            self.focus = false
        }
        if self.ime {
            self.invalidate()
        } else if changed || r.changed() || enter || committed {
            self.schedule(enter || changed)
        }
        if !self.output.is_empty() {
            ui.separator();
            eg::ScrollArea::vertical()
                .id_salt("out")
                .max_height(110.)
                .show(ui, |ui| {
                    ui.label(eg::RichText::new(&self.output).size(20.));
                });
            ui.horizontal(|ui| {
                if ui.button("复制译文").clicked() {
                    ui.ctx().copy_text(self.output.clone())
                }
                if ui.button("朗读").clicked() {
                    speak(self.output.clone())
                }
            });
        }
    }
    fn preferences(&mut self, ui: &mut Ui) {
        ui.horizontal(|ui| {
            if ui.button("返回翻译").clicked() {
                self.action("home".into())
            }
            ui.heading("翻译引擎");
            if pick(ui, "provider", &mut self.settings, 1..6, name) {
                self.keys = vec![String::new(); 2];
                self.status.clear()
            }
            if ui.button("设为默认").clicked() {
                self.cfg["engine"] = json!(self.settings);
                self.engine = self.settings;
                self.persist();
                self.status = "已设为默认".into()
            }
        });
        let id = self.settings;
        let g = &catalog()["guides"][id];
        let url = g["url"].as_str().unwrap();
        let fields = catalog()["fields"][id].as_array().unwrap();
        let labels = fields
            .iter()
            .map(|s| s.as_str().unwrap())
            .collect::<Vec<_>>();
        let prompt=format!("请参考官方页面（{}），用中文一步步指导我在 Windows 版纸译中配置{}，{}，说明如何获取 {} 并在本机测试和保存，不要索取或展示真实密钥。",url,name(id),g["instruction"].as_str().unwrap(),labels.join(" 和 "));
        ui.horizontal(|ui| {
            if ui.link(g["action"].as_str().unwrap()).clicked() {
                let _ = webbrowser::open(url);
            }
            if ui.button("复制 AI 提示词").clicked() {
                ui.ctx().copy_text(prompt.clone());
                self.status = "已复制到剪贴板".into()
            }
        });
        ui.small(prompt);
        for (j, label) in labels.iter().enumerate() {
            ui.horizontal(|ui| {
                ui.add_sized([155., 25.], eg::Label::new(*label));
                ui.add(
                    eg::TextEdit::singleline(&mut self.keys[j])
                        .password(true)
                        .desired_width(390.),
                );
            });
        }
        ui.horizontal(|ui| {
            let keys = self.keys[..fields.len()]
                .iter()
                .map(|s| s.trim().to_owned())
                .collect::<Vec<_>>();
            if ui.button("测试连接").clicked() {
                let (tx, c) = (self.tx.clone(), self.ctx.clone());
                let k = if keys.iter().all(String::is_empty) {
                    None
                } else {
                    Some(keys.clone())
                };
                self.status = "正在测试…".into();
                thread::spawn(move || {
                    send(
                        &c,
                        &tx,
                        Msg::Test(
                            id,
                            translate(id, "Hello", "en", "zh", k, &AtomicBool::new(false)),
                        ),
                    )
                });
            }
            if ui.button("保存密钥").clicked() {
                if keys.iter().any(String::is_empty) {
                    self.status = "请填完整".into()
                } else if save(id, &keys) {
                    self.keys.fill(String::new());
                    self.status = "已保存到 Windows 凭据管理器".into()
                } else {
                    self.status = "无法写入 Windows 凭据管理器".into()
                }
            }
            if ui.button("移除密钥").clicked() {
                self.status = if save(id, &[]) {
                    "已移除"
                } else {
                    "未找到凭据或无法移除"
                }
                .into();
                self.keys.fill(String::new());
            }
        });
        ui.separator();
        ui.horizontal(|ui| {
            ui.label("默认目标语言");
            let mut to = index(self.cfg["to"].as_u64(), 16);
            if pick(ui, "default", &mut to, 1..16, lang) {
                self.cfg["to"] = json!(to);
                self.persist()
            }
            let mut history = self.cfg["noHistory"] != true;
            if ui.checkbox(&mut history, "保留最近 20 条").changed() {
                self.cfg["noHistory"] = json!(!history);
                self.persist()
            }
            if ui.checkbox(&mut self.launch, "登录启动").changed() {
                match launch(Some(self.launch)) {
                    Ok(v) => self.launch = v,
                    Err(_) => {
                        self.launch = !self.launch;
                        self.status = "无法修改启动设置".into()
                    }
                }
            }
        });
        let mut fallback = self.cfg["fallback"] == true;
        if ui
            .checkbox(&mut fallback, "失败时按顺序将原文发送给其他已配置的云引擎")
            .changed()
        {
            self.cfg["fallback"] = json!(fallback);
            self.persist()
        }
        ui.horizontal(|ui| {
            for i in 0..self.order.len() {
                if ui
                    .button(name(self.order[i]))
                    .on_hover_text("点击向前移动")
                    .clicked()
                    && i > 0
                {
                    self.order.swap(i - 1, i);
                    self.persist()
                }
            }
        });
        ui.separator();
        ui.label("全局快捷键");
        ui.horizontal(|ui| {
            for (i, key) in self.hotkeys.iter_mut().enumerate() {
                ui.vertical(|ui| {
                    ui.small(NAMES[i]);
                    ui.add(eg::TextEdit::singleline(key).desired_width(155.));
                });
            }
        });
        ui.horizontal(|ui| {
            if ui.button("应用快捷键").clicked() {
                self.status = "已应用".into();
                self.bind()
            }
            if ui.button("恢复默认").clicked() {
                self.hotkeys = DEFAULTS.map(String::from);
                self.bind()
            }
        });
    }
    fn recent(&mut self, ui: &mut Ui) {
        ui.horizontal(|ui| {
            if ui.button("返回翻译").clicked() {
                self.action("home".into())
            }
            ui.add(eg::TextEdit::singleline(&mut self.query).hint_text("搜索最近 20 条"));
            if ui.button("清空").clicked() {
                self.history.clear();
                self.persist()
            }
        });
        let mut remove = None;
        for (i, item) in self.history.iter().enumerate() {
            let input = item["input"].as_str().unwrap_or_default();
            let out = item["output"].as_str().unwrap_or_default();
            if !input.contains(&self.query) && !out.contains(&self.query) {
                continue;
            }
            ui.separator();
            ui.label(input);
            ui.strong(out);
            ui.push_id(i, |ui| {
                ui.horizontal(|ui| {
                    if ui.button("复制译文").clicked() {
                        ui.ctx().copy_text(out.to_owned())
                    }
                    if ui.button("删除").clicked() {
                        remove = Some(i)
                    }
                })
            });
        }
        if let Some(i) = remove {
            self.history.remove(i);
            self.persist()
        }
    }
}
impl eframe::App for App {
    fn update(&mut self, ctx: &Context, _: &mut eframe::Frame) {
        self.receive();
        if let Some(frame) = self.smoke {
            if frame < 15 || frame % 50 == 0 {
                trace(&format!(
                    "frame {frame}, page {}, logical {}, HWND {}",
                    self.page,
                    self.visible,
                    visible()
                ));
            }
            self.smoke = Some(frame + 1);
            ctx.request_repaint_after(Duration::from_millis(100));
            match frame {
                0 => {
                    assert_eq!(self.registered.len(), 3);
                    self.show("settings")
                }
                2 => self.show("history"),
                4 => self.show("home"),
                6 => {
                    self.hide();
                    let tx = self.tx.clone();
                    let c = ctx.clone();
                    thread::spawn(move || {
                        thread::sleep(Duration::from_millis(450));
                        trace(&format!("before wake, HWND visible = {}", visible()));
                        if visible() {
                            std::process::exit(21)
                        }
                        send(&c, &tx, Msg::Action("home".into()))
                    });
                }
                12.. if self.visible && visible() && self.page == "home" => {
                    std::fs::write(
                        "smoke.ok",
                        "3 registered hotkeys; settings, history, home, tray hide and reopen",
                    )
                    .unwrap();
                    self.action("quit".into())
                }
                _ => {}
            }
        }
        if self.quit {
            return;
        }
        if ctx.input(|i| i.viewport().close_requested()) {
            ctx.send_viewport_cmd(Cmd::CancelClose);
            self.hide();
            return;
        }
        if !self.visible {
            return;
        }
        if ctx.input(|i| i.key_pressed(Key::Escape)) && !self.ime {
            self.hide();
            return;
        }
        if let Some(t) = self.pending {
            if t <= Instant::now() {
                self.start()
            } else {
                ctx.request_repaint_after(t.saturating_duration_since(Instant::now()))
            }
        }
        let focus = ctx.input(|i| i.focused);
        if self.had_focus && !focus && !self.pin && self.page == "home" {
            self.hide();
            return;
        }
        self.had_focus = focus;
        let h = match self.page.as_str() {
            "settings" => 615.,
            "history" => 470.,
            "capture" => 185.,
            _ if self.output.is_empty() && self.input.is_empty() => 165.,
            _ => 365.,
        };
        if ctx.input(|i| (i.screen_rect().height() - h).abs() > 2.) {
            ctx.send_viewport_cmd(Cmd::InnerSize(eg::vec2(660., h)))
        }
        eg::CentralPanel::default()
            .frame(
                eg::Frame::new()
                    .inner_margin(17)
                    .fill(Color32::from_rgb(250, 251, 253)),
            )
            .show(ctx, |ui| {
                eg::ScrollArea::vertical()
                    .id_salt(&self.page)
                    .show(ui, |ui| {
                        match self.page.as_str() {
                            "settings" => self.preferences(ui),
                            "history" => self.recent(ui),
                            "capture" => {
                                ui.heading("截图翻译");
                                ui.label("确认使用当前剪贴板图片？识别出的文字会发送给当前引擎。");
                                ui.horizontal(|ui| {
                                    if ui.button("识别剪贴板图片").clicked() {
                                        self.invalidate();
                                        self.status = "正在本机识别…".into();
                                        let (c, tx, g) =
                                            (ctx.clone(), self.tx.clone(), self.generation);
                                        thread::spawn(move || match read_image() {
                                            Ok(text) if !text.trim().is_empty() => {
                                                send(&c, &tx, Msg::Read(g, text))
                                            }
                                            Ok(_) => send(
                                                &c,
                                                &tx,
                                                Msg::Result(g, Err("未识别到文字".into())),
                                            ),
                                            Err(e) => send(&c, &tx, Msg::Result(g, Err(e))),
                                        });
                                    }
                                    if ui.button("取消").clicked() {
                                        self.hide()
                                    }
                                });
                            }
                            _ => self.home(ui),
                        }
                        if !self.status.is_empty() {
                            ui.colored_label(ACCENT, &self.status);
                        }
                    });
            });
    }
}
fn trace(line: &str) {
    use std::io::Write;
    if let Ok(mut f) = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open("smoke.log")
    {
        let _ = writeln!(f, "{line}");
    }
}
pub fn run() -> eframe::Result<()> {
    if std::env::args().any(|s| s == "--ui-smoke") {
        trace("enter main");
        std::panic::set_hook(Box::new(|info| trace(&info.to_string())));
    }
    if std::env::args().any(|s| s == "--self-test") {
        assert_eq!(detect("明天见。"), "zh");
        assert_eq!(target("zh", 1), 2);
        assert!(DEFAULTS.iter().all(|s| s.parse::<HotKey>().is_ok()));
        assert!(image::load_from_memory(ICON).is_ok());
        return Ok(());
    }
    let icon = eframe::icon_data::from_png_bytes(ICON).unwrap();
    let opts = eframe::NativeOptions {
        viewport: eg::ViewportBuilder::default()
            .with_title("纸译 PaperLing")
            .with_icon(icon)
            .with_inner_size([660., 365.])
            .with_always_on_top()
            .with_maximize_button(false)
            .with_resizable(false),
        centered: true,
        ..Default::default()
    };
    eframe::run_native(
        "PaperLing",
        opts,
        Box::new(|cc| {
            set_window(cc);
            Ok(Box::new(App::new(&cc.egui_ctx)))
        }),
    )
}
