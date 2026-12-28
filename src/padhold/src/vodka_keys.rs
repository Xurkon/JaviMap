use std::{
    ffi::c_void,
    ptr::null_mut,
    sync::{
        atomic::{AtomicBool, AtomicU8, AtomicUsize, Ordering},
        OnceLock,
    },
};

type H = *mut c_void;

#[repr(C)]
struct CursorInfo {
    size: u32,
    flags: u32,
    cursor: H,
    x: i32,
    y: i32,
}

#[link(name = "user32")]
extern "system" {
    fn GetForegroundWindow() -> H;
    fn GetCursorInfo(info: *mut CursorInfo) -> i32;
    fn GetWindowLongPtrW(window: H, index: i32) -> isize;
    fn SetWindowLongPtrW(window: H, index: i32, value: isize) -> isize;
    fn GetPropA(window: H, name: *const u8) -> H;
    fn SetPropA(window: H, name: *const u8, value: H) -> i32;
    fn RemovePropA(window: H, name: *const u8) -> H;
    fn DefWindowProcW(window: H, msg: u32, wp: usize, lp: isize) -> isize;
    fn SetCursor(cursor: H) -> H;
    fn GetCursorPos(point: *mut i32) -> i32;
    fn ScreenToClient(window: H, point: *mut i32) -> i32;
    fn GetClientRect(window: H, rect: *mut crate::raw_mouse::Rect) -> i32;
    fn CallWindowProcW(proc: isize, window: H, msg: u32, wp: usize, lp: isize) -> isize;
    fn GetAsyncKeyState(key: i32) -> i16;
    fn GetWindowThreadProcessId(window: H, pid: *mut u32) -> u32;
    fn MapVirtualKeyW(code: u32, map_type: u32) -> u32;
    fn PostMessageW(window: H, message: u32, wparam: usize, lparam: isize) -> i32;
    fn SetWindowsHookExW(
        kind: i32,
        callback: unsafe extern "system" fn(i32, usize, isize) -> isize,
        module: H,
        thread: u32,
    ) -> H;
    fn UnhookWindowsHookEx(hook: H) -> i32;
    fn CallNextHookEx(hook: H, code: i32, wparam: usize, lparam: isize) -> isize;
}
#[link(name = "kernel32")]
extern "system" {
    fn GetCurrentProcessId() -> u32;
    fn GetModuleHandleW(name: *const u16) -> H;
}

static STATE: OnceLock<Option<usize>> = OnceLock::new();

fn release_needed(state: u8) -> bool { state == 1 }
static HOOK: AtomicUsize = AtomicUsize::new(0);
static WINDOW: AtomicUsize = AtomicUsize::new(0);
static THREAD: AtomicUsize = AtomicUsize::new(0);
static BLOCK_F6: AtomicBool = AtomicBool::new(false);
static CURSOR_CLEARED: AtomicUsize = AtomicUsize::new(0);
// Window properties follow the HWND lifetime, including window recreation.
// Keep the previous procedure per window so a replacement can be guarded too.
const PROC_PROPERTY: &[u8] = b"JaviMap.F6.PreviousProc.v1\0";
static BLOCKED_MESSAGES: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
// I use a reserved LPARAM bit to identify my own queued F6 release.
const RELEASE_TAG: isize = 1 << 27;

#[repr(C)]
struct Message {
    hwnd: H,
    message: u32,
    wparam: usize,
    lparam: isize,
    time: u32,
    x: i32,
    y: i32,
    private: u32,
}

fn is_f6(message: u32, key: usize) -> bool {
    matches!(message, 0x100 | 0x101 | 0x104 | 0x105) && key == 0x75
}

unsafe extern "system" fn get_message(code: i32, wparam: usize, lparam: isize) -> isize {
    if code >= 0 && lparam != 0 && crate::OPEN.load(Ordering::Acquire) {
        let message = &mut *(lparam as *mut Message);
        if BLOCK_F6.load(Ordering::Acquire)
            && message.hwnd as usize == WINDOW.load(Ordering::Acquire)
            && is_f6(message.message, message.wparam)
        {
            if message.lparam & RELEASE_TAG != 0 {
                // The window procedure removes the marker before forwarding.
            } else {
                // I discard other queued F6 messages for this window while my panel is open.
                message.message = 0;
                message.wparam = 0;
                message.lparam = 0;
            }
        }
    }
    CallNextHookEx(null_mut(), code, wparam, lparam)
}

unsafe extern "system" fn guarded_window_proc(window: H, msg: u32, wp: usize, lp: isize) -> isize {
    let previous = GetPropA(window, PROC_PROPERTY.as_ptr()) as isize;
    if previous == 0 {
        return DefWindowProcW(window, msg, wp, lp);
    }
    let active = crate::OPEN.load(Ordering::Acquire)
        && WINDOW.load(Ordering::Acquire) == window as usize
        && HOOK.load(Ordering::Acquire) != 0;
    // JaviMap draws its own pointer. Only clear the Windows cursor over
    // the foreground game client, on its window thread. Never change the
    // global ShowCursor count or the cursor in Snipping Tool.
    if active && msg == 0x0020 && wp == window as usize
        && lp & 0xffff == 1 && GetForegroundWindow() == window
    {
        SetCursor(null_mut());
        CURSOR_CLEARED.store(window as usize, Ordering::Release);
        return 1;
    }
    let mut forwarded = lp;
    if is_f6(msg, wp) {
        if lp & RELEASE_TAG != 0 {
            forwarded &= !RELEASE_TAG;
        } else if active && BLOCK_F6.load(Ordering::Acquire) {
            BLOCKED_MESSAGES.fetch_add(1, Ordering::Relaxed);
            return 0;
        }
    }
    let result = CallWindowProcW(previous, window, msg, wp, forwarded);
    if msg == 0x0082 { // WM_NCDESTROY
        RemovePropA(window, PROC_PROPERTY.as_ptr());
    }
    result
}

// Keep the subclass installed in pass-through mode after closing the panel.
// Removing it out of order could overwrite another mod's subclass.
unsafe fn ensure_window_guard(window: H) -> bool {
    if !GetPropA(window, PROC_PROPERTY.as_ptr()).is_null() { return true; }
    let previous = GetWindowLongPtrW(window, -4);
    if previous == 0 { return false; }
    if SetPropA(window, PROC_PROPERTY.as_ptr(), previous as H) == 0 { return false; }
    let replaced = SetWindowLongPtrW(window, -4, guarded_window_proc as *const () as isize);
    if replaced == 0 {
        RemovePropA(window, PROC_PROPERTY.as_ptr());
        return false;
    }
    // Another subclass may have been installed between the two calls.
    if replaced != previous {
        SetPropA(window, PROC_PROPERTY.as_ptr(), replaced as H);
    }
    true
}

pub fn take_blocked_messages() -> u64 {
    BLOCKED_MESSAGES.swap(0, Ordering::Relaxed)
}

pub unsafe fn stop_guard() {
    let hook = HOOK.swap(0, Ordering::AcqRel);
    let window = WINDOW.swap(0, Ordering::AcqRel) as H;
    BLOCK_F6.store(false, Ordering::Release);
    THREAD.store(0, Ordering::Release);
    if hook != 0 {
        UnhookWindowsHookEx(hook as H);
    }
    if CURSOR_CLEARED.swap(0, Ordering::AcqRel) != 0
        && !window.is_null() && GetForegroundWindow() == window
    {
        // Let the normal window procedure restore the host's cursor.
        request_client_cursor(window);
    }
}

pub unsafe fn sync_guard(open: bool, block_f6: bool, module: H) -> bool {
    if !open {
        stop_guard();
        return true;
    }
    let window = GetForegroundWindow();
    let mut pid = 0;
    let thread = GetWindowThreadProcessId(window, &mut pid);
    if window.is_null() || thread == 0 || pid != GetCurrentProcessId() {
        stop_guard();
        return false;
    }
    let subclass_ready = ensure_window_guard(window);
    if WINDOW.load(Ordering::Acquire) == window as usize
        && THREAD.load(Ordering::Acquire) == thread as usize
        && HOOK.load(Ordering::Acquire) != 0
    {
        BLOCK_F6.store(block_f6, Ordering::Release);
        return subclass_ready;
    }
    stop_guard();
    WINDOW.store(window as usize, Ordering::Release);
    let hook = SetWindowsHookExW(3, get_message, module, thread);
    if hook.is_null() {
        WINDOW.store(0, Ordering::Release);
        false
    } else {
        HOOK.store(hook as usize, Ordering::Release);
        THREAD.store(thread as usize, Ordering::Release);
        BLOCK_F6.store(block_f6, Ordering::Release);
        if subclass_ready {
            request_client_cursor(window);
        }
        subclass_ready
    }
}

// I match the F6 toggle and require both RIP-relative accesses to address the same byte.
fn state_offset(code: &[u8], address: usize) -> Option<usize> {
    if code.len() < 39
        || code[..9] != [0x48, 0x83, 0xff, 0x75, 0xb8, 0, 0, 0, 0]
        || code[9..11] != [0x0f, 0x85]
        || code[15..17] != [0x8a, 0x05]
        || code[21..30] != [0x89, 0xc1, 0x80, 0xf1, 0x01, 0xf0, 0x0f, 0xb0, 0x0d]
        || code[34..39] != [0x75, 0xf1, 0x84, 0xc0, 0x0f]
    {
        return None;
    }
    let load = i32::from_le_bytes(code[17..21].try_into().ok()?) as isize;
    let swap = i32::from_le_bytes(code[30..34].try_into().ok()?) as isize;
    let a = address.checked_add(21)?.checked_add_signed(load)?;
    let b = address.checked_add(34)?.checked_add_signed(swap)?;
    (a == b).then_some(a)
}

unsafe fn find_state() -> Option<usize> {
    let base = GetModuleHandleW(null_mut()) as *const u8;
    if base.is_null() || std::ptr::read_unaligned(base as *const u16) != 0x5a4d {
        return None;
    }
    let nt = std::ptr::read_unaligned(base.add(0x3c) as *const u32) as usize;
    if nt > 0x100000 || std::ptr::read_unaligned(base.add(nt) as *const u32) != 0x4550 {
        return None;
    }
    let optional = nt + 24;
    if std::ptr::read_unaligned(base.add(optional) as *const u16) != 0x20b {
        return None;
    }
    let image_size = std::ptr::read_unaligned(base.add(optional + 56) as *const u32) as usize;
    let count = std::ptr::read_unaligned(base.add(nt + 6) as *const u16) as usize;
    let opt_size = std::ptr::read_unaligned(base.add(nt + 20) as *const u16) as usize;
    let sections = optional.checked_add(opt_size)?;
    if count > 96 || sections.checked_add(count * 40)? > image_size {
        return None;
    }
    let mut ranges = Vec::new();
    for i in 0..count {
        let section = base.add(sections + i * 40);
        let len = std::ptr::read_unaligned(section.add(8) as *const u32) as usize;
        let start = std::ptr::read_unaligned(section.add(12) as *const u32) as usize;
        let flags = std::ptr::read_unaligned(section.add(36) as *const u32);
        if len > 0 && start.checked_add(len)? <= image_size {
            ranges.push((base.add(start) as usize, len, flags));
        }
    }
    let mut found = None;
    for &(start, len, flags) in &ranges {
        if flags & 0x60000000 != 0x60000000 || len < 39 {
            continue;
        }
        let bytes = std::slice::from_raw_parts(start as *const u8, len);
        for i in 0..=len - 39 {
            if bytes[i] != 0x48 || bytes[i + 1] != 0x83 {
                continue;
            }
            if let Some(target) = state_offset(&bytes[i..i + 39], start + i) {
                if !ranges
                    .iter()
                    .any(|&(s, n, f)| f & 0x80000000 != 0 && target >= s && target < s + n)
                {
                    continue;
                }
                if found.is_some() && found != Some(target) {
                    return None;
                }
                found = Some(target);
            }
        }
    }
    found
}

// Retry in short bursts with a cooldown. A missed release or a host that
// restores its state later must not exhaust the budget for the entire session.
#[derive(Default)]
pub struct CursorEnforcement {
    attempts: u8,
    last: Option<std::time::Instant>,
}

impl CursorEnforcement {
    pub fn should_release(&mut self, open: bool, state: Option<u8>, now: std::time::Instant) -> bool {
        if !open || state == Some(0) {
            self.attempts = 0;
            self.last = None;
            return false;
        }
        if state != Some(1) {
            return false;
        }
        if self.attempts >= 3 {
            if self.last.is_some_and(|at| now.duration_since(at) < std::time::Duration::from_secs(5)) {
                return false;
            }
            self.attempts = 0;
        }
        if self.last.is_some_and(|at| now.duration_since(at) < std::time::Duration::from_millis(750)) {
            return false;
        }
        self.attempts += 1;
        self.last = Some(now);
        true
    }
}

pub unsafe fn release_cursor() -> &'static str {
    let Some(state) = *STATE.get_or_init(|| find_state()) else {
        return "state signature unavailable";
    };
    // I only send F6 when VODKA's toggle byte says its cursor is active.
    match (*(state as *const AtomicU8)).load(Ordering::Acquire) {
        0 => return "already off",
        state if release_needed(state) => {}
        _ => return "invalid state",
    }
    let window = GetForegroundWindow();
    let mut pid = 0;
    let thread = GetWindowThreadProcessId(window, &mut pid);
    if window == null_mut() || thread == 0 || pid != GetCurrentProcessId() {
        return "game window unavailable";
    }
    let scan = MapVirtualKeyW(0x75, 0) as isize;
    if scan == 0 {
        return "F6 scan code unavailable";
    }
    let tag =
        if WINDOW.load(Ordering::Acquire) == window as usize && HOOK.load(Ordering::Acquire) != 0 {
            RELEASE_TAG
        } else {
            0
        };
    let down = 1 | (scan << 16) | tag;
    let up = down | (1isize << 30) | (1isize << 31);
    // I queue the release so VODKA's message loop sees it normally.
    let pressed = PostMessageW(window, 0x100, 0x75, down) != 0;
    let released = PostMessageW(window, 0x101, 0x75, up) != 0;
    if pressed && released {
        "F6 queued"
    } else {
        "F6 queue failed"
    }
}

pub fn cursor_state() -> Option<u8> {
    let state = (*STATE.get_or_init(|| unsafe { find_state() }))?;
    Some(unsafe { (*(state as *const AtomicU8)).load(Ordering::Acquire) })
}

// Observe Windows visibility only while this process is foreground. A drawn
// launcher cursor may exist independently of this OS cursor flag.
pub fn foreground_cursor_visible() -> Option<bool> {
    unsafe {
        let window = GetForegroundWindow();
        if window.is_null() { return None; }
        let mut pid = 0;
        GetWindowThreadProcessId(window, &mut pid);
        if pid != GetCurrentProcessId() { return None; }
        let mut info = CursorInfo {
            size: std::mem::size_of::<CursorInfo>() as u32,
            flags: 0,
            cursor: null_mut(),
            x: 0,
            y: 0,
        };
        (GetCursorInfo(&mut info) != 0).then_some(info.flags & 1 != 0)
    }
}

// Ask the window thread to run its cursor procedure only when the pointer
// really is in the foreground client. This also handles focus returns where
// Windows does not send a fresh WM_SETCURSOR on its own.
unsafe fn request_client_cursor(window: H) {
    if GetForegroundWindow() != window { return; }
    let mut point = [0i32; 2];
    let mut rect = crate::raw_mouse::Rect { left: 0, top: 0, right: 0, bottom: 0 };
    if GetCursorPos(point.as_mut_ptr()) == 0
        || ScreenToClient(window, point.as_mut_ptr()) == 0
        || GetClientRect(window, &mut rect) == 0
    { return; }
    if inside_client(point, [rect.left, rect.top, rect.right, rect.bottom]) {
        PostMessageW(window, 0x0020, window as usize, 1 | (0x0200 << 16));
    }
}

fn inside_client(point: [i32; 2], rect: [i32; 4]) -> bool {
    point[0] >= rect[0] && point[0] < rect[2] && point[1] >= rect[1] && point[1] < rect[3]
}

pub fn refresh_client_cursor() {
    unsafe {
        let window = GetForegroundWindow();
        if window.is_null() || WINDOW.load(Ordering::Acquire) != window as usize
            || HOOK.load(Ordering::Acquire) == 0 { return; }
        let mut info = CursorInfo {
            size: std::mem::size_of::<CursorInfo>() as u32,
            flags: 0, cursor: null_mut(), x: 0, y: 0,
        };
        if GetCursorInfo(&mut info) != 0 && info.flags & 1 != 0 && !info.cursor.is_null() {
            request_client_cursor(window);
        }
    }
}

// I observe only F6 while this process owns the foreground window.
pub fn f6_down() -> Option<bool> {
    unsafe {
        let window = GetForegroundWindow();
        if window.is_null() { return None; }
        let mut pid = 0;
        GetWindowThreadProcessId(window, &mut pid);
        if pid != GetCurrentProcessId() { return None; }
        Some(GetAsyncKeyState(0x75) < 0)
    }
}


#[cfg(test)]
mod tests {
    use super::*;
    fn sample() -> [u8; 39] {
        let mut code = [0u8; 39];
        code[..9].copy_from_slice(&[0x48, 0x83, 0xff, 0x75, 0xb8, 0, 0, 0, 0]);
        code[9..11].copy_from_slice(&[0x0f, 0x85]);
        code[15..17].copy_from_slice(&[0x8a, 0x05]);
        code[17..21].copy_from_slice(&79i32.to_le_bytes());
        code[21..30].copy_from_slice(&[0x89, 0xc1, 0x80, 0xf1, 0x01, 0xf0, 0x0f, 0xb0, 0x0d]);
        code[30..34].copy_from_slice(&66i32.to_le_bytes());
        code[34..39].copy_from_slice(&[0x75, 0xf1, 0x84, 0xc0, 0x0f]);
        code
    }
    #[test]
    fn enforcement_is_bounded_and_resets() {
        let mut guard = CursorEnforcement::default();
        let now = std::time::Instant::now();
        assert!(!guard.should_release(false, Some(1), now));
        assert!(guard.should_release(true, Some(1), now));
        assert!(!guard.should_release(true, Some(1), now));
        for ms in [750, 1500] {
            assert!(guard.should_release(true, Some(1), now + std::time::Duration::from_millis(ms)));
        }
        assert!(!guard.should_release(true, Some(1), now + std::time::Duration::from_secs(3)));
        assert!(guard.should_release(true, Some(1), now + std::time::Duration::from_secs(7)));
        assert!(!guard.should_release(true, Some(0), now + std::time::Duration::from_secs(3)));
        assert!(guard.should_release(true, Some(1), now + std::time::Duration::from_secs(3)));
    }
    #[test]
    fn unknown_state_never_queues_a_release() {
        let mut guard = CursorEnforcement::default();
        let now = std::time::Instant::now();
        assert!(!guard.should_release(true, None, now));
        assert!(!guard.should_release(true, Some(2), now));
        assert!(guard.should_release(true, Some(1), now));
    }
    #[test]
    fn cursor_refresh_excludes_borders_and_outside() {
        let rect = [0, 0, 100, 80];
        assert!(inside_client([0, 0], rect));
        assert!(inside_client([99, 79], rect));
        assert!(!inside_client([100, 79], rect));
        assert!(!inside_client([-1, 0], rect));
        assert!(!inside_client([0, 80], rect));
    }
    #[test]
    fn only_enabled_cursor_needs_release() {
        assert!(!release_needed(0));
        assert!(release_needed(1));
        assert!(!release_needed(2));
    }
    #[test]
    fn resolves_only_matching_toggle_targets() {
        let mut code = sample();
        assert_eq!(state_offset(&code, 1000), Some(1100));
        code[30] ^= 1;
        assert_eq!(state_offset(&code, 1000), None);
    }
    #[test]
    fn rejects_other_keys_and_short_code() {
        let mut code = sample();
        code[3] = 0x74;
        assert_eq!(state_offset(&code, 1000), None);
        assert_eq!(state_offset(&code[..20], 1000), None);
    }
}
