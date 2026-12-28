//! 原始输入鼠标采集（独立后台线程，约 200Hz 轮询消息队列）。
//!
//! 为什么不用 getMouseState 的 x/y：开启 VH_BLOCK_MOUSE_POINTER 后 ViceHook 的 pointerStep
//! 用物理像素的 MSLLHOOKSTRUCT.pt 减逻辑像素的 GetCursorPos，在 150% DPI 下每次移动都多出固定
//! 偏移，把虚拟指针推到 (1,1) 卡死。
//! 这里直接收 WM_INPUT 的硬件相对位移（lLastX/lLastY）与原始按键/滚轮标志，不受光标裁剪或
//! 锁定影响；自己累积归一化位置并夹在 0..1，向反方向移动立即回落，绝不卡死。

use std::ffi::c_void;
use std::ptr::null_mut;
use std::sync::atomic::{AtomicPtr, AtomicU64, Ordering};
use std::time::{Duration, Instant};

type Hwnd = *mut c_void;

static LEGACY_GENERATION: AtomicU64 = AtomicU64::new(0);
static LEGACY_WINDOW: AtomicPtr<c_void> = AtomicPtr::new(null_mut());

#[repr(C)]
pub(crate) struct Rect {
    pub(crate) left: i32,
    pub(crate) top: i32,
    pub(crate) right: i32,
    pub(crate) bottom: i32,
}

#[repr(C)]
struct Msg {
    hwnd: Hwnd, message: u32, wparam: usize, lparam: isize,
    time: u32, pt_x: i32, pt_y: i32, lprivate: u32,
}

#[repr(C)]
struct RawInputDevice {
    usage_page: u16, usage: u16, flags: u32, hwnd: Hwnd,
}

#[link(name = "user32")]
extern "system" {
    fn CreateWindowExW(ex_style: u32, cls: *const u16, name: *const u16, style: u32,
                       x: i32, y: i32, w: i32, h: i32, parent: Hwnd, menu: *mut c_void,
                       inst: *mut c_void, param: *mut c_void) -> Hwnd;
    fn DefWindowProcW(hwnd: Hwnd, msg: u32, wp: usize, lp: isize) -> isize;
    fn PeekMessageW(msg: *mut Msg, hwnd: Hwnd, min: u32, max: u32, remove: u32) -> i32;
    fn RegisterRawInputDevices(rids: *const RawInputDevice, n: u32, cb_size: u32) -> i32;
    fn DestroyWindow(hwnd: Hwnd) -> i32;
    fn GetRawInputData(h: usize, cmd: u32, data: *mut u8, size: *mut u32, hdr_size: u32) -> u32;
    fn GetForegroundWindow() -> Hwnd;
    fn GetWindowThreadProcessId(hwnd: Hwnd, pid: *mut u32) -> u32;
    fn GetClientRect(hwnd: Hwnd, r: *mut Rect) -> i32;
}

#[link(name = "kernel32")]
extern "system" {
    fn GetCurrentProcessId() -> u32;
    fn Sleep(ms: u32);
}

const WS_POPUP: u32 = 0x8000_0000;
const RIDEV_INPUTSINK: u32 = 0x0000_0100;
const RIDEV_REMOVE: u32 = 0x0000_0001;
const RID_INPUT: u32 = 0x1000_0003;
const WM_INPUT: u32 = 0x00FF;
const PM_REMOVE: u32 = 1;

const RI_MOUSE_LEFT_BUTTON_DOWN: u16 = 0x0001;
const RI_MOUSE_LEFT_BUTTON_UP: u16 = 0x0002;
const RI_MOUSE_RIGHT_BUTTON_DOWN: u16 = 0x0004;
const RI_MOUSE_RIGHT_BUTTON_UP: u16 = 0x0008;
const RI_MOUSE_WHEEL: u16 = 0x0400;

unsafe fn game_client_size_if_foreground() -> Option<(f32, f32)> {
    let fg = GetForegroundWindow();
    if fg.is_null() { return None; }
    let mut pid: u32 = 0;
    GetWindowThreadProcessId(fg, &mut pid);
    if pid != GetCurrentProcessId() { return None; }
    let mut rc = Rect { left: 0, top: 0, right: 0, bottom: 0 };
    if GetClientRect(fg, &mut rc) == 0 { return None; }
    let w = (rc.right - rc.left) as f32;
    let h = (rc.bottom - rc.top) as f32;
    if w < 320.0 || h < 180.0 { return None; }
    Some((w, h))
}

unsafe fn unregister(hwnd: Hwnd) {
    let dev = RawInputDevice { usage_page: 1, usage: 2, flags: RIDEV_REMOVE, hwnd };
    RegisterRawInputDevices(&dev, 1, std::mem::size_of::<RawInputDevice>() as u32);
}

pub fn stop() {
    LEGACY_GENERATION.fetch_add(1, Ordering::AcqRel);
    let hwnd = LEGACY_WINDOW.swap(null_mut(), Ordering::AcqRel);
    if !hwnd.is_null() {
        unsafe { unregister(hwnd); }
    }
}

pub fn start(emit_event: usize, log_line: usize) {
    if emit_event == 0 {
        return;
    }
    let emit: unsafe extern "system" fn(*const u8, *const u8) -> i32 =
        unsafe { std::mem::transmute(emit_event) };
    let log: unsafe extern "system" fn(*const u8) = unsafe { std::mem::transmute(log_line) };
    let generation = LEGACY_GENERATION.fetch_add(1, Ordering::AcqRel).wrapping_add(1);

    let _ = std::thread::Builder::new()
        .name("gta6-map-raw-mouse".into())
        .spawn(move || unsafe {
            let cls_w: Vec<u16> = "Static".encode_utf16().chain(std::iter::once(0)).collect();
            let hwnd_raw = CreateWindowExW(
                0, cls_w.as_ptr(), cls_w.as_ptr(), WS_POPUP,
                0, 0, 16, 16, null_mut(), null_mut(), null_mut(), null_mut(),
            );
            if hwnd_raw.is_null() {
                log(b"gta6-map-raw-mouse: window create failed\0".as_ptr());
                return;
            }
            let dev = RawInputDevice { usage_page: 1, usage: 2, flags: RIDEV_INPUTSINK, hwnd: hwnd_raw };
            if RegisterRawInputDevices(&dev, 1, std::mem::size_of::<RawInputDevice>() as u32) == 0 {
                log(b"gta6-map-raw-mouse: RegisterRawInputDevices failed\0".as_ptr());
                DestroyWindow(hwnd_raw);
                return;
            }
            LEGACY_WINDOW.store(hwnd_raw, Ordering::Release);
            if LEGACY_GENERATION.load(Ordering::Acquire) != generation {
                unregister(hwnd_raw);
                if LEGACY_WINDOW.load(Ordering::Acquire) == hwnd_raw {
                    LEGACY_WINDOW.store(null_mut(), Ordering::Release);
                }
                DestroyWindow(hwnd_raw);
                return;
            }
            log(b"gta6-map-raw-mouse: raw input thread ready\0".as_ptr());

            let mut nx: f32 = 0.5;
            let mut ny: f32 = 0.5;
            let mut acc_dx: f32 = 0.0;
            let mut acc_dy: f32 = 0.0;
            let mut acc_wheel: i32 = 0;
            let mut l_held = false;
            let mut r_held = false;
            let mut lc_total: u32 = 0;
            let mut rc_total: u32 = 0;
            let mut sent_lc: u32 = 0;
            let mut sent_rc: u32 = 0;
            let mut was_open = false;
            let mut last_nx = -1.0f32;
            let mut last_ny = -1.0f32;
            let mut last_emit = Instant::now() - Duration::from_millis(200);

            loop {
                if LEGACY_GENERATION.load(Ordering::Acquire) != generation {
                    break;
                }
                // 取消息队列事件，累积位移、滚轮、按键按下计数
                for _ in 0..128 {
                    let mut m = Msg {
                        hwnd: null_mut(), message: 0, wparam: 0, lparam: 0,
                        time: 0, pt_x: 0, pt_y: 0, lprivate: 0,
                    };
                    if PeekMessageW(&mut m, hwnd_raw, 0, 0, PM_REMOVE) == 0 { break; }
                    if m.message == WM_INPUT {
                        let mut size: u32 = 0;
                        GetRawInputData(m.lparam as usize, RID_INPUT, null_mut(), &mut size, 24);
                        if size >= 44 && size <= 64 {
                            let mut buf = [0u8; 64];
                            let got = GetRawInputData(m.lparam as usize, RID_INPUT, buf.as_mut_ptr(), &mut size, 24);
                            if got != u32::MAX && got >= 44 {
                                let dtype = u32::from_le_bytes([buf[0], buf[1], buf[2], buf[3]]);
                                if dtype == 0 { // RIM_TYPEMOUSE
                                    let btn_flags = u16::from_le_bytes([buf[28], buf[29]]);
                                    let btn_data = i16::from_le_bytes([buf[30], buf[31]]) as i32;
                                    if btn_flags & RI_MOUSE_LEFT_BUTTON_DOWN != 0 { lc_total = lc_total.wrapping_add(1); l_held = true; }
                                    if btn_flags & RI_MOUSE_LEFT_BUTTON_UP != 0 { l_held = false; }
                                    if btn_flags & RI_MOUSE_RIGHT_BUTTON_DOWN != 0 { rc_total = rc_total.wrapping_add(1); r_held = true; }
                                    if btn_flags & RI_MOUSE_RIGHT_BUTTON_UP != 0 { r_held = false; }
                                    if btn_flags & RI_MOUSE_WHEEL != 0 { acc_wheel += btn_data; }
                                    let lx = i32::from_le_bytes([buf[36], buf[37], buf[38], buf[39]]);
                                    let ly = i32::from_le_bytes([buf[40], buf[41], buf[42], buf[43]]);
                                    // 过滤极端尖峰（例如切换时的异常包）
                                    if lx.abs() <= 600 { acc_dx += lx as f32; }
                                    if ly.abs() <= 600 { acc_dy += ly as f32; }
                                }
                            }
                        }
                    }
                    DefWindowProcW(m.hwnd, m.message, m.wparam, m.lparam);
                }

                let open = crate::OPEN.load(Ordering::Relaxed);
                let size = game_client_size_if_foreground();
                let mut need_emit = false;
                if !open || size.is_none() {
                    // 面板关或游戏不在前台：清掉暂存的输入，不攒着发
                    was_open = false;
                    acc_dx = 0.0;
                    acc_dy = 0.0;
                    acc_wheel = 0;
                    sent_lc = lc_total;
                    sent_rc = rc_total;
                } else if let Some((cw, ch)) = size {
                    if !was_open {
                        nx = 0.5;
                        ny = 0.5;
                        was_open = true;
                        l_held = false;
                        r_held = false;
                        sent_lc = lc_total;
                        sent_rc = rc_total;
                        acc_dx = 0.0;
                        acc_dy = 0.0;
                        acc_wheel = 0;
                        need_emit = true;
                    }
                    // 灵敏度：原始位移计数 -> 屏幕比例（1.35 倍线性手感，无加速度曲线）
                    const SENS: f32 = 1.35;
                    nx = (nx + acc_dx * SENS / cw).clamp(0.0, 1.0);
                    ny = (ny + acc_dy * SENS / ch).clamp(0.0, 1.0);
                    let d_wheel = acc_wheel;
                    acc_wheel = 0;
                    acc_dx = 0.0;
                    acc_dy = 0.0;

                    let moved = (nx - last_nx).abs() > 0.00015 || (ny - last_ny).abs() > 0.00015;
                    if need_emit
                        || ((moved || d_wheel != 0 || lc_total != sent_lc || rc_total != sent_rc)
                            && last_emit.elapsed() >= Duration::from_millis(4))
                        || last_emit.elapsed() >= Duration::from_millis(120)
                    {
                        let json = format!(
                            "{{\"x\":{:.6},\"y\":{:.6},\"d\":{},\"l\":{},\"r\":{},\"lc\":{},\"rc\":{}}}",
                            nx, ny, d_wheel,
                            if l_held { 1 } else { 0 },
                            if r_held { 1 } else { 0 },
                            lc_total, rc_total,
                        );
                        if let Ok(cs) = std::ffi::CString::new(json) {
                            emit(b"gta6map:mouse\0".as_ptr(), cs.as_ptr() as *const u8);
                        }
                        sent_lc = lc_total;
                        sent_rc = rc_total;
                        last_nx = nx;
                        last_ny = ny;
                        last_emit = Instant::now();
                    }
                }

                Sleep(2);
            }

            unregister(hwnd_raw);
            if LEGACY_WINDOW.load(Ordering::Acquire) == hwnd_raw {
                LEGACY_WINDOW.store(null_mut(), Ordering::Release);
            }
            DestroyWindow(hwnd_raw);
            log(b"gta6-map-raw-mouse: stopped\0".as_ptr());
        });
}
