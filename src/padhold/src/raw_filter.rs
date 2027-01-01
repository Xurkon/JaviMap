use std::{
    ffi::c_void,
    path::{Path, PathBuf},
    ptr,
    sync::{
        atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering},
        Mutex, OnceLock,
    },
};
type H = *mut c_void;
type Data = unsafe extern "system" fn(H, u32, *mut c_void, *mut u32, u32) -> u32;
type Buffer = unsafe extern "system" fn(*mut c_void, *mut u32, u32) -> u32;
type Key = unsafe extern "system" fn(i32) -> i16;
pub(crate) static READER_READY: AtomicBool = AtomicBool::new(false);
static DATA: AtomicUsize = AtomicUsize::new(0);
static BUFFER: AtomicUsize = AtomicUsize::new(0);
static KEY: AtomicUsize = AtomicUsize::new(0);
static REPORTS: AtomicU64 = AtomicU64::new(0);
static MOTION: AtomicU64 = AtomicU64::new(0);

#[repr(C)]
struct ModuleEntry32W {
    dw_size: u32,
    th32_module_id: u32,
    th32_process_id: u32,
    glbl_cnt_usage: u32,
    proc_cnt_usage: u32,
    mod_base_addr: *mut u8,
    mod_base_size: u32,
    h_module: H,
    sz_module: [u16; 256],
    sz_exe_path: [u16; 260],
}

#[link(name = "kernel32")]
extern "system" {
    fn GetModuleHandleW(name: *const u16) -> H;
    fn GetModuleFileNameW(module: H, path: *mut u16, size: u32) -> u32;
    fn GetModuleHandleExW(flags: u32, name: *const u16, module: *mut H) -> i32;
    fn GetProcAddress(module: H, name: *const u8) -> *const c_void;
    fn GetCurrentProcessId() -> u32;
    fn CreateToolhelp32Snapshot(flags: u32, process_id: u32) -> H;
    fn Module32FirstW(snapshot: H, entry: *mut ModuleEntry32W) -> i32;
    fn Module32NextW(snapshot: H, entry: *mut ModuleEntry32W) -> i32;
    fn CloseHandle(handle: H) -> i32;
    fn VirtualProtect(address: H, size: usize, protection: u32, old: *mut u32) -> i32;
}

const TH32CS_SNAPMODULE: u32 = 0x0000_0008;
const TH32CS_SNAPMODULE32: u32 = 0x0000_0010;
const INVALID_HANDLE_VALUE: H = usize::MAX as H;
const PAGE_READWRITE: u32 = 0x04;

// kind: 0 = GetRawInputData, 1 = GetRawInputBuffer, 2 = GetAsyncKeyState
struct HookedSlot {
    slot: usize,
    original: usize,
    kind: u8,
    mod_start: usize,
}

static HOOKS: OnceLock<Mutex<Vec<HookedSlot>>> = OnceLock::new();
static SCANNED_MODULES: OnceLock<Mutex<Vec<usize>>> = OnceLock::new();

fn hooks_registry() -> &'static Mutex<Vec<HookedSlot>> {
    HOOKS.get_or_init(|| Mutex::new(Vec::new()))
}

fn scanned_registry() -> &'static Mutex<Vec<usize>> {
    SCANNED_MODULES.get_or_init(|| Mutex::new(Vec::new()))
}

// I use the x64 RAWINPUTHEADER layout, followed by RAWMOUSE.
unsafe fn scrub(p: *mut u8, size: usize) {
    if size < 24 { return; }
    let kind = ptr::read_unaligned(p as *const u32);
    // RAWKEYBOARD.VKey is at offset 30. Mark F6 as overrun only while
    // the panel owns input, leaving all other keyboard reports intact.
    if kind == 1 && size >= 40 {
        if ptr::read_unaligned(p.add(30) as *const u16) == 0x75 && (cfg!(test) || crate::input_host::vodka_cursor_enabled()) {
            ptr::write_unaligned(p.add(30) as *mut u16, 0xff);
        }
        return;
    }
    if size < 48 || kind != 0 { return; }
    let motion = ptr::read_unaligned(p.add(36) as *const i32) != 0
        || ptr::read_unaligned(p.add(40) as *const i32) != 0;
    REPORTS.fetch_add(1, Ordering::Relaxed);
    if motion {
        MOTION.fetch_add(1, Ordering::Relaxed);
    }
    ptr::write_bytes(p.add(28), 0, 16);
}

unsafe extern "system" fn data_hook(
    h: H,
    cmd: u32,
    data: *mut c_void,
    size: *mut u32,
    header: u32,
) -> u32 {
    let next: Data = std::mem::transmute(DATA.load(Ordering::Acquire));
    let result = next(h, cmd, data, size, header);
    if blocking()
        && cmd == 0x10000003
        && header == 24
        && !data.is_null()
        && result != u32::MAX
        && result >= 24
    {
        scrub(data as *mut u8, result as usize);
    }
    result
}

unsafe extern "system" fn buffer_hook(data: *mut c_void, size: *mut u32, header: u32) -> u32 {
    let capacity = if size.is_null() { 0 } else { *size as usize };
    let next: Buffer = std::mem::transmute(BUFFER.load(Ordering::Acquire));
    let result = next(data, size, header);
    if blocking() && header == 24 && !data.is_null() && result != u32::MAX {
        let mut offset = 0usize;
        for _ in 0..result {
            if offset.checked_add(24).map_or(true, |n| n > capacity) {
                break;
            }
            let p = (data as *mut u8).add(offset);
            let len = ptr::read_unaligned(p.add(4) as *const u32) as usize;
            if len < 24 || offset.checked_add(len).map_or(true, |n| n > capacity) {
                break;
            }
            scrub(p, len);
            offset = (offset + len + 7) & !7;
        }
    }
    result
}

unsafe extern "system" fn key_hook(key: i32) -> i16 {
    let next: Key = std::mem::transmute(KEY.load(Ordering::Acquire));
    if (crate::raw_relay::RELAY_ACTIVE.load(Ordering::Acquire)
        && crate::OPEN.load(Ordering::Acquire)
        && key == 0x75
        && crate::input_host::vodka_cursor_enabled())
        || (blocking() && matches!(key, 1 | 2 | 4 | 5 | 6))
    {
        0
    } else {
        next(key)
    }
}

fn hook_addr_for_kind(kind: u8) -> usize {
    match kind {
        0 => data_hook as *const () as usize,
        1 => buffer_hook as *const () as usize,
        _ => key_hook as *const () as usize,
    }
}

unsafe fn u16at(p: *const u8, n: usize) -> u16 {
    ptr::read_unaligned(p.add(n) as *const u16)
}
unsafe fn u32at(p: *const u8, n: usize) -> u32 {
    ptr::read_unaligned(p.add(n) as *const u32)
}
unsafe fn c_name<'a>(base: *const u8, rva: usize, limit: usize) -> Option<&'a [u8]> {
    if rva >= limit {
        return None;
    }
    let p = base.add(rva);
    let max = (limit - rva).min(256);
    let len = (0..max).find(|&i| *p.add(i) == 0)?;
    Some(std::slice::from_raw_parts(p, len))
}

pub(crate) fn blocking() -> bool {
    READER_READY.load(Ordering::Acquire) && crate::OPEN.load(Ordering::Acquire)
}

fn wide_null(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

// Host identity must survive launcher process-model changes (VODKA 1.1.2 ran vodka-continued.exe;
// VODKA 1.1.4+/1.1.5 Native runs cache\native\...\larp.exe loading hustler_game.dll).
// Pure decision function so unit tests cover process names, folders and module markers.
pub(crate) fn looks_like_vodka(
    exe_path_lower: &str,
    has_hustler_module: bool,
    has_vodka_launcher_nearby: bool,
) -> bool {
    let normalized = exe_path_lower.replace('/', "\\");
    let name = normalized.rsplit('\\').next().unwrap_or("");
    if matches!(
        name,
        "vodka.exe" | "vodka-continued.exe" | "vodka-legacy.exe" | "vodka-native.exe"
    ) {
        return true;
    }
    if has_vodka_launcher_nearby {
        return true;
    }
    if has_hustler_module
        && (normalized.contains("\\cache\\native\\")
            || normalized.contains("\\native\\")
            || normalized.contains("\\vodka"))
    {
        return true;
    }
    false
}

unsafe fn module_present(name: &str) -> bool {
    !GetModuleHandleW(wide_null(name).as_ptr()).is_null()
}

unsafe fn has_vodka_launcher_upwards(exe_path: &str) -> bool {
    let p = Path::new(exe_path);
    let mut cur: Option<&Path> = p.parent();
    for _ in 0..5 {
        let Some(dir) = cur else { break };
        let candidate: PathBuf = dir.join("vodka-continued-launcher.exe");
        if candidate.exists() {
            return true;
        }
        cur = dir.parent();
    }
    false
}

pub fn is_vodka() -> bool {
    static HOST: OnceLock<bool> = OnceLock::new();
    *HOST.get_or_init(|| unsafe {
        let mut path = vec![0u16; 32768];
        let n = GetModuleFileNameW(ptr::null_mut(), path.as_mut_ptr(), path.len() as u32) as usize;
        if n == 0 || n >= path.len() {
            return false;
        }
        let full = String::from_utf16_lossy(&path[..n]).to_lowercase();
        let has_hustler = module_present("hustler_game.dll");
        let nearby = has_vodka_launcher_upwards(&full);
        looks_like_vodka(&full, has_hustler, nearby)
    })
}

unsafe fn write_iat_ptr(at: *mut usize, value: usize) -> bool {
    let mut old = 0u32;
    if VirtualProtect(at as H, 8, PAGE_READWRITE, &mut old) == 0 {
        return false;
    }
    let atomic_ref = &*(at as *const AtomicUsize);
    let cur = ptr::read_volatile(at);
    atomic_ref.store(value, Ordering::SeqCst);
    let ok = ptr::read_volatile(at) == value || cur == value;
    let mut ignored = 0u32;
    VirtualProtect(at as H, 8, old, &mut ignored);
    ok
}

unsafe fn loaded_modules() -> Vec<(usize, usize)> {
    let mut out = Vec::new();
    let snap = CreateToolhelp32Snapshot(TH32CS_SNAPMODULE | TH32CS_SNAPMODULE32, GetCurrentProcessId());
    if snap.is_null() || snap == INVALID_HANDLE_VALUE {
        return out;
    }
    let mut entry: ModuleEntry32W = std::mem::zeroed();
    entry.dw_size = std::mem::size_of::<ModuleEntry32W>() as u32;
    if Module32FirstW(snap, &mut entry) != 0 {
        loop {
            let start = entry.mod_base_addr as usize;
            let size = entry.mod_base_size as usize;
            if start != 0 && size != 0 {
                out.push((start, size));
            }
            if Module32NextW(snap, &mut entry) == 0 {
                break;
            }
        }
    }
    CloseHandle(snap);
    out
}

// Resolve the real user32.dll functions once so hook trampolines never point into other DLLs' thunks.
unsafe fn ensure_canonical_next() -> bool {
    let u32mod = GetModuleHandleW(wide_null("user32.dll").as_ptr());
    if u32mod.is_null() {
        return false;
    }
    let d = GetProcAddress(u32mod, b"GetRawInputData\0".as_ptr()) as usize;
    let b = GetProcAddress(u32mod, b"GetRawInputBuffer\0".as_ptr()) as usize;
    let k = GetProcAddress(u32mod, b"GetAsyncKeyState\0".as_ptr()) as usize;
    if d == 0 || b == 0 || k == 0 {
        return false;
    }
    DATA.store(d, Ordering::Release);
    BUFFER.store(b, Ordering::Release);
    KEY.store(k, Ordering::Release);
    true
}

unsafe fn scan_module_iat(base: usize, size_hint: usize, own_module: usize) {
    if base == 0 || base == own_module || u16at(base as *const u8, 0) != 0x5a4d {
        return;
    }
    let e_lfanew = u32at(base as *const u8, 0x3c) as usize;
    if e_lfanew > 0x10_0000 {
        return;
    }
    if (e_lfanew + 24 + 128) > (if size_hint > 0 { size_hint } else { e_lfanew + 24 + 128 }) {
        return;
    }
    if u32at(base as *const u8, e_lfanew) != 0x4550 {
        return;
    }
    let opt = e_lfanew + 24;
    if u16at(base as *const u8, opt) != 0x20b {
        return;
    }
    let image_size = u32at(base as *const u8, opt + 56) as usize;
    let mut limit = if image_size == 0 { size_hint } else { image_size };
    if size_hint != 0 && size_hint < limit {
        limit = size_hint;
    }
    limit = limit.min(512 * 1024 * 1024);
    let imports = u32at(base as *const u8, opt + 120) as usize;
    if imports == 0 || imports + 20 > limit {
        return;
    }

    for index in 0..2048usize {
        let desc = imports + index * 20;
        if desc + 20 > limit {
            break;
        }
        let original = u32at(base as *const u8, desc) as usize;
        let first = u32at(base as *const u8, desc + 16) as usize;
        let name_rva = u32at(base as *const u8, desc + 12) as usize;
        if name_rva == 0 && original == 0 && first == 0 {
            break;
        }
        let lookup = if original != 0 { original } else { first };
        if lookup == 0 || first == 0 {
            continue;
        }
        for n in 0..16384usize {
            let o = lookup + n * 8;
            let f = first + n * 8;
            if o + 8 > limit || f + 8 > limit {
                break;
            }
            let thunk = ptr::read_unaligned((base + o) as *const u64);
            if thunk == 0 {
                break;
            }
            if thunk >> 63 != 0 {
                continue;
            }
            let name = match c_name(base as *const u8, (thunk as usize & 0x7fff_ffff_ffff_ffff) + 2, limit) {
                Some(nm) if nm.starts_with(b"Get") => nm,
                _ => continue,
            };
            let kind = match name {
                b"GetRawInputData" => 0u8,
                b"GetRawInputBuffer" => 1u8,
                b"GetAsyncKeyState" => 2u8,
                _ => continue,
            };
            let slot_addr = base + f;
            let slot = slot_addr as *mut usize;
            let our_hook = hook_addr_for_kind(kind);
            let mut reg = hooks_registry().lock().unwrap_or_else(|e| e.into_inner());
            if let Some(existing) = reg.iter().find(|e| e.slot == slot_addr) {
                let cur = ptr::read_volatile(slot);
                if cur != our_hook && cur == existing.original {
                    let _ = write_iat_ptr(slot, our_hook);
                }
            } else {
                let cur = ptr::read_volatile(slot);
                if cur != 0 && cur != our_hook {
                    if write_iat_ptr(slot, our_hook) {
                        reg.push(HookedSlot { slot: slot_addr, original: cur, kind, mod_start: base });
                    }
                }
            }
        }
    }
}

// Idempotent cross-module install: hooks every module's IAT (not only the main EXE),
// remembers original pointers per slot, re-applies on new modules, safe to call periodically.
pub unsafe fn install() -> usize {
    let mut own_module = ptr::null_mut();
    if GetModuleHandleExW(5, data_hook as *const () as *const u16, &mut own_module) == 0 {
        own_module = ptr::null_mut();
    }
    if !ensure_canonical_next() {
        return 0;
    }

    // Pass 1: verify already-known slots that are inside still-loaded modules (cheap, no module string walk).
    let modules = loaded_modules();
    {
        let mut reg = hooks_registry().lock().unwrap_or_else(|e| e.into_inner());
        reg.retain(|e| slot_in_loaded_module(e.slot));
        for entry in reg.iter() {
            if !slot_in_loaded_module(entry.slot) {
                continue;
            }
            let our_hook = hook_addr_for_kind(entry.kind);
            let cur = ptr::read_volatile(entry.slot as *const usize);
            if cur != our_hook && cur == entry.original {
                let _ = write_iat_ptr(entry.slot as *mut usize, our_hook);
            }
        }
    }

    // Pass 2: scan only newly loaded modules' IATs (module names never hardcoded).
    let mut scanned = scanned_registry().lock().unwrap_or_else(|e| e.into_inner());
    for (base, size) in &modules {
        if !scanned.contains(base) {
            scan_module_iat(*base, *size, own_module as usize);
            scanned.push(*base);
        }
    }
    drop(scanned);

    active_hook_count()
}

// Validate a slot address belongs to a currently loaded module under the loader lock,
// avoiding dereferencing addresses from a stale Toolhelp snapshot after FreeLibrary.
fn slot_in_loaded_module(addr: usize) -> bool {
    let mut h: H = ptr::null_mut();
    unsafe {
        // GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS (4) | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT (2)
        GetModuleHandleExW(6, addr as *const u16, &mut h) != 0 && !h.is_null()
    }
}

fn slot_owner_name(addr: usize) -> String {
    unsafe {
        let mut h: H = ptr::null_mut();
        if GetModuleHandleExW(6, addr as *const u16, &mut h) == 0 || h.is_null() {
            return "unloaded".to_string();
        }
        let mut buf = vec![0u16; 260];
        let n = GetModuleFileNameW(h, buf.as_mut_ptr(), buf.len() as u32) as usize;
        if n == 0 || n > buf.len() {
            return "unknown".to_string();
        }
        let full = String::from_utf16_lossy(&buf[..n]);
        full.rsplit(['\\', '/']).next().unwrap_or("unknown").to_string()
    }
}

fn kind_name(kind: u8) -> &'static str {
    match kind {
        0 => "GetRawInputData",
        1 => "GetRawInputBuffer",
        _ => "GetAsyncKeyState",
    }
}

pub fn health_report() -> (usize, usize, Vec<String>) {
    let mut active = 0usize;
    let reg = hooks_registry().lock().unwrap_or_else(|e| e.into_inner());
    let total = reg.len();
    let mut pending = Vec::new();
    for e in reg.iter() {
        if !slot_in_loaded_module(e.slot) {
            continue;
        }
        let our_hook = hook_addr_for_kind(e.kind);
        let cur = unsafe { ptr::read_volatile(e.slot as *const usize) };
        if cur == our_hook {
            active += 1;
        } else if pending.len() < 8 {
            pending.push(format!(
                "{}!{}->0x{:x}",
                slot_owner_name(e.slot),
                kind_name(e.kind),
                cur
            ));
        }
    }
    (active, total, pending)
}

pub fn active_hook_count() -> usize {
    let reg = hooks_registry().lock().unwrap_or_else(|e| e.into_inner());
    reg.iter()
        .filter(|e| {
            if !slot_in_loaded_module(e.slot) || !slot_in_loaded_module(e.mod_start) {
                return false;
            }
            let our_hook = hook_addr_for_kind(e.kind);
            unsafe { ptr::read_volatile(e.slot as *const usize) == our_hook }
        })
        .count()
}

// Restore every IAT slot we own to its original pointer (only slots still pointing to our hooks).
pub unsafe fn uninstall() -> usize {
    let mut reg = hooks_registry().lock().unwrap_or_else(|e| e.into_inner());
    let mut restored = 0usize;
    for e in reg.iter() {
        if !slot_in_loaded_module(e.slot) {
            continue;
        }
        let our_hook = hook_addr_for_kind(e.kind);
        let cur = ptr::read_volatile(e.slot as *const usize);
        if cur == our_hook && write_iat_ptr(e.slot as *mut usize, e.original) {
            restored += 1;
        }
    }
    reg.clear();
    drop(reg);
    scanned_registry()
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clear();
    restored
}

pub fn take_counts() -> (u64, u64) {
    (
        REPORTS.swap(0, Ordering::Relaxed),
        MOTION.swap(0, Ordering::Relaxed),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn module_entry_layout_matches_win32_x64() {
        assert_eq!(std::mem::size_of::<ModuleEntry32W>(), 1080);
    }
    #[test]
    fn vodka_host_detection_handles_legacy_native_and_unknown_layouts() {
        assert!(looks_like_vodka("d:\\game\\gta\\game\\vodka\\vodka-continued.exe", false, false));
        assert!(looks_like_vodka("d:\\game\\gta\\game\\vodka\\cache\\native\\abc\\larp.exe", true, false));
        assert!(looks_like_vodka("d:\\custom\\folder\\cache\\native\\abc\\larp.exe", true, true));
        assert!(looks_like_vodka("d:\\custom\\folder\\native\\vodka-native.exe", false, false));
        assert!(looks_like_vodka("d:\\custom\\larp.exe", true, true));
        assert!(!looks_like_vodka("d:\\game\\gta\\game\\lmb\\larp-znver5.exe", false, false));
        assert!(!looks_like_vodka("d:\\other\\larp.exe", false, false));
        assert!(!looks_like_vodka("d:\\game\\gta\\game\\lmb\\larp-znver5.exe", true, false));
    }
    #[test]
    fn clears_mouse_motion_and_buttons_without_changing_header() {
        let mut packet = [0u8; 48];
        packet[4..8].copy_from_slice(&48u32.to_le_bytes());
        packet[28..44].fill(7);
        unsafe { scrub(packet.as_mut_ptr(), packet.len()) };
        assert_eq!(&packet[4..8], &48u32.to_le_bytes());
        assert!(packet[28..44].iter().all(|&b| b == 0));
    }
    #[test]
    fn suppresses_only_f6_raw_keyboard_reports() {
        let mut packet = [0u8; 40];
        packet[..4].copy_from_slice(&1u32.to_le_bytes());
        packet[30..32].copy_from_slice(&0x75u16.to_le_bytes());
        unsafe { scrub(packet.as_mut_ptr(), packet.len()) };
        assert_eq!(u16::from_le_bytes(packet[30..32].try_into().unwrap()), 0xff);
        packet[30..32].copy_from_slice(&0x74u16.to_le_bytes());
        unsafe { scrub(packet.as_mut_ptr(), packet.len()) };
        assert_eq!(u16::from_le_bytes(packet[30..32].try_into().unwrap()), 0x74);
    }
    #[test]
    fn leaves_keyboard_and_short_packets_untouched() {
        let mut keyboard = [9u8; 48];
        keyboard[0..4].copy_from_slice(&1u32.to_le_bytes());
        let original = keyboard;
        unsafe { scrub(keyboard.as_mut_ptr(), keyboard.len()) };
        assert_eq!(keyboard, original);
        let mut short = [0u8; 24];
        unsafe { scrub(short.as_mut_ptr(), short.len()) };
        assert_eq!(short, [0u8; 24]);
    }
}
