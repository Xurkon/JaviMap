-- GTA6 内置地图（JaviMap · 加威出品）· 单文件 Lua 模组（ViceHook overlay 自绘，不依赖外部进程）
-- 呼出键默认 R3（rs，右摇杆按下）+ 十字键左，可在 panel_cfg.json 用 {"chord":"rs+left"} 改；不要用含 Y 的组合（车内下车）或 ls+rs（特殊能力）
-- 面板打开期间用 vh.input_owner 接管输入，面板交互用十字键 / 双摇杆 / A / B / X / Y / LB / RB / LT / RT；
-- 手柄提示文字随 vh.pad().kind 实时切换（Xbox / PlayStation；其他手柄可在 panel_cfg.json 用 pad_style 指定 xbox / playstation / switch）
-- 数据：data.json（内容库 + 类说明 + 地名），进度：progress.json（都放在模组目录里）

local OWNER_NAME = "gta6-map-panel"
local OWNER_BLOCK = "keyboard,pad,mouse"
local CFG_FILE = "panel_cfg.json"
local DATA_FILE = "data.json"
local PINYIN_FILE = "pinyin.json"
local IME_FILE = "ime.json"
local CLIP_FILE = "clip.txt"
local PROGRESS_FILE = "progress.json"
-- 通知宿主插件（gta6-map-pad-hold.asi）在面板打开期间 holdGamePad 保留整个手柄；
-- Lua 侧只能挡十字键 / A / B，摇杆、LB/RB/X/Y、扳机得靠插件。
local EVENT_PANEL = "gta6map:panel"
-- 键盘开关键，取 VH 留给模组的空闲键（F5~F10 被 larp/VODKA 等占用，F1~F3、F7~F9 是 VIctory 的）
local TOGGLE_KEY = "PAGEUP"

-- ================= 颜色（0xRRGGBBAA） =================
local C = {
  BG1 = 0x1C0D31F6, BG2 = 0x120E22F5, CARD_DARK = 0x140F26D0,
  WHITE = 0xFFFFFFFF, TEXT = 0xF5F2FAFF, TEXT2 = 0xCFC8DDFF, TEXT3 = 0xA39BB8FF,
  CHAMP = 0xFFF9CBFF, PINK = 0xFD5C88FF, PINKS = 0xFFB2C6FF, ORANGE = 0xFF954CFF,
  GOLD = 0xFFC46BFF, TEAL = 0x91DFECFF, VIOLET = 0x8A3DC1FF, MAGENTA = 0xDB35BBFF,
  OCEAN = 0x3D5FCDFF, GREEN = 0x7BE08AFF, RED = 0xFF8A7AFF, LEMON = 0xFFFF7EFF,
}
local function al(c, a) return (c - (c % 256)) + a end

local BCOL = {
  random = { c1 = C.PINK, c2 = C.ORANGE, glyph = "事", sub = "路边偶遇、突发案件与限时插曲" },
  egg = { c1 = C.VIOLET, c2 = C.MAGENTA, glyph = "蛋", sub = "藏在角落里的神秘事件与彩蛋" },
  collectible = { c1 = C.OCEAN, c2 = C.TEAL, glyph = "集", sub = "散落全图的收集物与独特物品" },
  activity = { c1 = C.ORANGE, c2 = C.LEMON, glyph = "玩", sub = "小游戏、竞速、跳伞与街头挑战" },
}

local DIRS = { "北", "东北", "东", "东南", "南", "西南", "西", "西北" }

-- ================= 手柄按键提示（实时映射） =================
-- vh.pad().kind 给出 "xbox" / "playstation" / "other"（最近使用的手柄）。
-- panel_cfg.json 的 pad_style 可强制 xbox / playstation / switch（默认 auto，跟随 kind；other 按 xbox 显示）。
-- 测试钩子：控制台 lua @random-event-tracker MAP_PAD_FORCE="playstation" 可临时强制提示风格。
local PAD_STYLE_CFG = "auto"
local PAD_KIND = "xbox"
local chord_keys = { "rs", "left" }
MAP_PAD_FORCE = nil
local PAD_LABELS = {
  xbox = { a = "A", b = "B", x = "X", y = "Y", lb = "LB", rb = "RB", lt = "LT", rt = "RT",
           ls = "L3", rs = "R3", start = "菜单", back = "视图",
           up = "↑", down = "↓", left = "←", right = "→", dpad = "十字键", rstick = "右摇杆" },
  playstation = { a = "×", b = "○", x = "□", y = "△", lb = "L1", rb = "R1", lt = "L2", rt = "R2",
                  ls = "L3", rs = "R3", start = "Options", back = "Share",
                  up = "↑", down = "↓", left = "←", right = "→", dpad = "十字键", rstick = "右摇杆" },
  switch = { a = "B", b = "A", x = "Y", y = "X", lb = "L", rb = "R", lt = "ZL", rt = "ZR",
             ls = "L3", rs = "R3", start = "+", back = "−",
             up = "↑", down = "↓", left = "←", right = "→", dpad = "十字键", rstick = "右摇杆" },
}
local function pad_style_key()
  local force = MAP_PAD_FORCE
  if type(force) == "string" and PAD_LABELS[force] then return force end
  if PAD_STYLE_CFG ~= "auto" and PAD_LABELS[PAD_STYLE_CFG] then return PAD_STYLE_CFG end
  if PAD_LABELS[PAD_KIND] then return PAD_KIND end
  return "xbox"
end
local function pl(btn)
  local t = PAD_LABELS[pad_style_key()] or PAD_LABELS.xbox
  return t[btn] or tostring(btn)
end

-- ================= 画布与文字工具 =================
local DW, DH = 1180, 736
local V = { k = 1, ox = 0, oy = 0, sw = 1920, sh = 1080, ui = 1, host = 1 }
local FT = {}

local function ensure_fonts()
  if FT.done then return end
  FT.done = true
  local function f(name, weight)
    local ok, id = pcall(vh.font, name, weight)
    if ok and type(id) == "number" then return id end
    return nil
  end
  FT.reg = f("Microsoft YaHei UI", 400) or 0
  FT.bold = f("Microsoft YaHei UI", 700) or 0
  FT.num = f("Bahnschrift", 600) or 2
end

local function layout()
  local ok, sw, sh = pcall(vh.screen)
  V.raw = tostring(ok) .. ":" .. tostring(sw) .. "x" .. tostring(sh)
  if not ok or not sw or not sh then sw, sh = 1920, 1080 end
  -- 面板永远以真实屏幕中心为原点缩放：k 只由分辨率 × V.ui 决定。
  -- H = V.host 是宿主叠层的过放大系数（DPI 不感知的宿主被 Windows 显示缩放放大后归一化 0.5 落到 0.5×H，
  -- 比如 VODKA 150% 时 0.5 显示在 75%）：坐标和尺寸都除 H 做逆补偿，中心放在 0.5/H。
  -- V.cw / V.ch 是鼠标坐标（真实屏幕比例）对应的可见逻辑范围，鼠标命中换算继续用它。
  local H = V.host or 1
  local k0 = math.min(sw * 0.90 / DW, sh * 0.88 / DH)
  local k = k0 * (V.ui or 1) / H
  V.sw, V.sh, V.k = sw, sh, k
  V.cw, V.ch = sw / H, sh / H
  V.ox = (0.5 / H) * sw - DW * k / 2
  V.oy = (0.5 / H) * sh - DH * k / 2
end

-- 界面缩放（面板大小）与宿主缩放系数（向 DPI 过放大宿主做逆补偿）的档位；
-- V.save 写回 panel_cfg.json（只改 ui_scale / host_scale，其余键原样保留）
V.steps = { 100, 95, 90, 85, 80, 75, 67, 60, 55, 50, 45, 40 }
V.host_steps = { 100, 125, 150 }
function V.save()
  local cfg = {}
  local text = vh.read_file(CFG_FILE)
  if text and text ~= "" then
    local ok, c = pcall(vh.json.decode, text)
    if ok and type(c) == "table" then cfg = c end
  end
  cfg.ui_scale = V.ui
  cfg.host_scale = V.host or 1
  pcall(vh.write_file, CFG_FILE, vh.json.encode(cfg))
end
function V.scale_pct() return math.floor((V.ui or 1) * 100 + 0.5) end
function V.host_pct() return math.floor((V.host or 1) * 100 + 0.5) end
-- 换档：step 为 +1 变小一档 / -1 变大一档，到头不环绕
function V.scale_step(step)
  local cur = V.scale_pct()
  local best, bi = nil, 1
  for i, p in ipairs(V.steps) do
    local d = math.abs(p - cur)
    if not best or d < best then best, bi = d, i end
  end
  bi = math.max(1, math.min(#V.steps, bi + step))
  V.ui = V.steps[bi] / 100
  V.save()
  return V.steps[bi]
end
-- 宿主缩放系数换档：100 / 125 / 150，到头不环绕
function V.host_step(step)
  local cur = V.host_pct()
  local best, bi = nil, 1
  for i, p in ipairs(V.host_steps) do
    local d = math.abs(p - cur)
    if not best or d < best then best, bi = d, i end
  end
  bi = math.max(1, math.min(#V.host_steps, bi + step))
  V.host = V.host_steps[bi] / 100
  V.save()
  return V.host_steps[bi]
end

local function P(px) return (V.ox + px * V.k) / V.sw end
local function Q(py) return (V.oy + py * V.k) / V.sh end
local function DX(px) return px * V.k / V.sw end
local function DY(py) return py * V.k / V.sh end
local function FS(px) return px * V.k / V.sh end

local function grad(x, y, w, h, c1, c2, across, radius, line)
  vh.draw.gradient(P(x), Q(y), DX(w), DY(h), c1, c2, across or false,
    radius and FS(radius) or 0, line and FS(line) or 0)
end

local function solid(x, y, w, h, c, radius)
  vh.draw.gradient(P(x), Q(y), DX(w), DY(h), c, c, false,
    radius and FS(radius) or 0, 0)
end

local function outline(x, y, w, h, c, radius, thick)
  vh.draw.gradient(P(x), Q(y), DX(w), DY(h), c, c, false,
    radius and FS(radius) or 0, FS(thick or 1))
end

local function txt(s, x, y, size, color, align, font)
  if s == nil then return end
  s = tostring(s)
  if s == "" then return end
  vh.draw.text(s, P(x), Q(y), FS(size), color, align or 0, font or FT.reg)
end

local function cw(cp)
  if cp < 128 then return 0.56 end
  return 1.0
end

local function units(s)
  if not s or s == "" then return 0 end
  local u = 0
  for _, cp in utf8.codes(s) do u = u + cw(cp) end
  return u
end

local function wrap_lines(text, max_units)
  local lines = {}
  if not text or text == "" then return lines end
  local src = text .. "\n"
  for para in src:gmatch("(.-)\n") do
    if para == "" then
      lines[#lines + 1] = ""
    else
      if para:find("[\228-\233][\128-\191][\128-\191]") == nil then
        -- 纯英文/ASCII：按单词在空格处折行，避免英文词中间断开
        local line, lw = "", 0
        for word in para:gmatch("%S+") do
          local ww = units(word)
          if line ~= "" and lw + 0.56 + ww > max_units then
            lines[#lines + 1] = line
            line, lw = word, ww
          else
            line = (line == "") and word or (line .. " " .. word)
            lw = lw + (lw > 0 and 0.56 or 0) + ww
          end
          while units(line) > max_units and units(line) > 4 do
            -- 极长单词兜底按字符截断，防溢出
            local cut = ""
            for _, cp in utf8.codes(line) do
              if units(cut .. utf8.char(cp)) > max_units then break end
              cut = cut .. utf8.char(cp)
            end
            lines[#lines + 1] = cut
            line = (string.sub(line, #cut + 1)):gsub("^%s+", "")
          end
        end
        if line ~= "" then lines[#lines + 1] = line end
      else
        local buf, w = {}, 0
        for _, cp in utf8.codes(para) do
          local c = cw(cp)
          if w + c > max_units and #buf > 0 then
            lines[#lines + 1] = table.concat(buf)
            buf, w = {}, 0
          end
          buf[#buf + 1] = utf8.char(cp)
          w = w + c
        end
        if #buf > 0 then lines[#lines + 1] = table.concat(buf) end
      end
    end
  end
  return lines
end

-- 画一段自动换行的文字，返回画完后的 y（设计像素）
local function draw_para(text, x, y, w, max_y, size, color, font, lh)
  if not text or text == "" then return y end
  local max_units = math.max(4, math.floor(w / size))
  local lines = wrap_lines(text, max_units)
  lh = lh or (size * 1.5)
  for _, ln in ipairs(lines) do
    if max_y and y + lh > max_y + 2 then break end
    if ln ~= "" then txt(ln, x, y, size, color, 0, font) end
    y = y + lh
  end
  return y
end

local function draw_section(title, body, x, y, w, max_y, color)
  if not body or body == "" then return y end
  if y + 22 > max_y then return max_y end
  solid(x, y + 3, 3.5, 13, color, 2)
  txt(title, x + 11, y, 13, color, 0, FT.bold)
  y = y + 23
  y = draw_para(body, x, y, w, max_y, 12.5, C.TEXT, FT.reg, 19)
  return y + 9
end

local function draw_pill(x, y, text, size, bg, fg, h)
  h = h or 24
  local w = units(text) * size + size * 1.6
  solid(x, y, w, h, bg, h / 2)
  txt(text, x + w / 2, y + (h - size) / 2 - 1, size, fg, 1, FT.bold)
  return x + w + 8
end

-- 条目 tag 配色（来源、造型类型、安保强度、动物类型、驾驶权限）
local TAG_STYLE = {
  ["野外拾取"] = { 0x7BE08A28, C.GREEN }, ["枪店购买"] = { 0xFF954C2E, C.ORANGE },
  ["帮派据点"] = { 0xFF8A7A2A, C.RED }, ["特殊条件"] = { 0xDB35BB38, 0xF0A8FFFF },
  ["任务获取"] = { 0x3D5FCD45, C.TEAL },
  ["杰森发型"] = { 0x91DFEC24, C.TEAL }, ["杰森胡子"] = { 0x7BE08A24, C.GREEN },
  ["露西娅发型"] = { 0xFD5C8832, C.PINKS }, ["露西娅妆容"] = { 0xFFC46B2A, C.GOLD },
  ["纹身"] = { 0x8A3DC145, 0xD6A8FFFF },
  ["安保高"] = { 0xFF8A7A2A, C.RED }, ["安保中"] = { 0xFF954C2E, C.ORANGE }, ["安保低"] = { 0x7BE08A28, C.GREEN },
  ["哺乳"] = { 0x91DFEC24, C.TEAL }, ["爬行"] = { 0x7BE08A24, C.GREEN }, ["鸟类"] = { 0xFFFF7E24, C.LEMON },
  ["直接开"] = { 0x7BE08A28, C.GREEN }, ["已上锁"] = { 0xFF954C2E, C.ORANGE }, ["需克隆器"] = { 0xFF8A7A2A, C.RED },
  ["固定车位"] = { 0x7BE08A28, C.GREEN }, ["刷街车型"] = { 0xFF954C2E, C.ORANGE },
  ["任务专属"] = { 0xDB35BB38, 0xF0A8FFFF }, ["任务关联"] = { 0x3D5FCD45, C.TEAL },
  ["6辆汽车序列"] = { 0x7BE08A28, C.GREEN }, ["追加摩托委托"] = { 0xFF954C2E, C.ORANGE },
  ["不羁零件"] = { 0x91DFEC24, C.TEAL }, ["利雅塔零件"] = { 0x7BE08A28, C.GREEN },
  ["曼巴零件"] = { 0xFF954C2E, C.ORANGE }, ["组装零件"] = { 0xDB35BB38, 0xF0A8FFFF },
  ["扫10个解锁"] = { 0x91DFEC24, C.TEAL }, ["1010委托"] = { 0x91DFEC24, C.TEAL },
  ["提前获取法"] = { 0x7BE08A28, C.GREEN }, ["收藏自用参考"] = { 0x3D5FCD45, C.TEAL },
  ["裸体派对"] = { 0xFD5C8832, C.PINKS },
  ["固定机位"] = { 0x7BE08A28, C.GREEN }, ["装备补给"] = { 0x91DFEC24, C.TEAL },
}
local function tag_colors(tag)
  local st = TAG_STYLE[tag]
  if st then return st[1], st[2] end
  return al(C.OCEAN, 0x36), C.TEXT2
end

-- ================= 数据加载 =================
local D = {
  buckets = {}, bindex = {}, groups = {}, gindex = {},
  tasks = {}, byid = {}, bygroup = {}, bucket_groups = {},
  guides = {}, labels = {}, gtotal = {}, gdone = {}, btotal = {}, bdone = {},
  top_areas = {}, total = 0, total_done = 0,
}
local S = {
  version = 3, active = nil, done = {},
  -- near_*：「附近雷达」的分类勾选（随机事件 / 彩蛋默认不找，收集品 / 可玩活动默认找；
  -- 黄色战利品箱、斯库普收集箱全图泛滥，默认排除，想找要单独勾上）；near_done = 也列出已完成的；
  -- near_ticks_open = 雷达卡片的分类筛选区是否展开（可折叠，省地方）
  prefs = {
    self_marker = true,
    -- 面板关着时在屏幕上方常驻显示目的地距离
    dest_hud = true,
    -- 到达目的地（20 米内停留 8 秒）自动标记完成，带进度条与完成特效；默认关，怕路过被误标
    auto_done = false,
    -- 到达自动标记完成的读秒时间（秒，5–60，默认 10）
    auto_done_s = 10,
    near_random = false, near_egg = false, near_collectible = true, near_activity = true,
    near_yellow_loot_box = false, near_scoop_container = false,
    near_done = false, near_ticks_open = true,
  },
  last_selected = nil, lang_mode = "auto",
  -- 最近搜索过的关键词（最近的在前，最多 RECENT.MAX 条），搜索页空输入时列出来可一键重搜
  recent_search = {},
}
-- ================= 中英文界面语言（单表 LOC，避免顶层 local 超 200 上限） =================
local LOC = { SYS_LANG = "zh", LANG_MODES = { "auto", "zh", "en" }, MISSING_ZH = {} }

function LOC.has_cjk(str)
  if not str then return false end
  return string.find(str, "[\228-\233][\128-\191][\128-\191]") ~= nil
end

function LOC.refresh_sys_lang()
  local ok, raw = pcall(vh.read_file, "sys_lang.txt")
  if ok and type(raw) == "string" then
    raw = raw:gsub("%s+", ""):lower()
    if raw == "zh" or raw == "en" then LOC.SYS_LANG = raw end
  end
end
LOC.refresh_sys_lang()

function LOC.is_en()
  local m = S.lang_mode or "auto"
  if m == "en" then return true end
  if m == "zh" then return false end
  return LOC.SYS_LANG ~= "zh"
end

LOC.EN = {
  ["随机事件"] = "Random Events",
  ["彩蛋"] = "Easter Eggs",
  ["收集品"] = "Collectibles",
  ["可玩活动"] = "Activities",
  ["路边偶遇、突发案件与限时插曲"] = "Street encounters & incidents",
  ["藏在角落里的神秘事件与彩蛋"] = "Hidden mysteries & secrets",
  ["散落全图的收集物与独特物品"] = "Collectibles & unique items",
  ["小游戏、竞速、跳伞与街头挑战"] = "Minigames, races & challenges",
  ["事"] = "R",
  ["蛋"] = "E",
  ["集"] = "C",
  ["玩"] = "A",
  ["概览"] = "Overview",
  ["附近雷达"] = "Nearby Radar",
  ["设置"] = "Settings",
  ["首"] = "H",
  ["近"] = "N",
  ["设"] = "S",
  ["全部"] = "All",
  ["未完成"] = "To do",
  ["已完成"] = "Done",
  ["已取消完成：%s"] = "Marked incomplete: %s",
  ["已标记完成：%s"] = "Marked done: %s",
  ["已取消目的地：%s"] = "Waypoint cleared: %s",
  ["已设目的地：%s"] = "Waypoint set: %s",
  ["没有可抽取的内容：都完成了"] = "Nothing left to pick — everything is done",
  ["随机抽到：%s，已设目的地"] = "Random pick: %s — waypoint set",
  ["剪贴板没有可粘贴的文字，先在游戏外用输入法复制"] = "Clipboard has no text — copy some outside the game first",
  ["进度已重置"] = "Progress reset",
  ["无法接管输入："] = "Cannot grab input: ",
  ["被其他菜单占用"] = "held by another menu",
  ["当前目的地：%s"] = "Destination: %s",
  ["尚未设置目的地"] = "No destination set",
  ["已完成 %s / %s · %d%%"] = "Done %s / %s · %d%%",
  ["左键 点选 · 右键 返回 · PgUp / %s 开关"] = "LMB select · RMB back · PgUp / %s toggle",
  ["方向键"] = "Arrows",
  ["WASD/方向键"] = "WASD/Arrows",
  ["十字键"] = "D-Pad",
  ["右摇杆"] = "RStick",
  ["十字键/右摇杆"] = "D-Pad/RStick",
  ["菜单"] = "Menu",
  ["视图"] = "View",
  ["长按A"] = "Hold A",
  ["长按×"] = "Hold ×",
  ["长按B"] = "Hold B",
  ["回车"] = "Enter",
  ["回车/空格"] = "Enter/Spc",
  ["字母/数字"] = "A-Z/0-9",
  ["1-5/空格"] = "1-5/Spc",
  ["空格"] = "Space",
  ["选择"] = "Select",
  ["进入"] = "Open",
  ["切换标签"] = "Tabs",
  ["搜索"] = "Search",
  ["随机"] = "Random",
  ["收起"] = "Close",
  ["跳头尾"] = "Top/End",
  ["返回"] = "Back",
  ["输入"] = "Type",
  ["选字上屏"] = "Commit",
  ["换候选"] = "Candidate",
  ["完成输入"] = "Finish",
  ["取消"] = "Cancel",
  ["粘贴中文"] = "Paste text",
  ["设为目的地"] = "Set WP",
  ["标记完成"] = "Done",
  ["筛选"] = "Filter",
  ["改关键词"] = "Edit query",
  ["取消目的地"] = "Clear WP",
  ["抽一个"] = "Roll one",
  ["再抽一个"] = "Roll again",
  ["包含已完成"] = "Include done",
  ["包含已完成：%s"] = "Include done: %s",
  ["切换/确认"] = "Toggle",
  ["探索莱昂尼达"] = "Explore Leonida",
  ["共 %s 个点位的内容索引：查位置、看说明、一键设为游戏目的地。"] = "%s spots indexed: find locations, read notes, set GPS waypoints in one click.",
  ["个点位"] = "spots",
  ["已完成 %s / %s"] = "Done %s / %s",
  ["当前目的地"] = "Current destination",
  ["附近："] = "Near: ",
  ["已同步到地图"] = "Synced to map",
  ["在列表中对该条目再按一次 %s 可取消"] = "Press %s again in the list to cancel",
  ["从顶部标签进入大类，选中条目后短按 %s 即可在游戏地图上设置导航点。"] = "Pick a tab above, then press %s on an entry to set a game map waypoint.",
  ["共 %s 个点位 · %d 类 · 已完成 %s"] = "%s spots · %d groups · %s done",
  ["上下选择分类 · %s 进入列表 · %s 返回"] = "Up/Down choose · %s open · %s back",
  ["共 %s 个点位"] = "%s spots",
  ["已完成 %s"] = "Done %s",
  ["第 %d / %d 类"] = "Group %d / %d",
  ["共 %s 个点位 · 已完成 %s（%d%%）"] = "%s spots · %s done (%d%%)",
  ["主要分布："] = "Main areas: ",
  ["分布：全图各地"] = "Spread across Leonida",
  ["类说明"] = "About",
  ["触发方式"] = "How to start",
  ["提示"] = "Tips",
  ["背景"] = "Details",
  ["触发条件"] = "Conditions",
  ["补充"] = "Notes",
  ["按 %s 或回车进入本类列表，逐条查看并设为目的地。"] = "Press %s or Enter to open the list and set waypoints.",
  ["到达图中标记的位置即可触发或拾取；具体条件以游戏内提示为准。"] = "Go to the marked spot to trigger or pick it up; follow in-game prompts.",
  ["「%s」类内容，全图共 %d 个点位"] = "Category %s: %d spots across the map",
  ["搜"] = "S",
  ["打拼音选字，或首字母 / 英文 / Ctrl+V 粘贴"] = "Type English keywords, or Ctrl+V to paste",
  ["按 F 或 / 搜索 · 支持拼音选字与粘贴中文"] = "Press F or / to search · English & Ctrl+V supported",
  ["正在输入 · 实时筛选"] = "Typing · live results",
  ["←→ 换候选 · 1-5 / 空格上屏 · 回车完成输入 · Esc 取消"] = "←→ candidate · 1-5/Space commit · Enter done",
  ["Ctrl+V 粘贴中文 · 回车完成输入 · Esc 取消"] = "Ctrl+V paste · Enter done · Esc cancel",
  ["按 %s 修改关键词"] = "Press %s to edit query",
  ["支持拼音选字 / Ctrl+V 粘贴中文 / 首字母 / 英文名"] = "Pinyin / initials / English / Ctrl+V",
  ["没有匹配结果"] = "No matches",
  ["找到 %d 条"] = "%d found",
  ["（只显示前 200 条，继续输入可缩小范围）"] = " (top 200 shown — refine search)",
  ["没有对应候选，回车按拼音/首字母搜索"] = "No candidates — press Enter to search",
  ["输入拼音选字，或 Ctrl+V 粘贴中文"] = "Type English keywords, or Ctrl+V to paste",
  ["还没有搜索关键词"] = "No search keywords yet",
  ["例：打 tejing 选 \"特警\"；Ctrl+V 粘贴中文；也可全拼/首字母/英文"] = "Try an English name or keyword; Ctrl+V to paste",
  ["没有符合条件的条目"] = "No matching entries",
  ["换个关键词或拼音再试。"] = "Try a different keyword.",
  ["左右键切换筛选看看。"] = "Use Left/Right to switch filter.",
  [" · 本类第 %s 个"] = " · #%s in group",
  ["列表"] = "List",
  ["第 %d / %d 条"] = "Item %d / %d",
  ["没有可显示的条目"] = "Nothing to show",
  ["坐标 %.0f, %.0f"] = "Coords %.0f, %.0f",
  ["位置示意"] = "Map view",
  ["位置示意图暂不可用，稍后自动重试"] = "Map preview unavailable",
  ["配图暂不可用，稍后自动重试"] = "Image unavailable, will retry",
  ["位置图加载中…"] = "Loading map view…",
  ["配图加载中…"] = "Loading image…",
  ["目的地"] = "Target",
  ["再按 %s 取消目的地"] = "%s Clear waypoint",
  [" 设为目的地"] = " Set waypoint",
  ["已完成 · 长按 %s / 空格取消"] = "Done · hold %s undo",
  ["长按 %s / 空格 标记完成"] = "Hold %s / Space to mark done",
  ["显示偏好与进度管理"] = "Display, language and progress",
  ["自己画黄点标记"] = "Custom yellow pin",
  ["额外绘制一个带名称的黄色位置标记"] = "Also draw a named yellow marker on the map",
  ["重置全部进度"] = "Reset all progress",
  ["清空完成记录和目的地，操作前会二次确认"] = "Clear completion marks and destination (asks first)",
  ["开"] = "ON",
  ["关"] = "OFF",
  ["完成统计"] = "Progress",
  ["总进度 %s / %s（%d%%）"] = "Total %s / %s (%d%%)",
  ["进度存在模组目录的 progress.json，和游戏存档无关；换设备前先备份这个文件。"] = "Saved in progress.json in the mod folder — separate from game saves. Back it up before moving PCs.",
  ["重置全部进度？"] = "Reset all progress?",
  ["会清空全部完成记录，并清除当前目的地。此操作不能撤销。"] = "This clears all completion marks and your current destination. It cannot be undone.",
  ["确认重置"] = "Confirm reset",
  [" 取消"] = " Cancel",
  ["语言 / Language"] = "Language",
  ["默认跟随系统语言，按 A 或左右键切换"] = "Auto follows Windows. Press A or Left/Right",
  ["跟随系统"] = "Auto",
  ["语言已设为：跟随系统"] = "Language: Auto (system)",
  ["语言已设为：中文"] = "Language: 中文",
  ["语言已设为：English"] = "English",
  -- 手柄虚拟键盘
  ["手柄键盘"] = "Controller keyboard",
  ["A 输入 · X 退格 · Y 清空 · B 完成"] = "A type · X backspace · Y clear · B done",
  ["输入拼音，这里出候选字：上键进候选行，A 上屏"] = "Type pinyin and candidates show here: Up to enter, A to commit",
  ["直接输入英文或数字，A 上屏"] = "Type English letters or digits, A to enter",
  ["没有对应候选 · A 直接按拼音搜索"] = "No candidates · A searches the pinyin as typed",
  ["退格"] = "Backspace",
  ["清空"] = "Clear",
  ["完成"] = "Done",
  ["空格"] = "Space",
  ["已清空搜索词"] = "Search cleared",
  ["用手柄键盘打拼音选字，或直接输入英文 / 数字"] = "Use the controller keyboard: pinyin or English",
  ["按 %s 输入 · %s 退格 · %s 清空 · %s 完成"] = "%s type · %s backspace · %s clear · %s done",
  ["拼音候选：上键进候选行，左右选字，%s 上屏"] = "Pinyin candidates: Up to enter, Left/Right to choose, %s to commit",
  -- 附近雷达页
  ["确认"] = "Confirm",
  ["刷新"] = "Refresh",
  ["已刷新附近"] = "Nearby refreshed",
  ["玩家位置 %.0f, %.0f"] = "Your position %.0f, %.0f",
  [" · 符合条件 %d 个"] = " · %d match",
  ["拿不到玩家位置：进入游戏世界后按刷新"] = "Player position unavailable — enter the game world, then refresh",
  ["附近没有符合条件的点位，多勾几个分类试试"] = "No spots nearby match — tick more categories",
  ["全图泛滥的箱子默认不找，免得刷屏"] = "Off by default — they flood the map",
  ["按直线距离列出离你最近的 10 个点位；短按设/取消目的地，长按标记完成，按 Y 跳转详情页。"] = "10 nearest spots by distance; tap to set/clear waypoint, hold to mark done, Y opens its detail page.",
  ["跳转详情页"] = "Detail page",
  ["已是目的地：%s"] = "Already the destination: %s",
  ["已打开分类：%s"] = "Opened category: %s",
  ["收起筛选"] = "Hide filters",
  ["展开筛选"] = "Show filters",
  ["筛选已收起"] = "Filters hidden",
  ["筛选已展开"] = "Filters shown",
  ["筛选已收起 · 已选 %d 项"] = "Filters hidden · %d ticked",
  ["到达自动标记完成"] = "Auto-complete on arrival",
  ["走近目的地 20 米内停留 %d 秒自动标完成，带进度和完成特效；怕路过被误标就保持关闭"] = "Staying within 20 m for %d s marks it done (progress fill + finish effect); keep off if you pass by",
  ["完成读秒时间"] = "Countdown before done",
  ["%d 秒"] = "%d s",
  ["5 秒"] = "5 s",
  ["60 秒"] = "60 s",
  ["完成读秒时间：%d 秒"] = "Countdown: %d s",
  ["已到达，自动标记完成：%s"] = "Arrived, marked done: %s",
  -- 界面缩放 / 宿主缩放
  ["界面缩放"] = "UI scale",
  ["界面缩放：%d%%"] = "UI scale: %d%%",
  ["以屏幕中心为原点缩放面板（默认 100%）；被裁切或觉得太大时调小"] = "Scale the panel around the screen centre (default 100%); shrink it if clipped or too big",
  ["宿主缩放系数"] = "Host scale (DPI)",
  ["宿主缩放系数：%d%%"] = "Host scale: %d%%",
  ["宿主叠层被 Windows 放大时选对应档位（VODKA 1.5× 选 150%）"] = "Pick the factor if the host overlay is stretched by Windows scaling (VODKA 1.5×: 150%)",
  ["微调"] = "Fine-tune",
  ["缩放"] = "Scale",
  -- 离你多远 / 按距离排序
  ["离你 %s"] = "%s from you",
  ["按距离"] = "By distance",
  ["按距离排序"] = "Sort by distance",
  ["排序/筛选"] = "Sort/filter",
  ["筛选：%s"] = "Filter: %s",
  ["未选中条目"] = "No spot selected",
  ["用方向键选择条目，这里会显示详情和配图"] = "Pick a spot with the D-pad — its details and picture show here",
  ["共 %d 条"] = "%d spots",
  ["关闭排序"] = "Sort off",
  ["开启排序"] = "Sort on",
  ["回列表"] = "Back to list",
  ["已按距离排序：最近的在前"] = "Sorted by distance: nearest first",
  ["恢复默认排序"] = "Default order restored",
  ["拿不到玩家位置，暂时不能按距离排序"] = "Player position unavailable — cannot sort by distance yet",
  -- 目的地距离悬浮条
  ["目的地距离悬浮"] = "Destination distance HUD",
  ["设目的地后，面板关着时在屏幕上方常驻显示名称和直线距离"] = "Panel closed: show destination name and distance at the top of the screen",
  ["已到达"] = "Arrived",
  -- 详情滚动
  ["滚动说明"] = "Scroll text",
  ["滚轮/PgDn"] = "Wheel/PgDn",
  -- 最近搜索
  ["最近搜索"] = "Recent searches",
  ["搜过的关键词会留在这里，下次一键重搜"] = "Keywords you searched stay here for one-tap reuse",
  ["点一下或按数字 %s 重搜 · 手柄上下选中按 %s"] = "Click or press %s to search again · pad: Up/Down then %s",
}

LOC.TAG_EN = {
  ["野外拾取"] = "Field Pickup",
  ["枪店购买"] = "Gun Store",
  ["帮派据点"] = "Gang Compound",
  ["特殊条件"] = "Special Condition",
  ["任务获取"] = "Mission",
  ["杰森发型"] = "Jason Hair",
  ["杰森胡子"] = "Jason Beard",
  ["露西娅发型"] = "Lucia Hair",
  ["露西娅妆容"] = "Lucia Makeup",
  ["纹身"] = "Tattoo",
  ["安保高"] = "Sec: High",
  ["安保中"] = "Sec: Med",
  ["安保低"] = "Sec: Low",
  ["哺乳"] = "Mammal",
  ["爬行"] = "Reptile",
  ["鸟类"] = "Bird",
  ["直接开"] = "Direct Drive",
  ["已上锁"] = "Locked",
  ["需克隆器"] = "Key Cloner",
  ["固定车位"] = "Fixed Spot",
  ["刷街车型"] = "Street Spawn",
  ["任务专属"] = "Mission Car",
  ["任务关联"] = "Bonus / Side Car",
  ["6辆汽车序列"] = "6-Car Chain",
  ["追加摩托委托"] = "Bonus Bike Job",
  ["不羁零件"] = "Transgressor Part",
  ["利雅塔零件"] = "Riata Part",
  ["曼巴零件"] = "Mamba Part",
  ["组装零件"] = "Kit Car Part",
  ["扫10个解锁"] = "Scan 10",
  ["1010委托"] = "1010 Contract",
  ["提前获取法"] = "Early Spawn Trick",
  ["收藏自用参考"] = "Collector Variant",
  ["裸体派对"] = "Nude Party",
  ["固定机位"] = "Fixed Heli", ["装备补给"] = "Gear Supply"
}

LOC.GROUP_EN = {
  ["random-event"] = "Random Events",
  ["easter-egg"] = "Easter Eggs",
  ["yellow-loot-box"] = "Yellow Loot Boxes",
  ["scoop-container"] = "Scoop Containers",
  ["meteorite"] = "Meteorites",
  ["safe"] = "Safes & Codes",
  ["unique-weapon"] = "Weapon Variants",
  ["cocaine-flamingo"] = "Cocaine Flamingos",
  ["magazine"] = "Magazines",
  ["ahol-street-art"] = "Ahol Street Art",
  ["gold-doubloon"] = "Gold Doubloons",
  ["style-magazine"] = "Magazine Styles",
  ["kenton-treasure"] = "Kenton's Treasure",
  ["rare-animal"] = "Rare Animals",
  ["luxury-watch"] = "Luxury Watches",
  ["card-right-wing"] = "Cards · Right Wing",
  ["card-nine1nine"] = "Cards · 919",
  ["card-ed-comics"] = "Cards · Ed Comics",
  ["card-jack-of-hearts"] = "Cards · Jack of Hearts",
  ["card-legends-of-ratface"] = "Cards · Ratface Legends",
  ["waink-curiosity"] = "Waink Curiosities",
  ["underwater-discovery"] = "Underwater Finds",
  ["waink-landmark"] = "Waink Landmarks",
  ["card-vice-city-club-de-futbol"] = "Cards · VC Futbol Club",
  ["card-americas-next-top-hooker"] = "Cards · America's Next Top Hooker",
  ["card-los-santos-corkers"] = "Cards · LS Corkers",
  ["card-vice-city-narcos"] = "Cards · VC Narcos",
  ["card-los-santos-panic"] = "Cards · LS Panic",
  ["card-los-santos-pounders"] = "Cards · LS Pounders",
  ["card-vice-city-manatees"] = "Cards · VC Manatees",
  ["card-vice-city-flamingos"] = "Cards · VC Flamingos",
  ["card-liberty-city-swingers"] = "Cards · LC Swingers",
  ["card-liberty-city-wrath"] = "Cards · LC Wrath",
  ["card-liberty-city-penetrators"] = "Cards · LC Penetrators",
  ["souvenir-swimwear"] = "Souvenir & Swimwear Shops",
  ["waink-sculpture"] = "Waink Sculptures",
  ["kitty-litter-lab"] = "Kitty Litter Labs",
  ["card-delights"] = "Cards · Delights",
  ["noflusher-tag"] = "No Flusher Tags",
  ["wyman-car"] = "Wyman's Car Parts",
  ["other-animal"] = "Other Animals",
  ["card-backyard-wrestling"] = "Cards · Backyard Wrestling",
  ["unique-animal"] = "Unique Animals",
  ["book-swap"] = "Book Swaps",
  ["playlist"] = "Unique Playlists",
  ["mural"] = "Murals",
  ["peewee-billboard"] = "Peewee Billboards",
  ["standout-vehicle"] = "Standout Vehicles",
  ["under-the-bridge"] = "Under the Bridges",
  ["stunt-jump"] = "Stunt Jumps",
  ["basketball"] = "Basketball Hoops",
  ["race"] = "Races",
  ["drone-race"] = "Drone Races",
  ["knife-flight"] = "Knife Flights",
  ["gang-operation"] = "Gang Compounds",
  ["smash-n-grab"] = "Smash & Grab Robberies",
  ["fishing"] = "Fishing Spots",
  ["arcade"] = "Arcade Machines",
  ["base-jump"] = "Base Jumps",
  ["pool"] = "Pool Tables",
  ["shooting-range"] = "Shooting Ranges",
  ["vehicle-request-randy"] = "Randy's Vehicle Requests",
  ["meditation"] = "Meditation Spots",
  ["vehicle-request-moses"] = "Moses's Vehicle Requests",
  ["golf"] = "Golf Courses"
}
LOC.BUCKET_EN = { random = "Random Events", egg = "Easter Eggs", collectible = "Collectibles", activity = "Activities" }
LOC.TAB_GLYPH_EN = { home = "H", random = "R", egg = "E", collectible = "C", activity = "A", pick = "N", settings = "S" }
LOC.DIRS_EN = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }

function LOC.T(s0)
  if not s0 then return s0 end
  if not LOC.is_en() then return s0 end
  local v = LOC.EN[s0]
  if v then return v end
  if string.sub(s0, 1, 6) == "长按" then return "Hold " .. string.sub(s0, 7) end
  if LOC.has_cjk(s0) then LOC.MISSING_ZH[s0] = (LOC.MISSING_ZH[s0] or 0) + 1 end
  return s0
end

function LOC.TF(fmt, ...)
  return string.format(LOC.T(fmt), ...)
end

function LOC.L_tname(t)
  if not t then return "" end
  if D.weapon_source and D.weapon_source[t.id] and t.en and t.en ~= "" then
    if LOC.is_en() then return t.en .. " (alternate location)" end
    return t.name .. "（同一武器）"
  end
  if LOC.is_en() and t.en and t.en ~= "" then return t.en end
  return t.name or ""
end

function LOC.L_area(t)
  if not t then return "" end
  if LOC.is_en() then
    if t.area_en and t.area_en ~= "" then return t.area_en end
    if t.area and not LOC.has_cjk(t.area) then return t.area end
    return ""
  end
  return t.area or ""
end

function LOC.L_gname(g)
  if not g then return "" end
  if LOC.is_en() then
    if g.name_en and g.name_en ~= "" then return g.name_en end
    local e = LOC.GROUP_EN[g.slug]
    if e then return e end
  end
  return g.name or g.slug or ""
end

function LOC.L_bname(b)
  if not b then return "" end
  if LOC.is_en() and LOC.BUCKET_EN[b.slug] then return LOC.BUCKET_EN[b.slug] end
  return b.name or b.slug or ""
end

function LOC.tag_txt(tag)
  if LOC.is_en() and tag then return LOC.TAG_EN[tag] or tag end
  return tag or ""
end

function LOC.gfield(guide, key)
  if not guide then return "" end
  if LOC.is_en() then
    local ev = guide[key .. "_en"]
    if ev and ev ~= "" then return ev end
  end
  return guide[key .. "_zh"] or ""
end

local T, TF, is_en = LOC.T, LOC.TF, LOC.is_en

-- ================= 中文输入法索引（ime.json） =================
local IME = { c1 = {}, c2 = {}, w1 = {}, w2 = {} }
local IME_MAX_CANDS = 5

local function ime_bucket(tbl, key, item)
  if not tbl[key] then tbl[key] = {} end
  local b = tbl[key]
  b[#b + 1] = item
end

local function build_ime_index(raw)
  IME = { c1 = {}, c2 = {}, w1 = {}, w2 = {} }
  if type(raw.c) == "table" then
    for py, str in pairs(raw.c) do
      if type(py) == "string" and py ~= "" and type(str) == "string" then
        local rank = 0
        for _, cp in utf8.codes(str) do
          rank = rank + 1
          local item = { py = py, ch = utf8.char(cp), rank = rank }
          ime_bucket(IME.c1, string.sub(py, 1, 1), item)
          if #py >= 2 then ime_bucket(IME.c2, string.sub(py, 1, 2), item) end
        end
      end
    end
  end
  if type(raw.w) == "table" then
    for _, arr in ipairs(raw.w) do
      local py, w, sc = arr[1], arr[2], arr[3]
      if type(py) == "string" and py ~= "" and type(w) == "string" and w ~= "" then
        local item = { py = py, w = w, score = tonumber(sc) or 0 }
        ime_bucket(IME.w1, string.sub(py, 1, 1), item)
        if #py >= 2 then ime_bucket(IME.w2, string.sub(py, 1, 2), item) end
      end
    end
  end
end

local function ime_short(s, n)
  local out, cnt = {}, 0
  for _, cp in utf8.codes(s or "") do
    cnt = cnt + 1
    if cnt > n then return table.concat(out) .. "…" end
    out[#out + 1] = utf8.char(cp)
  end
  return table.concat(out)
end

-- 按当前输入中的拼音串给出候选：拼音完全相等的排最前，其次前缀匹配的词，再前缀匹配的字
local function ime_candidates(comp)
  comp = string.lower(comp or "")
  if comp == "" then return {} end
  local out, seen = {}, {}
  local function take(item, is_word)
    if #comp > #item.py then return end
    if string.sub(item.py, 1, #comp) ~= comp then return end
    local text = is_word and item.w or item.ch
    if seen[text] then return end
    seen[text] = true
    local exact = (#item.py == #comp)
    local score
    if is_word then
      score = (exact and 100000 or 0) + 3000 + #item.w * 300 + math.min(item.score, 5000)
    else
      score = (exact and 90000 or 0) + 1500 - math.min(item.rank, 1000)
    end
    out[#out + 1] = { text = text, py = item.py, score = score, is_word = is_word }
  end
  local key2 = string.sub(comp, 1, 2)
  local key1 = string.sub(comp, 1, 1)
  local wb = (#comp >= 2) and IME.w2[key2] or IME.w1[key1]
  local cb = (#comp >= 2) and IME.c2[key2] or IME.c1[key1]
  if wb then for _, it in ipairs(wb) do take(it, true) end end
  if cb then for _, it in ipairs(cb) do take(it, false) end end
  table.sort(out, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.text < b.text
  end)
  local res = {}
  for i = 1, math.min(IME_MAX_CANDS, #out) do res[i] = out[i] end
  return res
end

-- The two Victor spots share a key. Keep the explanation visible in both entries.
function D.shared_card_description(id, description, english)
  if id ~= "mk_sb1fhd3n" and id ~= "mk_n617e2xa" then return description, english end
  local note = "尚未发现可用于单独自动完成此卡片的位置标识符。游戏报告已收集两张卡片时，两处记录将同时完成。"
  local note_en = "Individual location identifiers have not been discovered for automatic completion of a single card. Both entries complete when the game reports two cards found."
  local function append(text, addition)
    return text ~= "" and (text .. "\n" .. addition) or addition
  end
  return append(description, note), append(english, note_en)
end

local function load_data()
  local raw = vh.read_file(DATA_FILE)
  if not raw or raw == "" then
    vh.log("data.json missing")
    return false
  end
  local ok, data = pcall(vh.json.decode, raw)
  if not ok or type(data) ~= "table" then
    vh.log("data.json decode failed: " .. tostring(data))
    return false
  end
  for i, b in ipairs(data.b or {}) do
    D.buckets[i] = { slug = b[1], name = b[2] }
    D.bindex[b[1]] = i
  end
  for i, g in ipairs(data.g or {}) do
    local b = D.buckets[(g[2] or 0) + 1] or {}
    D.groups[i] = { slug = g[1], bucket = b.slug or "", bi = (g[2] or 0) + 1, name = g[3], total = g[4] or 0, name_en = g[5] or "" }
    if g[1] == "unique-weapon" then D.groups[i].name_en = LOC.GROUP_EN[g[1]] end
    D.gindex[g[1]] = i
    if b.slug and g[1] ~= "kenton-treasure" then
      if not D.bucket_groups[b.slug] then D.bucket_groups[b.slug] = {} end
      local bg = D.bucket_groups[b.slug]
      bg[#bg + 1] = g[1]
    end
  end
  for _, t in ipairs(data.t or {}) do
    local task = {
      id = t[1], gi = (t[2] or 0) + 1, name = t[3] or "", area = t[4] or "",
      desc = t[5] or "", x = t[6] or 0, y = t[7] or 0, en = t[8] or "", note = t[9] or "",
      img = t[10] or "", trig = t[11] or "", thumb = t[12] or "", tag = t[13] or "",
      desc_en = t[14] or "", area_en = t[15] or "",
    }
    task.desc, task.desc_en = D.shared_card_description(task.id, task.desc, task.desc_en)
    D.tasks[#D.tasks + 1] = task
    D.byid[task.id] = task
    if not D.bygroup[task.gi] then D.bygroup[task.gi] = {} end
    local bg = D.bygroup[task.gi]
    task.group_pos = #bg + 1
    bg[#bg + 1] = task
  end
  D.guides = data.u or {}
  local guide = D.guides["unique-weapon"]
  if guide and type(guide.how_en) == "string" then
    guide.how_en = guide.how_en:gsub("Gun Collection", LOC.GROUP_EN["unique-weapon"])
  end
  for _, lb in ipairs(data.l or {}) do
    D.labels[#D.labels + 1] = { lb[1], lb[2] or 0, lb[3] or 0, lb[4] or lb[1] }
  end
  D.total = #D.tasks
  D.area_en_of = {}
  for _, t in ipairs(D.tasks) do
    if t.area and t.area ~= "" and t.area_en and t.area_en ~= "" and not D.area_en_of[t.area] then D.area_en_of[t.area] = t.area_en end
  end
  for gi, arr in pairs(D.bygroup) do
    local cnt, order = {}, {}
    for _, t in ipairs(arr) do
      if t.area and t.area ~= "" then
        if not cnt[t.area] then cnt[t.area] = 0; order[#order + 1] = t.area end
        cnt[t.area] = cnt[t.area] + 1
      end
    end
    table.sort(order, function(a, b) return cnt[a] > cnt[b] end)
    local top = {}
    for i = 1, math.min(3, #order) do top[i] = order[i] end
    D.top_areas[gi] = top
  end
  -- 拼音索引（可选）：pinyin.json 与 tasks 顺序一一对应，缺失时退回纯文本搜索
  local pyraw = vh.read_file(PINYIN_FILE)
  if pyraw and pyraw ~= "" then
    local pyok, py = pcall(vh.json.decode, pyraw)
    if pyok and type(py) == "table" then
      if type(py.g) == "table" then
        for slug, arr in pairs(py.g) do
          if type(arr) == "table" then
            local gi = D.gindex[slug]
            if gi then
              D.groups[gi].pnf = arr[1] or ""
              D.groups[gi].pni = arr[2] or ""
            end
            local bi = D.bindex[slug]
            if bi then
              D.buckets[bi].pnf = arr[1] or ""
              D.buckets[bi].pni = arr[2] or ""
            end
          end
        end
      end
      if type(py.t) == "table" then
        for i, t in ipairs(D.tasks) do
          local arr = py.t[i]
          if type(arr) == "table" then
            t.nf = arr[1] or ""; t.ni = arr[2] or ""
            t.af = arr[3] or ""; t.ai = arr[4] or ""
          end
        end
      end
    else
      vh.log("pinyin.json decode failed: " .. tostring(py))
    end
  end
  -- 中文输入法字词索引（可选）：输入拼音出候选，空格/数字上屏汉字
  local imeraw = vh.read_file(IME_FILE)
  if imeraw and imeraw ~= "" then
    local iok, ime = pcall(vh.json.decode, imeraw)
    if iok and type(ime) == "table" then
      build_ime_index(ime)
    else
      vh.log("ime.json decode failed: " .. tostring(ime))
    end
  else
    vh.log("ime.json missing, pinyin IME candidates off")
  end
  return true
end

-- Game-derived completion is session-only. S.done remains the manual save.
D.game_done = {}
D.game_tracked = {}
D.weapon_source = {}
-- Model rows live only in the category list. Never add them to map tasks,
-- routing, or manual saves.
function D.add_weapon_models(cfg, reader)
  local names = cfg.weapon_names
  if type(names) ~= "table" or not D.gindex or D.gindex["base-weapons"] then return end
  local guns = D.groups[D.gindex["unique-weapon"]]
  local list = guns and D.bucket_groups[guns.bucket]
  if not list then return end
  local gi, rows = #D.groups + 1, {}
  for id in pairs(cfg.weapon_discovery) do
    local name = names[id]
    if type(name) ~= "string" or not name:find("%S") or name:find("%c") or #name > 128 then
      vh.log("invalid base weapon label, skipping model list")
      return
    end
    rows[#rows + 1] = {id=id, gi=gi, name=name, en=name, model=true}
  end
  table.sort(rows, function(a,b) return a.name < b.name end)
  local slug = "base-weapons"
  D.groups[gi] = {slug=slug, bucket=guns.bucket, bi=guns.bi, name="武器",
    name_en="Weapons", total=#rows, models=true}
  D.bygroup[gi], D.gindex[slug], D.model_reader = rows, gi, reader
  for i, existing in ipairs(list) do
    if existing == "unique-weapon" then table.insert(list,i+1,slug); break end
  end
end

function D.row_state(t)
  if t.id == "__belpoint_strait" or t.id == "__bobcat_dive_site" then
    for _, id in ipairs(D.wreck_children[t.id]) do
      if not D.effective_done(id) then return false end
    end
    return true
  end
  if t.category_row then return D.group_complete(D.gindex["kenton-treasure"]) end
  if t.model then return D.model_reader:done(t.id) end
  return D.effective_done(t.id)
end

function D.model_label(t)
  local value = D.row_state(t)
  if value == nil then return is_en() and "Awaiting game data" or "等待游戏数据" end
  if value then return is_en() and "Discovered" or "已发现" end
  return is_en() and "Undiscovered" or "未发现"
end

function D.weapon_locations(cfg, known)
  local links = cfg.reviewed_weapon_locations
  if links == nil then return {} end
  if type(links) ~= "table" then return nil end
  local group = cfg.categories["unique-weapon"]
  if not group or group.provider ~= "stat_int" then return nil end
  local sources = {}
  for id, primary in pairs(links) do
    local a, b = D.byid[id], D.byid[primary]
    local entry = group.entries[primary]
    if known[id] ~= "unique-weapon" or known[primary] ~= "unique-weapon" or
        group.entries[id] or not entry or entry.semantics ~= "variant_owned" or
        not a or not b or not a.en or a.en == "" or a.en ~= b.en or
        not a.img or a.img == "" or a.img ~= b.img then return nil end
    sources[id] = primary
  end
  return sources
end
function D.game_complete(id)
  return D.game_done[D.weapon_source[id] or id] == true
end
function D.effective_done(id)
  if D.game_tracked[D.weapon_source[id] or id] then return D.game_complete(id) end
  return S.done[id] ~= nil or D.game_complete(id)
end

local function compute_counts()
  D.gtotal, D.gdone, D.btotal, D.bdone = {}, {}, {}, {}
  D.total_done = 0
  for _, t in ipairs(D.tasks) do
    local g = D.groups[t.gi]
    local gi = t.gi
    local b = g and g.bucket or ""
    D.gtotal[gi] = (D.gtotal[gi] or 0) + 1
    D.btotal[b] = (D.btotal[b] or 0) + 1
    if D.effective_done(t.id) then
      D.total_done = D.total_done + 1
      D.gdone[gi] = (D.gdone[gi] or 0) + 1
      D.bdone[b] = (D.bdone[b] or 0) + 1
    end
  end
  if D.model_reader then
    local gi = D.gindex["base-weapons"]
    local group = D.groups[gi]
    local found = D.weapon_summary and D.weapon_summary.found or 0
    D.gtotal[gi], D.gdone[gi] = group.total, found
    D.btotal[group.bucket] = (D.btotal[group.bucket] or 0) + group.total
    D.bdone[group.bucket] = (D.bdone[group.bucket] or 0) + found
    D.total, D.total_done = #D.tasks + group.total, D.total_done + found
  end
end

D.ocio_doubloons = {"mk_s04eapgp", "mk_ea5mdt0z", "mk_fyt398pa", "mk_w72fff80"}
D.belpoint_items = {"mk_bavp1545", "mk_qyf8arfz", "mk_mvmwmx8f", "mk_fwgg89rn", "mk_vsfajy20"}

function D.display_group_stats(gi)
  local total, done = D.gtotal[gi] or 0, D.gdone[gi] or 0
  if gi == D.gindex["gold-doubloon"] then
    for _, id in ipairs(D.ocio_doubloons) do
      if D.byid[id] then
        total = total - 1
        if D.effective_done(id) then done = done - 1 end
      end
    end
  end
  return total, done
end

function D.group_complete(gi)
  local total, done = D.display_group_stats(gi)
  return total > 0 and done == total
end

-- Keep per-frame work proportional to changed entries, including linked pins.
function D.update_progress_total(gi, delta, supplemental)
  local group = D.groups[gi]
  local bucket = group.bucket
  D.gdone[gi] = (D.gdone[gi] or 0) + delta
  if group.supplemental or supplemental then return end
  D.bdone[bucket] = (D.bdone[bucket] or 0) + delta
  D.total_done = D.total_done + delta
end

function D.update_pin(id, done)
  if (D.game_done[id] == true) == done then return end
  local affected = {id}
  for other, primary in pairs(D.weapon_source) do
    if primary == id then affected[#affected + 1] = other end
  end
  local before = {}
  for _, pin in ipairs(affected) do before[pin] = D.effective_done(pin) end
  D.game_done[id] = done or nil
  for _, pin in ipairs(affected) do
    local after = D.effective_done(pin)
    if before[pin] ~= after then
      local task = D.byid[pin]
      D.update_progress_total(task.gi, after and 1 or -1, task.supplemental)
    end
  end
end

-- A private override replaces the catalog, including an explicit opt-out.
do
local initialized, enabled, debug_log = false, false, false
local last_state, last_counts = nil, {}
local bundled, scanning, started_ms, scanned, peak_ms = false, true, nil, 0, 0
local function clock_ms()
  if type(vh.ticks) == "function" then
    local ok, value = pcall(vh.ticks)
    if ok and type(value) == "number" then return value end
  end
  return os.time() * 1000
end
local function story_running()
  if not bundled then return true end
  if type(vh.flow_state) ~= "function" then return false end
  local ok, state = pcall(vh.flow_state)
  return ok and type(state) == "table" and state.running == true
end
local multi, last_token, token_seen = nil, nil, false
local save_pending_native = "SCRIPT::_SAVEGAME_IS_LOAD_PENDING"
local has_pending_check = false
local native = "COLLECTABLE::_COLLECTABLE_GET_NUM_FOUND"
local verified_keys = { mk_pzpetqse = 0x79ac573f }
local entries, cursor = {}, 1
local function diagnostic(message)
  if debug_log then vh.log("automatic progress " .. message) end
end
local function clear_game_cache()
  local changed = false
  for id in pairs(D.game_done) do D.game_done[id] = nil; changed = true end
  last_counts = {}
  if D.category_totals then D.category_totals:invalidate() end
  if D.reset_card_diagnostics then D.reset_card_diagnostics() end
  if multi and (started_ms or not scanning) then multi:invalidate() end
  scanning, started_ms, scanned, peak_ms = true, nil, 0, 0
  if D.weapon_summary then changed = true end
  D.weapon_summary = nil
  cursor = 1
  return changed
end
-- A caller with a verified save identity can supply it on every frame.
-- Loading and player switching also invalidate the cache independently.
function D.poll_auto_progress(save_token)
  if token_seen and last_token ~= save_token then
    last_token = save_token
    if clear_game_cache() then compute_counts() end
    return
  end
  last_token, token_seen = save_token, true
  -- Check between polling intervals so a short save-load transition clears
  -- derived state before any further reads.
  if multi and enabled then
    if not story_running() then
      if clear_game_cache() then compute_counts() end
      return
    end
    local ok, pending = pcall(vh.native, has_pending_check and save_pending_native or "DLC::GET_IS_LOADING_SCREEN_ACTIVE")
    if not ok or pending ~= false then
      if clear_game_cache() then compute_counts() end
      return
    end
  end
  local now = clock_ms()
  if not initialized then
    initialized = true
    local raw = vh.read_file("auto_progress.json")
    bundled = raw == nil
    if bundled then raw = vh.read_file("auto_progress.defaults.json") end
    if type(raw) ~= "string" or raw == "" then return end
    local ok, cfg = pcall(vh.json.decode, raw)
    if not ok or type(cfg) ~= "table" then return end
    debug_log = cfg.diagnostics == true
    if not bundled and (cfg.story_mode_confirmed ~= true or cfg.build_confirmed ~= "1.0.2.1") then
      diagnostic("disabled: story/build not confirmed")
      return
    end
    if bundled or cfg.schema == 2 then
      if not bundled and cfg.allow_category_crosswalks ~= true then
        diagnostic("disabled: category crosswalks not enabled")
        return
      end
      local resolved, pending_id = pcall(vh.native_id, save_pending_native)
      has_pending_check = resolved and pending_id and pending_id ~= 0
      if not has_pending_check then
        diagnostic("save-load check unavailable, using loading, switching and player checks")
      end
      local loaded, source = pcall(vh.read_file, "auto_progress.lua")
      if not loaded or type(source) ~= "string" or type(load) ~= "function" then
        vh.log("automatic progress disabled: provider module unavailable")
        return
      end
      local compiled, chunk = pcall(load, source, "@auto_progress.lua", "t", _ENV)
      if not compiled or not chunk then
        vh.log("automatic progress disabled: provider module could not be loaded")
        return
      end
      local executed, adapter = pcall(chunk)
      if not executed or type(adapter) ~= "table" or type(adapter.new) ~= "function" then
        vh.log("automatic progress disabled: invalid provider module")
        return
      end
      local known = {}
      for id, task in pairs(D.byid) do
        local group = D.groups[task.gi]
        if group then known[id] = group.slug end
      end
      if bundled then
        local expanded, catalog = pcall(adapter.bundled, cfg)
        if not expanded or not catalog then vh.log("automatic progress disabled: invalid catalog"); return end
        cfg = catalog
        if type(cfg.coordinates) == "table" then
          D.item_positions = {}
          for id, c in pairs(cfg.coordinates) do
            local task = D.byid[id]
            if task and type(c) == "table" and type(c.x) == "number" and
                type(c.y) == "number" and type(c.z) == "number" then
              D.item_positions[id] = { x = c.x, y = c.y, z = c.z }
              task.x, task.y, task.source_z = c.x, c.y, c.z
            end
          end
        end
      end
      local diag_ok, diag_raw = pcall(vh.read_file, "card_diagnostics.json")
      if diag_ok and type(diag_raw) == "string" and diag_raw ~= "" and adapter.card_diagnostics then
        local parsed, options = pcall(vh.json.decode, diag_raw)
        if parsed and type(options) == "table" and options.enabled == true and type(options.target) == "string" then
          D.card_observer, D.card_summary, D.reset_card_diagnostics = adapter.card_diagnostics(vh, options.target)
        end
      end
      local created, batch, reason = pcall(adapter.new_categories, cfg, known, vh, bundled, D.card_observer)
      if not created or not batch then
        vh.log("automatic progress disabled: invalid category crosswalk")
        return
      end
      local sources = D.weapon_locations(cfg, known)
      if not sources then vh.log("invalid alternate weapon locations, ignoring links") end
      D.weapon_source = sources or {}
      D.game_tracked = {}
      for id in pairs(D.byid) do
        if batch:tracks(id) then D.game_tracked[id] = true end
      end
      compute_counts()
      if cfg.weapon_discovery ~= nil and not batch.weapon_discovery then
        vh.log("weapon discovery unavailable, ignoring model list")
      end
      if batch.weapon_discovery then
        D.add_weapon_models(cfg, batch.weapon_discovery)
        if D.model_reader then compute_counts() end
      end
      if bundled and adapter.new_category_totals then
        D.category_totals = adapter.new_category_totals(vh)
        D.count_mismatch = adapter.count_mismatch
      end
      multi, enabled = batch, true
      diagnostic("category crosswalks enabled for confirmed story build")
      if not story_running() then return end
    else
    -- Optional local crosswalk. These candidates are inferred from a unique
    -- style-group spatial match and require explicit operator acceptance.
    if cfg.allow_style_candidates == true and type(cfg.style_candidates) == "table" then
      local additions, used = {}, {}
      for _, key in pairs(verified_keys) do used[key] = true end
      for id, hex in pairs(cfg.style_candidates) do
        local task = D.byid[id]
        local group = task and D.groups[task.gi]
        local key = type(hex) == "string" and hex:match("^0x%x%x%x%x%x%x%x%x$") and tonumber(hex)
        if verified_keys[id] and key == verified_keys[id] then
          -- The local crosswalk may also contain the independently verified item.
        elseif not group or group.slug ~= "style-magazine" or not key or used[key] or verified_keys[id] then
          vh.log("automatic progress disabled: invalid style crosswalk")
          return
        else
          additions[id], used[key] = key, true
        end
      end
      for id, key in pairs(additions) do verified_keys[id] = key end
      diagnostic("provisional style crosswalk loaded")
    end
    local names = { "DLC::GET_IS_LOADING_SCREEN_ACTIVE", "STREAMING::IS_PLAYER_SWITCH_IN_PROGRESS",
      "PLAYER::IS_PLAYER_PLAYING", native }
    for _, name in ipairs(names) do
      local resolved, id = pcall(vh.native_id, name)
      if not resolved or not id or id == 0 then
        vh.log("automatic progress disabled: native unavailable " .. name)
        return
      end
    end
    for id, key in pairs(verified_keys) do
      entries[#entries + 1] = { id = id, key = key }
      D.game_tracked[id] = true
    end
    compute_counts()
    table.sort(entries, function(a, b) return a.id < b.id end)
    enabled = true
    diagnostic("enabled for confirmed story build")
    end
  end
  if not enabled then return end
  local changed = false
  local ok, err = pcall(function()
    local ready = vh.native("DLC::GET_IS_LOADING_SCREEN_ACTIVE") == false and
      vh.native("STREAMING::IS_PLAYER_SWITCH_IN_PROGRESS") == false and
      vh.native("PLAYER::IS_PLAYER_PLAYING", 0) == true and
      (not has_pending_check or vh.native(save_pending_native) == false)
    local state = ready and "ready" or "waiting"
    if state ~= last_state then diagnostic("state=" .. state); last_state = state end
    if not ready then changed = clear_game_cache() or changed; return end
    if multi then
      local start = clock_ms()
      -- Read one category each frame before the marker budget can be exhausted.
      -- Counts are informational and never identify individual markers.
      if D.category_totals then
        local event = D.category_totals:poll(true, save_token, now)
        if event and D.meteorite_notice then D.meteorite_notice(event) end
      end
      if not started_ms then started_ms = start end
      if not multi:needs_sweep() then multi:restart_sweep() end
      local ids, count = multi:step_burst(true, scanning and 12 or 256, save_token, function()
        return clock_ms() - start >= 1
      end, scanning and 16 or 256)
      if multi.weapon_discovery then
        local summary = multi.weapon_discovery:summary()
        if D.model_reader then
          local delta = summary.found - (D.weapon_summary and D.weapon_summary.found or 0)
          if delta ~= 0 then D.update_progress_total(D.gindex["base-weapons"], delta) end
        end
        D.weapon_summary = summary
      end
      for _, id in ipairs(ids) do
        local value = multi:done(id)
        if debug_log then diagnostic("marker=" .. id .. " derived=" .. tostring(value)) end
        D.update_pin(id, value == true)
      end
      if scanning then
        scanned = scanned + count
        local finish = clock_ms()
        peak_ms = math.max(peak_ms, finish - start)
        if not multi:needs_sweep() then
          scanning = false
          if D.card_summary then D.card_summary() end
          vh.log(string.format("automatic progress initial scan entries=%d elapsed_ms=%d peak_slice_ms=%d",
            scanned, finish - started_ms, peak_ms))
        end
      end
      if D.card_summary and not scanning and (not D.card_summary_at or now >= D.card_summary_at) then
        D.card_summary_at = now + 30000
        D.card_summary()
      end
      return
    end
    local start = clock_ms()
    for i = 1, math.min(256, #entries) do
      if i > 1 and clock_ms() - start >= 1 then break end
      local entry = entries[cursor]
      cursor = cursor % #entries + 1
      local id, key = entry.id, entry.key
      if D.byid[id] then
        local count = vh.native(native, key)
        if type(count) == "number" and count >= 0 and count < math.huge and count % 1 == 0 then
          if last_counts[id] ~= count then
            diagnostic("provider=collectable_key id=" .. id .. " count=" .. tostring(count))
            last_counts[id] = count
          end
          local done = count > 0
          if (D.game_done[id] == true) ~= done then
            D.game_done[id] = done or nil
            changed = true
          end
        else
          diagnostic("invalid count id=" .. id .. " type=" .. type(count))
          last_counts[id] = nil
          if D.game_done[id] then
            D.game_done[id] = nil
            changed = true
          end
        end
      end
    end
  end)
  if not ok then
    enabled = false
    changed = clear_game_cache() or changed
    vh.log("automatic progress disabled after native error")
  end
  if changed then
    compute_counts()
    diagnostic("checklist refreshed total_done=" .. tostring(D.total_done))
  end
end
end

local function load_progress()
  local raw = vh.read_file(PROGRESS_FILE)
  if not raw or raw == "" then return end
  local ok, st = pcall(vh.json.decode, raw)
  if not ok or type(st) ~= "table" then return end
  S.version = 3
  S.active = nil
  S.done = {}
  S.last_selected = nil
  local prefs = type(st.prefs) == "table" and st.prefs or {}
  for k, v in pairs(S.prefs) do
    if type(S.prefs[k]) == "boolean" and type(prefs[k]) == "boolean" then S.prefs[k] = prefs[k] end
  end
  if prefs.auto_done_s ~= nil then
    local secs = tonumber(prefs.auto_done_s)
    if secs then S.prefs.auto_done_s = math.max(5, math.min(60, math.floor(secs + 0.5))) end
  end
  local done = type(st.done) == "table" and st.done or {}
  for id, v in pairs(done) do
    local t = D.byid[id]
    if t then
      local at = type(v) == "table" and (v.at or v.completed_at) or ""
      S.done[id] = { name = t.name, group = D.groups[t.gi].slug, at = at or "" }
    end
  end
  if type(st.active) == "string" and D.byid[st.active] then S.active = st.active end
  if type(st.last_selected) == "string" and D.byid[st.last_selected] then S.last_selected = st.last_selected end
  if type(st.ui) == "table" then S.ui = st.ui end
  if type(st.lang_mode) == "string" and (st.lang_mode == "auto" or st.lang_mode == "zh" or st.lang_mode == "en") then S.lang_mode = st.lang_mode end
  -- 最近搜索：只收合法 UTF-8 的短字符串，最多 6 条（与 RECENT.MAX 一致）
  S.recent_search = {}
  if type(st.recent_search) == "table" then
    for _, q in ipairs(st.recent_search) do
      if type(q) == "string" and q ~= "" and #q <= 120 and utf8.len(q) and #S.recent_search < 6 then
        S.recent_search[#S.recent_search + 1] = q
      end
    end
  end
end

local function save_state()
  local ok, why = pcall(vh.write_file, PROGRESS_FILE, vh.json.encode(S))
  if not ok then vh.log("save progress failed: " .. tostring(why)) end
end

local function current_task()
  if not S.active then return nil end
  return D.byid[S.active]
end

local function nearest_str(t)
  local best = nil
  for _, lb in ipairs(D.labels) do
    local dx, dy = lb[2] - t.x, lb[3] - t.y
    local d = math.sqrt(dx * dx + dy * dy)
      if not best or d < best.d then best = { d = d, name = (is_en() and lb[4]) or lb[1], dx = dx, dy = dy } end
  end
  if not best then return "" end
  local atan2 = math.atan2 or math.atan
  local ang = math.deg(atan2(best.dx, best.dy)) % 360
  local idx = math.floor(((ang + 22.5) % 360) / 45) + 1
  local direction = is_en() and (LOC.DIRS_EN[idx] or "N") or (DIRS[idx] or "北")
  local dist
  if is_en() then
    if best.d < 1000 then dist = string.format("%.0f m", best.d) else dist = string.format("%.1f km", best.d / 1000) end
  elseif best.d < 1000 then dist = string.format("%.0f 米", best.d) else dist = string.format("%.1f 公里", best.d / 1000) end
  return best.name .. " · " .. direction .. " " .. dist
end

-- 千分位数字（5,154），只用于界面展示
local function fmtnum(n)
  local str = tostring(math.floor(tonumber(n) or 0))
  local out = ""
  while #str > 3 do
    out = "," .. string.sub(str, -3) .. out
    str = string.sub(str, 1, -4)
  end
  return str .. out
end

local function generic_group_intro(gi)
  local g = D.groups[gi]
  local total = D.gtotal[gi] or 0
  local areas = D.top_areas[gi] or {}
  if is_en() then return string.format("Category %s: %d spots across Leonida.", LOC.L_gname(g), total) end
  local s = string.format("「%s」类内容，全图共 %d 个点位", g and g.name or "", total)
  if #areas > 0 then s = s .. "，主要分布在" .. table.concat(areas, "、") .. "等地。" else s = s .. "。" end
  return s
end

-- ================= 导航点与黄点 =================
local marker = nil
local last_key = nil
local active_target = nil

local function precise_z(x, y)
  local ok, z = pcall(function()
    local zb = vh.buffer(16)
    local nb = vh.buffer(16)
    local got = vh.native("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", { x = x, y = y, z = 800.0 }, zb, nb)
    if not got then return nil end
    return zb:f32(0)
  end)
  if ok and type(z) == "number" and z ~= 0 and z == z then return z end
  return nil
end

local function approx_z(x, y)
  local ok, az = pcall(function()
    return vh.native("PATHFIND::GET_APPROX_HEIGHT_FOR_POINT", x + 0.0, y + 0.0)
  end)
  if ok and type(az) == "number" and az == az then
    if az < 0 then return 0.0 end
    return az
  end
  return 0.0
end

local function ground_z(x, y)
  return precise_z(x, y) or approx_z(x, y)
end

local function set_native_waypoint(x, y, z)
  vh.native("TASK::_0x43D5F41AED047FF0", x + 0.0, y + 0.0, z + 0.0, 0)
  vh.log(string.format("waypoint -> x=%.0f y=%.0f z=%.1f", x, y, z))
end

local function remove_marker()
  if marker then
    pcall(vh.marker_remove, marker)
    marker = nil
  end
end

local function clear_waypoint_and_marker()
  remove_marker()
  if last_key then
    pcall(vh.native, "HUD::SET_WAYPOINT_OFF")
    vh.log("waypoint cleared")
  end
  last_key = nil
  active_target = nil
end

local function apply_destination()
  local t = current_task()
  if not t then
    clear_waypoint_and_marker()
    return
  end
  local source = (D.item_positions and D.item_positions[t.id]) or
    (t.source_z and {x=t.x, y=t.y, z=t.source_z})
  local x, y = source and source.x or t.x, source and source.y or t.y
  local key = t.id .. ":" .. tostring(x) .. "," .. tostring(y)
  if key == last_key then return end
  local self_mark = S.prefs.self_marker ~= false
  local z = source and source.z or ground_z(x, y)
  active_target = { x = x, y = y, z = z, source_position = source ~= nil }
  local p = { x = x, y = y, z = z }
  if self_mark then
    if marker then
      local ok = pcall(vh.marker_move, marker, p)
      if not ok then remove_marker() end
    end
    if not marker then
      marker = vh.marker_add(p, "waypoint")
      if marker then
        pcall(vh.marker_colour, marker, "yellow")
        pcall(vh.marker_scale, marker, 1.2)
      end
    end
    if marker then pcall(vh.marker_name, marker, LOC.L_tname(t)) end
  else
    remove_marker()
  end
  local ok, why = pcall(set_native_waypoint, t.x, t.y, z)
  if not ok then vh.log("waypoint error: " .. tostring(why)) end
  last_key = key
end

local function refine_marker()
  if not active_target or not marker or active_target.source_position then return end
  local pz = precise_z(active_target.x, active_target.y)
  if not pz or math.abs(pz - active_target.z) < 1.5 then return end
  local old = active_target.z
  active_target.z = pz
  pcall(vh.marker_move, marker, { x = active_target.x, y = active_target.y, z = pz })
  vh.log(string.format("marker z refined %.1f -> %.1f", old, pz))
end

-- ================= 界面状态 =================
local ui = {
  open = false, view = "home", tab = "home", card = 1,
  bucket_slug = nil, bucket_focus = 1, bucket_scroll = 1, prev_bucket_focus = 1,
  group_slug = nil, list_origin = "home", list_filter = 1,
  list_focus = 0, list_scroll = 1,
  -- chip_focus：列表页顶部芯片（1 按距离 / 2 全部 / 3 未完成 / 4 已完成）聚焦；0 = 列表行
  chip_focus = 0,
  search_q = "", search_comp = "", search_cands = {}, search_sel = 1,
  search_items = {}, search_trunc = false, search_back_tab = "home", search_active = false,
  settings_focus = 1,
  notice = "", notice_until = 0,
  confirm = nil, gate = false,
  recent = {},
  -- kb：手柄虚拟键盘显示中（只在 search_active 期间有意义）；
  -- pick_focus：附近雷达页焦点 0 = 页头（包含已完成开关 / 抽一个按钮），1 = 雷达卡片；
  -- pick_head：页头焦点 1 = 包含已完成，2 = 抽一个；near_focus / near_col：雷达卡片内的行 / 勾选格
  kb = false, pick_focus = 1, pick_head = 1, near_focus = 4, near_col = 1,
  -- recent_focus：搜索页空输入时「最近搜索」里手柄选中的序号（0 = 没选）
  recent_focus = 0,
  -- 详情卡正文滚动：detail_scroll 偏移像素，detail_max 可滚上限（draw_list 每帧量出来），detail_id 当前列表项
  detail_scroll = 0, detail_max = 0, detail_id = nil,
}

-- ================= 手柄虚拟键盘 =================
-- 手柄打开搜索（X）时自动弹出，右侧详情卡的位置换成键盘；键盘 F 打开搜索不弹。
-- 4 行 10 列 QWERTY + 数字，空格占 3 列，清空 / 完成各占 5 列；中文模式打拼音时上方多一行候选。
-- KB.r / KB.c 是焦点行和「意图列」（跨行移动时保持列），KB.in_cand 表示焦点在候选行。
local KB = {
  rows = {
    { { k = "q", col = 0 }, { k = "w", col = 1 }, { k = "e", col = 2 }, { k = "r", col = 3 }, { k = "t", col = 4 },
      { k = "y", col = 5 }, { k = "u", col = 6 }, { k = "i", col = 7 }, { k = "o", col = 8 }, { k = "p", col = 9 } },
    { { k = "a", col = 0 }, { k = "s", col = 1 }, { k = "d", col = 2 }, { k = "f", col = 3 }, { k = "g", col = 4 },
      { k = "h", col = 5 }, { k = "j", col = 6 }, { k = "k", col = 7 }, { k = "l", col = 8 }, { k = "BACK", col = 9 } },
    { { k = "z", col = 0 }, { k = "x", col = 1 }, { k = "c", col = 2 }, { k = "v", col = 3 }, { k = "b", col = 4 },
      { k = "n", col = 5 }, { k = "m", col = 6 }, { k = "SPACE", col = 7, span = 3 } },
    { { k = "1", col = 0 }, { k = "2", col = 1 }, { k = "3", col = 2 }, { k = "4", col = 3 }, { k = "5", col = 4 },
      { k = "6", col = 5 }, { k = "7", col = 6 }, { k = "8", col = 7 }, { k = "9", col = 8 }, { k = "0", col = 9 } },
    { { k = "CLEAR", col = 0, span = 5 }, { k = "DONE", col = 5, span = 5 } },
  },
  r = 2, c = 4, in_cand = false,
  box = { x = 524, y = 174, w = 628, h = 500 },
  rx_dir = 0, rx_next = 0, lx_dir = 0, lx_next = 0,
}
function KB.reset()
  KB.r, KB.c, KB.in_cand = 2, 4, false
end
-- 候选行只在中文模式、正在打拼音时出现
function KB.cands_visible()
  return (not is_en()) and (ui.search_comp or "") ~= ""
end
-- 第 r 行里覆盖列 col 的格子序号
function KB.cell_at(r, col)
  local row = KB.rows[r]
  if not row then return 1 end
  for i, cell in ipairs(row) do
    if col >= cell.col and col < cell.col + (cell.span or 1) then return i end
  end
  return #row
end
function KB.reset_all()
  KB.reset()
  KB.rx_dir, KB.rx_next, KB.lx_dir, KB.lx_next = 0, 0, 0, 0
end

-- ================= 附近雷达页 =================
-- 目的地悬浮条（面板关着时画在屏幕上方）的状态；画法在 draw_notice 前面
local HUD = { at = -1e9, text = "", arrived = false, progress = 0, prog_id = nil, prog_at = nil, burst = nil, last_rect = nil }
-- 读取玩家坐标一次，按直线距离挑最近的 N 个点位；不每帧重算，玩家挪出 MOVE_M 米才刷新。
-- 雷达卡片按行聚焦：1 = 刷新，2 / 3 = 分类勾选行，4.. = 列表项。
local NEAR = {
  N = 10, items = {}, total = 0, px = 0, py = 0, ok = false, checked = 0, a_id = nil,
  CHECK_MS = 1500, MOVE_M = 150,
  me = { x = 0, y = 0, ok = false, at = -1e9 }, TTL = 1200, dcache = {}, dcache_at = -1, sorted = nil,
  -- 左：雷达卡片（480 宽，和分类列表的左栏一样）；右：详情卡（628 宽，和其它类子项详情卡相同）
  box = { x = 28, y = 174, w = 480, h = 500 },
  detail = { x = 524, y = 174, w = 628, h = 500 },
  header = { toggle_x = 126, toggle_y = 114, toggle_w = 150, toggle_h = 28, roll_x = 1020, roll_y = 114, roll_w = 132, roll_h = 32 },
  fold_w = 84, fold_h = 26, refresh_w = 70, row_h = 32,
  -- 雷达卡片第 1 行的两个按钮：1 = 筛选折叠，2 = 刷新
  head_cells = { { kind = "fold" }, { kind = "refresh" } },
  ticks_y = 46, list_y0_ticks = 158, list_y0_fold = 76,
  detail_id = nil,
  noise = { ["yellow-loot-box"] = "near_yellow_loot_box", ["scoop-container"] = "near_scoop_container" },
  -- 筛选区 3 行 2 列（每行是一个焦点行：2 = 随机事件/彩蛋，3 = 收集品/可玩活动，4 = 黄色战利品箱/斯库普收集箱）
  ticks_rows = {
    { { pref = "near_random", bucket = "random" }, { pref = "near_egg", bucket = "egg" } },
    { { pref = "near_collectible", bucket = "collectible" }, { pref = "near_activity", bucket = "activity" } },
    { { pref = "near_yellow_loot_box", group = "yellow-loot-box" }, { pref = "near_scoop_container", group = "scoop-container" } },
  },
}

local FILTERS = { { label = "全部" }, { label = "未完成" }, { label = "已完成" } }

-- 顶部横排标签：概览 | 附近雷达 | 四大类 | 设置
local TABS = {
  { key = "home", label = "概览", glyph = "首" },
  { key = "pick", label = "附近雷达", glyph = "近" },
  { key = "random", label = "随机事件", glyph = "事" },
  { key = "egg", label = "彩蛋", glyph = "蛋" },
  { key = "collectible", label = "收集品", glyph = "集" },
  { key = "activity", label = "可玩活动", glyph = "玩" },
  { key = "settings", label = "设置", glyph = "设" },
}

local function tab_index(key)
  for i, tb in ipairs(TABS) do
    if tb.key == key then return i end
  end
  return 1
end

-- Treasures remain their original tasks and retain their individual progress keys.
-- Grouping follows the wreck names in the map descriptions.
D.wreck_children = {
  -- Ocio's doubloons are existing Gold Doubloons tasks, displayed with the wreck.
  mk_qp0jwx62 = D.ocio_doubloons,
  __belpoint_strait = D.belpoint_items,
  mk_f09fw2tr = {"mk_cp4dbw23", "mk_yfqv8mpx", "mk_fejepmfh", "mk_eg18j6xq", "mk_kn1xn1dx"},
  mk_tkfe6ya1 = {"mk_pak42f4r", "mk_yc44j55c", "mk_svzeqzz9", "mk_f0x9ngef", "mk_wf98sfm2", "mk_w6m71wzr", "mk_qyaf416f"},
  mk_sx6h5n0m = {"mk_fw7sx7m8", "mk_prh4gwtr", "mk_dgm0mpg1", "mk_by1zde2p", "mk_vje8e08b", "mk_n8cd4r40"},
  mk_y3nrdbyv = {"mk_wnw18630", "mk_t7vnte30", "mk_zwy45d16", "mk_f5csrhn3", "mk_zw7te55w", "mk_g8br9g1k"},
  mk_kr1x5arn = {"mk_qsfxffqc", "mk_z0ec2k87", "mk_k0y4e52p", "mk_xzcxctx9", "mk_k04d7hgy", "mk_cz9ak3yf"},
  __bobcat_dive_site = {"mk_rww9qhfe", "mk_kfhdjekv", "mk_rykv8rxb", "mk_sq6h06aw", "mk_s17364g2", "mk_cam3t1zx"},
}
D.wreck_parent = {}
for site, children in pairs(D.wreck_children) do
  for _, child in ipairs(children) do D.wreck_parent[child] = site end
end

function D.virtual_wreck(site)
  return site == "__belpoint_strait" or site == "__bobcat_dive_site"
end

function D.wreck_list(site)
  local children = D.wreck_children[site]
  if not children or (not D.virtual_wreck(site) and not D.byid[site]) then return nil end
  local list = D.virtual_wreck(site) and {} or {D.byid[site]}
  for _, id in ipairs(children) do
    if D.byid[id] then list[#list + 1] = D.byid[id] end
  end
  return list
end

function D.belpoint_row()
  return {id="__belpoint_strait", gi=D.gindex["underwater-discovery"],
    name="Belpoint Strait", en="Belpoint Strait", area="", x=-7623.6, y=-867,
    category_row=true, desc_en="Open the five Belpoint Strait treasures."}
end

function D.bobcat_row()
  return {id="__bobcat_dive_site", gi=D.gindex["kenton-treasure"],
    name="Bobcat Dive Site", en="Bobcat Dive Site", area="", x=-7076.4, y=-2579.2,
    category_row=true, desc_en="Open the six Bobcat dive site treasures."}
end

-- The category is a navigation row only. All progress belongs to existing tasks.
function D.kenton_row()
  return {id="__kenton_category", gi=D.gindex["kenton-treasure"],
    name="肯顿宝藏", en="Kenton's Treasure", area="", x=0, y=0, category_row=true,
    desc="选择沉船查看宝藏。", desc_en="Open a wreck to see its treasures."}
end

local function current_list()
  if ui.view == "search" then return ui.search_items end
  local wreck = ui.group_slug == "underwater-discovery" and ui.wreck_site and D.wreck_list(ui.wreck_site)
  local gi = D.gindex[ui.group_slug]
  if not gi then return {} end
  local arr = wreck or D.bygroup[gi] or {}
  if ui.group_slug == "underwater-discovery" and not ui.wreck_site then
    arr = {}
    if ui.kenton_view then
      for site in pairs(D.wreck_children) do
        if site == "__belpoint_strait" then
          arr[#arr + 1] = D.belpoint_row()
        elseif site == "__bobcat_dive_site" then
          arr[#arr + 1] = D.bobcat_row()
        elseif D.byid[site] then
          arr[#arr + 1] = D.byid[site]
        end
      end
      table.sort(arr, function(a,b) return (a.en or a.id) < (b.en or b.id) end)
    else
      arr[1] = D.kenton_row()
      for _, task in ipairs(D.bygroup[gi] or {}) do
        if not D.wreck_children[task.id] then arr[#arr + 1] = task end
      end
    end
  end
  if ui.group_slug == "gold-doubloon" then
    local visible = {}
    for _, task in ipairs(arr) do
      if D.wreck_parent[task.id] ~= "mk_qp0jwx62" then visible[#visible + 1] = task end
    end
    arr = visible
  end
  local f = ui.list_filter
  local by_dist = (ui.list_sort == "dist")
  if f == 1 and not by_dist then return arr end
  local out = {}
  for _, t in ipairs(arr) do
    local done = D.row_state(t)
    if (f == 1) or (f == 2 and done == false) or (f == 3 and done == true) then out[#out + 1] = t end
  end
  if not by_dist then return out end
  -- 按距离排序：结果按「分类 + 筛选 + 位置缓存时间」缓存，位置每刷新一次才重排
  NEAR.where()
  if not NEAR.me.ok then return out end
  local key = tostring(gi) .. ":" .. tostring(ui.wreck_site) .. ":" .. tostring(f) .. ":" .. tostring(NEAR.me.at)
  if NEAR.sorted and NEAR.sorted.key == key then return NEAR.sorted.arr end
  NEAR.sort_by_dist(out)
  NEAR.sorted = { key = key, arr = out }
  return out
end

-- Restore destination list context, including the parent wreck of a treasure.
function D.restore_destination_list(t)
  local g = D.groups[t.gi]
  if not g then return end
  local site = D.wreck_parent[t.id] or (D.wreck_children[t.id] and t.id)
  local underwater = D.gindex["underwater-discovery"]
  local destination_site = site and underwater and site or nil
  local destination_group = destination_site and "underwater-discovery" or g.slug
  local same_scope = ui.group_slug == destination_group and ui.wreck_site == destination_site
    and (destination_site ~= nil or not ui.kenton_view)
  local keep_distance = same_scope and ui.list_sort == "dist"
  if site and underwater then
    g = D.groups[underwater]
    ui.wreck_site = site
    ui.kenton_view = true
  else
    ui.wreck_site = nil
    ui.kenton_view = nil
  end
  ui.group_slug = g.slug
  ui.tab = g.bucket
  ui.bucket_slug = g.bucket
  local gs = D.bucket_groups[g.bucket] or {}
  ui.prev_bucket_focus = 1
  for bi, bslug in ipairs(gs) do
    if bslug == g.slug then ui.prev_bucket_focus = bi; break end
  end
  ui.list_origin = (#gs > 1) and "bucket" or "tab"
  ui.view = "list"
  ui.list_filter = 1
  ui.list_sort = keep_distance and "dist" or nil
  ui.chip_focus = 0
  ui.list_focus = 1
  ui.list_scroll = 1
  ui.confirm = nil
  for idx, it in ipairs(current_list()) do
    if it.id == t.id then
      ui.list_focus = idx
      ui.list_scroll = math.max(1, idx - 4)
      break
    end
  end
end

local function focused_task()
  local items = current_list()
  if #items == 0 then return nil end
  return items[ui.list_focus]
end

local function notice(msg)
  ui.notice = msg or ""
  ui.notice_until = ((vh.ticks and vh.ticks()) or 0) + 3600
end

function D.meteorite_notice(event)
  local label = is_en() and "Meteorites" or "陨石"
  notice(string.format("%s  %d/%d", label, event.found, event.total))
end

-- ================= 视图切换与动作 =================
local function open_home()
  ui.view = "home"
  ui.tab = "home"
  ui.confirm = nil
  if ui.card < 1 or ui.card > 4 then ui.card = 1 end
end

local function open_settings()
  ui.view = "settings"
  ui.tab = "settings"
  ui.settings_focus = 1
  ui.confirm = nil
end

local function open_pick()
  ui.view = "pick"
  ui.tab = "pick"
  ui.confirm = nil
  ui.pick_focus = 1
  ui.pick_head = 1
  ui.near_focus, ui.near_col = NEAR.item_base(), 1
  -- 进页取一次玩家坐标算距离
  NEAR.refresh()
end

local function open_group(gslug, origin, focus_id)
  ui.wreck_site = nil
  ui.kenton_view = nil
  local gi = D.gindex[gslug]
  if not gi then return end
  ui.group_slug = gslug
  ui.tab = D.groups[gi].bucket
  ui.prev_bucket_focus = ui.bucket_focus
  ui.view = "list"
  ui.list_origin = origin or "bucket"
  ui.list_filter = 1
  ui.list_sort = nil
  ui.chip_focus = 0
  ui.list_focus = 0
  ui.list_scroll = 1
  if focus_id then
    local arr = current_list()
    for i, t in ipairs(arr) do
      if t.id == focus_id then
        ui.list_focus = i
        ui.list_scroll = math.max(1, i - 4)
        break
      end
    end
  else
    NEAR.reset_focus()
  end
end

local function open_bucket(slug)
  if not D.bindex[slug] then return end
  ui.bucket_slug = slug
  ui.tab = slug
  local gs = D.bucket_groups[slug] or {}
  if #gs == 1 then
    ui.bucket_focus = 1
    open_group(gs[1], "tab")
    return
  end
  ui.view = "bucket"
  ui.bucket_focus = 1
  ui.bucket_scroll = 1
  ui.confirm = nil
end

local function open_tab(key)
  if key == "home" then
    open_home()
  elseif key == "settings" then
    open_settings()
  elseif key == "pick" then
    open_pick()
  else
    local gs = D.bucket_groups[key] or {}
    if #gs <= 1 then
      ui.bucket_slug = key
      ui.bucket_focus = 1
      if gs[1] then open_group(gs[1], "tab") end
    else
      open_bucket(key)
    end
  end
end

local function switch_tab(delta)
  if ui.confirm then return end
  local base = ui.tab
  if ui.view == "search" then base = ui.search_back_tab or "home" end
  local i = tab_index(base)
  local n = #TABS
  i = ((i - 1 + delta) % n) + 1
  open_tab(TABS[i].key)
end

local function toggle_done(t)
  if not t or t.model or t.category_row then return end
  if D.game_tracked[D.weapon_source[t.id] or t.id] then
    notice(D.game_complete(t.id) and (is_en() and "Completed in game" or "游戏中已完成") or
      (is_en() and "Completion is tracked in game" or "由游戏追踪完成状态"))
    return
  end
  if D.game_complete(t.id) and not S.done[t.id] then
    notice(is_en() and "Completed in game" or "游戏中已完成")
    return
  end
  if S.done[t.id] then
    S.done[t.id] = nil
    notice(D.game_complete(t.id) and (is_en() and "Completed in game" or "游戏中已完成") or TF("已取消完成：%s", LOC.L_tname(t)))
  else
    S.done[t.id] = { name = t.name, group = D.groups[t.gi].slug, at = os.date("%Y-%m-%d %H:%M:%S") }
    notice(TF("已标记完成：%s", LOC.L_tname(t)))
  end
  compute_counts()
  save_state()
  NEAR.sorted = nil
  local items = current_list()
  if #items == 0 then
    ui.list_focus = 0
    ui.list_scroll = 1
  elseif (ui.list_focus or 0) >= 1 then
    -- 焦点那条如果被当前筛选（未完成/已完成）移出了列表：按规则回到固定条目或未选中
    local still = false
    for _, x in ipairs(items) do if x.id == t.id then still = true break end end
    if ui.view == "list" and not still then
      NEAR.reset_focus()
    elseif ui.list_focus > #items then
      ui.list_focus = #items
    end
  end
end

local function set_destination(t)
  if t and t.category_row then return end
  if not t or t.model then return end
  if S.active == t.id then
    S.active = nil
    S.last_selected = t.id
    save_state()
    clear_waypoint_and_marker()
    notice(TF("已取消目的地：%s", LOC.L_tname(t)))
    pcall(vh.notify, TF("已取消目的地：%s", LOC.L_tname(t)))
    return
  end
  S.active = t.id
  S.last_selected = t.id
  save_state()
  apply_destination()
  notice(TF("已设目的地：%s", LOC.L_tname(t)))
  pcall(vh.notify, TF("已设目的地：%s", LOC.L_tname(t)))
end

local function random_task()
  local active = S.active
  local pool = {}
  for _, t in ipairs(D.tasks) do
    if (not D.effective_done(t.id)) and t.id ~= active then pool[#pool + 1] = t end
  end
  if #pool == 0 then return nil end
  local recent = {}
  for _, id in ipairs(ui.recent) do recent[id] = true end
  local filtered = {}
  for _, t in ipairs(pool) do
    if not recent[t.id] then filtered[#filtered + 1] = t end
  end
  if #filtered > 0 then pool = filtered end
  local by_bucket = {}
  for _, t in ipairs(pool) do
    local b = D.groups[t.gi].bucket
    if not by_bucket[b] then by_bucket[b] = {} end
    local bb = by_bucket[b]
    bb[#bb + 1] = t
  end
  local buckets = {}
  for b in pairs(by_bucket) do buckets[#buckets + 1] = b end
  if #buckets == 0 then return nil end
  local b = buckets[math.random(#buckets)]
  local by_group = {}
  for _, t in ipairs(by_bucket[b]) do
    if not by_group[t.gi] then by_group[t.gi] = {} end
    local gg = by_group[t.gi]
    gg[#gg + 1] = t
  end
  local gids = {}
  for gi in pairs(by_group) do gids[#gids + 1] = gi end
  local gi = gids[math.random(#gids)]
  local arr = by_group[gi]
  local t = arr[math.random(#arr)]
  ui.recent[#ui.recent + 1] = t.id
  while #ui.recent > 24 do table.remove(ui.recent, 1) end
  return t
end

local function act_random()
  local t = random_task()
  if not t then
    notice(T("没有可抽取的内容：都完成了"))
    return
  end
  NEAR.go(t)
  notice(TF("随机抽到：%s，已设目的地", LOC.L_tname(t)))
  pcall(vh.notify, TF("已设目的地：%s", LOC.L_tname(t)))
end

-- ---------------- 附近雷达逻辑 ----------------
function NEAR.now()
  local ok, t = pcall(vh.ticks)
  if ok and type(t) == "number" then return t end
  return os.time() * 1000
end

-- 玩家当前位置（ViceHook 官方写法：PLAYER_PED_ID → GET_ENTITY_COORDS 返回 {x,y,z}）；拿不到返回 nil
function NEAR.pos()
  local ok, x, y = pcall(function()
    local me = vh.native("PLAYER::PLAYER_PED_ID")
    if not me or me == 0 then return nil end
    local at = vh.native("ENTITY::GET_ENTITY_COORDS", me, true)
    if type(at) ~= "table" then return nil end
    local px, py = tonumber(at.x), tonumber(at.y)
    if not px or not py or px ~= px or py ~= py then return nil end
    return px, py
  end)
  if ok and x then return x, y end
  return nil
end

-- 条目所属大类（噪音分类看自己的勾选）是否勾选
function NEAR.include(t)
  local g = D.groups[t.gi]
  if not g then return false end
  local key = NEAR.noise[g.slug] or ("near_" .. tostring(g.bucket))
  return S.prefs[key] == true
end

-- 分类筛选区是否展开（可折叠）
function NEAR.ticks_open() return S.prefs.near_ticks_open ~= false end
-- 列表项从第几行开始：展开时 5（1 是页头两个按钮 / 2-4 是 3 行勾选格），收起时 2
function NEAR.item_base() return NEAR.ticks_open() and (2 + #NEAR.ticks_rows) or 2 end
function NEAR.ticks_at(row)
  if row == 1 then return NEAR.head_cells end
  if NEAR.ticks_open() then return NEAR.ticks_rows[row - 1] end
  return nil
end
function NEAR.last_row()
  local b = NEAR.item_base()
  if #NEAR.items > 0 then return b - 1 + #NEAR.items end
  return b - 1
end
function NEAR.focused() return ui.view == "pick" and ui.pick_focus ~= 0 end
function NEAR.item_at(row)
  local it = NEAR.items[(row or 0) - NEAR.item_base() + 1]
  return it and it.t or nil
end
-- 焦点正落在附近列表的某一条上时返回它
function NEAR.focus_item()
  if not NEAR.focused() then return nil end
  return NEAR.item_at(ui.near_focus)
end
-- 右侧详情卡显示哪一条：焦点在列表项上就是它；在按钮/勾选行上就保留上次看的那条，否则第一条
function NEAR.detail_task()
  local it = NEAR.focus_item()
  if it then return it end
  if NEAR.detail_id then
    for _, x in ipairs(NEAR.items) do
      if x.t.id == NEAR.detail_id then return x.t end
    end
  end
  return NEAR.items[1] and NEAR.items[1].t or nil
end

-- 行 / 列焦点收进有效范围；带 prev_id 时尽量让同一条目保持选中
function NEAR.clamp(prev_id)
  local base = NEAR.item_base()
  if prev_id and ui.near_focus >= base then
    for i, it in ipairs(NEAR.items) do
      if it.t.id == prev_id then ui.near_focus = i + base - 1 break end
    end
  end
  local last = NEAR.last_row()
  if ui.near_focus > last then ui.near_focus = last end
  if ui.near_focus < 1 then ui.near_focus = 1 end
  local ticks = NEAR.ticks_at(ui.near_focus)
  if ticks then
    if ui.near_col < 1 then ui.near_col = 1 end
    if ui.near_col > #ticks then ui.near_col = #ticks end
  elseif ui.near_col < 1 then
    ui.near_col = 1
  end
  local it = NEAR.item_at(ui.near_focus)
  if it then NEAR.detail_id = it.id end
end

-- 取一次坐标并重排（只在这里遍历全库）
function NEAR.refresh()
  NEAR.checked = NEAR.now()
  local prev_id = NEAR.focus_item()
  prev_id = prev_id and prev_id.id or nil
  local x, y = NEAR.pos()
  if not x then
    NEAR.ok, NEAR.items, NEAR.total = false, {}, 0
    NEAR.clamp()
    return
  end
  NEAR.ok, NEAR.px, NEAR.py = true, x, y
  local with_done = S.prefs.near_done == true
  local list = {}
  for _, t in ipairs(D.tasks) do
    if (with_done or not D.effective_done(t.id)) and NEAR.include(t) then
      local dx, dy = t.x - x, t.y - y
      list[#list + 1] = { t = t, d = math.sqrt(dx * dx + dy * dy) }
    end
  end
  table.sort(list, function(a, b)
    if a.d ~= b.d then return a.d < b.d end
    return a.t.id < b.t.id
  end)
  NEAR.total = #list
  local out = {}
  for i = 1, math.min(NEAR.N, #list) do out[i] = list[i] end
  NEAR.items = out
  NEAR.clamp(prev_id)
  NEAR.me.x, NEAR.me.y, NEAR.me.ok, NEAR.me.at = x, y, true, NEAR.checked
end

-- 玩家位置缓存：面板开着时每 TTL 毫秒取一次，界面上所有「离你多远」都读它
function NEAR.where()
  local now = NEAR.now()
  if now - NEAR.me.at < NEAR.TTL then return NEAR.me.x, NEAR.me.y, NEAR.me.ok end
  local x, y = NEAR.pos()
  NEAR.me.at = now
  if x then NEAR.me.x, NEAR.me.y, NEAR.me.ok = x, y, true else NEAR.me.ok = false end
  return NEAR.me.x, NEAR.me.y, NEAR.me.ok
end

-- 玩家到某个条目的直线距离（米）；拿不到玩家位置返回 nil
function NEAR.dist_to(t)
  if not NEAR.me.ok then return nil end
  local dx, dy = t.x - NEAR.me.x, t.y - NEAR.me.y
  return math.sqrt(dx * dx + dy * dy)
end

-- 把一组条目按离玩家远近排序（距离按条目缓存，位置缓存一刷新就作废）；拿不到位置时返回 false 不排
function NEAR.sort_by_dist(list)
  if not NEAR.me.ok then return false end
  if NEAR.dcache_at ~= NEAR.me.at then NEAR.dcache, NEAR.dcache_at = {}, NEAR.me.at end
  local dc = NEAR.dcache
  table.sort(list, function(a, b)
    local da, db = dc[a.id] or NEAR.dist_to(a) or 1e12, dc[b.id] or NEAR.dist_to(b) or 1e12
    dc[a.id], dc[b.id] = da, db
    if da ~= db then return da < db end
    return a.id < b.id
  end)
  return true
end

-- 列表按新条件排序 / 筛选后的焦点规则：
--   本分类里设了目的地（固定条目）→ 选中它并滚到它；没有固定条目 → 回到列表首页且不选中任何条目（list_focus = 0）
function NEAR.reset_focus()
  local pi = nil
  local a = S.active and D.byid[S.active]
  if a and ui.group_slug and a.gi == D.gindex[ui.group_slug] then
    local arr = current_list()
    for i, t in ipairs(arr) do
      if t.id == a.id then pi = i break end
    end
  end
  if pi then
    ui.list_focus = pi
    ui.list_scroll = math.max(1, pi - 4)
  else
    ui.list_focus = 0
    ui.list_scroll = 1
  end
end

-- G / 视图键：在「按距离（= 全部）」和「全部（默认排序）」之间切换，等价于点这两枚芯片
function NEAR.toggle_sort()
  if ui.view ~= "list" then return end
  if ui.list_sort == "dist" then
    ui.list_sort = nil
    ui.list_filter = 1
    NEAR.reset_focus()
    notice(T("恢复默认排序"))
  else
    NEAR.chip_apply(1)
  end
end

-- 面板停在随机页时定期看一眼位置，挪远了才重排
function NEAR.autorefresh()
  local now = NEAR.now()
  if now - NEAR.checked < NEAR.CHECK_MS then return end
  NEAR.checked = now
  if not NEAR.ok then NEAR.refresh() return end
  local x, y = NEAR.pos()
  if not x then return end
  local dx, dy = x - NEAR.px, y - NEAR.py
  if dx * dx + dy * dy > NEAR.MOVE_M * NEAR.MOVE_M then NEAR.refresh() end
end

function NEAR.dist(d)
  if d < 1000 then return string.format(is_en() and "%.0f m" or "%.0f 米", d) end
  return string.format(is_en() and "%.1f km" or "%.1f 公里", d / 1000)
end

-- 设为目的地并跳到它所在的列表（随机抽到用）
function NEAR.go(t)
  local g = D.groups[t.gi]
  local b = g.bucket
  local multi = #(D.bucket_groups[b] or {}) > 1
  ui.bucket_slug = b
  ui.bucket_focus = 1
  S.active = t.id
  S.last_selected = t.id
  save_state()
  apply_destination()
  open_group(g.slug, multi and "bucket" or "tab", t.id)
  pcall(vh.notify, TF("已设目的地：%s", LOC.L_tname(t)))
end

-- 雷达页确认语义：
--   短按 A / 回车 = 设为目标地点；对已是目的地的同一项再短按一次 = 取消目标地点
--   长按 A（≥ 0.52 秒）/ 空格 = 标记完成 / 取消完成
--   手柄 Y（键盘 Y）= 跳到该条目所在的分类子页面并选中它（页脚有「跳转详情页」提示）
--   右侧详情卡上的「设为目的地 / 取消目的地」按钮同样可用
function NEAR.set_dest(t)
  if not t then return end
  if S.active == t.id then
    S.active = nil
    S.last_selected = t.id
    save_state()
    clear_waypoint_and_marker()
    notice(TF("已取消目的地：%s", LOC.L_tname(t)))
    pcall(vh.notify, TF("已取消目的地：%s", LOC.L_tname(t)))
    return
  end
  S.active = t.id
  S.last_selected = t.id
  save_state()
  apply_destination()
  notice(TF("已设目的地：%s", LOC.L_tname(t)))
  pcall(vh.notify, TF("已设目的地：%s", LOC.L_tname(t)))
end

function NEAR.open_item(t)
  if not t then return end
  local g = D.groups[t.gi]
  if not g then return end
  local b = g.bucket
  local multi = #(D.bucket_groups[b] or {}) > 1
  ui.bucket_slug = b
  ui.bucket_focus = 1
  open_group(g.slug, multi and "bucket" or "tab", t.id)
  notice(TF("已打开分类：%s", LOC.L_gname(g)))
end

-- 跳到焦点条目（或右侧详情卡正在显示的条目）所在的分类子页面
function NEAR.open_focused()
  local t = NEAR.focus_item() or NEAR.detail_task()
  if t then NEAR.open_item(t) end
end

-- 折叠 / 展开分类筛选区
function NEAR.toggle_ticks()
  S.prefs.near_ticks_open = not NEAR.ticks_open()
  save_state()
  if not NEAR.ticks_open() and ui.near_focus > 1 then
    ui.near_focus, ui.near_col = 1, 1
  end
  NEAR.clamp()
  notice(T(NEAR.ticks_open() and "筛选已展开" or "筛选已收起"))
end

-- 列表页顶部芯片（1 按距离 / 2 全部 / 3 未完成 / 4 已完成）—— 四个同级单选：
--   按距离 = 全部 + 按距离排序（默认展示全部）；其余三个 = 默认排序 + 对应筛选
function NEAR.chip_apply(ci)
  if ui.view ~= "list" then return end
  if ci == 1 then
    if ui.list_sort == "dist" and ui.list_filter == 1 then return end
    NEAR.where()
    if not NEAR.me.ok then
      notice(T("拿不到玩家位置，暂时不能按距离排序"))
      return
    end
    ui.list_sort = "dist"
    ui.list_filter = 1
    NEAR.reset_focus()
    notice(T("已按距离排序：最近的在前"))
    return
  end
  if ci >= 2 and ci <= 4 then
    local f = ci - 1
    local was_dist = (ui.list_sort == "dist")
    if not was_dist and ui.list_filter == f then return end
    ui.list_sort = nil
    ui.list_filter = f
    NEAR.reset_focus()
    if was_dist and f == 1 then
      notice(T("恢复默认排序"))
    else
      notice(TF("筛选：%s", T(FILTERS[f].label)))
    end
  end
end

function NEAR.chip_activate()
  if ui.view ~= "list" or (ui.chip_focus or 0) == 0 then return end
  NEAR.chip_apply(ui.chip_focus, false)
end

function NEAR.move(dir)
  if ui.view ~= "pick" then return end
  if ui.pick_focus == 0 then
    -- 页头：左右在「包含已完成」开关和「抽一个」按钮之间切换，下进入雷达卡片
    if dir == "left" or dir == "right" then
      ui.pick_head = (ui.pick_head == 1) and 2 or 1
    elseif dir == "down" then
      ui.pick_focus = 1
      ui.near_focus = 1
      ui.near_col = 1
      NEAR.clamp()
    end
    return
  end
  if dir == "left" or dir == "right" then
    local ticks = NEAR.ticks_at(ui.near_focus)
    local n = ticks and #ticks or 0
    if dir == "right" then
      if ui.near_col < n then ui.near_col = ui.near_col + 1 return end
    elseif ui.near_col > 1 then
      ui.near_col = ui.near_col - 1 return
    end
    -- 左列再往左 / 右列再往右：去页头的开关（左）或抽一个按钮（右）；列表项上左右不离开卡片
    if ui.near_focus <= (NEAR.item_base() - 1) then
      ui.pick_focus = 0
      ui.pick_head = (dir == "left") and 1 or 2
    end
    return
  end
  local last = NEAR.last_row()
  if last < 1 then return end
  if dir == "up" then
    if ui.near_focus <= 1 then
      ui.pick_focus = 0
      ui.pick_head = 1
      return
    end
    ui.near_focus = ui.near_focus - 1
  else
    ui.near_focus = (ui.near_focus >= last) and 1 or (ui.near_focus + 1)
  end
  NEAR.clamp()
end

function NEAR.toggle_done(t)
  toggle_done(t)
  NEAR.refresh()
end

-- A / 回车 / 空格：刷新、切勾选，或选中列表里的那一条
-- 页头「包含已完成」开关
function NEAR.toggle_done_pref()
  S.prefs.near_done = not (S.prefs.near_done == true)
  save_state()
  NEAR.refresh()
  notice(TF("包含已完成：%s", S.prefs.near_done and T("开") or T("关")))
end

function NEAR.activate()
  local f = ui.near_focus
  if f == 1 then
    if ui.near_col == 1 then
      NEAR.toggle_ticks()
    else
      NEAR.refresh()
      notice(T("已刷新附近"))
    end
    return
  end
  local ticks = NEAR.ticks_at(f)
  if ticks then
    local tk = ticks[ui.near_col]
    if tk then
      S.prefs[tk.pref] = not (S.prefs[tk.pref] == true)
      save_state()
      NEAR.refresh()
    end
    return
  end
  local t = NEAR.focus_item()
  if t then NEAR.set_dest(t) end
end

-- 搜索框实际内容：已上屏的文字 + 还没选字的拼音
local function search_text()
  local q = ui.search_q or ""
  local comp = ui.search_comp or ""
  if comp ~= "" then
    if q ~= "" and string.sub(q, -1) ~= " " then q = q .. " " end
    q = q .. comp
  end
  return q
end

local function has_whole_word(text, term)
  if text == "" or term == "" then return false end
  local pos = 1
  while true do
    local p = string.find(text, term, pos, true)
    if not p then return false end
    local before_ch = p > 1 and string.sub(text, p - 1, p - 1) or " "
    local after_ch = string.sub(text, p + #term, p + #term)
    if (p + #term > #text) and not before_ch:match("[%w]") then return true end
    if after_ch ~= "" and not before_ch:match("[%w]") and not after_ch:match("[%w]") then return true end
    pos = p + 1
  end
end

local function run_search()
  local q = string.lower(search_text())
  local terms = {}
  for w in q:gmatch("%S+") do terms[#terms + 1] = w end
  if #terms == 0 then
    ui.search_items = {}
    ui.search_trunc = false
    if ui.view ~= "search" then ui.search_back_tab = ui.tab end
    ui.view = "search"
    ui.tab = "search"
    ui.list_filter = 1
    ui.list_focus = 1
    ui.list_scroll = 1
    return
  end
  local scored = {}
  local en_mode = is_en()
  for _, t in ipairs(D.tasks) do
    local name = string.lower(t.name or "")
    local en = string.lower(t.en or "")
    local area = string.lower(t.area or "") .. " " .. string.lower(t.area_en or "")
    local g = D.groups[t.gi] or {}
    local b = D.buckets[D.bindex[g.bucket] or 0] or {}
    local gname = string.lower((g.name_en or "") ~= "" and (g.name or "") .. " " .. g.name_en or g.name or "")
    local bname = string.lower((b.slug and LOC.BUCKET_EN[b.slug]) and (LOC.BUCKET_EN[b.slug] .. " " .. (b.name or "")) or (b.name or ""))
    local desc = string.lower(t.desc or "") .. " " .. string.lower(t.desc_en or "")
    local taghay = string.lower(t.tag or "") .. " " .. string.lower(LOC.TAG_EN[t.tag] or "")
    local hay = name .. " " .. en .. " " .. area .. " " .. bname .. " " .. gname .. " " .. desc .. " " .. taghay
    -- 拼音字段：名称/区域/分类/大类的全拼与首字母
    local nf, ni = t.nf or "", t.ni or ""
    local af, ai = t.af or "", t.ai or ""
    local gnf, gni = g.pnf or "", g.pni or ""
    local bnf, bni = b.pnf or "", b.pni or ""
    local pyhay = nf .. " " .. ni .. " " .. af .. " " .. ai .. " " .. gnf .. " " .. gni .. " " .. bnf .. " " .. bni
    local okall = true
    for _, term in ipairs(terms) do
      if not string.find(hay, term, 1, true) then
        -- 输入只可能是字母数字，查不到原文就再查拼音（英文界面下不混拼音首字母，避免单字母误匹配）
        if not ((not is_en()) and term:match("^[a-z0-9]+$") and string.find(pyhay, term, 1, true)) then
          okall = false; break
        end
      end
    end
    if okall then
      local score = 0
      if en_mode then
        -- 英文模式：标题命中只取标题档位分（不混描述/分类零头以免同名条目互相压位）；未命中标题才看分类/区域/正文
        local g_en = string.lower((g.name_en and g.name_en ~= "") and g.name_en or "")
        local b_en = string.lower((b.slug and LOC.BUCKET_EN[b.slug]) or "")
        local ar_en = string.lower(t.area_en or "")
        local d_en = nil
        for _, term in ipairs(terms) do
          local p_en = string.find(en, term, 1, true)
          if p_en then
            if en == term then
              score = score + 240
            elseif has_whole_word(en, term) then
              score = score + 185
            elseif string.sub(en, 1, #term) == term then
              score = score + 140
            else
              local prev = p_en > 1 and string.sub(en, p_en - 1, p_en - 1) or " "
              if not prev:match("[%w]") then score = score + 120 else score = score + 90 end
            end
          else
            if g_en ~= "" and string.find(g_en, term, 1, true) then score = score + 22 end
            if b_en ~= "" and string.find(b_en, term, 1, true) then score = score + 16 end
            if ar_en ~= "" and string.find(ar_en, term, 1, true) then score = score + 16 end
            if d_en == nil then d_en = string.lower(t.desc_en or "") end
            if d_en ~= "" and string.find(d_en, term, 1, true) then score = score + 4 end
          end
        end
        -- 多词完整查询命中英文全名或全名前缀时额外加权（如 unique buck 直接排第一）
        local full_q = q:match("^%s*(.-)%s*$") or q
        if #terms > 1 and en ~= "" and full_q ~= "" then
          if en == full_q then score = score + 400
          elseif string.sub(en, 1, #full_q) == full_q then score = score + 90 end
        end
      else
        for _, term in ipairs(terms) do
          if string.sub(name, 1, #term) == term then score = score + 100
          elseif string.find(name, term, 1, true) then score = score + 70 end
          if string.find(en, term, 1, true) then score = score + 40 end
          if string.find(gname, term, 1, true) then score = score + 30 end
          if string.find(bname, term, 1, true) then score = score + 26 end
          if string.find(area, term, 1, true) then score = score + 20 end
          if string.find(desc, term, 1, true) then score = score + 10 end
          if term:match("^[a-z0-9]+$") then
            -- 全拼：前缀 > 包含；首字母分值低一些，避免单字母把无关条目顶上来
            if nf ~= "" then
              if string.sub(nf, 1, #term) == term then score = score + 88
              elseif string.find(nf, term, 1, true) then score = score + 62 end
            end
            if ni ~= "" then
              if string.sub(ni, 1, #term) == term then score = score + 50
              elseif string.find(ni, term, 1, true) then score = score + 32 end
            end
            if gnf ~= "" and string.find(gnf, term, 1, true) then score = score + 28 end
            if gni ~= "" and string.find(gni, term, 1, true) then score = score + 14 end
            if bnf ~= "" and string.find(bnf, term, 1, true) then score = score + 24 end
            if bni ~= "" and string.find(bni, term, 1, true) then score = score + 12 end
            if af ~= "" and string.find(af, term, 1, true) then score = score + 18 end
            if ai ~= "" and string.find(ai, term, 1, true) then score = score + 9 end
          end
        end
      end
      if D.effective_done(t.id) then score = score - 5 end
      scored[#scored + 1] = { score = score, t = t, k = en_mode and en or name }
    end
  end
  table.sort(scored, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    if en_mode and #a.k ~= #b.k then return #a.k < #b.k end
    return (a.k or "") < (b.k or "")
  end)
  local out = {}
  if en_mode and #terms == 1 then
    -- 单关键词英文结果：同名条目前排最多放 2 个位置，其余同名副本移到后面，避免一页全是同一个名字
    local seen = {}
    local tail = {}
    for i = 1, #scored do
      local item = scored[i]
      local cnt = seen[item.k] or 0
      if cnt < 2 then
        seen[item.k] = cnt + 1
        if #out < 200 then out[#out + 1] = item.t end
      else
        tail[#tail + 1] = item.t
      end
    end
    for i = 1, #tail do
      if #out >= 200 then break end
      out[#out + 1] = tail[i]
    end
  else
    for i = 1, math.min(200, #scored) do out[i] = scored[i].t end
  end
  ui.search_items = out
  ui.search_trunc = #scored > 200
  if ui.view ~= "search" then ui.search_back_tab = ui.tab end
  ui.view = "search"
  ui.tab = "search"
  ui.list_filter = 1
  ui.list_focus = 1
  ui.list_scroll = 1
end

local function ime_clear_comp()
  ui.search_comp = ""
  ui.search_cands = {}
  ui.search_sel = 1
end

local function ime_refresh()
  ui.search_cands = ime_candidates(ui.search_comp or "")
  ui.search_sel = 1
end

local function ime_push_text(text, keep_space)
  local base = ui.search_q or ""
  if base ~= "" and string.sub(base, -1) ~= " " then base = base .. " " end
  ui.search_q = base .. text .. (keep_space and " " or "")
  ime_clear_comp()
  run_search()
end

local function ime_commit(idx)
  local c = ui.search_cands and ui.search_cands[idx]
  if not c then return end
  ime_push_text(c.text, false)
end

-- 没选字就把拼音留在搜索词里（回车/切出输入时用）
local function ime_flush_comp(keep_space)
  local comp = ui.search_comp or ""
  if comp == "" then return end
  ime_push_text(comp, keep_space)
end

local function utf8_drop_last(s)
  if not s or s == "" then return "" end
  local off = utf8.offset(s, -1)
  if not off then return "" end
  return string.sub(s, 1, off - 1)
end

-- 剪贴板文本：去掉换行和多余空格，限宽约 28 个汉字/56 个字母
local function clean_clip(raw)
  if type(raw) ~= "string" or raw == "" then return "" end
  if utf8.len(raw) == nil then return "" end
  local s = raw:gsub("[\r\n\t]+", " ")
  s = s:gsub("^%s+", ""):gsub("%s+$", "")
  s = s:gsub("%s+", " ")
  local out, u = {}, 0
  for _, cp in utf8.codes(s) do
    local w = (cp < 128) and 0.56 or 1.0
    if u + w > 28 then break end
    out[#out + 1] = utf8.char(cp)
    u = u + w
  end
  return table.concat(out)
end

-- Ctrl+V：把面板目录里的 clip.txt（插件 gta6-map-pad-hold 从系统剪贴板同步过来）贴进搜索框
local function paste_clipboard()
  if ui.view ~= "search" then
    ui.search_back_tab = ui.tab
    ui.search_q = ""
    ui.search_items = {}
    ui.search_trunc = false
    ui.view = "search"
    ui.tab = "search"
    ui.list_filter = 1
    ui.list_focus = 1
    ui.list_scroll = 1
  end
  ui.search_active = true
  if (ui.search_comp or "") ~= "" then ime_flush_comp(false) end
  local txt = clean_clip(vh.read_file(CLIP_FILE))
  if txt == "" then
    notice(T("剪贴板没有可粘贴的文字，先在游戏外用输入法复制"))
    return
  end
  local base = ui.search_q or ""
  if base ~= "" and string.sub(base, -1) ~= " " then base = base .. " " end
  -- 已经快满时整体替换为剪贴板内容，避免越贴越长
  if units(base .. txt) > 28 then base = "" end
  ui.search_q = base .. txt
  ime_clear_comp()
  run_search()
end

-- via_pad：手柄 X 打开 → 自动弹虚拟键盘；键盘 F 打开 → 不弹，照旧用键盘 / 鼠标输入
local function act_search(via_pad)
  if ui.confirm or ui.search_active then return end
  if ui.view ~= "search" then
    ui.search_back_tab = ui.tab
    ui.search_q = ""
    ui.search_items = {}
    ui.search_trunc = false
    ui.view = "search"
    ui.tab = "search"
    ui.list_filter = 1
    ui.chip_focus = 0
    ui.list_focus = 1
    ui.list_scroll = 1
    if via_pad then KB.reset() end
  end
  ui.kb = via_pad and true or false
  ime_clear_comp()
  ui.search_active = true
  ui.recent_focus = 0
end

-- ---------------- 最近搜索 ----------------
-- 输入结束时记下搜索词（最多 6 条，最近的在前，存进 progress.json）。
-- 搜索页还没输入时列在右侧卡片区：点一下、按数字键 1-6、或手柄上下选中按 A 都能重搜。
local RECENT = { MAX = 6, SHOW = 6 }
function RECENT.list() return S.recent_search or {} end
-- 规范化关键词：去首尾/压缩空白；超过 120 字节按 UTF-8 字符截断（和 load_progress 的读取过滤一致）
function RECENT.clean(q)
  q = (q or ""):gsub("^%s+", ""):gsub("%s+$", "")
  q = q:gsub("%s+", " ")
  if #q > 120 and utf8.len(q) then
    local ok, cut = pcall(function()
      local out, n = {}, 0
      for _, cp in utf8.codes(q) do
        local ch = utf8.char(cp)
        if n + #ch > 120 then break end
        out[#out + 1] = ch
        n = n + #ch
      end
      return table.concat(out)
    end)
    if ok then q = cut end
  end
  return q
end
function RECENT.push(q)
  q = RECENT.clean(q)
  if q == "" then return end
  local list = { q }
  for _, s in ipairs(RECENT.list()) do
    if s ~= q and #list < RECENT.MAX then list[#list + 1] = s end
  end
  S.recent_search = list
  save_state()
end
-- 用第 i 条最近搜索重跑搜索；返回 false 表示没有这一条
function RECENT.run(i)
  local q = RECENT.list()[i]
  if not q then return false end
  ui.search_q = q
  ime_clear_comp()
  ui.search_active = false
  ui.kb = false
  KB.in_cand = false
  ui.recent_focus = 0
  run_search()
  return true
end
-- 搜索页空输入（没在打字、虚拟键盘收起）时才显示最近搜索
function RECENT.visible()
  return ui.view == "search" and search_text() == "" and not ui.kb and #RECENT.list() > 0
end

-- ---------------- 详情卡正文滚动 ----------------
-- 说明文字比卡片高时：鼠标滚轮停在右侧卡片上、手柄右摇杆上下、键盘 PgDn 都能滚；上限由 draw_list 量出来存到 ui.detail_max
local DETAIL = {}
function DETAIL.scrollable()
  return (ui.view == "list" or ui.view == "search" or ui.view == "pick") and (ui.detail_max or 0) > 0 and not ui.search_active
end
function DETAIL.scroll(delta)
  if not DETAIL.scrollable() then return false end
  ui.detail_scroll = math.max(0, math.min(ui.detail_max, (ui.detail_scroll or 0) + delta))
  return true
end
function RECENT.move(dir)
  local n = math.min(RECENT.SHOW, #RECENT.list())
  if n == 0 then return end
  local f = ui.recent_focus or 0
  if dir == "down" then
    f = (f >= n) and 1 or f + 1
  elseif dir == "up" then
    f = (f <= 1) and n or f - 1
  else
    f = 0
  end
  ui.recent_focus = f
end

-- ---------------- 手柄虚拟键盘逻辑 ----------------
-- 单字符进搜索词：英文模式直接追加；中文模式先进拼音串出候选
function KB.type(ch)
  local comp = ui.search_comp or ""
  if is_en() then
    local q = ui.search_q or ""
    if #q < 80 then ui.search_q = q .. ch; run_search() end
    return
  end
  -- 拼音串里不接数字：先把拼音留在搜索词里
  if comp ~= "" and ch:match("^%d$") then
    ime_flush_comp(false)
    comp = ""
  end
  if #comp < 40 then
    ui.search_comp = comp .. ch
    ime_refresh()
    run_search()
    return
  end
  if ch:match("^%d$") then
    local q = ui.search_q or ""
    if #q < 60 then ui.search_q = q .. ch; run_search() end
  end
end

function KB.space()
  if is_en() then KB.type(" ") return end
  if (ui.search_comp or "") ~= "" then
    ime_flush_comp(true)
    return
  end
  local q = ui.search_q or ""
  if #q < 60 and string.sub(q, -1) ~= " " then ui.search_q = q .. " "; run_search() end
end

function KB.backspace()
  local comp = ui.search_comp or ""
  if comp ~= "" then
    ui.search_comp = string.sub(comp, 1, -2)
    ime_refresh()
    run_search()
    return
  end
  local q = ui.search_q or ""
  if q ~= "" then ui.search_q = utf8_drop_last(q); run_search() end
end

function KB.clear()
  ui.search_q = ""
  ime_clear_comp()
  KB.in_cand = false
  run_search()
  notice(T("已清空搜索词"))
end

-- 结束输入：拼音留在搜索词里，收起键盘，焦点回到结果列表
function KB.leave()
  if (ui.search_comp or "") ~= "" then ime_flush_comp(false) end
  ui.search_active = false
  ui.kb = false
  KB.in_cand = false
  RECENT.push(ui.search_q)
end

function KB.cand(step)
  local n = #(ui.search_cands or {})
  if n == 0 then return end
  ui.search_sel = ((ui.search_sel or 1) - 1 + step) % n + 1
end

-- 候选行按 A：有候选就上屏，没有就把拼音本身当搜索词
function KB.commit()
  local sel = ui.search_sel or 1
  if (ui.search_cands or {})[sel] then
    ime_commit(sel)
  elseif (ui.search_comp or "") ~= "" then
    ime_flush_comp(false)
  end
  if (ui.search_comp or "") == "" then KB.in_cand = false end
end

function KB.key(k)
  if k == "BACK" then KB.backspace()
  elseif k == "SPACE" then KB.space()
  elseif k == "CLEAR" then KB.clear()
  elseif k == "DONE" then KB.leave()
  else KB.type(k) end
end

function KB.press()
  if KB.in_cand then KB.commit() return end
  local row = KB.rows[KB.r] or KB.rows[1]
  local cell = row[KB.cell_at(KB.r, KB.c)] or row[1]
  KB.key(cell.k)
end

-- 方向键 / 摇杆移动键盘焦点：上下跨行（保持「意图列」），左右在本行环绕
function KB.move(dir)
  local nr = KB.r
  if dir == "up" then
    if KB.r <= 1 then
      -- 顶行再往上：有候选行就进去，没有就绕到最后一行
      if KB.cands_visible() then KB.in_cand = true return end
      nr = #KB.rows
    else
      nr = KB.r - 1
    end
  elseif dir == "down" then
    KB.in_cand = false
    nr = (KB.r >= #KB.rows) and 1 or (KB.r + 1)
  else
    if KB.in_cand then KB.cand(dir == "right" and 1 or -1) return end
    local row = KB.rows[KB.r] or KB.rows[1]
    local i = KB.cell_at(KB.r, KB.c)
    i = ((i - 1 + (dir == "right" and 1 or -1)) % #row) + 1
    KB.c = row[i].col
    return
  end
  KB.in_cand = false
  KB.r = nr
end

-- 输入状态下的手柄按键：A = 按键 / 结束输入，X = 退格（或叫出键盘），Y = 清空，LB/RB = 换候选
function KB.keys(pad, pr)
  if pad.a and not pr.a then
    KB.a_typing = true
    if ui.kb then KB.press() else KB.leave() end
  end
  if ui.kb then
    if pad.x and not pr.x then KB.backspace() end
    if pad.y and not pr.y then KB.clear() end
    if #(ui.search_cands or {}) > 0 then
      if pad.lb and not pr.lb then KB.cand(-1) end
      if pad.rb and not pr.rb then KB.cand(1) end
    end
  elseif pad.x and not pr.x then
    ui.kb = true
  end
end

-- ================= 记住上次界面 =================
local function valid_tab(key)
  for _, tb in ipairs(TABS) do
    if tb.key == key then return key end
  end
  return nil
end

local function clamp_int(v, lo, hi, def)
  v = tonumber(v)
  if not v then return def end
  if v < lo then return lo end
  if v > hi then return hi end
  return math.floor(v)
end

-- 设置页行（顺序即显示顺序；「到达自动标记完成」打开时才多出下面的读秒时间条那一行）
local function settings_rows()
  local secs = math.max(5, math.min(60, tonumber(S.prefs.auto_done_s) or 10))
  local rows = {
    { id = "lang", title = T("语言 / Language"), sub = T("默认跟随系统语言，按 A 或左右键切换"), lang = true },
    { id = "self_marker", title = T("自己画黄点标记"), sub = T("额外绘制一个带名称的黄色位置标记"), pref = "self_marker" },
    { id = "dest_hud", title = T("目的地距离悬浮"), sub = T("设目的地后，面板关着时在屏幕上方常驻显示名称和直线距离"), pref = "dest_hud" },
    { id = "auto_done", title = T("到达自动标记完成"), sub = TF("走近目的地 20 米内停留 %d 秒自动标完成，带进度和完成特效；怕路过被误标就保持关闭", secs), pref = "auto_done" },
  }
  if S.prefs.auto_done == true then
    rows[#rows + 1] = { id = "auto_done_s", title = T("完成读秒时间"), sub = "", slider = true }
  end
  rows[#rows + 1] = { id = "scale", title = T("界面缩放"), sub = T("以屏幕中心为原点缩放面板（默认 100%）；被裁切或觉得太大时调小"), scale = true }
  rows[#rows + 1] = { id = "host", title = T("宿主缩放系数"), sub = T("宿主叠层被 Windows 放大时选对应档位（VODKA 1.5× 选 150%）"), host = true }
  rows[#rows + 1] = { id = "reset", title = T("重置全部进度"), sub = T("清空完成记录和目的地，操作前会二次确认"), danger = true }
  return rows
end

-- 调整读秒时间（步长 5 秒，范围 5–60）
local function settings_adjust_done_s(delta)
  local secs = math.max(5, math.min(60, tonumber(S.prefs.auto_done_s) or 10))
  local ns = math.max(5, math.min(60, secs + delta))
  if ns == secs then return end
  S.prefs.auto_done_s = ns
  save_state()
  HUD.at = -1e9
  notice(TF("完成读秒时间：%d 秒", ns))
end

local function snapshot_ui()
  S.ui = {
    tab = ui.tab, view = ui.view, card = ui.card,
    bucket_slug = ui.bucket_slug, bucket_focus = ui.bucket_focus,
    bucket_scroll = ui.bucket_scroll, prev_bucket_focus = ui.prev_bucket_focus,
    group_slug = ui.group_slug, kenton_view = ui.kenton_view, wreck_site = ui.wreck_site, list_origin = ui.list_origin, list_filter = ui.list_filter, list_sort = ui.list_sort,
    list_focus = ui.list_focus, list_scroll = ui.list_scroll, chip_focus = ui.chip_focus,
    search_q = ui.search_q, search_back_tab = ui.search_back_tab,
    settings_focus = ui.settings_focus,
    pick_focus = ui.pick_focus, pick_head = ui.pick_head, near_focus = ui.near_focus, near_col = ui.near_col,
  }
end

local function persist_ui()
  snapshot_ui()
  save_state()
end

local function restore_ui()
  local su = S.ui
  if type(su) ~= "table" then return end
  local view = su.view
  if view == "list" and type(su.group_slug) == "string" and D.gindex[su.group_slug] then
    local gi = D.gindex[su.group_slug]
    ui.group_slug = su.group_slug
    ui.kenton_view = su.group_slug == "underwater-discovery" and su.kenton_view == true or nil
    ui.wreck_site = su.group_slug == "underwater-discovery" and
      D.wreck_children[su.wreck_site] and su.wreck_site or nil
    ui.tab = D.groups[gi].bucket
    ui.bucket_slug = ui.tab
    ui.view = "list"
    ui.list_origin = (su.list_origin == "bucket") and "bucket" or "tab"
    ui.bucket_focus = clamp_int(su.bucket_focus, 1, 64, 1)
    ui.prev_bucket_focus = clamp_int(su.prev_bucket_focus, 1, 64, 1)
    ui.list_filter = clamp_int(su.list_filter, 1, 3, 1)
    ui.list_sort = su.list_sort == "dist" and "dist" or nil
    ui.chip_focus = clamp_int(su.chip_focus, 0, 4, 0)
    NEAR.reset_focus()
    ui.confirm = nil
    return
  elseif view == "bucket" and type(su.bucket_slug) == "string" and D.bindex[su.bucket_slug] then
    local gs = D.bucket_groups[su.bucket_slug] or {}
    if #gs > 1 then
      ui.bucket_slug = su.bucket_slug
      ui.tab = su.bucket_slug
      ui.view = "bucket"
      ui.bucket_focus = clamp_int(su.bucket_focus, 1, #gs, 1)
      ui.bucket_scroll = clamp_int(su.bucket_scroll, 1, math.max(1, #gs - 6), 1)
      ui.confirm = nil
      return
    end
    elseif view == "search" then
      local q = type(su.search_q) == "string" and su.search_q or ""
      if q ~= "" then
        ui.search_back_tab = valid_tab(su.search_back_tab) or "home"
        ui.search_q = q
        ui.search_active = false
        ui.kb = false
        ime_clear_comp()
        run_search()
        local n = #ui.search_items
        ui.list_focus = clamp_int(su.list_focus, 1, math.max(1, n), 1)
        ui.list_scroll = clamp_int(su.list_scroll, 1, math.max(1, n - 9), 1)
        return
      end
    elseif view == "settings" then
      open_settings()
      ui.settings_focus = clamp_int(su.settings_focus, 1, #settings_rows(), 1)
      return
    elseif view == "pick" then
      open_pick()
      ui.pick_focus = (su.pick_focus == 0) and 0 or 1
      ui.pick_head = clamp_int(su.pick_head, 1, 2, 1)
      ui.near_focus = clamp_int(su.near_focus, 1, 64, NEAR.item_base())
      ui.near_col = clamp_int(su.near_col, 1, 4, 1)
      NEAR.clamp()
      return
  elseif view == "home" then
    open_home()
    ui.card = clamp_int(su.card, 1, 4, 1)
    return
  end
  local tab = type(su.tab) == "string" and valid_tab(su.tab) or nil
  if tab then open_tab(tab) else open_home() end
end

local function do_reset()
  S.done = {}
  S.active = nil
  compute_counts()
  save_state()
  NEAR.sorted = nil
  clear_waypoint_and_marker()
  ui.confirm = nil
  notice(T("进度已重置"))
end

function LOC.cycle_lang(step)
  local cur = S.lang_mode or "auto"
  local idx = 1
  for i, m in ipairs(LOC.LANG_MODES) do if m == cur then idx = i end end
  idx = ((idx - 1 + (step or 1)) % #LOC.LANG_MODES) + 1
  S.lang_mode = LOC.LANG_MODES[idx]
  if S.lang_mode == "en" then
    ui.search_comp = ""
    ui.search_cands = {}
    KB.in_cand = false
  end
  save_state()
  local label = S.lang_mode == "zh" and LOC.T("语言已设为：中文") or (S.lang_mode == "en" and LOC.T("语言已设为：English") or T("语言已设为：跟随系统"))
  notice(label)
end

local function settings_activate()
  local row = settings_rows()[ui.settings_focus]
  if not row then return end
  local id = row.id
  if id == "lang" then
    LOC.cycle_lang(1)
  elseif id == "self_marker" then
    S.prefs.self_marker = not (S.prefs.self_marker ~= false)
    save_state(); apply_destination()
  elseif id == "dest_hud" then
    S.prefs.dest_hud = not (S.prefs.dest_hud ~= false)
    save_state()
    HUD.at = -1e9
  elseif id == "auto_done" then
    -- 到达自动标记完成：读秒进度 + 完成特效（读秒时间在下面那行调）
    S.prefs.auto_done = not (S.prefs.auto_done == true)
    save_state()
    HUD.at = -1e9
    HUD.prog_id, HUD.prog_at, HUD.progress = nil, nil, 0
  elseif id == "auto_done_s" then
    -- 读秒时间条：A / 回车 +5 秒，超过 60 回到 5
    local secs = math.max(5, math.min(60, tonumber(S.prefs.auto_done_s) or 10))
    local ns = secs + 5
    if ns > 60 then ns = 5 end
    S.prefs.auto_done_s = ns
    save_state()
    HUD.at = -1e9
    notice(TF("完成读秒时间：%d 秒", ns))
  elseif id == "scale" then
    -- 界面缩放：A / 回车逐档变小，到最小再回到 100%；左右键直接调
    local pct
    if V.scale_pct() <= 40 then pct = V.steps[1] else pct = V.scale_step(1) end
    if pct == 100 then V.ui = 1; V.save() end
    notice(TF("界面缩放：%d%%", pct))
  elseif id == "host" then
    -- 宿主缩放系数：100 → 125 → 150 → 100
    local pct
    if V.host_pct() >= 150 then
      pct = V.host_steps[1]
      V.host = pct / 100
      V.save()
    else
      pct = V.host_step(1)
    end
    notice(TF("宿主缩放系数：%d%%", pct))
  elseif id == "reset" then
    ui.confirm = "reset"
  end
end

local function confirm_action()
  if ui.confirm then
    if ui.confirm == "reset" then do_reset() end
    return
  end
  local v = ui.view
  if v == "home" then
    local b = D.buckets[ui.card]
    if not b then return end
    local gs = D.bucket_groups[b.slug] or {}
    if #gs <= 1 then
      ui.bucket_slug = b.slug
      ui.bucket_focus = 1
      if gs[1] then open_group(gs[1], "tab") end
    else
      open_bucket(b.slug)
    end
  elseif v == "pick" then
    if ui.pick_focus == 0 then
      -- 页头：1 = 包含已完成开关，2 = 抽一个
      if ui.pick_head == 1 then NEAR.toggle_done_pref() else act_random() end
    else
      NEAR.activate()
    end
  elseif v == "bucket" then
    local gs = D.bucket_groups[ui.bucket_slug] or {}
    local gslug = gs[ui.bucket_focus]
    if gslug then open_group(gslug, "bucket") end
  elseif v == "list" or v == "search" then
    -- 列表页顶部芯片聚焦时：确认芯片
    if v == "list" and (ui.chip_focus or 0) > 0 then
      NEAR.chip_activate()
      return
    end
    -- 搜索页空输入且手柄选中了某条最近搜索：A 重搜
    if v == "search" and #current_list() == 0 and (ui.recent_focus or 0) > 0 then
      RECENT.run(ui.recent_focus)
      return
    end
    local task = focused_task()
    if v == "list" and task and D.virtual_wreck(task.id) then
      ui.wreck_site = task.id
      ui.kenton_view = true
      ui.list_filter, ui.list_sort, ui.list_focus, ui.list_scroll = 1, nil, 1, 1
      return
    end
    if v == "list" and task and task.category_row then
      ui.kenton_view = true
      ui.list_filter, ui.list_sort, ui.list_focus, ui.list_scroll = 1, nil, 1, 1
      return
    end
    if v == "list" and ui.group_slug == "underwater-discovery" and not ui.wreck_site
        and task and task.id == "mk_qp0jwx62" then
      ui.wreck_site = task.id
      ui.list_filter, ui.list_sort, ui.list_focus, ui.list_scroll = 1, nil, 1, 1
      return
    end
    if v == "list" and ui.kenton_view and not ui.wreck_site and
        task and D.wreck_children[task.id] then
      ui.wreck_site = task.id
      ui.list_filter, ui.list_sort, ui.list_focus, ui.list_scroll = 1, nil, 1, 1
      return
    end
    set_destination(task)
  elseif v == "settings" then
    settings_activate()
  end
end

local function back_action()
  if ui.confirm then ui.confirm = nil; return end
  local v = ui.view
  if v == "home" then
    return "close"
  elseif v == "pick" then
    open_home()
  elseif v == "bucket" then
    open_home()
  elseif v == "list" then
    if (ui.chip_focus or 0) > 0 then
      ui.chip_focus = 0
      return
    end
    if ui.wreck_site then
      local site = ui.wreck_site
      ui.wreck_site = nil
      ui.list_filter, ui.list_sort, ui.list_focus, ui.list_scroll = 1, nil, 1, 1
      for i, task in ipairs(current_list()) do
        if task.id == site then ui.list_focus = i; ui.list_scroll = math.max(1, i - 4); break end
      end
      return
    end
    if ui.kenton_view then
      ui.kenton_view = nil
      ui.list_filter, ui.list_sort, ui.list_focus, ui.list_scroll = 1, nil, 1, 1
      return
    end
    if ui.list_origin == "bucket" and ui.bucket_slug then
      local gs = D.bucket_groups[ui.bucket_slug] or {}
      if #gs > 1 then
        ui.view = "bucket"
        ui.tab = ui.bucket_slug
        ui.bucket_focus = math.max(1, math.min(#gs, ui.prev_bucket_focus or 1))
        ui.bucket_scroll = math.max(1, ui.bucket_focus - 6)
        return
      end
    end
    open_home()
  elseif v == "search" then
    open_tab(ui.search_back_tab or "home")
  elseif v == "settings" then
    open_home()
  end
end

local function space_action()
  if ui.confirm then do_reset(); return end
  local v = ui.view
  if v == "list" or v == "search" then
    if v == "list" and (ui.chip_focus or 0) > 0 then
      NEAR.chip_activate()
      return
    end
    toggle_done(focused_task())
  elseif v == "settings" then
    settings_activate()
  elseif v == "pick" then
    local it = NEAR.focus_item()
    if it then NEAR.toggle_done(it) else confirm_action() end
  elseif v == "home" then
    local cur = current_task()
    if cur then toggle_done(cur) end
  end
end

local function page_action(delta)
  local v = ui.view
  if v ~= "list" and v ~= "search" then return end
  local items = current_list()
  local n = #items
  if n == 0 then return end
  if (ui.list_focus or 0) < 1 then
    ui.list_focus = 1
    ui.list_scroll = 1
    return
  end
  ui.list_focus = math.max(1, math.min(n, ui.list_focus + delta * 9))
  local visible = 9
  if ui.list_focus < ui.list_scroll then ui.list_scroll = ui.list_focus end
  if ui.list_focus >= ui.list_scroll + visible then ui.list_scroll = ui.list_focus - visible + 1 end
end

local function jump_action(which)
  if ui.confirm then return end
  local v = ui.view
  if v == "home" then
    ui.card = (which == "top") and 1 or 4
  elseif v == "bucket" then
    local gs = D.bucket_groups[ui.bucket_slug] or {}
    local n = #gs
    if n == 0 then return end
    ui.bucket_focus = (which == "top") and 1 or n
  elseif v == "list" or v == "search" then
    if v == "list" then ui.chip_focus = 0 end
    local n = #current_list()
    if n == 0 then return end
    if which == "top" then
      ui.list_focus = 1
      ui.list_scroll = 1
    else
      ui.list_focus = n
      ui.list_scroll = math.max(1, n - 9)
    end
  elseif v == "settings" then
    ui.settings_focus = (which == "top") and 1 or #settings_rows()
  end
end

local function move_action(dir)
  local v = ui.view
  if ui.confirm then return end
  if v == "home" then
    local c = ui.card
    if dir == "left" then
      if c % 2 == 0 then ui.card = c - 1 end
    elseif dir == "right" then
      if c % 2 == 1 then ui.card = c + 1 end
    elseif dir == "up" then
      if c > 2 then ui.card = c - 2 end
    elseif dir == "down" then
      if c <= 2 then ui.card = c + 2 end
    end
  elseif v == "pick" then
    -- 页头（包含已完成 / 抽一个）与雷达卡片之间移动
    NEAR.move(dir)
  elseif v == "bucket" then
    local gs = D.bucket_groups[ui.bucket_slug] or {}
    local n = #gs
    if n == 0 then return end
    if dir == "up" then
      ui.bucket_focus = (ui.bucket_focus <= 1) and n or (ui.bucket_focus - 1)
    elseif dir == "down" then
      ui.bucket_focus = (ui.bucket_focus >= n) and 1 or (ui.bucket_focus + 1)
    elseif dir == "left" then ui.bucket_focus = math.max(1, ui.bucket_focus - 5)
    elseif dir == "right" then ui.bucket_focus = math.min(n, ui.bucket_focus + 5) end
    if ui.bucket_focus < ui.bucket_scroll then ui.bucket_scroll = ui.bucket_focus end
    if ui.bucket_focus >= ui.bucket_scroll + 10 then ui.bucket_scroll = ui.bucket_focus - 9 end
    if ui.bucket_scroll < 1 then ui.bucket_scroll = 1 end
  elseif v == "list" or v == "search" then
    local items = current_list()
    local n = #items
    if v == "list" and (dir == "left" or dir == "right") then
      -- 顶部芯片行只归左右键管：在列表行上按左右 → 光标进芯片行（落在当前选中的芯片旁）；已在芯片行 → 移动光标
      -- 四个芯片同级单选，光标落到哪个就立即生效；到头停住不循环
      local step = (dir == "right") and 1 or -1
      local base = ((ui.chip_focus or 0) > 0) and ui.chip_focus or ((ui.list_sort == "dist") and 1 or (ui.list_filter + 1))
      local ni = base + step
      if ni >= 1 and ni <= 4 then
        ui.chip_focus = ni
        NEAR.chip_apply(ni)
      end
      return
    end
    if v == "list" and (ui.chip_focus or 0) > 0 then
      -- 焦点在芯片行时上下键：一次就回到列表条目（未选中时 ↓ 选第一条、↑ 选最后一条，不用按两次）
      ui.chip_focus = 0
      if (ui.list_focus or 0) < 1 then
        if dir == "up" then
          ui.list_focus = n
        else
          ui.list_focus = 1
          ui.list_scroll = 1
        end
      end
      return
    end
    if n == 0 then
      -- 搜索页空输入：上下在「最近搜索」之间移动，左右取消选中
      if RECENT.visible() then RECENT.move(dir) end
      return
    end
    if dir == "up" then
      if (ui.list_focus or 0) <= 0 then
        ui.list_focus = n
      else
        ui.list_focus = (ui.list_focus <= 1) and n or (ui.list_focus - 1)
      end
    elseif dir == "down" then
      if (ui.list_focus or 0) <= 0 then
        ui.list_focus = 1
      else
        ui.list_focus = (ui.list_focus >= n) and 1 or (ui.list_focus + 1)
      end
    end
  elseif v == "settings" then
    local rows = settings_rows()
    local rn = #rows
    if ui.settings_focus > rn then ui.settings_focus = rn end
    if dir == "up" then ui.settings_focus = math.max(1, ui.settings_focus - 1)
    elseif dir == "down" then ui.settings_focus = math.min(rn, ui.settings_focus + 1)
    elseif dir == "left" or dir == "right" then
      local row = rows[ui.settings_focus]
      local id = row and row.id
      if id == "lang" then LOC.cycle_lang(dir == "right" and 1 or -1)
      elseif id == "auto_done_s" then settings_adjust_done_s((dir == "right") and 5 or -5)
      elseif id == "scale" then notice(TF("界面缩放：%d%%", V.scale_step(dir == "left" and 1 or -1)))
      elseif id == "host" then notice(TF("宿主缩放系数：%d%%", V.host_step(dir == "left" and -1 or 1)))
      end
    end
  end
end

-- ================= 鼠标支持（点击 / 悬停 / 滚轮 / 自绘指针） =================
-- 面板打开时宿主插件拦截鼠标点击/滚轮/视角移动（VH_BLOCK_MOUSE_POINTER），并每帧发
-- "gta6map:mouse" 事件（x、y、滚轮增量 d、左右键 l/r）。插件事件过期时回退 vh.mouse()。
local MOUSE = {
  px = 590, py = 368, left = false, right = false, pl = true, pr = true,
  wheel = 0, ext_x = 0, ext_y = 0, ext_t = 0, ext_l = false, ext_r = false, ext_ok = false,
  hover = 0, last_move_t = 0, active = false, pending = {}, seen_lc = nil, seen_rc = nil,
}
local HITS = {}

-- 注册一个可点击区域（返回是否悬停），绘制方据此画悬停高亮；modal=true 只给弹窗按钮用
local function hot(x, y, w, h, fn, modal)
  if ui.confirm and not modal then return false end
  HITS[#HITS + 1] = { x = x, y = y, w = w, h = h, fn = fn }
  return MOUSE.active and MOUSE.hover == #HITS
end

local function find_hit(px, py)
  for i = #HITS, 1, -1 do
    local r = HITS[i]
    if px >= r.x and px <= r.x + r.w and py >= r.y and py <= r.y + r.h then return i end
  end
  return 0
end

local function draw_mouse_cursor()
  local cx, cy = MOUSE.px, MOUSE.py
  -- 面板外到屏幕边缘的遮罩区域也允许显示指针（位置超出屏幕一点才不画）
  local sx = (V.ox + cx * V.k) / V.sw
  local sy = (V.oy + cy * V.k) / V.sh
  if sx < -0.02 or sy < -0.02 or sx > 1.02 or sy > 1.02 then return end
  local segs = {
    {0, 0, 0, 20}, {0, 20, 5, 15.2}, {5, 15.2, 8.4, 22}, {8.4, 22, 11.2, 20.4},
    {11.2, 20.4, 7.8, 13.8}, {7.8, 13.8, 13.8, 13.8}, {13.8, 13.8, 0, 0},
  }
  local function pass(w, c)
    for _, sg in ipairs(segs) do
      vh.draw.line(P(cx + sg[1]), Q(cy + sg[2]), P(cx + sg[3]), Q(cy + sg[4]), FS(w), c)
    end
  end
  pass(4.6, 0x0B0718F2)
  pass(2.4, 0xFFFFFFFF)
end

-- ================= 绘制 =================
local X0, X1 = 28, 1152
local CW = X1 - X0

local function truncate(s, max_units)
  if not s then return "" end
  if units(s) <= max_units then return s end
  local out, w = {}, 0
  for _, cp in utf8.codes(s) do
    local c = cw(cp)
    if w + c > max_units - 1 then break end
    out[#out + 1] = utf8.char(cp)
    w = w + c
  end
  return table.concat(out) .. "…"
end

local function draw_backdrop()
  vh.draw.rect(0, 0, 1, 1, 0x05030966)
  pcall(vh.draw.blur, P(0), Q(0), DX(DW), DY(DH), 0.010, 0x160B2AD8)
  grad(0, 0, DW, DH, C.BG1, C.BG2, false, 26, 0)
  -- 地图纹理：淡网格 + 等高环
  for gx = 96, 1100, 76 do solid(gx, 0, 1, DH, 0xFFFFFF08) end
  for gy = 70, 700, 70 do solid(0, gy, DW, 1, 0xFFFFFF07) end
  outline(760, -120, 360, 360, 0xFFFFFF10, 180, 1.2)
  outline(820, -60, 240, 240, 0xFFFFFF0C, 120, 1.2)
  outline(60, 500, 200, 200, 0xFFFFFF0C, 40, 1.2)
  outline(-40, 420, 260, 260, 0xFFFFFF09, 48, 1.2)
  txt("VI", 946, 520, 210, 0xFFFFFF12, 0, FT.num)
  outline(0.6, 0.6, DW - 1.2, DH - 1.2, 0xFFFFFF3D, 26, 1.2)
  grad(30, 10, DW - 60, 2.4, C.OCEAN, C.ORANGE, true, 1.2, 0)
end

local function draw_header()
  grad(28, 12, 40, 40, C.OCEAN, C.MAGENTA, true, 12, 0)
  txt("JM", 48, 21, 18, C.WHITE, 1, FT.num)
  txt(is_en() and "JaviMap · GTA6 Map" or "GTA6 内置地图", 78, 13, 19, C.CHAMP, 0, FT.bold)
  txt(is_en() and "by jav · JaviMap" or "加威出品 · JaviMap", 78, 39, 11.5, C.TEXT2, 0, FT.reg)

  local cur = current_task()
  if cur then
    txt(TF("当前目的地：%s", truncate(LOC.L_tname(cur), is_en() and 34 or 18)), X1, 13, 12.5, C.CHAMP, 2, FT.bold)
  else
    txt(T("尚未设置目的地"), X1, 13, 12, C.TEXT3, 2, FT.reg)
  end
  local pct = D.total > 0 and math.floor(D.total_done / D.total * 100 + 0.5) or 0
  txt(TF("已完成 %s / %s · %d%%", fmtnum(D.total_done), fmtnum(D.total), pct), X1, 38, 11, C.TEXT2, 2, FT.reg)
end

local function draw_tabs()
  solid(X0, 62, CW, 46, 0xFFFFFF0D, 15)
  outline(X0, 62, CW, 46, 0xFFFFFF16, 15, 1.0)
  local n = #TABS
  local pad = 6
  local w = (CW - pad * 2) / n
  local y, h = 67, 36
  local active_key = ui.tab
  if active_key == "search" then active_key = ui.search_back_tab or "home" end
  for i, tb in ipairs(TABS) do
    local x = X0 + pad + (i - 1) * w
    local active = (active_key == tb.key)
    local tb_key = tb.key
    local hov = hot(x + 1, y, w - 2, h, function() open_tab(tb_key) end)
    local c1, c2 = C.OCEAN, C.TEAL
    if tb.key == "random" then c1, c2 = BCOL.random.c1, BCOL.random.c2
    elseif tb.key == "egg" then c1, c2 = BCOL.egg.c1, BCOL.egg.c2
    elseif tb.key == "collectible" then c1, c2 = BCOL.collectible.c1, BCOL.collectible.c2
    elseif tb.key == "activity" then c1, c2 = BCOL.activity.c1, BCOL.activity.c2
    elseif tb.key == "pick" then c1, c2 = C.PINK, C.ORANGE
    elseif tb.key == "settings" then c1, c2 = C.VIOLET, C.MAGENTA
    end
    if active then
      grad(x + 1, y, w - 2, h, al(c1, 0x55), al(c2, 0x1E), true, 11, 0)
      outline(x + 1, y, w - 2, h, al(c1, 0xE0), 11, 1.4)
      grad(x + 22, y + h - 4, w - 44, 2.6, c1, c2, true, 1.3, 0)
    elseif hov then
      solid(x + 1, y, w - 2, h, 0xFFFFFF1A, 11)
    end
    local gx = x + 13
    grad(gx, y + 7, 22, 22, active and c1 or al(c1, 0x99), active and c2 or al(c2, 0x66), true, 7, 0)
    txt(is_en() and (LOC.TAB_GLYPH_EN[tb.key] or "·") or tb.glyph, gx + 11, y + 11, 11.5, C.WHITE, 1, FT.bold)
    txt(truncate(T(tb.label), 18), gx + 30, y + 10, is_en() and 12 or 13.5, active and C.CHAMP or C.TEXT2, 0, FT.bold)
  end
end

local function hint_chip_w(str)
  return math.max(18, units(str) * 10.2 + 10)
end

local function hint_width(h)
  local w = 0
  if h.p then w = w + hint_chip_w(h.p) + 4 end
  if h.k then w = w + hint_chip_w(h.k) + 4 end
  w = w + units(h.l) * 10.8
  return w
end

local function draw_chip(x, str, is_pad, y)
  local w = hint_chip_w(str)
  if is_pad then
    grad(x, y, w, 20, al(C.PINK, 0x3C), al(C.ORANGE, 0x22), true, 6, 0)
    outline(x, y, w, 20, al(C.PINK, 0x78), 6, 1.0)
  else
    solid(x, y, w, 20, 0xFFFFFF1C, 6)
    outline(x, y, w, 20, 0xFFFFFF30, 6, 1.0)
  end
  txt(str, x + w / 2, y + 4, 10.2, is_pad and C.WHITE or C.TEXT, 1, FT.bold)
  return x + w
end

local function chord_text()
  local out = {}
  for i, k in ipairs(chord_keys) do out[i] = pl(k) end
  return table.concat(out, "+")
end

local function footer_hints()
  local v = ui.view
  local A, B, X, Y = pl("a"), pl("b"), pl("x"), pl("y")
  local LB_RB = pl("lb") .. "/" .. pl("rb")
  local LT_RT = pl("lt") .. "/" .. pl("rt")
  local DP, RSTICK = pl("dpad"), pl("rstick")
  local LR = pl("left") .. pl("right")
  if v == "home" then
    return {
      { p = DP, k = "WASD/方向键", l = "选择" },
      { p = A, k = "回车", l = "进入" },
      { p = LB_RB, k = "Q/E", l = "切换标签", opt = true },
      { p = X, k = "F", l = "搜索" },
      { k = "R", l = "随机", opt = true },
      { p = B, k = "Esc", l = "收起" },
    }
  elseif v == "bucket" then
    return {
      { p = DP, k = "WASD/方向键", l = "选择" },
      { p = LT_RT, k = "T/B", l = "跳头尾", opt = true },
      { p = A, k = "回车", l = "进入" },
      { p = LB_RB, k = "Q/E", l = "切换标签", opt = true },
      { p = X, k = "F", l = "搜索", opt = true },
      { p = B, k = "Esc", l = "返回" },
    }
  elseif v == "search" then
    if ui.search_active then
      if ui.kb then
        return {
          { p = DP .. "/" .. RSTICK, k = "WASD/方向键", l = "选择" },
          { p = A, l = "输入" },
          { p = X, l = "退格" },
          { p = Y, l = "清空", opt = true },
          { p = LB_RB, l = "换候选", opt = true },
          { p = B, k = "Esc", l = "完成" },
        }
      end
      if is_en() then
        return {
          { k = "A-Z/0-9", l = "输入" },
          { p = A, k = "Enter", l = "完成输入" },
          { p = B, k = "Esc", l = "取消" },
          { k = "Ctrl+V", l = "粘贴中文", opt = true },
        }
      end
      return {
        { k = "字母/数字", l = "输入" },
        { k = "1-5/空格", l = "选字上屏" },
        { k = "←→/Tab", l = "换候选", opt = true },
        { p = A, k = "回车", l = "完成输入" },
        { p = B, k = "Esc", l = "取消" },
        { k = "Ctrl+V", l = "粘贴中文", opt = true },
      }
    end
    local hints = {
      { p = DP .. "/" .. RSTICK, k = "WASD/方向键", l = "选择" },
      { p = LT_RT, k = "T/B", l = "跳头尾", opt = true },
      { p = A, k = "回车", l = "设为目的地" },
      { p = "长按" .. A, k = "空格", l = "标记完成" },
      { p = LR, k = "←→", l = "筛选", opt = true },
      { p = LB_RB, k = "Q/E", l = "切换标签" },
      { p = X, k = "F", l = "改关键词", opt = true },
      { p = B, k = "Esc", l = "返回" },
    }
    -- 空输入时列表里是「最近搜索」：手柄上下选中、A 重搜，数字键直接重搜
    if RECENT.visible() then
      table.insert(hints, 2, { p = A, k = "1-6", l = "最近搜索" })
    end
    if DETAIL.scrollable() then table.insert(hints, 2, { p = RSTICK, k = "滚轮/PgDn", l = "滚动说明" }) end
    return hints
  elseif v == "list" then
    if ui.group_slug == "base-weapons" then
      return {
        { p = DP .. "/" .. RSTICK, k = "方向键", l = "选择" },
        { p = LR, k = "←→", l = "筛选" },
        { p = B, k = "Esc", l = "返回" },
      }
    end
    local cur = focused_task()
    local active = cur and S.active == cur.id
    local chips = (ui.chip_focus or 0) > 0
    local hints
    if chips then
      -- 焦点在顶部芯片行：←→ 换芯片，A 确认（按距离芯片上是开关排序），↑↓ 回列表
      hints = {
        { p = LR, k = "←→", l = "选择" },
        { p = A, k = "回车", l = "确认" },
        { p = DP, k = "↑↓", l = "回列表" },
        { p = LB_RB, k = "Q/E", l = "切换标签" },
        { p = B, k = "Esc", l = "返回" },
      }
    else
      hints = {
        { p = DP .. "/" .. RSTICK, k = "WASD/方向键", l = "选择" },
        { p = A, k = "回车", l = cur and ui.group_slug == "underwater-discovery" and not ui.wreck_site and
          D.wreck_children[cur.id] and "确认" or cur and (active and "取消目的地" or "设为目的地") or "确认" },
        { p = "长按" .. A, k = "空格", l = "标记完成" },
        { p = LB_RB, k = "Q/E", l = "切换标签" },
        { p = B, k = "Esc", l = "返回" },
        { p = LT_RT, k = "T/B", l = "跳头尾", opt = true },
        { p = LR, k = "←→", l = "排序/筛选", opt = true },
        { p = pl("back"), k = "G", l = "按距离排序", opt = true },
        { p = X, k = "F", l = "搜索", opt = true },
        { k = "R", l = "随机", opt = true },
      }
    end
    -- 详情正文比卡片高：提示怎么滚（右摇杆 / 滚轮停在卡片上 / PgDn）
    if DETAIL.scrollable() and not chips then table.insert(hints, 2, { p = RSTICK, k = "滚轮/PgDn", l = "滚动说明" }) end
    return hints
  elseif v == "pick" then
    local cur = NEAR.focused() and NEAR.focus_item() or nil
    local active = cur and S.active == cur.id
    local main_hint
    if ui.pick_focus == 0 then
      main_hint = { p = A, k = "回车", l = (ui.pick_head == 2) and "抽一个" or "确认" }
    elseif cur then
      main_hint = { p = A, k = "回车", l = active and "取消目的地" or "设为目的地" }
    else
      main_hint = { p = A, k = "回车", l = "确认" }
    end
    return {
      { p = DP, k = "WASD/方向键", l = "选择" },
      main_hint,
      { p = "长按" .. A, k = "空格", l = "标记完成" },
      { p = Y, l = "跳转详情页" },
      { k = "R", l = "再抽一个", opt = true },
      { p = LB_RB, k = "Q/E", l = "切换标签" },
      { p = B, k = "Esc", l = "返回" },
    }
  elseif v == "settings" then
    return {
      { p = DP, k = "WASD/方向键", l = "选择" },
      { p = A, k = "回车", l = "切换/确认" },
      { p = LR, k = "←→", l = "微调", opt = true },
      { k = "-/=", l = "缩放", opt = true },
      { p = LB_RB, k = "Q/E", l = "切换标签", opt = true },
      { p = B, k = "Esc", l = "返回" },
    }
  end
  return {}
end

local function draw_footer()
  solid(X0, 686, CW, 1, 0xFFFFFF1A)
  local hints = footer_hints()
  for _, h in ipairs(hints) do
    if h.p then h.p = T(h.p) end
    if h.k then h.k = T(h.k) end
    if h.l then h.l = T(h.l) end
  end
  local right = TF("左键 点选 · 右键 返回 · PgUp / %s 开关", chord_text())
  local reserve = units(right) * 10.5 + 18
  local function total(list)
    local w = 0
    for i, h in ipairs(list) do w = w + hint_width(h) + (i > 1 and 13 or 0) end
    return w
  end
  local avail = (X1 - X0) - reserve
  while #hints > 0 and total(hints) > avail do
    local dropped = false
    for i = #hints, 1, -1 do
      if hints[i].opt then table.remove(hints, i); dropped = true; break end
    end
    if not dropped then break end
  end
  local x, y = X0, 696
  for i, h in ipairs(hints) do
    if i > 1 then x = x + 13 end
    if h.p then x = draw_chip(x, h.p, true, y) + 4 end
    if h.k then x = draw_chip(x, h.k, false, y) + 4 end
    txt(h.l, x, y + 4, 10.8, C.TEXT2, 0, FT.reg)
    x = x + units(h.l) * 10.8
  end
  txt(right, X1, y + 4, 10.5, C.TEXT3, 2, FT.reg)
end

local function draw_home()
  txt(T("探索莱昂尼达"), X0, 116, 20, C.CHAMP, 0, FT.bold)
  txt(TF("共 %s 个点位的内容索引：查位置、看说明、一键设为游戏目的地。", fmtnum(#D.tasks)), X0, 148, 12, C.TEXT2, 0, FT.reg)
  local cw2, ch, gx, gy = 553, 172, 18, 16
  local x0, y0 = X0, 174
  for i, b in ipairs(D.buckets) do
    local ri = math.floor((i - 1) / 2)
    local ci = (i - 1) % 2
    local x, y = x0 + ci * (cw2 + gx), y0 + ri * (ch + gy)
    local bc = BCOL[b.slug] or {}
    local c1, c2 = bc.c1 or C.PINK, bc.c2 or C.ORANGE
    local focused = (ui.card == i)
    local hov = hot(x, y, cw2, ch, function() ui.card = i; confirm_action() end)
    if hov and not focused then solid(x, y, cw2, ch, 0xFFFFFF12, 18) end
    if focused then
      grad(x, y, cw2, ch, al(c1, 0x5E), al(c2, 0x18), true, 18, 0)
      outline(x, y, cw2, ch, al(C.PINK, 0xF0), 18, 2.2)
      solid(x + 1, y + 18, 4, ch - 36, C.PINK, 2)
    else
      grad(x, y, cw2, ch, al(c1, 0x2A), al(c2, 0x0E), true, 18, 0)
      outline(x, y, cw2, ch, 0xFFFFFF20, 18, 1.2)
    end
    grad(x + 24, y + 22, 48, 48, c1, c2, true, 13, 0)
    txt(is_en() and ({ "R", "E", "C", "A" })[i] or (bc.glyph or "·"), x + 48, y + 32, 20, C.WHITE, 1, FT.bold)
    txt(LOC.L_bname(b), x + 86, y + 20, 20, C.CHAMP, 0, FT.bold)
    txt(truncate(T(bc.sub or ""), 44), x + 86, y + 50, 11.5, C.TEXT2, 0, FT.reg)
    local total = D.btotal[b.slug] or 0
    local done = D.bdone[b.slug] or 0
    local cnt = fmtnum(total)
    txt(cnt, x + 24, y + 86, 36, C.WHITE, 0, FT.num)
    txt(D.model_reader and b.slug == "collectible" and (is_en() and "items" or "项") or T("个点位"), x + 30 + #cnt * 20, y + 102, 12, C.TEXT2, 0, FT.reg)
    txt(TF("已完成 %s / %s", fmtnum(done), fmtnum(total)), x + cw2 - 26, y + 26, 12, C.GREEN, 2, FT.reg)
    txt("›", x + cw2 - 30, y + 92, 24, al(C.CHAMP, 0xCC), 2, FT.bold)
    local ratio = total > 0 and done / total or 0
    solid(x + 24, y + ch - 22, cw2 - 48, 5, 0xFFFFFF26, 2.5)
    if ratio > 0 then grad(x + 24, y + ch - 22, math.max(3, (cw2 - 48) * ratio), 5, c1, c2, true, 2.5, 0) end
  end

  local dy, dx, dw, dh = 552, X0, CW, 120
  grad(dx, dy, dw, dh, 0x201342E6, 0x140F26E6, true, 18, 0)
  outline(dx, dy, dw, dh, 0xFFFFFF1F, 18, 1.2)
  grad(dx + 1, dy + 16, 4, dh - 32, C.PINK, C.ORANGE, true, 2, 0)
  local t = current_task()
  if t then
    local hov_d = hot(dx, dy, dw, dh, function()
      local gg = D.groups[t.gi]
      if gg then open_group(gg.slug, "home", t.id) end
    end)
    if hov_d then outline(dx, dy, dw, dh, al(C.PINK, 0xAA), 18, 1.6) end
    local g = D.groups[t.gi]
    local b = D.buckets[D.bindex[g.bucket] or 0] or {}
    txt(T("当前目的地"), dx + 28, dy + 16, 11.5, C.PINKS, 0, FT.bold)
    txt(LOC.L_tname(t), dx + 28, dy + 38, 17, C.CHAMP, 0, FT.bold)
    local subline = LOC.L_bname(b)
    if LOC.L_gname(g) ~= "" and LOC.L_gname(g) ~= LOC.L_bname(b) then subline = subline .. " · " .. LOC.L_gname(g) end
    if LOC.L_area(t) ~= "" then subline = subline .. " · " .. LOC.L_area(t) end
    txt(truncate(subline, 72), dx + 28, dy + 68, 11.5, C.TEXT2, 0, FT.reg)
    txt(T("附近：") .. nearest_str(t), dx + 28, dy + 90, 11.5, C.TEAL, 0, FT.reg)
    txt(T("已同步到地图"), dx + dw - 26, dy + 18, 11.5, C.GREEN, 2, FT.reg)
    txt(TF("在列表中对该条目再按一次 %s 可取消", pl("a")), dx + dw - 26, dy + 90, 11, C.TEXT3, 2, FT.reg)
  else
    txt(T("尚未设置目的地"), dx + 28, dy + 28, 14, C.TEXT2, 0, FT.bold)
    txt(TF("从顶部标签进入大类，选中条目后短按 %s 即可在游戏地图上设置导航点。", pl("a")), dx + 28, dy + 64, 12, C.TEXT3, 0, FT.reg)
  end
end

local function draw_bucket()
  local slug = ui.bucket_slug
  local b = D.buckets[D.bindex[slug] or 0] or { name = slug or "" }
  local gs = D.bucket_groups[slug] or {}
  local n = #gs
  if n == 0 then return end
  local ROWS = 10
  if ui.bucket_focus < 1 then ui.bucket_focus = 1 end
  if ui.bucket_focus > n then ui.bucket_focus = n end
  if ui.bucket_focus < ui.bucket_scroll then ui.bucket_scroll = ui.bucket_focus end
  if ui.bucket_focus >= ui.bucket_scroll + ROWS then ui.bucket_scroll = ui.bucket_focus - ROWS + 1 end
  if ui.bucket_scroll < 1 then ui.bucket_scroll = 1 end
  local maxs = math.max(1, n - ROWS + 1)
  if ui.bucket_scroll > maxs then ui.bucket_scroll = maxs end

  local bc = BCOL[slug] or {}
  local c1, c2 = bc.c1 or C.PINK, bc.c2 or C.ORANGE
  txt(LOC.L_bname(b), X0, 116, 20, C.CHAMP, 0, FT.bold)
  local summary = TF("共 %s 个点位 · %d 类 · 已完成 %s", fmtnum(D.btotal[slug]), n, fmtnum(D.bdone[slug]))
  if D.model_reader and slug == "collectible" then
    summary = (is_en() and "%s items · %d groups · %s done" or "%s 项 · %d 类 · 已完成 %s"):format(
      fmtnum(D.btotal[slug]), n, fmtnum(D.bdone[slug]))
  end
  txt(summary, X0, 148, 11.5, C.TEXT2, 0, FT.reg)
  txt(TF("上下选择分类 · %s 进入列表 · %s 返回", pl("a"), pl("b")), X1, 122, 11, C.TEXT3, 2, FT.reg)

  local x, y0, w, h, step = X0, 174, 470, 45, 49
  vh.draw.clip(P(x), Q(y0), DX(w), DY(ROWS * step))
  for r = 1, ROWS do
    local idx = ui.bucket_scroll + r - 1
    local gslug = gs[idx]
    if not gslug then break end
    local gi = D.gindex[gslug]
    local g = D.groups[gi]
    local yy = y0 + (r - 1) * step
    local focused = (idx == ui.bucket_focus)
    local hov = hot(x, yy, w, h, function() ui.bucket_focus = idx; confirm_action() end)
    if focused then
      grad(x, yy, w, h, al(C.PINK, 0x4C), 0x8A3DC116, true, 11, 0)
      outline(x, yy, w, h, al(C.PINK, 0xD8), 11, 1.6)
      solid(x + 1, yy + 10, 3.5, h - 20, C.PINK, 2)
    else
      if hov then solid(x, yy, w, h, 0xFFFFFF1C, 11) else solid(x, yy, w, h, 0xFFFFFF10, 11) end
    end
    txt(truncate(LOC.L_gname(g), 30), x + 18, yy + 6, 13.5, focused and C.CHAMP or C.TEXT, 0, FT.bold)
    local total, done = D.display_group_stats(gi)
    if D.category_totals and D.count_mismatch and gslug == "gold-doubloon" and
        D.count_mismatch(D.category_totals:get(gslug), done) then
      txt("!", x + w - (D.group_complete(gi) and 165 or 145), yy + 8, 15, C.ORANGE, 0, FT.bold)
    end
    local caption = TF("共 %s 个点位", fmtnum(total))
    if g.models then
      caption = tostring(total) .. (is_en() and " models" or " 种型号")
    end
    txt(caption, x + 18, yy + 25, 10.5, C.TEXT2, 0, FT.reg)
    local ratio = total > 0 and done / total or 0
    local complete = D.group_complete(gi)
    local bar_x = x + w - (complete and 154 or 134)
    solid(bar_x, yy + 13, 116, 5, 0xFFFFFF26, 2.5)
    if ratio > 0 then grad(bar_x, yy + 13, math.max(3, 116 * ratio), 5, C.PINK, C.ORANGE, true, 2.5, 0) end
    if complete then txt("✓", x + w - 18, yy + 7, 15, C.GREEN, 2, FT.bold) end
    txt(TF("已完成 %s", fmtnum(done)), x + w - 18, yy + 25, 10.5, C.GREEN, 2, FT.reg)
  end
  vh.draw.clip()
  txt(TF("第 %d / %d 类", ui.bucket_focus, n), x, 670, 11, C.TEXT3, 0, FT.reg)

  local dx, dy, dw, dh = 514, 174, 638, 498
  solid(dx, dy, dw, dh, C.CARD_DARK, 18)
  outline(dx, dy, dw, dh, 0xFFFFFF1F, 18, 1.2)
  grad(dx + 26, dy + 18, 36, 4, c1, c2, true, 2, 0)
  local gslug = gs[ui.bucket_focus]
  if gslug then
    local gi = D.gindex[gslug]
    local g = D.groups[gi]
    txt(LOC.L_gname(g), dx + 26, dy + 32, 18, C.CHAMP, 0, FT.bold)
    local total, done = D.display_group_stats(gi)
    if g.models then
      local summary = D.weapon_summary or {found=0,known=0}
      local fmt = is_en() and "%d/%d discovered   ·   %d checked by game" or "已发现 %d/%d   ·   已读取 %d"
      txt(fmt:format(summary.found,g.total,summary.known), dx+26,dy+66,14,C.GREEN,0,FT.bold)
      draw_para(is_en() and "Choose Done to see the weapons discovered in this save. See Weapon Variants for special editions." or
        "选择已完成查看当前存档已发现的武器。独特武器单独统计。", dx+26,dy+108,dw-52,nil,13,C.TEXT2,FT.reg,20)
      return
    end
    local pct = total > 0 and math.floor(done / total * 100 + 0.5) or 0
    txt(TF("共 %s 个点位 · 已完成 %s（%d%%）", fmtnum(total), fmtnum(done), pct), dx + 26, dy + 62, 11.5, C.TEXT2, 0, FT.reg)
    local game_total = D.category_totals and D.category_totals:get(gslug)
    if game_total then
      local label = is_en() and "Game category" or "游戏分类"
      txt(string.format("%s  %d/%d", label, game_total.found, game_total.total),
        dx + 26, dy + 80, 11.5, C.GREEN, 0, FT.reg)
    end
    local areas = D.top_areas[gi] or {}
    local disp_areas = areas
    if is_en() and D.area_en_of then
      disp_areas = {}
      local n = 0
      for _, a in ipairs(areas) do local ea = D.area_en_of[a] or (not LOC.has_cjk(a) and a or ""); if ea ~= "" then n = n + 1; disp_areas[n] = ea end end
    end
    local area_txt = #disp_areas > 0 and (T("主要分布：") .. table.concat(disp_areas, is_en() and ", " or "、")) or T("分布：全图各地")
    local y = dy + (game_total and 102 or 86)
    y = draw_para(area_txt, dx + 26, y, dw - 52, nil, 11.5, C.TEAL, FT.reg, 17) + 8
    solid(dx + 26, y, dw - 52, 1, 0xFFFFFF22)
    y = y + 14
    local guide = D.guides[gslug] or {}
    local max_y = dy + dh - 44
    y = draw_section(T("类说明"), (LOC.gfield(guide, "intro") ~= "") and LOC.gfield(guide, "intro") or generic_group_intro(gi), dx + 26, y, dw - 52, max_y, C.PINK)
    y = draw_section(T("触发方式"), (LOC.gfield(guide, "how") ~= "") and LOC.gfield(guide, "how") or T("到达图中标记的位置即可触发或拾取；具体条件以游戏内提示为准。"), dx + 26, y, dw - 52, max_y, C.ORANGE)
    local gtip = LOC.gfield(guide, "tip")
    if gtip ~= "" then
      y = draw_section(T("提示"), gtip, dx + 26, y, dw - 52, max_y, C.TEAL)
    end
    if y + 18 < max_y then
      txt(TF("按 %s 或回车进入本类列表，逐条查看并设为目的地。", pl("a")), dx + 26, max_y + 12, 11, C.TEXT3, 0, FT.reg)
    end
  end
end

local function draw_search_bar()
  local bx, by, bw, bh = X0, 110, 560, 40
  local active = ui.search_active
  local hov_box = hot(bx, by, bw, bh, function()
    ui.search_active = true
    ui.search_sel = ui.search_sel or 1
  end)
  if hov_box and not active then outline(bx, by, bw, bh, al(C.PINK, 0x88), 13, 1.4) end
  local q = search_text()
  local comp = ui.search_comp or ""
  local cands = ui.search_cands or {}
  if active then
    grad(bx, by, bw, bh, al(C.PINK, 0x42), 0x8A3DC118, true, 13, 0)
    outline(bx, by, bw, bh, al(C.PINK, 0xE8), 13, 1.8)
  else
    solid(bx, by, bw, bh, 0xFFFFFF10, 13)
    outline(bx, by, bw, bh, 0xFFFFFF26, 13, 1.2)
  end
  grad(bx + 8, by + 7, 26, 26, al(C.PINK, 0xCC), al(C.ORANGE, 0xCC), true, 8, 0)
  txt(T("搜"), bx + 21, by + 12, 11.5, C.WHITE, 1, FT.bold)
  local qx = bx + 44
  local shown = truncate(q, 29)
  if q == "" then
    local placeholder
    if ui.kb then
      placeholder = T("用手柄键盘打拼音选字，或直接输入英文 / 数字")
    else
      placeholder = is_en() and (active and "Type English name or keywords" or "Press F or / to search · English / Ctrl+V") or (active and T("打拼音选字，或首字母 / 英文 / Ctrl+V 粘贴") or T("按 F 或 / 搜索 · 支持拼音选字与粘贴中文"))
    end
    txt(placeholder, qx, by + 11, 13, C.TEXT3, 0, FT.reg)
  else
    txt(shown, qx, by + 8, 15, C.CHAMP, 0, FT.bold)
  end
  if active then
    local ok, now = pcall(vh.ticks)
    if not ok or type(now) ~= "number" then now = 0 end
    if math.floor(now / 450) % 2 == 0 then
      local cx = qx + units(shown) * 15 + 2
      if cx > bx + bw - 12 then cx = bx + bw - 12 end
      solid(cx, by + 9, 2, 22, C.CHAMP, 1)
    end
  end
  local rx = bx + bw + 18
  local has_cands = active and comp ~= "" and #cands > 0
  if active then
    txt(is_en() and "Typing · live results" or T("正在输入 · 实时筛选"), rx, 111, 12, C.PINKS, 0, FT.bold)
    if ui.kb then
      txt(T("A 输入 · X 退格 · Y 清空 · B 完成"), rx, 130, 10.5, C.TEXT3, 0, FT.reg)
    elseif has_cands then
      txt(is_en() and "Enter finish · Esc cancel · Ctrl+V paste" or T("←→ 换候选 · 1-5 / 空格上屏 · 回车完成输入 · Esc 取消"), rx, 130, 10.5, C.TEXT3, 0, FT.reg)
    else
      txt(is_en() and "Ctrl+V paste · Enter done · Esc cancel" or T("Ctrl+V 粘贴中文 · 回车完成输入 · Esc 取消"), rx, 130, 10.5, C.TEXT3, 0, FT.reg)
    end
  else
    txt(is_en() and ("Press F / " .. pl("x") .. " to edit query") or ("按 F 或手柄 " .. pl("x") .. " 修改关键词"), rx, 111, 12, C.PINKS, 0, FT.bold)
    txt(is_en() and "English name / keyword / Ctrl+V paste" or T("支持拼音选字 / Ctrl+V 粘贴中文 / 首字母 / 英文名"), rx, 130, 10.5, C.TEXT3, 0, FT.reg)
  end
  if q ~= "" then
    local n = #ui.search_items
    local status
    if n == 0 then status = T("没有匹配结果")
    else status = TF("找到 %d 条", n) .. (ui.search_trunc and T("（只显示前 200 条，继续输入可缩小范围）") or "") end
    txt(status, rx, 149, 10.5, C.TEXT3, 0, FT.reg)
  end
  -- 候选条：搜索框正下方，最多 5 个，数字序号对应数字键（虚拟键盘打开时候选画在键盘上方，这里不画）
  if active and comp ~= "" and not ui.kb then
    local cy = by + bh + 6
    if #cands > 0 then
      local cx = bx
      for i, c in ipairs(cands) do
        local label = ime_short(c.text, 5)
        local w = 30 + units(label) * 12.5
        local on = (i == (ui.search_sel or 1))
        local hov = hot(cx, cy, w, 30, function() ui.search_sel = i; ime_commit(i) end)
        if hov and not on then outline(cx, cy, w, 30, al(C.PINK, 0xAA), 9, 1.4) end
        if on then
          grad(cx, cy, w, 30, C.PINK, C.ORANGE, true, 9, 0)
        else
          solid(cx, cy, w, 30, 0xFFFFFF16, 9)
          outline(cx, cy, w, 30, 0xFFFFFF26, 9, 1.0)
        end
        txt(tostring(i), cx + 10, cy + 8, 11.5, on and C.WHITE or C.TEXT3, 0, FT.bold)
        txt(label, cx + 22, cy + 6, 12.5, on and C.WHITE or C.CHAMP, 0, FT.bold)
        cx = cx + w + 5
        if cx > bx + bw then break end
      end
    else
      txt(T("没有对应候选，回车按拼音/首字母搜索"), bx + 2, cy + 8, 11.5, C.TEXT3, 0, FT.reg)
    end
  end
end

-- ================= 条目配图（按需下载 + 本地缓存） =================
-- 配图文件名 i_<id>.jpg 放在模组目录根下（vh.texture 只认模组目录里的文件名，不接受子目录）。
-- 当前条目没有本地图时，写 img_req.txt 请宿主插件调 gta6-map-img.exe 下载并转码；
-- 这里每 0.3 秒试一次 vh.texture，文件出现就显示；等 25 秒还没有就标记失败，不再重试。
local IMG = { loaded = {}, order = {}, failed = {}, seq = 0, pending_id = nil, pending_at = 0, poll_at = 0, MAX = 64 }
local IMG_POLL_MS = 300
local IMG_WAIT_MS = 25000
local IMG_RETRY_MS = 15000   -- 失败后 15 秒允许再次聚焦时自动重试（不等同于整局卡死）
-- 纹理缓存按最近使用排序，只留最近 IMG.MAX 张（长时间逛不同条目不会无限攒 GPU 纹理）
function IMG.touch(id, tex)
  local order = IMG.order
  for i, v in ipairs(order) do
    if v == id then
      table.remove(order, i)
      break
    end
  end
  if tex then IMG.loaded[id] = tex end
  order[#order + 1] = id
  while #order > IMG.MAX do
    local old = table.remove(order, 1)
    IMG.loaded[old] = nil
  end
end

local function img_ticks()
  local ok, now = pcall(vh.ticks)
  if ok and type(now) == "number" then return now end
  return 0
end

local function img_info(t)
  if not t then return nil, false end
  if t.img and t.img ~= "" then return t.img, false end
  if t.thumb and t.thumb ~= "" then return t.thumb, true end
  return nil, false
end

-- 返回 texture, 状态(ok/wait/idle/failed/none), 是否位置示意图
local function img_texture(t)
  local url, is_thumb = img_info(t)
  if not url then return nil, "none", false end
  local tex = IMG.loaded[t.id]
  if tex then IMG.touch(t.id); return tex, "ok", is_thumb end
  local now = img_ticks()
  if IMG.failed[t.id] then
    if now - IMG.failed[t.id] < IMG_RETRY_MS then return nil, "failed", is_thumb end
    IMG.failed[t.id] = nil
  end
  if now < IMG.poll_at then
    return nil, (IMG.pending_id == t.id) and "wait" or "idle", is_thumb
  end
  IMG.poll_at = now + IMG_POLL_MS
  tex = vh.texture("i_" .. t.id .. ".jpg")
  if tex then
    IMG.touch(t.id, tex)
    if IMG.pending_id == t.id then IMG.pending_id = nil end
    return tex, "ok", is_thumb
  end
  if IMG.pending_id == t.id then
    if now - IMG.pending_at > IMG_WAIT_MS then
      IMG.failed[t.id] = now
      IMG.pending_id = nil
      pcall(vh.write_file, "img_req.txt", "")
      return nil, "failed", is_thumb
    end
    return nil, "wait", is_thumb
  end
  -- 第一次见到这个条目且本地没有图：发下载请求（带时间戳序号，保证宿主插件能识别出新请求）
  IMG.seq = IMG.seq + 1
  IMG.pending_id = t.id
  IMG.pending_at = now
  pcall(vh.write_file, "img_req.txt", string.format("%s %s #%d-%d", t.id, url, IMG.seq, now))
  return nil, "wait", is_thumb
end

-- 虚拟键盘本体：画在右侧详情卡的位置。上方候选区固定一行（中文模式打拼音时出候选），下面 5 行按键
function KB.draw(x, y, w, h)
  solid(x, y, w, h, C.CARD_DARK, 18)
  outline(x, y, w, h, al(C.PINK, 0xB0), 18, 1.4)
  grad(x + 26, y + 16, 36, 4, C.PINK, C.ORANGE, true, 2, 0)
  txt(T("手柄键盘"), x + 26, y + 28, 15, C.CHAMP, 0, FT.bold)

  local comp = ui.search_comp or ""
  local cands = ui.search_cands or {}
  local cy = y + 56
  if is_en() then
    txt(T("直接输入英文或数字，A 上屏"), x + 26, cy + 10, 11.5, C.TEXT3, 0, FT.reg)
  elseif comp == "" then
    txt(T("输入拼音，这里出候选字：上键进候选行，A 上屏"), x + 26, cy + 10, 11.5, C.TEXT3, 0, FT.reg)
  elseif #cands == 0 then
    txt(T("没有对应候选 · A 直接按拼音搜索"), x + 26, cy + 10, 11.5, C.ORANGE, 0, FT.reg)
  else
    local n = #cands
    local gap = 6
    local cwd = math.floor((w - 52 - (n - 1) * gap) / n)
    local cx = x + 26
    for i, c in ipairs(cands) do
      local on = KB.in_cand and (i == (ui.search_sel or 1))
      local idx = i
      local hov = hot(cx, cy, cwd, 36, function() ui.search_sel = idx; KB.commit() end)
      if on then
        grad(cx, cy, cwd, 36, C.PINK, C.ORANGE, true, 9, 0)
      else
        solid(cx, cy, cwd, 36, 0xFFFFFF16, 9)
        outline(cx, cy, cwd, 36, hov and al(C.PINK, 0xAA) or 0xFFFFFF26, 9, 1.0)
      end
      txt(ime_short(c.text, 5), cx + cwd / 2, cy + 8, 13, on and C.WHITE or C.CHAMP, 1, FT.bold)
      cx = cx + cwd + gap
    end
  end

  local kw = (w - 40 - 9 * 7) / 10
  local kh, gap = 50, 7
  local ky0 = cy + 50
  local focus_cell = KB.cell_at(KB.r, KB.c)
  for r, row in ipairs(KB.rows) do
    for i, cell in ipairs(row) do
      local k = cell.k
      local span = cell.span or 1
      local kx = x + 20 + cell.col * (kw + gap)
      local kyy = ky0 + (r - 1) * (kh + gap)
      local cwd = span * kw + (span - 1) * gap
      local on = (not KB.in_cand) and r == KB.r and i == focus_cell
      local key = k
      local hov = hot(kx, kyy, cwd, kh, function() KB.key(key) end)
      local label, fg, size = string.upper(k), C.TEXT, 17
      if k == "BACK" then label, fg, size = T("退格"), C.ORANGE, 12.5
      elseif k == "SPACE" then label, fg, size = T("空格"), C.TEAL, 12.5
      elseif k == "CLEAR" then label, fg, size = T("清空"), C.RED, 12.5
      elseif k == "DONE" then label, fg, size = T("完成"), C.WHITE, 13.5 end
      if on then
        if k == "DONE" then
          grad(kx, kyy, cwd, kh, C.GREEN, C.TEAL, true, 10, 0)
          fg = C.WHITE
        else
          grad(kx, kyy, cwd, kh, C.PINK, C.ORANGE, true, 10, 0)
          fg = C.WHITE
        end
        outline(kx, kyy, cwd, kh, 0xFFFFFFFF, 10, 2.0)
      elseif k == "DONE" then
        grad(kx, kyy, cwd, kh, al(C.GREEN, 0x8C), al(C.TEAL, 0x30), true, 10, 0)
        outline(kx, kyy, cwd, kh, hov and 0xFFFFFFFF or al(C.GREEN, 0x99), 10, hov and 2.0 or 1.2)
      else
        local bg = 0xFFFFFF16
        if k == "BACK" then bg = 0xFF954C30 elseif k == "SPACE" then bg = 0x3D5FCD30 elseif k == "CLEAR" then bg = 0xFF8A7A28 end
        solid(kx, kyy, cwd, kh, bg, 10)
        outline(kx, kyy, cwd, kh, hov and al(C.PINK, 0xCC) or 0xFFFFFF26, 10, hov and 1.6 or 1.0)
      end
      txt(label, kx + cwd / 2, kyy + (kh - size) / 2 - 1, size, fg, 1, FT.bold)
    end
  end

  txt(TF("按 %s 输入 · %s 退格 · %s 清空 · %s 完成", pl("a"), pl("x"), pl("y"), pl("b")), x + w / 2, ky0 + 5 * (kh + gap) + 14, 11.5, C.TEXT2, 1, FT.reg)
  if not is_en() then
    txt(TF("拼音候选：上键进候选行，左右选字，%s 上屏", pl("a")), x + w / 2, ky0 + 5 * (kh + gap) + 36, 11, C.TEXT3, 1, FT.reg)
  end
end

-- 最近搜索画在搜索页右侧卡片：2 列、最多 6 条，序号即数字键；没有记录时给一句提示
function RECENT.draw(dx, dy, dw, dh)
  txt(T("最近搜索"), dx + 26, dy + 18, 14, C.CHAMP, 0, FT.bold)
  local list = RECENT.list()
  local n = math.min(RECENT.SHOW, #list)
  if n == 0 then
    txt(T("搜过的关键词会留在这里，下次一键重搜"), dx + 26, dy + 56, 12, C.TEXT3, 0, FT.reg)
    return
  end
  local cols, cw, chh, gap = 2, (dw - 52 - 14) / 2, 36, 10
  for i = 1, n do
    local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
    local x, y = dx + 26 + col * (cw + gap), dy + 52 + row * (chh + gap)
    local focused = (ui.recent_focus == i)
    local hov = hot(x, y, cw, chh, function() RECENT.run(i) end)
    solid(x, y, cw, chh, focused and al(C.TEAL, 0x40) or (hov and 0xFFFFFF2A or 0xFFFFFF14), 11)
    outline(x, y, cw, chh, focused and al(C.TEAL, 0xE0) or (hov and al(C.PINK, 0xAA) or 0xFFFFFF26), 11, focused and 1.6 or 1.0)
    solid(x + 8, y + 8, 20, 20, al(C.PINK, 0x30), 6)
    txt(tostring(i), x + 18, y + 10, 11.5, C.PINKS, 1, FT.bold)
    txt(truncate(list[i], 17), x + 36, y + 9, 13, focused and C.WHITE or C.TEXT, 0, FT.reg)
  end
  txt(TF("点一下或按数字 %s 重搜 · 手柄上下选中按 %s", "1-" .. n, pl("a")), dx + 26, dy + 52 + math.ceil(n / cols) * (chh + gap) + 6, 11, C.TEXT3, 0, FT.reg)
end

-- 右侧详情卡（分类列表 / 搜索 / 附近雷达共用）：图片、标签、标题、坐标、距离、可滚动正文、底部两枚按钮
local function draw_detail_card(t, dx, dy, dw, dh, mode)
  solid(dx, dy, dw, dh, C.CARD_DARK, 18)
  outline(dx, dy, dw, dh, 0xFFFFFF1F, 18, 1.2)
  grad(dx + 26, dy + 16, 36, 4, C.PINK, C.ORANGE, true, 2, 0)
  local g = D.groups[t.gi]
  local tx = dx + 26
  local img_url, is_thumb = img_info(t)
  local has_img = img_url ~= nil
  local img_tex, img_st = nil, "none"
  if has_img then img_tex, img_st = img_texture(t) end
  local iw, ih = 224, 126
  local ix, iy = dx + dw - 26 - iw, dy + 24
  local head_w = has_img and (dw - 52 - iw - 18) or (dw - 52)
  local px = tx
  px = draw_pill(px, dy + 26, truncate(LOC.L_gname(g), is_en() and 20 or 40), 11, al(C.PINK, 0x3A), C.PINKS, 22)
  if (not is_en()) and t.area and t.area ~= "" then
    px = draw_pill(px, dy + 26, t.area, 11, al(C.TEAL, 0x20), C.TEAL, 22)
  end
  if t.tag and t.tag ~= "" then
    local tbg, tfg = tag_colors(t.tag)
    px = draw_pill(px, dy + 26, truncate(LOC.tag_txt(t.tag), 18), 11, tbg, tfg, 22)
  end
  local ty = dy + 56
  local title_lines = wrap_lines(LOC.L_tname(t), math.floor(head_w / 17))
  for i = 1, math.min(#title_lines, 2) do
    txt(title_lines[i], tx, ty, 17, C.CHAMP, 0, FT.bold)
    ty = ty + 24
  end
  txt(TF("坐标 %.0f, %.0f", t.x, t.y), tx, ty + 2, 11, C.TEXT3, 0, FT.reg)
  txt(T("附近：") .. nearest_str(t), tx, ty + 19, 11.5, C.TEAL, 0, FT.reg)
  local pd = NEAR.dist_to(t)
  if pd then txt(TF("离你 %s", NEAR.dist(pd)), tx + head_w, ty + 2, 11, C.GREEN, 2, FT.bold) end
  ty = ty + 44
  if has_img then
    solid(ix, iy, iw, ih, 0x0D0718FF, 12)
    if img_tex then
      vh.draw.image(img_tex, P(ix), Q(iy), DX(iw), DY(ih), 1.0)
      if is_thumb then
        solid(ix + iw - 60, iy + ih - 22, 54, 17, 0x140F26D8, 5)
        txt(T("位置示意"), ix + iw - 33, iy + ih - 19, 9.5, C.TEAL, 1, FT.reg)
      end
    else
      local ph
      if img_st == "failed" then
        ph = is_en() and "Image unavailable right now" or (is_thumb and T("位置示意图暂不可用，稍后自动重试") or T("配图暂不可用，稍后自动重试"))
      else
        ph = is_en() and "Loading image…" or (is_thumb and T("位置图加载中…") or T("配图加载中…"))
      end
      txt(ph, ix + iw / 2, iy + ih / 2 - 8, 11.5, C.TEXT3, 1, FT.reg)
    end
    outline(ix, iy, iw, ih, 0xFFFFFF2E, 12, 1.2)
    if iy + ih + 8 > ty then ty = iy + ih + 8 end
  end
  solid(tx, ty, dw - 52, 1, 0xFFFFFF22)
  ty = ty + 13
  local body_max = dy + dh - 58
  local guide = D.guides[g.slug] or {}
  local desc = ""
  if is_en() then
    desc = (t.desc_en and t.desc_en ~= "") and t.desc_en or generic_group_intro(t.gi)
  else
    desc = (t.desc and t.desc ~= "") and t.desc or generic_group_intro(t.gi)
  end
  local how = LOC.gfield(guide, "how")
  local trigger = is_en() and ((how ~= "") and how or T("到达图中标记的位置即可触发或拾取；具体条件以游戏内提示为准。"))
    or ((t.trig and t.trig ~= "") and t.trig or ((how ~= "") and how or T("到达图中标记的位置即可触发或拾取；具体条件以游戏内提示为准。")))
  -- 正文可滚动：按当前偏移整体上移画出来（裁剪在卡片正文区），画完量出总高度，再把偏移夹进范围
  local body_top = ty
  if ui.detail_id ~= t.id then
    ui.detail_id = t.id
    ui.detail_scroll = 0
  end
  local scroll = math.max(0, math.min(ui.detail_scroll or 0, ui.detail_max or 0))
  local sy = body_top - scroll
  local far = sy + 6000
  vh.draw.clip(P(tx - 2), Q(body_top - 2), DX(dw - 48), DY(body_max - body_top + 4))
  local end_y = draw_section(T("背景"), desc, tx, sy, dw - 52, far, C.PINK)
  end_y = draw_section(T("触发条件"), trigger, tx, end_y, dw - 52, far, C.ORANGE)
  local tip = LOC.gfield(guide, "tip")
  if tip ~= "" then
    end_y = draw_section(T("提示"), tip, tx, end_y, dw - 52, far, C.TEAL)
  end
  if t.note and t.note ~= "" and not (is_en() and LOC.has_cjk(t.note)) then
    end_y = draw_section(T("补充"), t.note, tx, end_y, dw - 52, far, C.TEXT3)
  end
  vh.draw.clip()
  local view_h = body_max - body_top
  local content_h = end_y - sy
  local max_scroll = math.max(0, content_h - view_h - 4)
  ui.detail_max = max_scroll
  if scroll > max_scroll then
    ui.detail_scroll = max_scroll
    scroll = max_scroll
  end
  if max_scroll > 0 then
    -- 右缘细滚动条；上下还有内容时在卡片内缘给个小三角提示
    local track_h = view_h
    local thumb_h = math.max(28, track_h * view_h / math.max(1, content_h))
    local thumb_y = body_top + (track_h - thumb_h) * (scroll / max_scroll)
    solid(dx + dw - 13, body_top, 4, track_h, 0xFFFFFF14, 2)
    solid(dx + dw - 13, thumb_y, 4, thumb_h, al(C.TEAL, 0xB0), 2)
    -- 用 ↑↓（字体里有的字形；▴▾ 不显示），垫一块深色底避免和正文叠在一起
    if scroll > 2 then
      solid(dx + dw / 2 - 12, body_top + 1, 24, 15, 0x140F26E6, 8)
      txt("↑", dx + dw / 2, body_top + 1, 11, C.TEAL, 1, FT.bold)
    end
    if scroll < max_scroll - 2 then
      solid(dx + dw / 2 - 12, body_max - 17, 24, 15, 0x140F26E6, 8)
      txt("↓", dx + dw / 2, body_max - 17, 11, C.TEAL, 1, FT.bold)
    end
  end

  local by = dy + dh - 44
  local active = (S.active == t.id)
  local bw1, bw2 = 200, 236
  if hot(tx, by, bw1, 32, function() set_destination(t) end) then
    outline(tx, by, bw1, 32, 0xFFFFFFFF, 11, 2.0)
  end
  if hot(tx + bw1 + 12, by, bw2, 32, function() toggle_done(t) end) then
    outline(tx + bw1 + 12, by, bw2, 32, 0xFFFFFFFF, 11, 2.0)
  end
  if active then
    solid(tx, by, bw1, 32, al(C.TEAL, 0x22), 11)
    outline(tx, by, bw1, 32, al(C.TEAL, 0x99), 11, 1.4)
    txt(mode == "radar" and T("取消目的地") or TF("再按 %s 取消目的地", pl("a")), tx + bw1 / 2, by + 8, 12, C.TEAL, 1, FT.bold)
  else
    grad(tx, by, bw1, 32, C.PINK, C.ORANGE, true, 11, 0)
    txt(mode == "radar" and T("设为目的地") or (pl("a") .. T(" 设为目的地")), tx + bw1 / 2, by + 8, 12.5, C.WHITE, 1, FT.bold)
  end
  local bx2 = tx + bw1 + 12
  local done = D.effective_done(t.id)
  if done then
    solid(bx2, by, bw2, 32, al(C.GREEN, 0x22), 11)
    outline(bx2, by, bw2, 32, al(C.GREEN, 0x88), 11, 1.4)
    txt(TF("已完成 · 长按 %s / 空格取消", pl("a")), bx2 + bw2 / 2, by + 8, 12, C.GREEN, 1, FT.reg)
  else
    solid(bx2, by, bw2, 32, 0xFFFFFF1C, 11)
    txt(TF("长按 %s / 空格 标记完成", pl("a")), bx2 + bw2 / 2, by + 8, 12, C.TEXT2, 1, FT.reg)
  end
end

local function draw_list(is_search)
  local items = current_list()
  local n = #items
  if is_search then
    draw_search_bar()
  else
    local gi = D.gindex[ui.group_slug]
    local g = D.groups[gi] or { name = "列表", slug = "", bucket = "" }
    local title = LOC.L_gname(g)
    if ui.kenton_view then title = is_en() and "Kenton's Treasure" or "肯顿宝藏" end
    if ui.wreck_site and D.byid[ui.wreck_site] then title = LOC.L_tname(D.byid[ui.wreck_site]) end
    if ui.wreck_site == "__belpoint_strait" then title = "Belpoint Strait" end
    if ui.wreck_site == "__bobcat_dive_site" then title = "Bobcat Dive Site" end
    local b = D.buckets[D.bindex[g.bucket] or 0] or {}
    local total = D.display_group_stats(gi)
    local subtitle = LOC.L_bname(b) .. " · " .. TF("共 %s 个点位", fmtnum(total))
    if ui.kenton_view and not ui.wreck_site then
      subtitle = is_en() and "Underwater Finds · Wrecks" or "水下发现 · 沉船"
    end
    if ui.wreck_site then
      subtitle = is_en() and "Underwater Finds · Site and treasures" or "水下发现 · 地点与宝藏"
    end
    if g.models then
      local stats = D.weapon_summary or {found=0,known=0,total=g.total}
      local count = stats.known == stats.total and tostring(stats.found) or (tostring(stats.found) .. "+")
      subtitle = (is_en() and "Discovered " or "已发现型号 ") ..
        count .. "/" .. tostring(stats.total)
    end
    txt(title, X0, 116, 20, C.CHAMP, 0, FT.bold)
    txt(subtitle, X0, 148, 11.5, C.TEXT2, 0, FT.reg)

    local fw, gap = is_en() and 74 or 62, 5
    local fx = X1 - (#FILTERS * (fw + gap) - gap)
    -- 「按距离」开关：打开后本类列表按离玩家远近排，最近的在前
    local on_dist = (ui.list_sort == "dist")
    local chw = is_en() and 88 or 62
    local chx = fx - gap - chw
    local chip_focus = (not is_search) and (ui.chip_focus or 0) or 0
    -- 芯片行左侧的常驻小提示：焦点还在列表里时告诉手柄玩家「←→ 排序/筛选」能操作芯片行
    -- （页脚位置不够时这条会被挤掉，所以直接画在芯片旁边）
    if chip_focus == 0 and not is_search then
      local ht = T("排序/筛选")
      local up_w = hint_chip_w("←→")
      local hw2 = up_w + 6 + units(ht) * 10.8
      local hx = chx - 12 - hw2
      if hx > X0 + units(title) * 20 + 14 then
        draw_chip(hx, "←→", true, 121)
        txt(ht, hx + up_w + 6, 125, 10.8, C.TEXT2, 0, FT.reg)
      end
    end
    local hovc = hot(chx, 118, chw, 26, function() ui.chip_focus = 0; NEAR.chip_apply(1) end)
    if hovc and not on_dist then outline(chx, 118, chw, 26, al(C.PINK, 0xAA), 13, 1.4) end
    if on_dist then grad(chx, 118, chw, 26, C.PINK, C.ORANGE, true, 13, 0)
    elseif chip_focus == 1 then solid(chx, 118, chw, 26, al(C.PINK, 0x4E), 13)
    else solid(chx, 118, chw, 26, 0xFFFFFF1A, 13) end
    if chip_focus == 1 then
      outline(chx - 2, 116, chw + 4, 30, al(C.PINK, 0x55), 15, 1.0)
      outline(chx, 118, chw, 26, 0xFFFFFFFF, 13, 2.2)
    end
    txt(T("按距离"), chx + chw / 2, 123, 11.5, (on_dist or chip_focus == 1) and C.WHITE or C.TEXT2, 1, (on_dist or chip_focus == 1) and FT.bold or FT.reg)
    for i, f in ipairs(FILTERS) do
      local on = (not on_dist) and (ui.list_filter == i)
      local hov = hot(fx, 118, fw, 26, function() ui.chip_focus = 0; NEAR.chip_apply(i + 1) end)
      if hov and not on then outline(fx, 118, fw, 26, al(C.PINK, 0xAA), 13, 1.4) end
      if on then grad(fx, 118, fw, 26, C.PINK, C.ORANGE, true, 13, 0)
      elseif chip_focus == 1 + i then solid(fx, 118, fw, 26, al(C.PINK, 0x4E), 13)
      else solid(fx, 118, fw, 26, 0xFFFFFF1A, 13) end
      if chip_focus == 1 + i then
        outline(fx - 2, 116, fw + 4, 30, al(C.PINK, 0x55), 15, 1.0)
        outline(fx, 118, fw, 26, 0xFFFFFFFF, 13, 2.2)
      end
      txt(T(f.label), fx + fw / 2, 123, 11.5, (on or chip_focus == 1 + i) and C.WHITE or C.TEXT2, 1, (on or chip_focus == 1 + i) and FT.bold or FT.reg)
      fx = fx + fw + gap
    end
  end

  local ROWS = is_search and 9 or 10
  if n == 0 then
    ui.list_focus = 0
    ui.list_scroll = 1
  else
    if (ui.list_focus or 0) < 0 then ui.list_focus = 0 end
    if ui.list_focus > n then ui.list_focus = n end
    -- list_focus == 0 表示未选中任何条目：列表停在首页，不做选中滚动
    if ui.list_focus >= 1 then
      if ui.list_focus < ui.list_scroll then ui.list_scroll = ui.list_focus end
      if ui.list_focus >= ui.list_scroll + ROWS then ui.list_scroll = ui.list_focus - ROWS + 1 end
    end
    local maxs = math.max(1, n - ROWS + 1)
    if ui.list_scroll > maxs then ui.list_scroll = maxs end
    if ui.list_scroll < 1 then ui.list_scroll = 1 end
  end
  local x, y0, w, h, step = X0, is_search and 196 or 174, 480, 45, 49
  if n == 0 then
    local et, es
    if is_search then
      if search_text() == "" then
        et = is_en() and (ui.search_active and "Type English keywords" or "No search query") or (ui.search_active and T("输入拼音选字，或 Ctrl+V 粘贴中文") or T("还没有搜索关键词"))
        es = is_en() and "Search by English name, type or tag. Ctrl+V to paste." or T("例：打 tejing 选 \"特警\"；Ctrl+V 粘贴中文；也可全拼/首字母/英文")
      else
        et = T("没有符合条件的条目")
        es = T("换个关键词或拼音再试。")
      end
    else
      et = T("没有符合条件的条目")
      es = T("左右键切换筛选看看。")
    end
    txt(et, x + 8, y0 + 30, 14, C.TEXT2, 0, FT.bold)
    txt(es, x + 8, y0 + 58, 11.5, C.TEXT3, 0, FT.reg)
  end
  vh.draw.clip(P(x), Q(y0), DX(w), DY(ROWS * step))
  local chips_on = (not is_search) and (ui.chip_focus or 0) > 0
  for r = 1, ROWS do
    local idx = ui.list_scroll + r - 1
    local t = items[idx]
    if not t then break end
    local yy = y0 + (r - 1) * step
    local focused = (idx == ui.list_focus)
    local hov = hot(x, yy, w, h, function() ui.list_focus = idx; confirm_action() end)
    if focused and not chips_on then
      grad(x, yy, w, h, al(C.PINK, 0x4A), 0x8A3DC116, true, 11, 0)
      outline(x, yy, w, h, al(C.PINK, 0xD8), 11, 1.6)
      solid(x + 1, yy + 10, 3.5, h - 20, C.PINK, 2)
    elseif focused then
      -- 焦点在顶部芯片行时，列表行只留一层弱高亮，避免两个焦点同时发亮
      solid(x, yy, w, h, 0xFFFFFF12, 11)
      outline(x, yy, w, h, 0xFFFFFF2E, 11, 1.0)
    else
      if hov then solid(x, yy, w, h, 0xFFFFFF1C, 11) else solid(x, yy, w, h, 0xFFFFFF10, 11) end
    end
    local done = D.row_state(t)
    txt(t.category_row and "›" or done and "✓" or "○", x + 16, yy + 12, 14, done and C.GREEN or C.TEXT3, 0, FT.bold)
    txt(truncate(LOC.L_tname(t), 42), x + 40, yy + 5, 14, (focused and not chips_on) and C.CHAMP or C.TEXT, 0, FT.bold)
    local sub
    if D.virtual_wreck(t.id) then
      local found = 0
      for _, id in ipairs(D.wreck_children[t.id]) do if D.effective_done(id) then found = found + 1 end end
      sub = (is_en() and "Treasures · " or "宝藏 · ") .. found .. "/" .. tostring(#D.wreck_children[t.id])
    elseif t.category_row then
      local ki = D.gindex["kenton-treasure"]
      sub = (is_en() and "Wrecks and treasures" or "沉船与宝藏") .. " · " ..
        tostring(D.gdone[ki] or 0) .. "/" .. tostring(D.gtotal[ki] or 0)
    elseif not is_search and t.id == "mk_qp0jwx62" and not ui.wreck_site then
      local found = 0
      for _, id in ipairs(D.ocio_doubloons) do
        if D.effective_done(id) then found = found + 1 end
      end
      sub = (is_en() and "Gold Doubloons · " or "金币 · ") .. found .. "/4"
    elseif not is_search and ui.group_slug == "underwater-discovery" and ui.kenton_view and not ui.wreck_site and D.wreck_children[t.id] then
      sub = (is_en() and "Treasures · " or "宝藏 · ") .. tostring(#D.wreck_children[t.id])
    elseif ui.wreck_site and D.wreck_parent[t.id] then
      if ui.wreck_site == "mk_qp0jwx62" then
        sub = is_en() and "Gold Doubloon" or "金币"
      else
        sub = is_en() and "Treasure" or "宝藏"
      end
    elseif is_search then
      local g = D.groups[t.gi]
      sub = LOC.L_gname(g) .. " · " .. LOC.L_area(t)
    else
      sub = LOC.L_area(t)
    end
    -- 副行右侧显示离玩家的直线距离（拿不到位置就不显示）；当前目的地那行右侧被「目的地」占用
    local pd_s = ""
    local pd = NEAR.dist_to(t)
    if pd then pd_s = NEAR.dist(pd) end
    local rx = x + w - (S.active == t.id and 92 or 14)
    local right_edge = rx - (pd_s ~= "" and (units(pd_s) * 10.5 + 10) or 0)
    local group = D.groups[t.gi]
    local number = group and group.slug == "gold-doubloon" and t.group_pos and
      TF(" · 本类第 %s 个", tostring(t.group_pos)) or ""
    local sub_width = math.max(6, math.floor((right_edge - (x + 40)) / 11) - units(number))
    local sub_s = truncate(sub, sub_width) .. number
    local sx = x + 40
    txt(sub_s, sx, yy + 25, 11, C.TEXT2, 0, FT.reg)
    sx = sx + units(sub_s) * 11
    if t.tag and t.tag ~= "" then
      local bg, fg = tag_colors(t.tag)
      local ttag = LOC.tag_txt(t.tag)
      local pw = units(ttag) * 10 + 16
      if sx + 14 + pw < right_edge then
        sx = draw_pill(sx + 6, yy + 23, ttag, 10, bg, fg, 19)
      end
    end
    if pd_s ~= "" then txt(pd_s, rx, yy + 25, 10.5, C.GREEN, 2, FT.reg) end
    if S.active == t.id then
      solid(x + w - 84, yy + 11, 70, 22, al(C.PINK, 0x38), 11)
      outline(x + w - 84, yy + 11, 70, 22, al(C.PINK, 0xAA), 11, 1.2)
      txt(T("目的地"), x + w - 49, yy + 15, 11, C.CHAMP, 1, FT.bold)
    end
  end
  vh.draw.clip()
  if n > 0 then
    if (ui.list_focus or 0) >= 1 then
      txt(TF("第 %d / %d 条", ui.list_focus, n), x, 670, 11, C.TEXT3, 0, FT.reg)
    else
      txt(TF("共 %d 条", n), x, 670, 11, C.TEXT3, 0, FT.reg)
    end
  end

  -- 虚拟键盘打开时，右侧详情卡的位置换成键盘
  if is_search and ui.kb then
    KB.draw(KB.box.x, KB.box.y, KB.box.w, KB.box.h)
    return
  end
  local dx, dy, dw, dh = 524, 174, 628, 500
  local t = items[ui.list_focus]
  if t and t.model then
    txt(LOC.L_tname(t), dx+26,dy+40,17,C.CHAMP,0,FT.bold)
    txt(D.model_label(t), dx+26,dy+82,14,D.row_state(t) and C.GREEN or C.TEXT2,0,FT.bold)
    draw_para(is_en() and "This discovery follows your current story save. You can track special editions separately in Weapon Variants." or
      "发现状态来自当前故事存档。独特武器单独统计。", dx+26,dy+122,dw-52,nil,13,C.TEXT2,FT.reg,20)
    return
  end
  if not t then
    solid(dx, dy, dw, dh, C.CARD_DARK, 18)
    outline(dx, dy, dw, dh, 0xFFFFFF1F, 18, 1.2)
    grad(dx + 26, dy + 16, 36, 4, C.PINK, C.ORANGE, true, 2, 0)
    -- 搜索页还没输入：右侧卡片换成「最近搜索」
    if is_search and search_text() == "" then
      RECENT.draw(dx, dy, dw, dh)
    elseif (not is_search) and n > 0 and (ui.list_focus or 0) == 0 then
      -- 未选中状态（没有固定条目时，按新条件排序/筛选后或进入列表时的默认状态）
      local ccx = dx + dw / 2
      solid(ccx - 26, dy + 160, 52, 52, 0xFFFFFF10, 26)
      outline(ccx - 26, dy + 160, 52, 52, 0xFFFFFF2E, 26, 1.2)
      txt("○", ccx, dy + 170, 22, C.TEXT3, 1, FT.bold)
      txt(T("未选中条目"), ccx, dy + 236, 15, C.TEXT2, 1, FT.bold)
      txt(T("用方向键选择条目，这里会显示详情和配图"), ccx, dy + 264, 11.5, C.TEXT3, 1, FT.reg)
    else
      txt(T("没有可显示的条目"), dx + 26, dy + 150, 14, C.TEXT3, 0, FT.bold)
    end
  else
    draw_detail_card(t, dx, dy, dw, dh, "list")
  end
end

-- 一个勾选格：方框 + 对勾 + 名称
function NEAR.tick(x, y, w, h, label, on, focused, hov)
  if focused then
    grad(x, y, w, h, al(C.PINK, 0x4A), 0x8A3DC116, true, 9, 0)
    outline(x, y, w, h, al(C.PINK, 0xD8), 9, 1.6)
  elseif hov then
    solid(x, y, w, h, 0xFFFFFF1C, 9)
    outline(x, y, w, h, al(C.PINK, 0x88), 9, 1.2)
  else
    solid(x, y, w, h, 0xFFFFFF10, 9)
  end
  local bs = 15
  local bx, by = x + 10, y + (h - bs) / 2
  if on then
    solid(bx, by, bs, bs, al(C.TEAL, 0x5C), 4)
    outline(bx, by, bs, bs, C.TEAL, 4, 1.2)
    txt("✓", bx + bs / 2, by - 1, 12, C.WHITE, 1, FT.bold)
  else
    solid(bx, by, bs, bs, 0xFFFFFF14, 4)
    outline(bx, by, bs, bs, 0xFFFFFF50, 4, 1.2)
  end
  txt(label, bx + bs + 9, y + (h - 12.5) / 2, 12.5, on and C.TEXT or C.TEXT3, 0, on and FT.bold or FT.reg)
end

local function draw_pick()
  local head_on = (ui.pick_focus == 0)
  txt(T("附近雷达"), X0, 116, 20, C.CHAMP, 0, FT.bold)
  txt(T("按直线距离列出离你最近的 10 个点位；短按设/取消目的地，长按标记完成，按 Y 跳转详情页。"), X0, 148, 11.5, C.TEXT2, 0, FT.reg)

  -- 页标题旁的「包含已完成」开关（不进设置页）
  local hd = NEAR.header
  local tgl_w, tgl_h = hd.toggle_w, hd.toggle_h
  local tgl_x, tgl_y = X0 + units(T("附近雷达")) * 20 + 18, 114
  local on_done = S.prefs.near_done == true
  local f_tgl = head_on and ui.pick_head == 1
  local hov_tgl = hot(tgl_x, tgl_y, tgl_w, tgl_h, function()
    ui.pick_focus = 0
    ui.pick_head = 1
    NEAR.toggle_done_pref()
  end)
  if f_tgl then
    grad(tgl_x, tgl_y, tgl_w, tgl_h, al(C.PINK, 0x4A), 0x8A3DC116, true, 9, 0)
    outline(tgl_x, tgl_y, tgl_w, tgl_h, al(C.PINK, 0xD8), 9, 1.6)
  elseif hov_tgl then
    solid(tgl_x, tgl_y, tgl_w, tgl_h, 0xFFFFFF1C, 9)
    outline(tgl_x, tgl_y, tgl_w, tgl_h, al(C.PINK, 0x88), 9, 1.2)
  else
    solid(tgl_x, tgl_y, tgl_w, tgl_h, 0xFFFFFF10, 9)
  end
  local bs = 15
  local tbx, tby = tgl_x + 10, tgl_y + (tgl_h - bs) / 2
  if on_done then
    solid(tbx, tby, bs, bs, al(C.TEAL, 0x5C), 4)
    outline(tbx, tby, bs, bs, C.TEAL, 4, 1.2)
    txt("✓", tbx + bs / 2, tby - 1, 12, C.WHITE, 1, FT.bold)
  else
    solid(tbx, tby, bs, bs, 0xFFFFFF14, 4)
    outline(tbx, tby, bs, bs, 0xFFFFFF50, 4, 1.2)
  end
  txt(T("包含已完成"), tbx + bs + 9, tgl_y + (tgl_h - 12.5) / 2, 12.5, on_done and C.TEXT or C.TEXT2, 0, on_done and FT.bold or FT.reg)

  -- 右上角：抽一个（小按钮）
  local rbw, rbh = hd.roll_w, hd.roll_h
  local rbx, rby = X1 - rbw, 114
  local f_roll = head_on and ui.pick_head == 2
  local hov_roll = hot(rbx, rby, rbw, rbh, function()
    ui.pick_focus = 0
    ui.pick_head = 2
    act_random()
  end)
  if f_roll then
    grad(rbx, rby, rbw, rbh, C.PINK, C.ORANGE, true, 11, 0)
    outline(rbx, rby, rbw, rbh, 0xFFFFFFFF, 11, 2.0)
  elseif hov_roll then
    grad(rbx, rby, rbw, rbh, al(C.PINK, 0xCC), al(C.ORANGE, 0xCC), true, 11, 0)
    outline(rbx, rby, rbw, rbh, 0xFFFFFFFF, 11, 1.6)
  else
    grad(rbx, rby, rbw, rbh, al(C.PINK, 0x38), al(C.ORANGE, 0x28), true, 11, 0)
    outline(rbx, rby, rbw, rbh, al(C.PINK, 0x88), 11, 1.2)
  end
  txt(T("抽一个"), rbx + rbw / 2, rby + 8, 13, f_roll and C.WHITE or C.CHAMP, 1, FT.bold)

  -- 左栏：雷达卡片（480 宽）
  local dx, dy, dw, dh = NEAR.box.x, NEAR.box.y, NEAR.box.w, NEAR.box.h
  local on_near = NEAR.focused()
  solid(dx, dy, dw, dh, C.CARD_DARK, 18)
  outline(dx, dy, dw, dh, on_near and al(C.TEAL, 0xC8) or 0xFFFFFF1F, 18, on_near and 1.8 or 1.2)
  grad(dx + 20, dy + 14, 32, 4, C.TEAL, C.OCEAN, true, 2, 0)

  -- 第 1 行：筛选折叠按钮 + 状态 + 刷新
  local fy = dy + 12
  local fold_w, fh = NEAR.fold_w, NEAR.fold_h
  local fold_x = dx + 22
  local open_ticks = NEAR.ticks_open()
  local f_fold = on_near and ui.near_focus == 1 and ui.near_col == 1
  local hov_fold = hot(fold_x, fy, fold_w, fh, function()
    ui.pick_focus = 1
    ui.near_focus = 1
    ui.near_col = 1
    NEAR.toggle_ticks()
  end)
  if f_fold then
    grad(fold_x, fy, fold_w, fh, al(C.PINK, 0x4A), 0x8A3DC116, true, 8, 0)
    outline(fold_x, fy, fold_w, fh, al(C.PINK, 0xD8), 8, 1.6)
  elseif hov_fold then
    solid(fold_x, fy, fold_w, fh, 0xFFFFFF1C, 8)
    outline(fold_x, fy, fold_w, fh, al(C.PINK, 0x88), 8, 1.2)
  else
    solid(fold_x, fy, fold_w, fh, 0xFFFFFF14, 8)
  end
  txt(T(open_ticks and "收起筛选" or "展开筛选"), fold_x + fold_w / 2, fy + 6, 10.5, open_ticks and C.TEXT or C.TEAL, 1, FT.bold)

  local rfw = NEAR.refresh_w
  local rfx = dx + dw - 22 - rfw
  local f_ref = on_near and ui.near_focus == 1 and ui.near_col == 2
  local hov_ref = hot(rfx, fy, rfw, fh, function()
    ui.pick_focus = 1
    ui.near_focus = 1
    ui.near_col = 2
    NEAR.refresh()
    notice(T("已刷新附近"))
  end)
  if f_ref then
    grad(rfx, fy, rfw, fh, C.PINK, C.ORANGE, true, 8, 0)
    outline(rfx, fy, rfw, fh, 0xFFFFFFFF, 8, 2.0)
  else
    solid(rfx, fy, rfw, fh, hov_ref and 0xFFFFFF30 or 0xFFFFFF1A, 8)
    outline(rfx, fy, rfw, fh, 0xFFFFFF36, 8, 1.0)
  end
  txt(T("刷新"), rfx + rfw / 2, fy + 6, 11, f_ref and C.WHITE or C.TEXT, 1, FT.bold)

  -- 状态字（夹在折叠按钮和刷新按钮之间）
  local status
  if NEAR.ok then
    status = TF("玩家位置 %.0f, %.0f", NEAR.px, NEAR.py) .. TF(" · 符合条件 %d 个", NEAR.total)
  else
    status = T("拿不到玩家位置：进入游戏世界后按刷新")
  end
  local st_x = fold_x + fold_w + 8
  local st_max = (rfx - 8) - st_x
  txt(truncate(status, math.max(6, math.floor(st_max / 10.2))), st_x, fy + 8, 10.2, NEAR.ok and C.TEXT3 or C.ORANGE, 0, FT.reg)

  -- 分类筛选区（可折叠：4 个大类 2x2 排 + 2 个高频箱子一行 + 说明）
  local ty1 = dy + NEAR.ticks_y
  if open_ticks then
    local tg = 6
    local tw = math.floor((dw - 44 - tg) / 2)
    -- 3 行 2 列：每行对应一个焦点行（2/3/4），上下键在行间走、左右键在列间走，和看到的 2x2 网格一致
    for ri, row in ipairs(NEAR.ticks_rows) do
      local row_y = ty1 + (ri - 1) * 32
      for ci, tk in ipairs(row) do
        local tx = dx + 22 + (ci - 1) * (tw + tg)
        local pref = tk.pref
        local label
        if tk.bucket then
          local b = D.buckets[D.bindex[tk.bucket] or 0] or { name = tk.bucket }
          label = truncate(LOC.L_bname(b), 12)
        else
          local g = D.groups[D.gindex[tk.group] or 0] or { name = tk.group }
          label = truncate(LOC.L_gname(g), 12)
        end
        local hovt = hot(tx, row_y, tw, 26, function() ui.pick_focus = 1; ui.near_focus = 1 + ri; ui.near_col = ci; NEAR.activate() end)
        NEAR.tick(tx, row_y, tw, 26, label, S.prefs[pref] == true, on_near and ui.near_focus == 1 + ri and ui.near_col == ci, hovt)
      end
    end
    txt(T("全图泛滥的箱子默认不找，免得刷屏"), dx + 22, ty1 + 96 + 2, 9.5, C.TEXT3, 0, FT.reg)
  else
    -- 收起时只留一行摘要
    local n_on = 0
    for _, row in ipairs(NEAR.ticks_rows) do
      for _, tk in ipairs(row) do if S.prefs[tk.pref] == true then n_on = n_on + 1 end end
    end
    txt(TF("筛选已收起 · 已选 %d 项", n_on), dx + 22, ty1 + 2, 10.5, C.TEXT3, 0, FT.reg)
  end

  -- 列表：最近的 N 条
  local ly0 = dy + (open_ticks and NEAR.list_y0_ticks or NEAR.list_y0_fold)
  local base = NEAR.item_base()
  if #NEAR.items == 0 then
    local et = NEAR.ok and T("附近没有符合条件的点位，多勾几个分类试试") or T("拿不到玩家位置：进入游戏世界后按刷新")
    draw_para(et, dx + 22, ly0 + 10, dw - 44, nil, 11.5, C.TEXT3, FT.reg, 17)
  end
  local rh = NEAR.row_h
  for i, it in ipairs(NEAR.items) do
    local t = it.t
    local row = base + i - 1
    local yy = ly0 + (i - 1) * rh
    local focused = on_near and ui.near_focus == row
    local hovr2 = hot(dx + 10, yy, dw - 20, rh - 2, function()
      ui.pick_focus = 1
      ui.near_focus = row
      NEAR.set_dest(t)
    end)
    if focused then
      grad(dx + 10, yy, dw - 20, rh - 2, al(C.TEAL, 0x40), 0x8A3DC110, true, 8, 0)
      outline(dx + 10, yy, dw - 20, rh - 2, al(C.TEAL, 0xD0), 8, 1.5)
      solid(dx + 11, yy + 6, 3, rh - 14, C.TEAL, 1.5)
    elseif hovr2 then
      solid(dx + 10, yy, dw - 20, rh - 2, 0xFFFFFF1C, 8)
    end
    local done = D.row_state(t)
    txt(string.format("%2d", i), dx + 20, yy + 7, 10.5, C.TEXT3, 0, FT.num)
    txt(done and "✓" or "○", dx + 40, yy + 6, 13, done and C.GREEN or C.TEXT3, 0, FT.bold)
    local dist = NEAR.dist(it.d)
    local is_active = (S.active == t.id)
    local name_x = dx + 60 + (is_active and 46 or 0)
    local name_w = (dx + dw - 14 - units(dist) * 11.5 - 10) - name_x
    txt(truncate(LOC.L_tname(t), math.max(6, math.floor(name_w / 13))), name_x, yy + 7, 13, focused and C.CHAMP or (done and C.TEXT2 or C.TEXT), 0, FT.bold)
    txt(dist, dx + dw - 14, yy + 8, 11.5, focused and C.WHITE or C.TEAL, 2, FT.num)
    if is_active then
      solid(dx + 56, yy + 6, 44, 18, al(C.PINK, 0x38), 9)
      outline(dx + 56, yy + 6, 44, 18, al(C.PINK, 0x99), 9, 1.0)
      txt(T("目的地"), dx + 78, yy + 8, 9.5, C.CHAMP, 1, FT.bold)
    end
  end

  -- 右栏：选中项的详情卡（和分类列表共用）
  local dtx, dty, dtw, dth = NEAR.detail.x, NEAR.detail.y, NEAR.detail.w, NEAR.detail.h
  local focus_t = on_near and NEAR.focus_item() or nil
  if focus_t then NEAR.detail_id = focus_t.id end
  local dt = focus_t or NEAR.detail_task()
  if dt then
    draw_detail_card(dt, dtx, dty, dtw, dth, "radar")
  else
    solid(dtx, dty, dtw, dth, C.CARD_DARK, 18)
    outline(dtx, dty, dtw, dth, 0xFFFFFF1F, 18, 1.2)
    txt(T("没有可显示的条目"), dtx + 26, dty + 150, 14, C.TEXT3, 0, FT.bold)
  end
end

local function draw_settings()
  txt(T("设置"), X0, 116, 20, C.CHAMP, 0, FT.bold)
  txt(T("显示偏好与进度管理"), X0, 148, 11.5, C.TEXT2, 0, FT.reg)
  local rows = settings_rows()
  local x, y0, w = X0, 176, 620
  local yy = y0
  for i, row in ipairs(rows) do
    local h = row.slider and 62 or 48
    local focused = (ui.settings_focus == i)
    local hov = hot(x, yy, w, h, function() ui.settings_focus = i; settings_activate() end)
    if hov and not focused then outline(x, yy, w, h, al(C.PINK, 0x88), 13, 1.4) end
    if focused then
      grad(x, yy, w, h, al(C.PINK, 0x4A), 0x8A3DC116, true, 13, 0)
      outline(x, yy, w, h, al(C.PINK, 0xD8), 13, 1.8)
      solid(x + 1, yy + 12, 3.5, h - 24, C.PINK, 2)
    else
      solid(x, yy, w, h, 0xFFFFFF10, 13)
    end
    local tc = row.danger and C.RED or (focused and C.CHAMP or C.TEXT)
    if row.slider then
      -- 读秒时间条：5–60 秒，填充比例 + 白色滑块 + 左右端点刻度
      local secs = math.max(5, math.min(60, tonumber(S.prefs.auto_done_s) or 10))
      txt(row.title, x + 22, yy + 7, 14.5, tc, 0, FT.bold)
      txt(TF("%d 秒", secs), x + w - 22, yy + 8, 13.5, focused and C.CHAMP or C.TEXT, 2, FT.bold)
      local bx, bw, by, bh = x + 22, w - 44, yy + 32, 10
      solid(bx, by, bw, bh, 0xFFFFFF1F, bh / 2)
      local frac = (secs - 5) / 55
      local fw = math.max(bh, bw * frac)
      grad(bx, by, fw, bh, C.PINK, C.ORANGE, true, bh / 2, 0)
      local kx = bx + fw
      solid(kx - 8, by + bh / 2 - 8, 16, 16, C.WHITE, 8)
      outline(kx - 8, by + bh / 2 - 8, 16, 16, al(C.PINK, 0xD8), 8, 1.6)
      txt(T("5 秒"), bx, by + bh + 2, 9.5, C.TEXT3, 0, FT.reg)
      txt(T("60 秒"), bx + bw, by + bh + 2, 9.5, C.TEXT3, 2, FT.reg)
    else
    txt(row.title, x + 22, yy + 7, 14.5, tc, 0, FT.bold)
    txt(row.sub, x + 22, yy + 30, 10.8, C.TEXT2, 0, FT.reg)
    if row.lang then
      local cur_lbl = (S.lang_mode == "zh") and "中文" or ((S.lang_mode == "en") and "English" or T("跟随系统"))
      local lx, lw = x + w - 136, 112
      solid(lx, yy + 14, lw, 24, al(C.TEAL, 0x2C), 12)
      outline(lx, yy + 14, lw, 24, al(C.TEAL, 0x88), 12, 1.0)
      txt("‹ " .. cur_lbl .. " ›", lx + lw / 2, yy + 19, 11.5, C.TEAL, 1, FT.bold)
    elseif row.pref then
      local on
      if row.pref == "auto_done" then on = S.prefs[row.pref] == true else on = S.prefs[row.pref] ~= false end
      txt(on and T("开") or T("关"), x + w - 96, yy + 18, 11.5, on and C.GREEN or C.TEXT3, 2, FT.bold)
      local sx, sy = x + w - 82, yy + 14
      if on then
        grad(sx, sy, 48, 24, C.PINK, C.ORANGE, true, 12, 0)
        solid(sx + 26, sy + 3, 18, 18, C.WHITE, 9)
      else
        solid(sx, sy, 48, 24, 0xFFFFFF33, 12)
        solid(sx + 4, sy + 3, 18, 18, 0xD8D2E2, 9)
      end
    elseif row.scale then
      local lx, lw = x + w - 136, 112
      solid(lx, yy + 14, lw, 24, al(C.TEAL, 0x2C), 12)
      outline(lx, yy + 14, lw, 24, al(C.TEAL, 0x88), 12, 1.0)
      txt("‹ " .. V.scale_pct() .. "% ›", lx + lw / 2, yy + 19, 11.5, C.TEAL, 1, FT.bold)
    elseif row.host then
      local lx, lw = x + w - 136, 112
      solid(lx, yy + 14, lw, 24, al(C.TEAL, 0x2C), 12)
      outline(lx, yy + 14, lw, 24, al(C.TEAL, 0x88), 12, 1.0)
      txt("‹ " .. V.host_pct() .. "% ›", lx + lw / 2, yy + 19, 11.5, C.TEAL, 1, FT.bold)
    else
      txt("›", x + w - 26, yy + 12, 20, row.danger and al(C.RED, 0xDD) or C.TEXT3, 2, FT.bold)
    end
    end
    yy = yy + h + 6
  end

  local dx, dy, dw, dh = 676, 176, 476, 430
  solid(dx, dy, dw, dh, C.CARD_DARK, 18)
  outline(dx, dy, dw, dh, 0xFFFFFF1F, 18, 1.2)
  txt(T("完成统计"), dx + 24, dy + 18, 14, C.CHAMP, 0, FT.bold)
  local pct = D.total > 0 and math.floor(D.total_done / D.total * 100 + 0.5) or 0
  txt(TF("总进度 %s / %s（%d%%）", fmtnum(D.total_done), fmtnum(D.total), pct), dx + 24, dy + 46, 11.5, C.TEXT2, 0, FT.reg)
  local yy = dy + 80
  for _, b in ipairs(D.buckets) do
    local bc = BCOL[b.slug] or {}
    local total = D.btotal[b.slug] or 0
    local done = D.bdone[b.slug] or 0
    txt(LOC.L_bname(b), dx + 24, yy, 12, C.TEXT, 0, FT.reg)
    txt(string.format("%s / %s", fmtnum(done), fmtnum(total)), dx + dw - 24, yy, 11.5, C.GREEN, 2, FT.reg)
    solid(dx + 24, yy + 20, dw - 48, 4, 0xFFFFFF26, 2)
    local ratio = total > 0 and done / total or 0
    if ratio > 0 then grad(dx + 24, yy + 20, math.max(3, (dw - 48) * ratio), 4, bc.c1 or C.PINK, bc.c2 or C.ORANGE, true, 2, 0) end
    yy = yy + 44
  end
  draw_para(T("进度存在模组目录的 progress.json，和游戏存档无关；换设备前先备份这个文件。"),
    dx + 24, dy + dh - 58, dw - 48, dy + dh - 8, 10.5, C.TEXT3, FT.reg, 16)
end

-- ================= 目的地悬浮条（面板关着时画在屏幕上方） =================
-- 设了目的地就在屏幕顶部常驻显示名称和离玩家的直线距离，每 300 ms 取一次位置；到 30 米内变绿提示「已到达」
-- HUD 用屏幕归一化坐标直接画：不跟面板的界面缩放走，永远贴着屏幕顶部居中；宿主过放大同样按 V.host 逆补偿。
-- 到达自动完成（设置里可开）：20 米内停留 8 秒，HUD 底部进度条按帧平滑从左到右填满（发光填充 + 循环流光 + 脉动亮头）；
-- 满后在 HUD 原地气泡破掉（泛白鼓一下 → 药丸形水圈 + 圆形水波 + 小水花），同一位置弹出白色填充、黑色描边的 √
-- （对齐游戏自带的任务完成勾），停留一下再放大淡出。
HUD.ARRIVE_M = 30
HUD.HIDE_MS = 10000  -- 到达目的地后 HUD 自己显示 10 秒就收起（不需要设置；正在读秒填充时不收）
HUD.AUTO_M = 20      -- 自动标记完成的半径（米）
-- 在半径内停留多久才算到达：读设置里的读秒时间（秒，5–60，默认 10）
function HUD.auto_ms()
  local secs = tonumber(S.prefs.auto_done_s) or 10
  if secs < 5 then secs = 5 elseif secs > 60 then secs = 60 end
  return math.floor(secs * 1000 + 0.5)
end
-- 胶囊形（圆头粗线段）多边形：A(x1,y1)→B(x2,y2)，半宽 r；坐标是归一化 y 单位，x 乘 asp 保证像素等宽，
-- 结果追加到 pts（供 vh.draw.poly 用）——勾的两条手臂各画一条，拼出白填黑描的 GTA 式完成勾
function HUD.capsule(pts, x1, y1, x2, y2, r, asp, ox, oy)
  local dx, dy = x2 - x1, y2 - y1
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 1e-9 then return end
  local ux, uy = dx / len, dy / len
  local a0 = (math.atan2 or math.atan)(ux, -uy)
  local seg = 5
  local function push(lx, ly) pts[#pts + 1] = ox + lx * asp; pts[#pts + 1] = oy + ly end
  for i = 0, seg do
    local a = a0 - math.pi * i / seg
    push(x2 + math.cos(a) * r, y2 + math.sin(a) * r)
  end
  for i = 0, seg do
    local a = a0 + math.pi - math.pi * i / seg
    push(x1 + math.cos(a) * r, y1 + math.sin(a) * r)
  end
end
-- 0xRRGGBBAA 颜色按 t（0..1）线性插值，用来做进度条从粉到柠檬的过渡
function HUD.mixcol(c1, c2, t)
  local r1, g1, b1 = (c1 // 16777216) % 256, (c1 // 65536) % 256, (c1 // 256) % 256
  local r2, g2, b2 = (c2 // 16777216) % 256, (c2 // 65536) % 256, (c2 // 256) % 256
  local r = math.floor(r1 + (r2 - r1) * t + 0.5)
  local g = math.floor(g1 + (g2 - g1) * t + 0.5)
  local b = math.floor(b1 + (b2 - b1) * t + 0.5)
  return r * 16777216 + g * 65536 + b * 256
end
-- 小四角星（√ 弹出瞬间的烟花火星）：中心 (px, py)、外半径 r、内半径 0.34r；x 乘 asp 保证像素等宽
function HUD.star(px, py, r, asp, rot)
  local pts = {}
  for i = 0, 7 do
    local a = (rot or 0) + i * math.pi / 4
    local rr = (i % 2 == 0) and r or (r * 0.34)
    pts[#pts + 1] = px + math.cos(a) * rr * asp
    pts[#pts + 1] = py + math.sin(a) * rr
  end
  return pts
end
-- 到达自动标记完成结算：在 HUD 位置引爆气泡特效，清掉目的地并保存
function HUD.finish(t, now)
  local H = V.host or 1
  local r = (HUD.text ~= "" and HUD.last_rect) or { x = 0.5 / H - 0.15, y = 0.02 / H, w = 0.3, h = 0.04 }
  HUD.burst = { at = now, x = r.x, y = r.y, w = r.w, h = r.h }
  HUD.prog_id, HUD.prog_at, HUD.progress = nil, nil, 0
  local nm = LOC.L_tname(t)
  toggle_done(t)
  S.active = nil
  save_state()
  clear_waypoint_and_marker()
  HUD.text = ""
  local msg = TF("已到达，自动标记完成：%s", nm)
  notice(msg)
  pcall(vh.notify, msg)
end
function HUD.tick()
  local now = NEAR.now()
  -- 进度条已经走满就立刻结算（不等 300ms 的位置节流，否则进度条会先满再停最多 0.3 秒才破泡）
  if HUD.prog_id and HUD.prog_at and (now - HUD.prog_at) >= HUD.auto_ms() then
    local pt = D.byid[HUD.prog_id]
    if pt and not ui.open and S.prefs.auto_done == true and not D.effective_done(pt.id) and not D.game_tracked[D.weapon_source[pt.id] or pt.id] and S.active == pt.id then
      local px, py = NEAR.pos()
      if px then
        local ddx, ddy = pt.x - px, pt.y - py
        if ddx * ddx + ddy * ddy < HUD.AUTO_M * HUD.AUTO_M then HUD.finish(pt, now) end
      end
    end
  end
  if now - HUD.at < 300 then return end
  HUD.at = now
  local t = current_task()
  local want_hud = (t ~= nil) and (not ui.open) and S.prefs.dest_hud ~= false
  local want_auto = (t ~= nil) and (not ui.open) and S.prefs.auto_done == true and not D.effective_done(t.id) and not D.game_tracked[D.weapon_source[t.id] or t.id]
  if not want_hud and not want_auto then
    HUD.text = ""
    HUD.last_rect = nil
    HUD.prog_id, HUD.prog_at, HUD.progress = nil, nil, 0
    HUD.arrived_at, HUD.arrived_id = nil, nil
    return
  end
  local x, y = NEAR.pos()
  if not x then
    HUD.text = ""
    HUD.prog_id, HUD.prog_at, HUD.progress = nil, nil, 0
    HUD.arrived_at, HUD.arrived_id = nil, nil
    return
  end
  local dx, dy = t.x - x, t.y - y
  local d = math.sqrt(dx * dx + dy * dy)
  HUD.arrived = (d < HUD.ARRIVE_M)
  -- 记下这次「到达」从什么时候开始（换目的地或离开 30 米就重新计）
  if HUD.arrived then
    if HUD.arrived_id ~= t.id or not HUD.arrived_at then HUD.arrived_id, HUD.arrived_at = t.id, now end
  else
    HUD.arrived_id, HUD.arrived_at = nil, nil
  end
  local name = truncate(LOC.L_tname(t), 26)
  if want_hud then
    HUD.text = TF("当前目的地：%s", name) .. "  ·  " .. (HUD.arrived and T("已到达") or NEAR.dist(d))
  else
    HUD.text = ""
    HUD.last_rect = nil
  end
  -- 到达自动标记完成：20 米内连续停留 8 秒；进度条按帧在 HUD.draw 里画
  if want_auto and d < HUD.AUTO_M then
    if HUD.prog_id ~= t.id then HUD.prog_id, HUD.prog_at, HUD.progress = t.id, now, 0 end
    HUD.progress = math.max(0, math.min(1, (now - HUD.prog_at) / HUD.auto_ms()))
    if now - HUD.prog_at >= HUD.auto_ms() then HUD.finish(t, now) end
  else
    HUD.prog_id, HUD.prog_at, HUD.progress = nil, nil, 0
  end
  -- 到达目的地后 HUD 自己显示 10 秒就消失（不用设置；正在读秒填充时不收，等破泡结算；离开 30 米再回来会重新显示）
  if want_hud and HUD.arrived and not (HUD.prog_id and HUD.prog_at) and HUD.arrived_at and (now - HUD.arrived_at) >= HUD.HIDE_MS then
    -- 收起时在 HUD 原地放一圈小星星烟花（不放 √）
    if HUD.text ~= "" and HUD.last_rect then
      local lr = HUD.last_rect
      HUD.burst = { at = now, x = lr.x, y = lr.y, w = lr.w, h = lr.h, check = false }
    end
    HUD.text = ""
    HUD.last_rect = nil
  end
end
function HUD.draw()
  ensure_fonts()
  local ok, sw, sh = pcall(vh.screen)
  if not ok or not sw or not sh or sw <= 0 or sh <= 0 then sw, sh = 1920, 1080 end
  local H = V.host or 1
  -- 按 100% 面板的设计比例量出归一化尺寸（高低分屏观感一致），再除宿主系数 H
  local k0 = math.min(sw * 0.90 / DW, sh * 0.88 / DH)
  local ux = k0 / sw / H
  local uy = k0 / sh / H
  local asp = sh / sw
  local now = 0
  do local ok2, t2 = pcall(vh.ticks); if ok2 and type(t2) == "number" then now = t2 end end

  if HUD.text ~= "" then
    local fs_px = 13
    local w = (units(HUD.text) * fs_px + 34) * ux
    local h = 30 * uy
    local x = 0.5 / H - w / 2
    local y = 14 * uy
    local r = 15 * uy
    -- 进度按帧用当前时间直接算（HUD.tick 每 300ms 才更新一次状态，拿它画会一格一格跳）
    local prog = 0
    if HUD.prog_id and HUD.prog_at then
      prog = math.max(0, math.min(1, (now - HUD.prog_at) / HUD.auto_ms()))
    elseif (HUD.progress or 0) > 0 then
      prog = math.max(0, math.min(1, HUD.progress))
    end
    local filling = prog > 0
    -- 自动完成进度 = 药丸底色从左到右填充（不再单画一根条，免得压住文字）：
    -- 底是深色玻璃；填充是同色系 粉→洋红 的低透明渐变，圆角跟着药丸走；前沿一条细亮线，满格时淡出。
    -- 填充期间不切绿色「已到达」样式（绿字/绿框会和填充色打架），文字保持香槟色压在最上层。
    vh.draw.gradient(x, y, w, h, al(C.PINK, filling and 0x28 or 0x34), 0x1A1030E6, true, r, 0)
    if filling then
      local fw = w * prog
      -- 填充形状 = 整颗药丸被竖线 x+fw 裁出来的部分：先把绘制区裁到 [x, x+fw]，再在裁区里画整颗药丸大小的圆角填充，
      -- 这样左端圆角永远和 HUD 边框完全重合，进度再小也不会鼓出 HUD 框（不再用窄圆角矩形，避免圆角半径大于半宽时外溢）
      if fw >= 0.5 * ux then
        vh.draw.clip(x, y, fw, h)
        vh.draw.gradient(x, y, w, h, al(C.PINK, 0x66), al(C.MAGENTA, 0x3C), true, r, 0)
        -- 前沿亮线：贴在裁切边上，竖向范围跟着药丸左端圆角收进去，不超出 HUD
        local edge = math.min(1, (1 - prog) * 14)
        if edge > 0.03 then
          local inset = 0
          if fw < r then
            local dd = r - fw
            inset = r - math.sqrt(math.max(0, r * r - dd * dd))
          end
          local ew = math.min(2.4 * ux, fw)
          vh.draw.gradient(x + fw - ew, y + inset + 1.5 * uy, ew, h - 2 * inset - 3 * uy, al(C.CHAMP, math.floor(0xD0 * edge)), al(C.PINK, math.floor(0x30 * edge)), false, ew / 2, 0)
        end
        vh.draw.clip()
      end
    end
    local line_c, dot, txt_c
    if filling then
      line_c, dot, txt_c = al(C.PINK, 0xCC), C.PINK, C.CHAMP
    elseif HUD.arrived and S.prefs.auto_done ~= true then
      line_c, dot, txt_c = al(C.GREEN, 0xD0), C.GREEN, C.GREEN
    else
      line_c, dot, txt_c = al(C.PINK, 0x90), C.PINK, C.CHAMP
    end
    vh.draw.gradient(x, y, w, h, line_c, line_c, false, r, 1.2 * uy)
    vh.draw.gradient(x + 12 * ux, y + 10 * uy, 10 * ux, 10 * uy, dot, dot, false, 5 * uy, 0)
    vh.draw.text(HUD.text, x + w / 2 + 5 * ux, y + 7 * uy, fs_px * uy, txt_c, 1, FT.bold)
    HUD.last_rect = { x = x, y = y, w = w, h = h }
  end

  -- 完成特效：在 HUD 原地气泡破掉 + 同一位置弹出 √（白填黑描，对齐 GTA6 任务完成勾）
  local b = HUD.burst
  if b then
    local age = now - b.at
    if age < 0 or age > 2000 then
      HUD.burst = nil
    else
      local bw2, bh2 = b.w or 0.3, b.h or 0.04
      local cx, cy = b.x + bw2 / 2, b.y + bh2 / 2
      -- 1) 气泡本体：破之前先鼓一下、泛白（0–170ms）
      if age < 170 then
        local t = age / 170
        local gx, gy = 5 * ux * t, 3.5 * uy * t
        vh.draw.gradient(b.x - gx, b.y - gy, bw2 + gx * 2, bh2 + gy * 2, al(C.WHITE, math.floor(0x70 * (1 - t))), al(C.PINK, math.floor(0x3C * (1 - t))), true, bh2 / 2 + gy, 1.6 * uy)
      end
      -- 2) 药丸形水圈：沿着 HUD 的轮廓向外扩一圈再消失（0–430ms）
      do
        local t = math.max(0, math.min(1, age / 430))
        if t < 1 then
          local gx, gy = 28 * ux * t, 15 * uy * t
          local aa = math.floor(0xD0 * (1 - t) * (1 - t))
          vh.draw.gradient(b.x - gx, b.y - gy, bw2 + gx * 2, bh2 + gy * 2, al(C.PINK, aa), al(C.CHAMP, aa), true, bh2 / 2 + gy, (2.4 - 1.3 * t) * uy)
        end
      end
      -- 3) 圆形水波：从中心扩散的两圈（0–640ms）
      for k = 1, 2 do
        local dur = 460 + (k - 1) * 140
        local tt = math.max(0, math.min(1, (age - (k - 1) * 80) / dur))
        if tt > 0 and tt < 1 then
          local rr = (9 + 50 * tt) * uy
          local aa = math.floor(0xBE * (1 - tt) * (1 - tt))
          local col = (k == 1) and C.PINK or C.WHITE
          vh.draw.gradient(cx - rr * asp, cy - rr, 2 * rr * asp, 2 * rr, al(col, aa), al(col, aa), false, rr, (1.5 - 0.5 * (k - 1)) * uy)
        end
      end
      -- 4) 小水花：从 HUD 上下沿和左右两端溅出去的小水珠（带重力、淡出，0–780ms）
      local td = math.min(1, age / 780)
      if td < 1 then
        for i = 1, 12 do
          local px0, py0, vx, vy
          if i <= 3 then
            px0, py0 = b.x + bw2 * (0.16 + 0.09 * i), b.y
            vx, vy = -0.010 + 0.011 * i, -0.030 - 0.008 * (i % 2)
          elseif i <= 6 then
            px0, py0 = b.x + bw2 * (0.60 + 0.09 * (i - 3)), b.y + bh2
            vx, vy = -0.004 + 0.009 * (i - 3), 0.022 + 0.007 * (i % 2)
          elseif i <= 9 then
            px0, py0 = b.x, b.y + bh2 * (0.28 + 0.2 * (i - 6))
            vx, vy = -0.030 - 0.010 * (i % 2), -0.014 + 0.010 * (i - 6)
          else
            px0, py0 = b.x + bw2, b.y + bh2 * (0.28 + 0.2 * (i - 9))
            vx, vy = 0.030 + 0.010 * (i % 2), -0.014 + 0.010 * (i - 9)
          end
          local e = 1 - (1 - td) * (1 - td)
          local px = px0 + vx * e * 1.7
          local py = py0 + vy * e + 0.026 * td * td
          local rr = (1.5 + (i % 3) * 0.7) * uy * (1 - 0.45 * td)
          local aa = math.floor(0xE8 * (1 - td) * (1 - td))
          local col = (i % 3 == 0) and C.CHAMP or ((i % 3 == 1) and C.PINK or C.WHITE)
          vh.draw.gradient(px - rr * asp, py - rr, 2 * rr * asp, 2 * rr, al(col, aa), al(col, aa), false, rr, 0)
        end
      end
      -- 5) 小星星烟花：从 HUD 中心向外散开、边飞边淡，0.58 秒内全部消失（完成结算和 HUD 自动收起时都放）
      local t0 = 60
      local base = 25 * uy
      local cyc = cy + 0.08 * base
      if age >= t0 then
        local ts = (age - t0) / 520
        if ts < 1 then
          local e = 1 - (1 - ts) * (1 - ts)
          for i = 1, 14 do
            local ang = (i - 1) * (math.pi * 2 / 14) + 0.35 + (i % 3) * 0.11
            local spd = (i % 2 == 0) and 1.30 or 0.98
            local d0 = 0.30 * base
            local d1 = spd * base * (1.05 + 0.22 * (i % 3))
            local px = cx + math.cos(ang) * (d0 + (d1 - d0) * e) * asp
            local py = cyc + math.sin(ang) * (d0 + (d1 - d0) * e) + 0.20 * base * ts * ts
            local rr = base * (0.125 - 0.07 * ts) * ((i % 3 == 0) and 1.3 or 0.85)
            local sa = math.floor(0xE8 * (1 - ts) * (1 - ts))
            if sa > 4 then
              vh.draw.poly(HUD.star(px, py, rr, asp, ts * 1.5 + i * 0.7), al((i % 4 == 0) and C.CHAMP or C.WHITE, sa))
            end
          end
        end
      end
      -- 6) √：只在「到达自动标记完成」结算时弹出（过冲 → 停留 → 放大淡出）；HUD 到达后自动收起只放星星，不弹 √
      if b.check ~= false and age >= t0 then
        local tin = math.min(1, (age - t0) / 300)
        local c1, c3 = 1.70158, 2.70158
        local back = 1 + c3 * ((tin - 1) ^ 3) + c1 * ((tin - 1) ^ 2)
        local sc, alpha = math.max(0.05, back), 1
        if age < t0 + 110 then alpha = (age - t0) / 110 end
        local hold_end = 1250
        if age > hold_end then
          local to = math.min(1, (age - hold_end) / 420)
          sc = sc * (1 + 0.3 * to)
          alpha = 1 - to
        else
          sc = sc * (1 + 0.025 * math.sin((age - t0) / 140))
        end
        alpha = math.max(0, math.min(1, alpha))
        local aa = math.floor(0xFF * alpha)
        if aa > 0 then
          local ry = 25 * uy * sc
          local rx = ry * asp
          local ring = math.min(1, (age - t0) / 380)
          if ring < 1 then
            local rr = ry * (1.1 + 1.5 * ring)
            vh.draw.gradient(cx - rr * asp, cyc - rr, 2 * rr * asp, 2 * rr, al(C.WHITE, math.floor(0xA8 * (1 - ring))), al(C.WHITE, 0x00), false, rr, 1.2 * uy)
          end
          -- 勾 = 两条圆头手臂（短臂 左下→拐点，长臂 拐点→右上）：先黑描边（加宽 ow）再白填充
          local s_ = ry
          local hw = 0.21 * s_
          local ow = 0.15 * s_
          local ax, ay = -0.80 * s_, 0.00 * s_
          local ex, ey = -0.18 * s_, 0.60 * s_
          local lx2, ly2 = 0.86 * s_, -0.66 * s_
          local b1, b2, w1, w2 = {}, {}, {}, {}
          HUD.capsule(b1, ax, ay, ex, ey, hw + ow, asp, cx, cyc)
          HUD.capsule(b2, ex, ey, lx2, ly2, hw + ow, asp, cx, cyc)
          HUD.capsule(w1, ax, ay, ex, ey, hw, asp, cx, cyc)
          HUD.capsule(w2, ex, ey, lx2, ly2, hw, asp, cx, cyc)
          vh.draw.poly(b1, al(0x000000, aa))
          vh.draw.poly(b2, al(0x000000, aa))
          vh.draw.poly(w1, al(C.WHITE, aa))
          vh.draw.poly(w2, al(C.WHITE, aa))
        end
      end
    end
  end
end

local function draw_notice()
  if not ui.notice or ui.notice == "" then return end
  local now = (vh.ticks and vh.ticks()) or 0
  if now > ui.notice_until then
    ui.notice = ""
    return
  end
  local w = math.min(760, units(ui.notice) * 12 + 52)
  local x = (DW - w) / 2
  solid(x, 16, w, 34, 0x1A1030EE, 17)
  outline(x, 16, w, 34, al(C.PINK, 0x99), 17, 1.4)
  txt(ui.notice, DW / 2, 24, 12.5, C.CHAMP, 1, FT.bold)
end

local function draw_confirm()
  vh.draw.rect(0, 0, 1, 1, 0x06040CAA)
  local x, y, w, h = 350, 252, 480, 232
  grad(x, y, w, h, C.BG1, C.BG2, false, 20, 0)
  outline(x, y, w, h, al(C.PINK, 0xCC), 20, 1.6)
  txt(T("重置全部进度？"), x + 32, y + 30, 19, C.CHAMP, 0, FT.bold)
  draw_para(T("会清空全部完成记录，并清除当前目的地。此操作不能撤销。"), x + 32, y + 72, w - 64, y + h - 80, 12.5, C.TEXT2, FT.reg, 19)
  local by = y + h - 64
  grad(x + 32, by, 196, 40, C.PINK, C.ORANGE, true, 12, 0)
  txt(pl("a") .. " / " .. T("确认重置"), x + 32 + 98, by + 12, 13, C.WHITE, 1, FT.bold)
  solid(x + 244, by, 204, 40, 0xFFFFFF20, 12)
  txt(pl("b") .. " / Esc" .. T(" 取消"), x + 244 + 102, by + 12, 13, C.TEXT, 1, FT.reg)
  if hot(x + 32, by, 196, 40, function() do_reset() end, true) then
    outline(x + 32, by, 196, 40, 0xFFFFFFFF, 12, 2.0)
  end
  if hot(x + 244, by, 204, 40, function() ui.confirm = nil end, true) then
    outline(x + 244, by, 204, 40, al(C.PINK, 0xFF), 12, 2.0)
  end
end

local function draw()
  if not ui.open then return end
  ensure_fonts()
  layout()
  HITS = {}
  if not ui.layout_logged then
    ui.layout_logged = true
    vh.log(string.format("layout screen=%s sw=%.0f sh=%.0f ui=%d%% host=%d%% k=%.3f ox=%.1f oy=%.1f panel=%.0fx%.0f",
      tostring(V.raw), V.sw, V.sh, V.scale_pct(), V.host_pct(), V.k, V.ox, V.oy, DW * V.k, DH * V.k))
  end
  draw_backdrop()
  draw_header()
  draw_tabs()
  -- 列表 / 详情上的「离你多远」要玩家位置：隔一会儿取一次（带 TTL，不会每帧调 native）
  pcall(NEAR.where)
  if ui.view == "home" then draw_home()
  elseif ui.view == "bucket" then draw_bucket()
  elseif ui.view == "list" then draw_list(false)
  elseif ui.view == "search" then draw_list(true)
  elseif ui.view == "pick" then draw_pick()
  elseif ui.view == "settings" then draw_settings() end
  draw_footer()
  draw_notice()
  if ui.confirm then draw_confirm() end
  MOUSE.hover = find_hit(MOUSE.px, MOUSE.py)
  draw_mouse_cursor()
end

local draw_error_logged = false
local function draw_safe()
  local ok, err = pcall(draw)
  if not ok and not draw_error_logged then
    draw_error_logged = true
    vh.log("draw error: " .. tostring(err))
  end
end

-- ================= 输入 =================
local owner = nil
local prev_chord = false
local pad_prev = {}
local a_down_ticks = nil
local a_long = false
local a_view = nil
local a_swallow = false
-- 右摇杆滚动状态：rs_dir 为 -1 上 / 1 下 / 0 回中；左摇杆同理用 ls_dir
local rs_dir = 0
local rs_next = 0
local ls_dir = 0
local ls_next = 0
local RS_ON, RS_OFF = 0.58, 0.35
local RS_DELAY_MS, RS_REPEAT_MS = 380, 85
local RS_TRIGGER_ON = 0.5
local PAD_KEYS = { "a", "b", "x", "y", "lb", "rb", "lt", "rt", "up", "down", "left", "right", "start", "back", "ls", "rs" }

-- 摇杆一轴的迟滞判断：返回当前方向，以及这一帧是不是刚推入（首推走一格，按住由调用方连发）
function KB.stick(v, d)
  local out = 0
  if d == -1 then
    if v > RS_OFF then out = -1 end
  elseif d == 1 then
    if v < -RS_OFF then out = 1 end
  elseif v > RS_ON then
    out = -1
  elseif v < -RS_ON then
    out = 1
  end
  if out == 0 then return 0, false end
  return out, out ~= d
end

local function tick_now()
  local ok, t = pcall(vh.ticks)
  if ok and type(t) == "number" then return t end
  return os.time() * 1000
end

local function kp(name)
  local ok, r = pcall(vh.key_pressed, name)
  return ok and r
end

local function chord_held(pad, keys)
  if not pad then return false end
  for i = 1, #keys do
    if not pad[keys[i]] then return false end
  end
  return true
end

local function load_chord()
  local keys = nil
  local text = vh.read_file(CFG_FILE)
  if text and text ~= "" then
    local ok, cfg = pcall(vh.json.decode, text)
    if ok and type(cfg) == "table" then
      if type(cfg.pad_style) == "string" then PAD_STYLE_CFG = string.lower(cfg.pad_style) end
      if type(cfg.ui_scale) == "number" then V.ui = math.max(0.4, math.min(1, cfg.ui_scale)) end
      if type(cfg.host_scale) == "number" then
        local hs = cfg.host_scale
        if math.abs(hs - 1) < 0.02 then V.host = 1
        elseif math.abs(hs - 1.25) < 0.02 then V.host = 1.25
        elseif math.abs(hs - 1.5) < 0.02 then V.host = 1.5 end
      end
      if type(cfg.chord) == "string" then
        keys = {}
        for k in string.gmatch(cfg.chord, "[^+,%s]+") do
          keys[#keys + 1] = string.lower(k)
        end
      end
    end
  end
  if not keys or #keys == 0 then keys = { "rs", "left" } end
  return keys
end

local function pad_snap(pad)
  local s = {}
  if pad then
    for _, k in ipairs(PAD_KEYS) do
      if k == "lt" or k == "rt" then
        s[k] = tonumber(pad[k]) or 0
      else
        s[k] = pad[k] and true or false
      end
    end
  end
  return s
end

local function pad_any(pad)
  if not pad then return false end
  for _, k in ipairs(PAD_KEYS) do
    if k ~= "lt" and k ~= "rt" and pad[k] then return true end
  end
  if math.abs(pad.lx or 0) > 0.55 or math.abs(pad.ly or 0) > 0.55 then return true end
  if math.abs(pad.rx or 0) > 0.55 or math.abs(pad.ry or 0) > 0.55 then return true end
  if (pad.lt or 0) > 0.3 or (pad.rt or 0) > 0.3 then return true end
  return false
end

local function emit_panel_open(is_open)
  if vh.emit then pcall(vh.emit, EVENT_PANEL, { open = is_open and true or false }) end
end

local function open_panel()
  LOC.refresh_sys_lang()
  if ui.open then return end
  if not owner then
    local o, why = vh.input_owner(OWNER_NAME, OWNER_BLOCK)
    if not o then
      vh.log("input_owner failed: " .. tostring(why))
      pcall(vh.notify, T("无法接管输入：") .. tostring(why or T("被其他菜单占用")))
      return
    end
    owner = o
  end
  ui.open = true
  -- 面板关闭时插件会杀掉未完成的下载；重开时清掉旧的等待/失败标记，让条目重新尝试
  IMG.pending_id = nil
  IMG.pending_at = 0
  IMG.failed = {}
  pcall(vh.write_file, "img_req.txt", "")
  ui.gate = true
  ui.confirm = nil
  MOUSE.pl, MOUSE.pr = true, true
  MOUSE.wheel = 0
  MOUSE.ext_ok = false
  MOUSE.pending = {}
  MOUSE.seen_lc = nil
  MOUSE.seen_rc = nil
  if MOUSE.px < 0 or MOUSE.py < 0 or MOUSE.px > DW or MOUSE.py > DH then
    MOUSE.px, MOUSE.py = DW / 2, DH / 2
  end
  pad_prev = {}
  a_down_ticks = nil
  a_long = false
  a_swallow = false
  rs_dir = 0
  rs_next = 0
  ui.layout_logged = false
  ui.search_active = false
  ui.kb = false
  KB.reset_all()
  ime_clear_comp()
  ls_dir = 0
  ls_next = 0
  restore_ui()
  -- 重开定位：设了目的地时，直接进该条目所在列表页并选中它，不回到主界面；
  -- 没设目的地时完全按上次关闭时的界面恢复（列表页走 restore_ui 的 reset_focus：未选中、停在首页），
  -- 不再用「上次选过条目」兜底——否则排序后未选中关闭再开会莫名聚焦到旧条目。
  -- 上次停在「附近雷达」页时也不跳走——雷达页本身会显示目的地和详情，重开应回到雷达页。
  local jump_t = S.active and D.byid[S.active] or nil
  if jump_t and ui.view ~= "pick" and jump_t.gi and D.groups[jump_t.gi] then
    D.restore_destination_list(jump_t)
  end
  pcall(vh.perf, "reset")
  emit_panel_open(true)
  vh.log("panel open (" .. tostring(ui.view) .. ")")
end

local function close_panel(reason)
  if not ui.open and not owner then return end
  -- 打字打到一半直接关面板：也把当前搜索词（含还没上屏的拼音）记进最近搜索
  if ui.search_active then RECENT.push(search_text()) end
  ui.search_active = false
  ui.kb = false
  ime_clear_comp()
  snapshot_ui()
  save_state()
  if owner then pcall(vh.input_owner_close, owner); owner = nil end
  ui.open = false
  ui.gate = false
  ui.confirm = nil
  pad_prev = {}
  a_down_ticks = nil
  a_long = false
  a_swallow = false
  rs_dir = 0
  rs_next = 0
  ls_dir = 0
  ls_next = 0
  emit_panel_open(false)
  local okp, avg, most = pcall(vh.perf)
  if okp and type(avg) == "number" then
    vh.log(string.format("panel close (%s) perf avg=%.2fms most=%.2fms", tostring(reason), avg, tonumber(most) or 0))
  else
    vh.log("panel close (" .. tostring(reason) .. ")")
  end
end

local function handle_mouse()
  if not ui.open then
    MOUSE.pending = {}
    MOUSE.wheel = 0
    return
  end
  local now = tick_now()
  if MOUSE.ext_ok then
    local wx, wy = MOUSE.ext_x, MOUSE.ext_y
    local k = (V.k and V.k > 0) and V.k or 1
    -- 命中换算用布局画布（V.cw / V.ch），和 layout() 的居中基准一致
    local px = (wx * (V.cw or V.sw or 1920) - (V.ox or 0)) / k
    local py = (wy * (V.ch or V.sh or 1080) - (V.oy or 0)) / k
    if math.abs(px - MOUSE.px) > 1.0 or math.abs(py - MOUSE.py) > 1.0 then MOUSE.last_move_t = now end
    MOUSE.px, MOUSE.py = px, py
    MOUSE.active = (now - (MOUSE.last_move_t or 0)) < 3000
    MOUSE.hover = find_hit(px, py)
  end

  local w = MOUSE.wheel
  MOUSE.wheel = 0
  if w ~= 0 and not ui.confirm and not ui.search_active then
    local steps = math.max(1, math.min(10, math.floor(math.abs(w) / 120 + 0.5)))
    local dir = (w > 0) and "up" or "down"
    -- 滚轮停在右侧详情卡上且正文可滚：滚正文；其余情况滚列表
    local over_detail = DETAIL.scrollable()
      and MOUSE.px >= 524 and MOUSE.px <= 524 + 628 and MOUSE.py >= 174 and MOUSE.py <= 174 + 500
    if over_detail then
      DETAIL.scroll(steps * 48 * ((dir == "down") and 1 or -1))
    else
      for _ = 1, steps do move_action(dir) end
    end
  end

  local q = MOUSE.pending
  MOUSE.pending = {}
  for _, c in ipairs(q) do
    local k = (V.k and V.k > 0) and V.k or 1
    local cpx = (c.wx * (V.cw or V.sw or 1920) - (V.ox or 0)) / k
    local cpy = (c.wy * (V.ch or V.sh or 1080) - (V.oy or 0)) / k
    if c.btn == "r" then
      if ui.search_active then
        KB.leave()
      else
        if back_action() == "close" then close_panel("mouse right"); return end
      end
    elseif c.btn == "l" then
      if ui.search_active then
        local in_box = (cpx >= X0 and cpx <= X0 + 560 and cpy >= 110 and cpy <= 186)
        local bx = KB.box
        local in_kb = ui.kb and cpx >= bx.x and cpx <= bx.x + bx.w and cpy >= bx.y and cpy <= bx.y + bx.h
        -- 点在搜索框、候选条或虚拟键盘上：照常响应；点到别处：结束输入
        if not in_box and not in_kb then
          KB.leave()
        else
          local idx = find_hit(cpx, cpy)
          if idx > 0 and HITS[idx].fn then pcall(HITS[idx].fn) end
        end
      else
        local idx = find_hit(cpx, cpy)
        if idx > 0 and HITS[idx].fn then
          local ok, err = pcall(HITS[idx].fn)
          if not ok then vh.log("mouse action error: " .. tostring(err)) end
        end
      end
    end
    if not ui.open then break end
  end
end

local function handle_pad(pad)
  if ui.gate then
    if not pad_any(pad) then ui.gate = false end
    rs_dir = 0
    ls_dir = 0
    KB.rx_dir, KB.lx_dir = 0, 0
    return
  end
  if not pad then return end
  local now = tick_now()
  local pr = pad_prev or {}
  local typing = ui.search_active
  -- 方向键 / 摇杆：虚拟键盘打开时走键盘焦点，正在用键盘打字时不动，其余走列表
  local function nav(dir)
    if typing then
      if ui.kb then KB.move(dir) end
      return
    end
    move_action(dir)
  end
  if typing then
    KB.keys(pad, pr)
  else
    if pad.lb and not pr.lb then switch_tab(-1) end
    if pad.rb and not pr.rb then switch_tab(1) end
    if pad.x and not pr.x and not ui.confirm then act_search(true) end
    if pad.back and not pr.back and ui.view == "list" then NEAR.toggle_sort() end
    if pad.y and not pr.y and not ui.confirm and ui.view == "pick" then NEAR.open_focused() end
  end
  if pad.up and not pr.up then nav("up") end
  if pad.down and not pr.down then nav("down") end
  if pad.left and not pr.left then nav("left") end
  if pad.right and not pr.right then nav("right") end
  if not typing then
    if (pad.lt or 0) > RS_TRIGGER_ON and (pr.lt or 0) <= RS_TRIGGER_ON then jump_action("top") end
    if (pad.rt or 0) > RS_TRIGGER_ON and (pr.rt or 0) <= RS_TRIGGER_ON then jump_action("bottom") end
  end
  -- 右摇杆上下：只滚右侧详情正文（列表移动交给左摇杆/十字键）；不能滚时什么都不做；
  -- 例外：手柄虚拟键盘打开时右摇杆继续挪键盘焦点（那时右侧是键盘，没有详情卡）
  local function rnav(dir)
    if DETAIL.scroll(dir == "down" and 60 or -60) then return end
    if typing and ui.kb then KB.move(dir) end
  end
  local ry = pad.ry or 0
  local rdir = 0
  if rs_dir == -1 then
    if ry > RS_OFF then rdir = -1 end
  elseif rs_dir == 1 then
    if ry < -RS_OFF then rdir = 1 end
  elseif ry > RS_ON then
    rdir = -1
  elseif ry < -RS_ON then
    rdir = 1
  end
  if rdir == 0 then
    rs_dir = 0
  elseif rdir ~= rs_dir then
    rs_dir = rdir
    rs_next = now + RS_DELAY_MS
    rnav(rdir < 0 and "up" or "down")
  elseif now >= rs_next then
    rs_next = now + RS_REPEAT_MS
    rnav(rdir < 0 and "up" or "down")
  end
  -- 左摇杆上下：与右摇杆同逻辑（推一下一格，按住连滚，带迟滞）
  local ly = pad.ly or 0
  local ldir = 0
  if ls_dir == -1 then
    if ly > RS_OFF then ldir = -1 end
  elseif ls_dir == 1 then
    if ly < -RS_OFF then ldir = 1 end
  elseif ly > RS_ON then
    ldir = -1
  elseif ly < -RS_ON then
    ldir = 1
  end
  if ldir == 0 then
    ls_dir = 0
  elseif ldir ~= ls_dir then
    ls_dir = ldir
    ls_next = now + RS_DELAY_MS
    nav(ldir < 0 and "up" or "down")
  elseif now >= ls_next then
    ls_next = now + RS_REPEAT_MS
    nav(ldir < 0 and "up" or "down")
  end
  -- 摇杆左右：只在虚拟键盘上用来换键位（同上下一样带迟滞；水平轴右为正，和 KB.stick 的方向相反）
  if typing and ui.kb then
    local rx = pad.rx or 0
    local nd, fire = KB.stick(rx, KB.rx_dir)
    if fire then
      KB.rx_dir = nd; KB.rx_next = now + RS_DELAY_MS; KB.move(nd < 0 and "right" or "left")
    elseif nd == 0 then
      KB.rx_dir = 0
    elseif now >= KB.rx_next then
      KB.rx_next = now + RS_REPEAT_MS; KB.move(nd < 0 and "right" or "left")
    end
    local lx = pad.lx or 0
    nd, fire = KB.stick(lx, KB.lx_dir)
    if fire then
      KB.lx_dir = nd; KB.lx_next = now + RS_DELAY_MS; KB.move(nd < 0 and "right" or "left")
    elseif nd == 0 then
      KB.lx_dir = 0
    elseif now >= KB.lx_next then
      KB.lx_next = now + RS_REPEAT_MS; KB.move(nd < 0 and "right" or "left")
    end
  else
    KB.rx_dir, KB.lx_dir = 0, 0
  end
  if pad.b and not pr.b then
    if typing then
      KB.leave()
    elseif back_action() == "close" then
      close_panel("b")
    end
  end
  -- 附近列表里按着 A 的那一条（按下时记下，长按 / 短按都认它）；列表页顶部芯片聚焦时 A 走 confirm_action
  local nt = NEAR.focus_item()
  local chip_row = (ui.view == "list" and (ui.chip_focus or 0) > 0)
  local held = a_swallow or KB.a_typing
  local in_list = ((ui.view == "list" or ui.view == "search") and not chip_row) or (nt ~= nil)
  if pad.a then
    if held then
      -- 这次按压用在输入 / 进入下级 / 切换 / 弹窗上，按住到松开期间不再触发列表的短按/长按
    elseif in_list and not ui.confirm then
      if not a_down_ticks then
        a_down_ticks = now
        a_long = false
        a_view = ui.view
        NEAR.a_id = nt and nt.id or nil
      end
      if not a_long and a_down_ticks and (now - a_down_ticks) >= 520 then
        a_long = true
        local nt2 = (ui.view == "pick") and NEAR.a_id and D.byid[NEAR.a_id] or nil
        if ui.view == "list" or ui.view == "search" then
          toggle_done(focused_task())
        elseif nt2 then
          NEAR.toggle_done(nt2)
        end
      end
    elseif not pr.a then
      a_swallow = true
      if ui.confirm then
        if ui.confirm == "reset" then do_reset() end
      else
        confirm_action()
      end
    end
  else
    if held then
      a_swallow = false
      KB.a_typing = false
      a_down_ticks = nil
      a_long = false
    elseif a_down_ticks then
      local was_long = a_long
      local view = a_view
      a_down_ticks = nil
      a_long = false
      local nt2 = (ui.view == "pick") and view == ui.view and not ui.confirm and not was_long and NEAR.a_id and D.byid[NEAR.a_id] or nil
      if not was_long and not ui.confirm and view == ui.view then
        if ui.view == "list" or ui.view == "search" then
          -- 搜索页空输入、手柄选中了最近搜索：短按 A 是重搜，不是设目的地
          if ui.view == "search" and (ui.recent_focus or 0) > 0 and #current_list() == 0 then
            RECENT.run(ui.recent_focus)
          else
            confirm_action()
          end
        elseif nt2 then
          NEAR.set_dest(nt2)
        end
      end
      NEAR.a_id = nil
    end
  end
end

local SEARCH_LETTERS = {}
for c in ("ABCDEFGHIJKLMNOPQRSTUVWXYZ"):gmatch(".") do
  SEARCH_LETTERS[#SEARCH_LETTERS + 1] = c
end
local SEARCH_DIGITS = {}
for c in ("0123456789"):gmatch(".") do
  SEARCH_DIGITS[#SEARCH_DIGITS + 1] = c
end

local function ctrl_down()
  local ok, r = pcall(vh.key_down, "0x11")
  return ok and r
end

-- 结束输入但不动拼音（键盘回车 / Esc 用，拼音由调用方决定留不留）
function KB.off()
  ui.search_active = false
  ui.kb = false
  KB.in_cand = false
  RECENT.push(ui.search_q)
end

local function handle_search_keys()
  -- Ctrl 按着时只认 Ctrl+V，避免 Ctrl+A 之类误当作输入字母
  if ctrl_down() then
    if kp("V") then paste_clipboard() end
    return
  end
  if is_en() then
    if kp("RETURN") then KB.off(); return end
    if kp("ESCAPE") then
      KB.off()
      if (ui.search_q or "") == "" then open_tab(ui.search_back_tab or "home") end
      return
    end
    local sq = ui.search_q or ""
    local nq = sq
    if kp("BACK") then
      if #sq > 0 then nq = utf8_drop_last(sq) end
    else
      for _, k in ipairs(SEARCH_LETTERS) do if kp(k) then nq = nq .. string.lower(k) end end
      if #nq < 80 then
        if kp("SPACE") then nq = nq .. " " end
        for _, k in ipairs(SEARCH_DIGITS) do if kp(k) then nq = nq .. k end end
      end
    end
    if #nq > 80 then nq = string.sub(nq, 1, 80) end
    if nq ~= sq then ui.search_q = nq; run_search() end
    return
  end
  local comp = ui.search_comp or ""
  local cands = ui.search_cands or {}
  if kp("RETURN") then
    if comp ~= "" then ime_flush_comp(false) end
    KB.off()
    return
  end
  if kp("ESCAPE") then
    if comp ~= "" then
      ime_clear_comp()
      run_search()
      return
    end
    KB.off()
    if (ui.search_q or "") == "" then open_tab(ui.search_back_tab or "home") end
    return
  end
  if kp("BACK") then
    if comp ~= "" then
      ui.search_comp = string.sub(comp, 1, -2)
      ime_refresh()
      run_search()
      return
    end
    local q = ui.search_q or ""
    if q ~= "" then
      ui.search_q = utf8_drop_last(q)
      run_search()
    else
      KB.off()
      open_tab(ui.search_back_tab or "home")
    end
    return
  end
  -- 有拼音串时：左右/Tab 换候选，空格选当前，数字键直接选对应候选
  if comp ~= "" then
    if #cands > 0 then
      if kp("SPACE") then ime_commit(ui.search_sel or 1) return end
      for i = 1, #cands do
        if kp(tostring(i)) then ime_commit(i) return end
      end
      if kp("LEFT") then
        ui.search_sel = ((ui.search_sel or 1) - 2) % #cands + 1
        return
      end
      if kp("RIGHT") or kp("TAB") then
        ui.search_sel = (ui.search_sel or 1) % #cands + 1
        return
      end
    elseif kp("SPACE") then
      ime_flush_comp(true)
      return
    end
  end
  -- 字母加入拼音串；没有拼音时数字和空格直接进搜索词
  local changed = false
  for _, k in ipairs(SEARCH_LETTERS) do
    if #comp < 40 and kp(k) then comp = comp .. string.lower(k); changed = true end
  end
  if changed then
    ui.search_comp = comp
    ime_refresh()
    run_search()
    return
  end
  if comp == "" then
    local sq = ui.search_q or ""
    if #sq < 60 then
      if kp("SPACE") then
        ui.search_q = sq .. " "
        run_search()
        return
      end
      for _, k in ipairs(SEARCH_DIGITS) do
        if kp(k) then
          ui.search_q = sq .. k
          run_search()
          return
        end
      end
    end
  end
end

local function handle_keys()
  if kp(TOGGLE_KEY) then
    close_panel("key")
    return
  end
  if ui.confirm then
    if kp("RETURN") or kp("SPACE") then do_reset() end
    if kp("BACK") or kp("ESCAPE") then ui.confirm = nil end
    return
  end
  if ctrl_down() then
    if kp("V") then paste_clipboard() end
    -- Ctrl+↑/↓：滚右侧详情正文（PgUp 是面板开关，所以上滚用它）
    if DETAIL.scrollable() then
      if kp("DOWN") then DETAIL.scroll(60) end
      if kp("UP") then DETAIL.scroll(-60) end
    end
    return
  end
  if ui.view == "search" and ui.search_active then
    handle_search_keys()
    return
  end
  -- 界面缩放：小键盘 -/+ 或主键盘 -/= 都行（没有小键盘的键盘也能调；面板被裁切时用）
  if kp("SUBTRACT") or kp("0xBD") then notice(TF("界面缩放：%d%%", V.scale_step(1))) end
  if kp("ADD") or kp("0xBB") then notice(TF("界面缩放：%d%%", V.scale_step(-1))) end
  -- 方向键 / WASD 都能移动焦点（WASD 对左手更顺手；搜索输入状态在上面已经提前返回，不会把 wasd 当移动）
  if kp("UP") or kp("W") then move_action("up") end
  if kp("DOWN") or kp("S") then move_action("down") end
  if kp("LEFT") or kp("A") then move_action("left") end
  if kp("RIGHT") or kp("D") then move_action("right") end
  -- 跳头尾：Home/End 太远，T（Top）/ B（Bottom）就在左手边
  if kp("HOME") or kp("T") then jump_action("top") end
  if kp("END") or kp("B") then jump_action("bottom") end
  if kp("BACK") or kp("ESCAPE") then
    if back_action() == "close" then close_panel("key") end
    return
  end
  if kp("RETURN") then confirm_action() end
  if kp("SPACE") then space_action() end
  if kp("R") then act_random() end
  if kp("Y") and ui.view == "pick" and not ui.confirm then NEAR.open_focused() end
  -- F 或 /（主键盘斜杠、小键盘除号）直接进搜索；面板关着时 / 也能直接呼出搜索（见 on_frame）
  if kp("F") or kp("DIVIDE") or kp("0xBF") then act_search(); return end
  -- 搜索页空输入：数字键 1-6 重搜对应的最近搜索
  if RECENT.visible() then
    for i = 1, math.min(RECENT.SHOW, #RECENT.list()) do
      if kp(tostring(i)) then RECENT.run(i); return end
    end
  end
  if kp("G") then NEAR.toggle_sort() end
  -- 详情正文可滚时：PgDn 下滚（上滚用 Ctrl+↑，见上）
  if DETAIL.scrollable() and (kp("PAGEDOWN") or kp("NEXT")) then DETAIL.scroll(80) end
  if kp("Q") then switch_tab(-1) end
  if kp("E") then switch_tab(1) end
end

-- ================= 启动 =================
math.randomseed(os.time())
ensure_fonts()
local data_ok = load_data()
if data_ok then
  load_progress()
  compute_counts()
end
chord_keys = load_chord()
pcall(apply_destination)

vh.every(2000, function()
  pcall(refine_marker)
end)

-- 保活：插件重载或错过一次事件时，每秒补发一次面板状态，宿主插件据此更新保留开关
vh.every(1000, function()
  emit_panel_open(ui.open)
end)

vh.after(1500, function()
  if data_ok and S.active then
    last_key = nil
    pcall(apply_destination)
  end
end)

vh.on_unload(function(reason)
  if ui.open then
    pcall(function() snapshot_ui(); save_state() end)
  end
  if owner then
    pcall(vh.input_owner_close, owner)
    owner = nil
  end
  ui.open = false
  emit_panel_open(false)
  vh.log("content map unloaded (" .. tostring(reason) .. ")")
end)

local function handle_chord(pad)
  local held = chord_held(pad, chord_keys)
  -- 呼出组合是开关：面板关着时呼出，开着时隐藏。
  -- 在 handle_pad 之前调用，抢先于方向键的滚动，避免 ↓ 被面板吃掉。
  if held and not prev_chord then
    if ui.open then
      close_panel("chord")
    else
      open_panel()
    end
  end
  prev_chord = held
end

if vh.on then
  pcall(vh.on, "gta6map:mouse", function(_, val)
    local t = val
    if type(t) == "string" and vh.json then
      local ok, d = pcall(vh.json.decode, t)
      if ok then t = d end
    end
    if type(t) == "table" then
      local wx, wy = tonumber(t.x) or 0, tonumber(t.y) or 0
      MOUSE.ext_x, MOUSE.ext_y = wx, wy
      MOUSE.ext_l = (tonumber(t.l) == 1)
      MOUSE.ext_r = (tonumber(t.r) == 1)
      local d = tonumber(t.d) or 0
      if d ~= 0 then MOUSE.wheel = MOUSE.wheel + d end
      local lc, rc = tonumber(t.lc), tonumber(t.rc)
      if lc then
        if MOUSE.seen_lc and lc ~= MOUSE.seen_lc then
          MOUSE.pending[#MOUSE.pending + 1] = { wx = wx, wy = wy, btn = "l" }
        end
        MOUSE.seen_lc = lc
      end
      if rc then
        if MOUSE.seen_rc and rc ~= MOUSE.seen_rc then
          MOUSE.pending[#MOUSE.pending + 1] = { wx = wx, wy = wy, btn = "r" }
        end
        MOUSE.seen_rc = rc
      end
      MOUSE.ext_t = tick_now()
      MOUSE.ext_ok = true
    end
  end)
end

local input_err_logged = false
local mouse_err_logged = false
vh.on_frame(function()
  if data_ok then D.poll_auto_progress() end
  local pad = vh.pad()
  if pad and type(pad.kind) == "string" and pad.kind ~= "" and pad.kind ~= PAD_KIND then
    PAD_KIND = pad.kind
    vh.log("pad kind -> " .. tostring(pad.kind))
  end
  handle_chord(pad)

  if ui.open then
    if not (vh.asking and vh.asking()) then
      local okm, errm = pcall(handle_mouse)
      if not okm and not mouse_err_logged then
        mouse_err_logged = true
        vh.log("mouse error: " .. tostring(errm))
      end
      local okp, errp = pcall(handle_pad, pad)
      if not okp and not input_err_logged then
        input_err_logged = true
        vh.log("pad error: " .. tostring(errp))
      end
      local okk, errk = pcall(handle_keys)
      if not okk and not input_err_logged then
        input_err_logged = true
        vh.log("key error: " .. tostring(errk))
      end
      -- 面板开着时隔一会儿取一次玩家位置（列表 / 详情上的「离你多远」用），停在附近雷达页时挪远了才重排
      pcall(NEAR.where)
      if ui.view == "pick" then pcall(NEAR.autorefresh) end
    end
    pcall(vh.block_input, "keyboard")
    pcall(vh.block_input, "pad")
    pcall(vh.block_input, "mouse")
    draw_safe()
  else
    -- /（主键盘斜杠、小键盘除号）：面板关着时直接呼出搜索
    local slash = kp("DIVIDE") or kp("0xBF")
    if kp(TOGGLE_KEY) or slash then
      open_panel()
      if slash and ui.open then act_search() end
    end
    -- 面板关着：目的地悬浮条（每 300 ms 取一次位置，没有目的地时什么都不画）
    pcall(HUD.tick)
    pcall(HUD.draw)
  end
  pad_prev = pad_snap(pad)
end)

-- 自检钩子：panel_cfg.json 里加 "debug_open_ms": 4000，加载后自动开面板几秒并打性能日志
-- （包成函数：主块顶层 local 已接近 200 上限，不能再在顶层块里声明 local）
local function debug_selfcheck()
  local auto_ms = 0
  local text = vh.read_file(CFG_FILE)
  if text and text ~= "" then
    local ok, cfg = pcall(vh.json.decode, text)
    if ok and type(cfg) == "table" and type(cfg.debug_open_ms) == "number" then auto_ms = cfg.debug_open_ms end
  end
  if auto_ms > 0 and data_ok then
    local step = math.max(400, math.floor(auto_ms / 8))
    local at = 600
    vh.after(at, function()
      if not ui.open then open_panel() end
    end)
    local function next_step(fn)
      at = at + step
      vh.after(at, fn)
    end
    next_step(function() open_bucket("collectible") end)
    next_step(function()
      local gs = D.bucket_groups["collectible"] or {}
      ui.bucket_focus = math.min(#gs, 8)
      if gs[2] then open_group(gs[2], "bucket") end
    end)
    next_step(function()
      local t = focused_task()
      if t then toggle_done(t); toggle_done(t) end
    end)
    next_step(function()
      ui.search_q = "卡"
      run_search()
    end)
    next_step(function()
      open_settings()
      ui.settings_focus = #settings_rows()
      ui.confirm = "reset"
    end)
    next_step(function()
      ui.confirm = nil
      open_home()
    end)
    vh.after(at + step, function()
      if ui.open then close_panel("debug") end
    end)
  end
end
debug_selfcheck()

if data_ok then
  vh.log(string.format("content map lua ready: %d tasks, %d groups, %d done", D.total, #D.groups, D.total_done))
else
  vh.log("content map lua: data not loaded")
end

