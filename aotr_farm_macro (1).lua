-- AOTR Farm (dùng macro đã ghi bằng Recorder)
-- Tạo mission: Topbar Gear_Up > PLAY > Missions > bấm ">" tới rank cao nhất > CREATE > MODIFIERS > (bật modifier) > BACK > KICK người lạ > START
-- Nếu rank cao nhất không tạo được thì tự bấm "<" lùi 1 nấc rồi thử CREATE lại.
-- Sau mỗi mission bấm "Tạo lại"; đủ 10 mission thì chờ 3 giây rồi LEAVE về menu và tạo mission mới, lặp lại mãi.
-- Chạy nền: kick người chơi vừa vào ngay lập tức + tự bấm YES khi hiện "Are you still playing?"

-- Chờ game tải xong (auto execute / sau teleport script thường chạy quá sớm)
if not game:IsLoaded() then
    game.Loaded:Wait()
end

local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
-- Một số executor (vd Delta) chặn vài service -> không để cả script chết theo
local function service(name)
    local ok, s = pcall(game.GetService, game, name)
    return ok and s or nil
end
local VIM = service("VirtualInputManager")
local VirtualUser = service("VirtualUser")

-- Thông báo góc màn hình để biết script chạy tới đâu
local function notify(text)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", { Title = "AOTR", Text = tostring(text), Duration = 8 })
    end)
end
notify("Đang tải script...")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
while not player do
    task.wait(0.1)
    player = Players.LocalPlayer
end
player:WaitForChild("PlayerGui")

-- Chạy lại script = thay bản cũ (không còn bị chặn im lặng)
local env = getgenv()
local SESSION = (env.AOTR_SESSION or 0) + 1
env.AOTR_SESSION = SESSION
if env.AOTR_CLEANUP then
    pcall(env.AOTR_CLEANUP)
end
local connections = {}
local menuGui
env.AOTR_CLEANUP = function()
    for _, c in ipairs(connections) do
        c:Disconnect()
    end
    if menuGui then
        menuGui:Destroy()
    end
end

-- ======================= CẤU HÌNH =======================
local CONFIG = {
    MissionsPerCycle = 10,

    -- (Tùy chọn) PlaceId của sảnh/menu. Để 0 thì chỉ dựa vào giao diện.
    -- Điền vào sẽ an toàn hơn: script chỉ tạo mission khi đang ở đúng PlaceId này.
    LobbyPlaceId = 0,

    -- Nút dùng để nhận biết đang ở menu chính (tab Gear_Up trên Topbar)
    LOBBY_MARK = { "Interface", "Topbar", "Main", "Categories", "Gear_Up", "Interact" },

    -- Màn hình kết thúc mission (tìm theo chữ, viết thường)
    EndKeywords = { "mission complete", "mission completed", "victory", "mission failed", "defeat" },
    -- Nút "Tạo lại"
    RetryTexts = { "tạo lại", "recreate", "re-create", "retry", "replay", "play again" },
    -- Đường dẫn nút LEAVE (lấy từ macro bạn ghi)
    LeavePath = { "Interface", "Rewards", "Main", "Info", "Main", "Buttons", "Leave_2" },
    -- Chữ dự phòng nếu không thấy theo đường dẫn
    LeaveTexts = { "trở về menu", "về menu", "return to menu", "return to lobby", "rời khỏi phòng", "rời khỏi", "leave room" },

    Tick = 0.5,

    FullCheckDump = false, -- true = ghi MỌI giá trị vào aotr_check.txt khi kiểm tra shadow ban (chậm hơn)

    -- Thời gian chờ (giây). Tốc độ tạo mission nằm ở phần STEPS bên dưới.
    LeaveDelay = 3,       -- đủ mission thì chờ bấy nhiêu giây rồi mới bấm LEAVE (không nhanh quá, không quá 5 giây)
    LobbyDelay = 2,       -- ở menu bao lâu thì bắt đầu tạo mission
}

-- Các bước tạo mission, lấy đúng thứ tự và thời gian chờ từ macro mới nhất bạn ghi
-- d = chờ trước khi bấm, crit = bước bắt buộc (thiếu thì dừng)
local STEPS = {}

local function add(label, d, path, opts)
    local step = { label = label, d = d, path = path, crit = true }
    for k, v in pairs(opts or {}) do
        step[k] = v
    end
    table.insert(STEPS, step)
end

local function topbar(name)
    return { "Interface", "Topbar", "Main", "Categories", name, "Interact" }
end

add("Gear_Up", 0.15, topbar("Gear_Up"), { id = "gearup" })
add("PLAY", 0.25, { "Interface", "Gear_Up", "Mission", "Main", "Interact" }, { text = "PLAY", id = "play" })
add("Missions", 0.25, { "Interface", "Missions", "Prompt", "Selection", "Missions", "Interact" }, { id = "missions" })

-- Nút độ khó: ">" tăng, "<" giảm; NOTIFY = bảng thông báo cần đóng
local DIFF_ROOT = { "Interface", "Missions", "Missions", "Main", "Info", "Main", "Difficulty" }
local FORWARD = { "Interface", "Missions", "Missions", "Main", "Info", "Main", "Difficulty", "Forward_Missions" }
-- Đường dẫn nút "<" đoán theo tên nút ">" ; nếu sai script vẫn tìm theo chữ "<"
local BACKWARD = { "Interface", "Missions", "Missions", "Main", "Info", "Main", "Difficulty", "Backward_Missions" }
local NOTIFY = { "Interface", "Notify", "Interact" }
local MODIFY_PATH = { "Interface", "Missions", "Info", "Main", "Info", "Main", "Info_Buttons", "Modify" }

-- Bấm ">" tới khi hết nấc độ khó (xử lý ở pressMaxDifficulty bên dưới)
add("Độ khó MAX", 0.15, FORWARD, { special = "maxdiff", id = "maxdiff" })

-- Bấm CREATE; nếu không tạo được thì lùi độ khó (xử lý ở pressCreate bên dưới)
add("CREATE", 0.2, { "Interface", "Missions", "Missions", "Main", "Info", "Main", "Buttons", "Creation_Missions" },
    { text = "CREATE", special = "create", timeout = 3, id = "create" })
add("MODIFIERS", 0.3, MODIFY_PATH, { text = "MODIFIERS", id = "modbtn" })

-- Danh sách modifier cần bật (đúng thứ tự trong macro). Xử lý ở pressModifiers bên dưới
local MODIFIERS = {
    "No Perks", "No Skills", "No Memories", "Nightmare", "Oddball", "Injury Prone",
    "Chronic Injuries", "Fog", "Glass Cannon", "Time Trial", "Fatigue", "Evolution",
}
add("Chọn modifier", 0.1, nil, { special = "mods", crit = false, id = "mods" })

add("BACK", 0.4, { "Interface", "Missions", "Info", "Main", "Info", "Modifiers", "Modifiers_Buttons", "Modifiers_Return" }, { text = "BACK", id = "back" })
-- KICK hết người chơi khác trước khi START (xử lý ở pressKick / pressStart bên dưới)
add("KICK", 0.1, nil, { special = "kick", crit = false, id = "kick" })
add("START", 0.6, { "Interface", "Missions", "Info", "Main", "Info", "Main", "Info_Buttons", "Begin" },
    { text = "START", id = "start", special = "start" })

-- Tra nhanh vị trí bước theo id (dùng khi làm tiếp bước đang dở)
local STEP_INDEX = {}
for i, st in ipairs(STEPS) do
    if st.id then
        STEP_INDEX[st.id] = i
    end
end

-- ======================= TIỆN ÍCH =======================
local statusLabel
local logLines = {}
local autoEnabled = true
local creating = false
local nextCreate = 0
local firstCreateDone = false -- đã chạy xong lần tạo mission đầu (để check shadow ban sau)

local function log(...)
    local parts = {}
    for _, v in ipairs({ ... }) do
        table.insert(parts, tostring(v))
    end
    local msg = table.concat(parts, " ")
    print("[AOTR-Farm]", msg)
    table.insert(logLines, msg)
    while #logLines > 5 do
        table.remove(logLines, 1)
    end
    if statusLabel then
        statusLabel.Text = table.concat(logLines, "\n")
    end
end

local function trim(s)
    return (string.lower(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function containsAny(text, list)
    text = string.lower(text or "")
    for _, kw in ipairs(list) do
        if string.find(text, kw, 1, true) then
            return true
        end
    end
    return false
end

local function visible(o)
    local c = o
    while c and c ~= game do
        if c:IsA("GuiObject") and not c.Visible then
            return false
        end
        if c:IsA("ScreenGui") and not c.Enabled then
            return false
        end
        c = c.Parent
    end
    return true
end

local function textOf(o)
    if (o:IsA("TextButton") or o:IsA("TextLabel")) and o.Text ~= "" then
        return o.Text
    end
    for _, d in ipairs(o:GetDescendants()) do
        if d:IsA("TextLabel") and d.Text ~= "" then
            return d.Text
        end
    end
    return ""
end

local function playerGui()
    return player:FindFirstChild("PlayerGui")
end

local function isButton(o)
    return o ~= nil and (o:IsA("TextButton") or o:IsA("ImageButton"))
end

-- Nút đang hiện THẬT trên màn hình (không chỉ Visible=true): có kích thước, nằm trong khung hình, không bị ẩn bằng độ trong suốt
local function shown(o)
    if not (isButton(o) and visible(o)) then
        return false
    end
    if o.AbsoluteSize.X <= 0 or o.AbsoluteSize.Y <= 0 then
        return false
    end
    local cam = workspace.CurrentCamera
    if cam then
        local c = o.AbsolutePosition + o.AbsoluteSize / 2
        local v = cam.ViewportSize
        if c.X < 0 or c.Y < 0 or c.X > v.X or c.Y > v.Y then
            return false
        end
    end
    local a = o.Parent
    while a and a ~= game do
        if a:IsA("CanvasGroup") and a.GroupTransparency >= 0.99 then
            return false
        end
        a = a.Parent
    end
    return true
end

local function findByPath(path)
    local cur = playerGui()
    for _, n in ipairs(path) do
        if not cur then
            return nil
        end
        cur = cur:FindFirstChild(n)
    end
    return cur
end

-- Bỏ qua các nút thuộc menu của chính script
local function isOwn(o)
    return menuGui ~= nil and o:IsDescendantOf(menuGui)
end

local function findByExactText(text)
    if trim(text) == "" then
        return nil
    end
    local pg = playerGui()
    if not pg then
        return nil
    end
    for _, d in ipairs(pg:GetDescendants()) do
        if isButton(d) and not isOwn(d) and visible(d) and trim(textOf(d)) == trim(text) then
            return d
        end
    end
    return nil
end

local function findButtonByText(texts)
    local pg = playerGui()
    if not pg then
        return nil
    end
    for _, d in ipairs(pg:GetDescendants()) do
        if isButton(d) and not isOwn(d) and visible(d) then
            local t = textOf(d)
            if t ~= "" and containsAny(t, texts) then
                return d
            end
        end
    end
    return nil
end

local function findLeaveButton()
    local b = findByPath(CONFIG.LeavePath)
    if isButton(b) and visible(b) then
        return b
    end
    return findByExactText("LEAVE") or findButtonByText(CONFIG.LeaveTexts)
end

-- ======================= KIỂM TRA SHADOW BAN =======================
-- Chỉ ĐỌC dữ liệu game gửi về máy bạn. Không thấy cờ KHÔNG có nghĩa là acc an toàn.
local banStatus = "⏳ chưa kiểm tra"
local BAN_KEYS = { "shadowban", "shadowed", "isbanned", "banned", "blacklist", "flagged", "exploiter", "cheater" }

local function isBanKey(name)
    local n = string.lower(tostring(name)):gsub("[^a-z]", "")
    return containsAny(n, BAN_KEYS)
end

local banConclusive = false -- đã thấy cờ rõ ràng (bật hoặc tắt) chưa
local checking = false

local function checkBan()
    local report, flagged, clean, hints = {}, nil, nil, 0
    local FULL = CONFIG.FullCheckDump

    -- mine = dữ liệu thuộc về acc của bạn (mới được dùng để kết luận)
    -- Chỉ ghép đường dẫn/ghi dòng khi mục đó đáng chú ý (hoặc bật FullCheckDump) -> nhanh hơn nhiều
    local function consider(o, key, value, mine)
        local keyHit = isBanKey(key)
        local valHit = (not keyHit) and type(value) == "string" and isBanKey(value)
        if not (keyHit or valHit or FULL) then
            return
        end
        local where = o:GetFullName()
        local own = mine or string.find(where, player.Name, 1, true) ~= nil
            or string.find(where, tostring(player.UserId), 1, true) ~= nil
        local line = where .. " | " .. tostring(key) .. " = " .. tostring(value)
        table.insert(report, line)
        if keyHit then
            print("[AOTR-Check] Đáng chú ý:", line)
            local v = string.lower(tostring(value))
            if not own then
                hints += 1
            elseif v == "false" or v == "0" or v == "" then
                clean = tostring(key)
            elseif v == "true" or tonumber(v) then
                flagged = tostring(key)
            else
                hints += 1
            end
        elseif valHit then
            hints += 1
            print("[AOTR-Check] Đáng chú ý:", line)
        end
    end

    local function scanOne(o, mine)
        for k, v in pairs(o:GetAttributes()) do
            consider(o, k, v, mine)
        end
        if o:IsA("ValueBase") then
            consider(o, o.Name, o.Value, mine)
        end
    end

    local function scan(root, mine)
        local list = root:GetDescendants()
        table.insert(list, root)
        for i, o in ipairs(list) do
            if i % 400 == 0 then
                task.wait() -- nhường luồng để không giật game / không làm chậm tạo mission
            end
            pcall(scanOne, o, mine)
        end
    end

    -- 1. Dữ liệu trên Player  2. Nhân vật  3. ReplicatedStorage (nặng nhất nên để cuối)
    pcall(scan, player, true)
    if player.Character then
        pcall(scan, player.Character, true)
    end
    pcall(scan, game:GetService("ReplicatedStorage"), false)

    -- 4. Chữ thông báo trên giao diện game
    local gui = player.PlayerGui:GetDescendants()
    for i, o in ipairs(gui) do
        if i % 500 == 0 then
            task.wait()
        end
        if (o:IsA("TextLabel") or o:IsA("TextButton")) and not isOwn(o) then
            local t = string.lower(o.Text)
            if (string.find(t, "ban", 1, true) or string.find(t, "flag", 1, true))
                and (string.find(t, "shadow ?ban") or string.find(t, "you are banned") or string.find(t, "flagged")) then
                hints += 1
                print("[AOTR-Check] Chữ trên màn hình:", o:GetFullName(), o.Text)
            end
        end
    end

    banConclusive = (flagged ~= nil) or (clean ~= nil)
    if flagged then
        banStatus = "✅ bị (cờ " .. flagged .. ")"
    elseif clean then
        banStatus = "❌ không bị (cờ " .. clean .. " tắt)"
    elseif hints > 0 then
        banStatus = "❌ chưa thấy cờ bật (xem F9)"
    else
        banStatus = "❌ không thấy cờ (chưa chắc)"
    end

    if typeof(writefile) == "function" then
        pcall(writefile, "aotr_check.txt", #report > 0 and table.concat(report, "\n") or "(không có mục đáng chú ý)")
    end
    log("Shadow ban:", banStatus)
end

-- Chạy kiểm tra (không chạy chồng nhau)
local function runCheck()
    if checking then
        return
    end
    checking = true
    banStatus = "⏳ đang kiểm tra..."
    local ok, err = pcall(checkBan)
    if not ok then
        banStatus = "⚠️ lỗi khi kiểm tra"
        warn("[AOTR-Check]", err)
    end
    checking = false
end

-- ======================= MENU (tạo sớm nhất có thể) =======================
local createMission -- khai báo trước, định nghĩa ở dưới
local state = { count = 0, inMission = false, stopCreate = false }
local saveState

local function buildMenu()
    local gui = Instance.new("ScreenGui")
    gui.Name = "AOTR_Menu"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 999
    menuGui = gui

    -- Thử lần lượt: gethui -> CoreGui -> PlayerGui
    local parents = {
        function() return gethui() end,
        function() return game:GetService("CoreGui") end,
        function() return player:WaitForChild("PlayerGui") end,
    }
    for _, getParent in ipairs(parents) do
        pcall(function()
            gui.Parent = getParent()
        end)
        if gui.Parent then
            break
        end
    end

    local frame = Instance.new("Frame")
    frame.Size = UDim2.fromOffset(250, 326)
    frame.Position = UDim2.new(0, 15, 0, 60)
    frame.BackgroundColor3 = Color3.new(0, 0, 0)
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.Parent = gui
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)

    pcall(function()
        local h = workspace.CurrentCamera.ViewportSize.Y
        if h < 450 then
            Instance.new("UIScale", frame).Scale = math.clamp((h - 90) / 326, 0.55, 1)
        end
    end)

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -40, 0, 28)
    title.Position = UDim2.fromOffset(10, 0)
    title.BackgroundTransparency = 1
    title.Text = "AOTR Mission"
    title.TextColor3 = Color3.new(1, 1, 1)
    title.Font = Enum.Font.GothamBold
    title.TextSize = 16
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Active = true
    title.Parent = frame

    local function border(obj)
        local line = Instance.new("UIStroke")
        line.Color = Color3.new(1, 1, 1)
        line.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
        line.Parent = obj
    end
    border(frame)

    local function mk(text, pos, size)
        local b = Instance.new("TextButton")
        b.Text, b.Size, b.Position = text, size, pos
        b.BackgroundColor3 = Color3.new(0, 0, 0)
        b.TextColor3 = Color3.new(1, 1, 1)
        b.Font = Enum.Font.GothamBold
        b.TextSize = 13
        b.Parent = frame
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
        border(b)
        return b
    end

    local createBtn = mk("Tạo mission", UDim2.fromOffset(10, 32), UDim2.new(0.55, -14, 0, 30))
    local autoBtn = mk("", UDim2.new(0.55, 4, 0, 32), UDim2.new(0.45, -14, 0, 30))

    local function refreshAuto()
        autoBtn.Text = autoEnabled and "Auto: BẬT" or "Auto: TẮT"
    end
    refreshAuto()

    local note = Instance.new("TextLabel")
    note.Size = UDim2.new(1, -20, 0, 98)
    note.Position = UDim2.fromOffset(10, 112)
    note.BackgroundColor3 = Color3.new(0, 0, 0)
    note.Text = "Sẵn sàng"
    note.TextColor3 = Color3.new(1, 1, 1)
    note.Font = Enum.Font.Gotham
    note.TextSize = 12
    note.TextWrapped = true
    note.TextXAlignment = Enum.TextXAlignment.Left
    note.TextYAlignment = Enum.TextYAlignment.Top
    note.Parent = frame
    Instance.new("UICorner", note).CornerRadius = UDim.new(0, 6)
    local pad = Instance.new("UIPadding", note)
    pad.PaddingLeft = UDim.new(0, 6)
    pad.PaddingTop = UDim.new(0, 4)
    statusLabel = note
    border(note)

    -- Mục tài khoản
    local acc = Instance.new("TextLabel")
    acc.Size = UDim2.new(1, -20, 0, 66)
    acc.Position = UDim2.fromOffset(10, 216)
    acc.BackgroundColor3 = Color3.new(0, 0, 0)
    acc.TextColor3 = Color3.new(1, 1, 1)
    acc.Font = Enum.Font.Gotham
    acc.TextSize = 12
    acc.TextWrapped = true
    acc.TextXAlignment = Enum.TextXAlignment.Left
    acc.Parent = frame
    border(acc)
    Instance.new("UICorner", acc).CornerRadius = UDim.new(0, 6)
    Instance.new("UIPadding", acc).PaddingLeft = UDim.new(0, 6)

    local checkBtn = mk("Kiểm tra shadow ban", UDim2.fromOffset(10, 288), UDim2.new(1, -20, 0, 30))
    checkBtn.MouseButton1Click:Connect(function()
        task.spawn(runCheck)
    end)

    task.spawn(function()
        while gui.Parent do
            acc.Text = ("Acc: %s\nMission: %d/%d  |  Tổng: %d\nShadow ban: %s")
                :format(player.Name, state.count, CONFIG.MissionsPerCycle, state.total or 0, banStatus)
            task.wait(1)
        end
    end)

    local stopBtn = mk("", UDim2.fromOffset(10, 70), UDim2.new(1, -20, 0, 34))
    local function refreshStop()
        stopBtn.Text = state.stopCreate and "Cho phép tạo mission lại" or "DỪNG tạo mission"
    end
    refreshStop()
    env.AOTR_REFRESH_STOP = refreshStop

    stopBtn.MouseButton1Click:Connect(function()
        state.stopCreate = not state.stopCreate
        saveState()
        refreshStop()
        log(state.stopCreate and "Đã DỪNG tạo mission" or "Cho phép tạo mission")
    end)

    createBtn.MouseButton1Click:Connect(function()
        if creating then
            log("Đang tạo rồi, chờ chút...")
            return
        end
        task.spawn(function()
            state.count = 0
            state.stopCreate = false
            saveState()
            refreshStop()
            createMission()
        end)
    end)

    autoBtn.MouseButton1Click:Connect(function()
        autoEnabled = not autoEnabled
        refreshAuto()
        log(autoEnabled and "Đã bật tự động" or "Đã tắt tự động")
    end)

    -- Nút − thu gọn menu; bấm "AOTR Mission" để mở lại
    local mini = Instance.new("TextButton")
    mini.Size = UDim2.fromOffset(150, 34)
    mini.BackgroundColor3 = Color3.new(0, 0, 0)
    mini.BorderSizePixel = 0
    mini.Text = "AOTR Mission"
    mini.TextColor3 = Color3.new(1, 1, 1)
    mini.Font = Enum.Font.GothamBold
    mini.TextSize = 15
    mini.Visible = false
    mini.Parent = gui
    Instance.new("UICorner", mini).CornerRadius = UDim.new(0, 8)
    border(mini)

    local minusBtn = mk("−", UDim2.new(1, -36, 0, 4), UDim2.fromOffset(26, 22))
    minusBtn.TextSize = 20

    -- Khi menu thu gọn, nút nhỏ hiện luôn số trận: AOTR 1/10 (bị DỪNG thì chữ đỏ: DỪNG 1/10)
    task.spawn(function()
        while gui.Parent do
            local stopped = state.stopCreate
            mini.Text = ("%s %d/%d"):format(stopped and "DỪNG" or "AOTR", state.count, CONFIG.MissionsPerCycle)
            mini.TextColor3 = stopped and Color3.fromRGB(255, 90, 90) or Color3.new(1, 1, 1)
            task.wait(0.5)
        end
    end)

    local function setOpen(open)
        if open then
            frame.Position = mini.Position
        elseif state.miniX then
            mini.Position = UDim2.fromOffset(state.miniX, state.miniY)
        else
            mini.Position = frame.Position
        end
        frame.Visible = open
        mini.Visible = not open
    end
    minusBtn.Activated:Connect(function()
        setOpen(false)
    end)
    local miniDrag, miniStart, miniPos
    local miniMoved = false
    mini.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            miniDrag, miniStart, miniPos, miniMoved = true, input.Position, mini.Position, false
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End and miniDrag then
                    miniDrag = false
                    if miniMoved then
                        state.miniX, state.miniY = mini.Position.X.Offset, mini.Position.Y.Offset
                        saveState()
                    end
                end
            end)
        end
    end)
    table.insert(connections, UserInputService.InputChanged:Connect(function(input)
        if miniDrag and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local d = input.Position - miniStart
            if math.abs(d.X) + math.abs(d.Y) > 8 then
                miniMoved = true
            end
            if miniMoved then
                mini.Position = UDim2.new(miniPos.X.Scale, miniPos.X.Offset + d.X, miniPos.Y.Scale, miniPos.Y.Offset + d.Y)
            end
        end
    end))
    mini.Activated:Connect(function()
        if not miniMoved then
            setOpen(true) -- chỉ mở khi bấm, không mở khi vừa kéo
        end
    end)
    task.delay(1, function() -- hiện 1 giây rồi tự thu gọn
        setOpen(false)
    end)

    -- Kéo thả bằng thanh tiêu đề
    local dragging, dragStart, startPos
    title.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging, dragStart, startPos = true, input.Position, frame.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                end
            end)
        end
    end)
    table.insert(connections, UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local d = input.Position - dragStart
            frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end))
end

local menuOk, menuErr = pcall(buildMenu)
if not menuOk then
    warn("[AOTR-Farm] Lỗi tạo menu:", menuErr)
    notify("Lỗi tạo menu: " .. tostring(menuErr))
end

-- ======================= BẤM NÚT (phím \ + Enter, giống macro) =======================
local function tap(key, hold)
    return (pcall(function()
        VIM:SendKeyEvent(true, key, false, game)
        task.wait(hold or 0.03)
        VIM:SendKeyEvent(false, key, false, game)
    end))
end

local navOn = false
local function ensureNav()
    if navOn then
        return
    end
    if GuiService.SelectedObject == nil then
        tap(Enum.KeyCode.BackSlash)
        task.wait(0.3)
    end
    navOn = true
end

-- Cuộn danh sách để nút nằm giữa khung nhìn trước khi bấm
local function scrollTo(btn)
    local sf = btn:FindFirstAncestorWhichIsA("ScrollingFrame")
    if sf then
        local top = btn.AbsolutePosition.Y - sf.AbsolutePosition.Y
        if top >= 0 and top + btn.AbsoluteSize.Y <= sf.AbsoluteSize.Y then
            return false -- nút đã nằm trọn trong khung nhìn, khỏi cuộn
        end
        local y = sf.CanvasPosition.Y + top - (sf.AbsoluteSize.Y - btn.AbsoluteSize.Y) / 2
        sf.CanvasPosition = Vector2.new(sf.CanvasPosition.X, math.max(0, y))
        task.wait(0.1)
        return true
    end
    return false
end

local function press(btn, careful)
    if careful then
        pcall(scrollTo, btn)
    end
    ensureNav()
    local ok = pcall(function()
        GuiService.SelectedObject = btn
    end)
    task.wait(careful and 0.15 or 0.03)
    if ok and GuiService.SelectedObject == btn then
        if tap(Enum.KeyCode.Return) then
            return
        end
    end
    if typeof(firesignal) == "function" then
        local fired = pcall(function()
            firesignal(btn.MouseButton1Click)
            firesignal(btn.Activated)
        end)
        if fired then
            return
        end
    end
    local p, s, i = btn.AbsolutePosition, btn.AbsoluteSize, GuiService:GetGuiInset()
    local x, y = p.X + s.X / 2, p.Y + s.Y / 2 + i.Y
    VIM:SendMouseButtonEvent(x, y, 0, true, game, 1)
    task.wait(0.03)
    VIM:SendMouseButtonEvent(x, y, 0, false, game, 1)
end

-- Bấm siêu nhanh: giữ nguyên nút đang chọn, chỉ gõ Enter (dùng khi spam > < và CREATE)
local function quickPress(btn)
    ensureNav()
    if GuiService.SelectedObject ~= btn then
        pcall(function()
            GuiService.SelectedObject = btn
        end)
        task.wait(0.02)
    end
    if GuiService.SelectedObject == btn and tap(Enum.KeyCode.Return, 0.02) then
        return
    end
    press(btn) -- dự phòng: cách bấm chậm nhưng chắc
end

local function pressStep(step)
    local deadline = tick() + (step.timeout or 10)
    local nextTextScan = 0
    repeat
        if state.stopCreate or env.AOTR_SESSION ~= SESSION then
            return false
        end
        local b = findByPath(step.path)
        if not (isButton(b) and visible(b)) then
            b = nil
            -- quét theo chữ khá nặng nên chỉ làm ~2 lần/giây, còn đường dẫn thì kiểm tra liên tục
            if step.text and tick() >= nextTextScan then
                nextTextScan = tick() + 0.4
                b = findByExactText(step.text)
            end
        end
        if b and visible(b) then
            log("Bấm:", step.label)
            press(b, step.careful)
            return true
        end
        task.wait(0.03)
    until tick() > deadline
    return false
end

-- ======================= TỰ LÊN ĐỘ KHÓ CAO NHẤT =======================
local MAX_DIFF_PRESSES = 40
local SPAM_GAP = 0.03   -- giây nghỉ giữa 2 lần bấm ">" khi spam lên rank (nhỏ hơn = nhanh hơn)
local SPAM_STUCK = 3    -- bấm liên tiếp ngần này lần mà rank không đổi thì coi như hết nấc

-- Ghép toàn bộ chữ đang hiện trong khung Difficulty (rank E, E-, ... S-) để so sánh trước/sau khi bấm
local function diffSignature()
    local root = findByPath(DIFF_ROOT)
    if not root then
        return ""
    end
    local parts = {}
    for _, d in ipairs(root:GetDescendants()) do
        if d:IsA("TextLabel") and d.Text ~= "" and visible(d) then
            table.insert(parts, d.Text)
        end
    end
    return table.concat(parts, "|")
end

-- Đóng bảng thông báo nếu nó hiện ra; trả về true nếu có.
-- wait = 0 thì chỉ kiểm tra đúng 1 lần, không chờ
local function closeNotifyIfAny(wait)
    wait = wait or 0
    local deadline = tick() + wait
    repeat
        local n = findByPath(NOTIFY)
        if isButton(n) and visible(n) then
            press(n)
            task.wait(0.1)
            return true
        end
        if wait <= 0 then
            return false
        end
        task.wait(0.03)
    until tick() > deadline
    return false
end

local function notifyShown()
    local n = findByPath(NOTIFY)
    return isButton(n) and visible(n)
end

local function findForward()
    local btn = findByPath(FORWARD)
    if isButton(btn) and visible(btn) then
        return btn
    end
    return findByExactText(">")
end

local function findBackward()
    local btn = findByPath(BACKWARD)
    if isButton(btn) and visible(btn) then
        return btn
    end
    return findByExactText("<")
end

local function pressMaxDifficulty(step)
    local last = diffSignature()
    local readable = last ~= ""
    if readable then
        log("Độ khó hiện tại:", last)
    else
        log("Không đọc được chữ độ khó, dựa vào thông báo")
    end

    local presses = 0
    while presses < MAX_DIFF_PRESSES do
        -- Giai đoạn 1: spam ">" liên tục, không chờ giao diện
        local stuck = 0
        while presses < MAX_DIFF_PRESSES do
            if state.stopCreate or env.AOTR_SESSION ~= SESSION then
                return false
            end
            local btn = findForward()
            if not btn then
                return presses > 0 or readable -- nút ">" biến mất = đã hết nấc
            end
            quickPress(btn)
            presses += 1
            task.wait(SPAM_GAP)
            local notified = closeNotifyIfAny(0)
            if readable then
                local sig = diffSignature()
                if sig ~= last then
                    last = sig
                    stuck = 0
                    log("Độ khó:", sig)
                else
                    stuck += 1
                    if notified or stuck >= SPAM_STUCK then
                        break
                    end
                end
            elseif notified then
                break
            end
        end

        if not readable then
            log("Hết nấc độ khó (có thông báo)")
            return true
        end

        -- Giai đoạn 2: xác nhận thật sự hết nấc (đợi giao diện ổn định, thử bấm thêm 1 lần)
        task.wait(0.15)
        local btn = findForward()
        if not btn then
            return true
        end
        local before = diffSignature()
        quickPress(btn)
        presses += 1
        local t0 = tick()
        repeat
            task.wait(0.03)
        until diffSignature() ~= before or notifyShown() or tick() - t0 > 0.4
        closeNotifyIfAny(0)
        local after = diffSignature()
        if after == before then
            log("Đã tới độ khó cao nhất:", after)
            return true
        end
        last = after -- vẫn còn lên được: quay lại spam tiếp
    end
    return true
end

-- Bấm CREATE; nếu không thấy nút CREATE hoặc MODIFIERS không hiện (rank chưa tạo được)
-- thì bấm "<" lùi 1 nấc rồi thử lại, cho tới khi tạo được
local function pressCreate(step)
    for attempt = 1, MAX_DIFF_PRESSES do
        if state.stopCreate or env.AOTR_SESSION ~= SESSION then
            return false
        end

        closeNotifyIfAny(0)
        local pressed = false
        if attempt == 1 then
            -- lần đầu: giao diện có thể còn đang tải nên chờ lâu hơn một chút
            pressed = pressStep(step)
        else
            -- các lần sau (đang lùi rank): ~0.2s không thấy CREATE là lùi tiếp
            local btn = findByPath(step.path)
            local t0 = tick()
            while not (isButton(btn) and visible(btn)) and tick() - t0 < 0.2 do
                task.wait(0.02)
                btn = findByPath(step.path)
            end
            if not (isButton(btn) and visible(btn)) then
                btn = findByExactText(step.text) -- quét theo chữ đúng 1 lần
            end
            if btn and visible(btn) then
                quickPress(btn)
                pressed = true
            end
        end

        local created = false
        if pressed then
            -- bấm xong, thấy nút MODIFIERS là tạo được; game báo thông báo = không tạo được
            local deadline = tick() + 0.5
            repeat
                local m = findByPath(MODIFY_PATH)
                if isButton(m) and visible(m) then
                    created = true
                    break
                end
                if notifyShown() then
                    closeNotifyIfAny(0)
                    deadline = math.min(deadline, tick() + 0.2) -- kiểm tra MODIFIERS lần cuối rồi lùi
                end
                task.wait(0.02)
            until tick() > deadline
        else
            log("Không thấy nút CREATE ở rank:", diffSignature())
        end
        if created then
            return true
        end

        closeNotifyIfAny(0)
        local back = findBackward()
        if not back then
            log("Không tạo được và không thấy nút < để lùi")
            return false
        end
        log("Rank này chưa tạo được, lùi 1 nấc (lần " .. attempt .. ")")
        quickPress(back)
        task.wait(0.04)
        closeNotifyIfAny(0)
    end
    return false
end

-- ======================= CHỌN MODIFIER (nhanh + kiểm tra từng cái) =======================
local MOD_VERIFY_WAIT = 0.5 -- chờ tối đa bấy nhiêu giây để thấy ô modifier đổi trạng thái sau khi bấm
local MOD_GAP = 0.04        -- nghỉ giữa 2 modifier
local MOD_RETRIES = 3       -- số vòng bấm lại cho những modifier chưa chắc đã bật
local MOD_SWEEPS = 2        -- số lần rà soát lại toàn bộ sau khi bấm xong
-- Các cách bấm: lần đầu dùng phím Enter, bấm lại thì đổi sang cách khác phòng khi cách cũ bị game bỏ qua
local METHODS = { "key", "activated", "click", "mouse" }

local function modPath(name)
    return { "Interface", "Missions", "Info", "Main", "Info", "Modifiers", "Options", name, "Interact" }
end

-- "Chụp" hình dạng hiển thị của 1 ô modifier (màu, chữ, ảnh, viền...). Bật/tắt thì bản chụp đổi khác
local function snap(root)
    local out = {}
    local function one(o)
        local p = { o.Name }
        pcall(function()
            if o:IsA("GuiObject") then
                p[#p + 1] = tostring(o.Visible) .. tostring(o.BackgroundColor3) .. tostring(o.BackgroundTransparency)
            end
            if o:IsA("TextLabel") or o:IsA("TextButton") then
                p[#p + 1] = o.Text .. tostring(o.TextColor3) .. tostring(o.TextTransparency)
            end
            if o:IsA("ImageLabel") or o:IsA("ImageButton") then
                p[#p + 1] = o.Image .. tostring(o.ImageColor3) .. tostring(o.ImageTransparency)
            end
            if o:IsA("UIStroke") then
                p[#p + 1] = tostring(o.Color) .. tostring(o.Transparency) .. tostring(o.Thickness) .. tostring(o.Enabled)
            end
            if o:IsA("ValueBase") then
                p[#p + 1] = tostring(o.Value)
            end
            local keys = {}
            for k in pairs(o:GetAttributes()) do
                keys[#keys + 1] = k
            end
            table.sort(keys)
            for _, k in ipairs(keys) do
                p[#p + 1] = k .. "=" .. tostring(o:GetAttribute(k))
            end
        end)
        out[#out + 1] = table.concat(p, ",")
    end
    one(root)
    for _, d in ipairs(root:GetDescendants()) do
        one(d)
    end
    return table.concat(out, ";")
end

-- Chờ nút đứng yên (bảng vừa mở / vừa cuộn xong) rồi mới bấm, tránh bấm lúc giao diện còn đang trượt
local function waitStable(btn, maxWait)
    local last = btn.AbsolutePosition
    local calm = 0
    local t0 = tick()
    while tick() - t0 < maxWait do
        task.wait(0.05)
        local cur = btn.AbsolutePosition
        if (cur - last).Magnitude < 0.5 then
            calm += 1
            if calm >= 2 then
                return
            end
        else
            calm = 0
            last = cur
        end
    end
end

-- Bấm nút theo 1 trong các cách trong METHODS
local function activate(btn, method)
    if method == "activated" or method == "click" then
        if typeof(firesignal) == "function" then
            local ok = pcall(function()
                if method == "activated" then
                    firesignal(btn.Activated)
                else
                    firesignal(btn.MouseButton1Click)
                end
            end)
            if ok then
                return
            end
        end
        method = "mouse"
    end
    if method == "mouse" then
        local p, s, i = btn.AbsolutePosition, btn.AbsoluteSize, GuiService:GetGuiInset()
        local x, y = p.X + s.X / 2, p.Y + s.Y / 2 + i.Y
        VIM:SendMouseButtonEvent(x, y, 0, true, game, 1)
        task.wait(0.03)
        VIM:SendMouseButtonEvent(x, y, 0, false, game, 1)
        return
    end
    -- "key": chọn nút rồi gõ Enter (giống macro)
    ensureNav()
    if GuiService.SelectedObject ~= btn then
        pcall(function()
            GuiService.SelectedObject = btn
        end)
        task.wait(0.04)
    end
    if not (GuiService.SelectedObject == btn and tap(Enum.KeyCode.Return, 0.03)) then
        press(btn)
    end
end

-- Đọc ô cho tới khi 2 lần liên tiếp giống nhau (hiệu ứng chuyển màu / hover đã xong)
local function snapStable(box, minWait, maxWait)
    local t0 = tick()
    task.wait(minWait)
    local last = snap(box)
    while tick() - t0 < maxWait do
        task.wait(0.04)
        local cur = snap(box)
        if cur == last then
            return cur, true
        end
        last = cur
    end
    return last, false
end

-- Bấm 1 modifier. Trả về:
--   "changed": bấm xong thấy ô đổi trạng thái (chắc chắn đã ăn)
--   "pressed": đã bấm nhưng không kiểm tra được (verify = false hoặc ô đang chuyển động liên tục)
--   "same"   : bấm xong ô không đổi gì = nhiều khả năng bấm hụt
--   "missing": không thấy nút   |   "stop": bị dừng
-- Cách kiểm tra: chụp ô lúc CHƯA chọn (base) và lúc ĐANG chọn (sel, có thể có hiệu ứng hover).
-- Sau khi bấm, chỉ khi ô khác cả base lẫn sel mới tính là đã bật/tắt -> hiệu ứng hover không bị nhầm là bật.
local function tryToggle(name, verify, findTimeout, rec, method)
    method = method or "key"
    local path = modPath(name)
    local btn
    local deadline = tick() + findTimeout
    repeat
        if state.stopCreate or env.AOTR_SESSION ~= SESSION then
            return "stop"
        end
        btn = findByPath(path)
        if isButton(btn) and visible(btn) then
            break
        end
        btn = nil
        task.wait(0.04)
    until tick() > deadline
    if not btn then
        return "missing"
    end

    local okScroll, scrolled = pcall(scrollTo, btn)
    if rec.first or (okScroll and scrolled) then
        waitStable(btn, rec.first and 1.5 or 0.5)
        rec.first = false
    end

    local box = btn.Parent or btn
    local base, sel, noisy
    if verify ~= false then
        -- bỏ chọn ô này (nếu đang chọn) để đọc trạng thái "thật"
        if GuiService.SelectedObject == btn then
            pcall(function()
                GuiService.SelectedObject = nil
            end)
            task.wait(0.12)
        end
        local settled
        base, settled = snapStable(box, 0.02, 0.3)
        noisy = not settled -- ô tự đổi liên tục (hiệu ứng lặp) nên không kiểm tra được

        -- Lần trước bấm xong tưởng không ăn: nếu giờ ô đã đổi (game phản hồi chậm) thì thôi, đừng bấm lại kẻo bị TẮT
        local prior = rec.pending[name]
        if prior and not noisy and base ~= prior then
            rec.pending[name] = nil
            rec.off[name] = prior
            return "changed"
        end

        if method == "key" and not noisy then
            ensureNav()
            pcall(function()
                GuiService.SelectedObject = btn
            end)
            sel, settled = snapStable(box, 0.06, 0.35)
            if not settled then
                noisy = true
            end
            if sel == base then
                sel = nil -- không có hiệu ứng khi chọn
            end
        end
    end

    pcall(activate, btn, method)

    if verify == false or noisy then
        task.wait(0.05)
        return "pressed" -- không kiểm tra được thì coi như đã bấm
    end

    local function toggled(cur)
        return cur ~= base and cur ~= sel
    end
    local t0 = tick()
    repeat
        task.wait(0.04)
        if toggled(snap(box)) then
            task.wait(0.08) -- đợi đứng yên rồi đọc lại cho chắc
            if toggled(snap(box)) then
                rec.off[name] = base
                rec.pending[name] = nil
                return "changed"
            end
        end
    until tick() - t0 > MOD_VERIFY_WAIT
    task.wait(0.1) -- chờ thêm cho hiệu ứng chậm
    if toggled(snap(box)) then
        rec.off[name] = base
        rec.pending[name] = nil
        return "changed"
    end
    rec.pending[name] = base
    return "same"
end

-- Rà soát lại: bỏ chọn rồi nhìn từng ô, ô nào giống hệt lúc TẮT (base) thì coi là chưa bật / bị tắt
local function sweep(rec)
    pcall(function()
        GuiService.SelectedObject = nil
    end)
    task.wait(0.15)
    local bad = {}
    for _, name in ipairs(MODIFIERS) do
        local offSig = rec.off[name]
        if offSig then
            local btn = findByPath(modPath(name))
            if isButton(btn) and snap(btn.Parent or btn) == offSig then
                table.insert(bad, name)
            end
        end
    end
    return bad
end

local function pressModifiers(step)
    -- verify: nil = chưa biết | true = thấy ô đổi khi bấm | false = không thấy -> bấm đúng 1 lần mỗi nút
    local verify = nil
    local changedN, sameN = 0, 0
    local rec = { off = {}, pending = {}, first = true }
    local todo, kind = {}, {}

    -- Những modifier đã bấm xong từ lần trước (nếu đang làm dở thì bỏ qua, không bấm lại kẻo bị tắt)
    local done = state.modDone
    if type(done) ~= "table" then
        done = {}
        state.modDone = done
    end
    local function markDone(name)
        done[name] = true
        saveState()
    end

    -- Vòng 1: bấm lần lượt cả danh sách
    for _, name in ipairs(MODIFIERS) do
        if not done[name] then
            local r = tryToggle(name, verify, rec.first and 4 or 2, rec, "key")
            if r == "stop" then
                return false
            elseif r == "changed" then
                changedN += 1
                verify = true
                markDone(name)
            elseif r == "pressed" then
                markDone(name)
            elseif r == "same" then
                sameN += 1
                table.insert(todo, name)
                kind[name] = "same"
                -- Phải thấy "không đổi" ở 4 nút liên tiếp mới kết luận là không kiểm tra được
                -- (1-2 nút đầu bấm hụt vì bảng mới mở là chuyện bình thường)
                if verify == nil and changedN == 0 and sameN >= 4 then
                    verify = false
                    log("Không thấy ô modifier đổi trạng thái -> bấm 1 lần mỗi nút")
                end
            elseif r == "missing" then
                table.insert(todo, name)
                kind[name] = "missing"
            end
            task.wait(MOD_GAP)
        end
    end

    -- Nếu không kiểm tra được thì không bấm lại những nút "same" (bấm lại có thể làm TẮT modifier)
    if verify ~= true then
        local keep = {}
        for _, name in ipairs(todo) do
            if kind[name] == "missing" then
                table.insert(keep, name)
            end
        end
        todo = keep
    end

    -- Các vòng sau: bấm lại những modifier chưa chắc đã bật, mỗi vòng đổi cách bấm
    for round = 1, MOD_RETRIES do
        if #todo == 0 then
            break
        end
        log(("Bấm lại %d modifier: %s"):format(#todo, table.concat(todo, ", ")))
        local again = {}
        for _, name in ipairs(todo) do
            local r = tryToggle(name, verify, 2, rec, METHODS[round + 1] or "key")
            if r == "stop" then
                return false
            end
            if r == "changed" or r == "pressed" then
                markDone(name)
            else
                table.insert(again, name)
            end
            task.wait(MOD_GAP)
        end
        todo = again
    end

    -- Rà soát lần cuối: nhìn lại cả 12 ô, ô nào bị tắt thì bấm lại
    if verify == true then
        for s = 1, MOD_SWEEPS + 1 do
            local bad = sweep(rec)
            if #bad == 0 then
                break
            end
            if s > MOD_SWEEPS then
                for _, name in ipairs(bad) do
                    table.insert(todo, name)
                end
                break
            end
            log(("Rà soát: %d modifier đang tắt: %s"):format(#bad, table.concat(bad, ", ")))
            for _, name in ipairs(bad) do
                if tryToggle(name, true, 2, rec, METHODS[s] or "key") == "stop" then
                    return false
                end
                task.wait(MOD_GAP)
            end
        end
    end

    if #todo > 0 then
        log("Sót modifier:", table.concat(todo, ", "))
    elseif verify == true then
        log(("Đã bật đủ %d modifier (đã rà soát lại)"):format(#MODIFIERS))
    else
        log(("Đã bấm đủ %d modifier (không kiểm tra được trạng thái)"):format(#MODIFIERS))
    end
    return true
end

-- ======================= KICK NGƯỜI CHƠI KHÁC TRƯỚC KHI START =======================
-- Nút Kick ghi từ macro: Interface.Missions.Info.Main.Info.Main.Players.Slot.Kick
-- Script quét mọi nút tên "Kick" đang hiện trong Interface.Missions (mỗi người chơi khác có 1 nút)
local KICK_ROOT = { "Interface", "Missions" }

local function findKickButtons()
    local root = findByPath(KICK_ROOT)
    local list = {}
    if not root then
        return list
    end
    for _, d in ipairs(root:GetDescendants()) do
        if d.Name == "Kick" and isButton(d) and shown(d) then
            table.insert(list, d)
        end
    end
    return list
end

-- Kick hết người chơi khác. Trả về số người đã kick
local function kickOthers(maxWait)
    local deadline = tick() + (maxWait or 8)
    local tries = {}
    local kicked = 0
    while tick() < deadline do
        if state.stopCreate or env.AOTR_SESSION ~= SESSION then
            break
        end
        closeNotifyIfAny(0)
        local target
        for _, b in ipairs(findKickButtons()) do
            if (tries[b] or 0) < 3 then -- mỗi nút thử tối đa 3 lần (đổi cách bấm mỗi lần)
                target = b
                break
            end
        end
        if not target then
            break
        end
        tries[target] = (tries[target] or 0) + 1
        log("Kick người chơi khác" .. (tries[target] > 1 and (" (lần " .. tries[target] .. ")") or ""))
        pcall(activate, target, METHODS[((tries[target] - 1) % #METHODS) + 1])
        local t0 = tick()
        repeat
            task.wait(0.05)
        until not target.Parent or not shown(target) or tick() - t0 > 1.2
        if not target.Parent or not shown(target) then
            kicked += 1
        end
        task.wait(0.15)
    end
    if kicked > 0 then
        log(("Đã kick %d người chơi"):format(kicked))
    end
    if #findKickButtons() > 0 then
        log("Còn người chơi chưa kick được")
    end
    return kicked
end

-- Bước KICK riêng (chạy trước START)
local function pressKick()
    kickOthers(10)
    return true
end

-- Kiểm tra kick thêm 1 lần ngay trước khi bấm START (phòng người vào sau bước KICK)
local function pressStart(step)
    kickOthers(6)
    return pressStep(step)
end

-- ======================= LƯU TRẠNG THÁI =======================
local STATE_FILE = "aotr_farm_state.json"

pcall(function()
    if typeof(isfile) == "function" and isfile(STATE_FILE) then
        local data = HttpService:JSONDecode(readfile(STATE_FILE))
        state.count = data.count or 0
        state.inMission = data.inMission or false
        state.stopCreate = data.stopCreate or false
        state.lobbyPlaceId = data.lobbyPlaceId
        state.total = data.total
        state.miniX, state.miniY = data.miniX, data.miniY
        state.stage = data.stage
        state.modDone = data.modDone
    elseif env.AOTR_FARM_STATE then
        state.count = env.AOTR_FARM_STATE.count or 0
        state.inMission = env.AOTR_FARM_STATE.inMission or false
        state.stopCreate = env.AOTR_FARM_STATE.stopCreate or false
        state.lobbyPlaceId = env.AOTR_FARM_STATE.lobbyPlaceId
        state.total = env.AOTR_FARM_STATE.total
        state.miniX, state.miniY = env.AOTR_FARM_STATE.miniX, env.AOTR_FARM_STATE.miniY
        state.stage = env.AOTR_FARM_STATE.stage
        state.modDone = env.AOTR_FARM_STATE.modDone
    end
end)

if env.AOTR_REFRESH_STOP then
    pcall(env.AOTR_REFRESH_STOP)
end

saveState = function()
    env.AOTR_FARM_STATE = state
    if typeof(writefile) == "function" then
        pcall(function()
            writefile(STATE_FILE, HttpService:JSONEncode(state))
        end)
    end
end

-- ======================= ANTI-IDLE + AUTO EXECUTE =======================
table.insert(connections, player.Idled:Connect(function()
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end))

local SCRIPT_URL = "" -- link raw của script này (nếu có)
local SCRIPT_FILE = "aotr_farm_macro.lua" -- hoặc lưu file này vào thư mục workspace của executor
local queueFn = queue_on_teleport or (syn and syn.queue_on_teleport) or (fluxus and fluxus.queue_on_teleport)

-- Chỉ xếp hàng 1 lần mỗi server để không chạy trùng sau teleport
local function queueSelf()
    if env.AOTR_QUEUED then
        return
    end
    if not queueFn then
        log("Executor không có queue_on_teleport, hãy bỏ script vào autoexec")
        return
    end
    if SCRIPT_URL ~= "" then
        queueFn(('loadstring(game:HttpGet("%s"))()'):format(SCRIPT_URL))
    elseif typeof(isfile) == "function" and isfile(SCRIPT_FILE) then
        queueFn(('loadstring(readfile("%s"))()'):format(SCRIPT_FILE))
    else
        log("Chưa có file", SCRIPT_FILE, "trong workspace (bỏ qua nếu bạn để ở Autoexecute)")
        return
    end
    env.AOTR_QUEUED = true
end

pcall(queueSelf)

-- ======================= TỰ VÀO LẠI KHI MẤT KẾT NỐI (lỗi 257, 277, 279...) =======================
-- Chỉ tự vào lại với lỗi mất kết nối / server đóng / AFK. Bị kick, ban hay phát hiện exploit thì KHÔNG tự vào lại.
-- Sau khi vào lại, script cần chạy lại: để trong autoexec hoặc bật queue_on_teleport như phần trên.
local RECONNECT_CODES = { [257] = true, [261] = true, [262] = true, [266] = true, [274] = true,
    [277] = true, [278] = true, [279] = true, [282] = true }
local rejoining = false

local function rejoin(code)
    if rejoining then
        return
    end
    rejoining = true
    log(("Mất kết nối (mã %s) -> tự vào lại sau 5 giây"):format(tostring(code)))
    task.spawn(function()
        for attempt = 1, 30 do
            task.wait(attempt == 1 and 5 or 12)
            local placeId = (CONFIG.LobbyPlaceId ~= 0 and CONFIG.LobbyPlaceId) or state.lobbyPlaceId or game.PlaceId
            local ok, err = pcall(function()
                TeleportService:Teleport(placeId, player)
            end)
            if not ok then
                warn("[AOTR-Farm] Vào lại lỗi:", err)
            end
        end
        rejoining = false
    end)
end

local function onErrorMessage(msg)
    if type(msg) ~= "string" or msg == "" then
        return
    end
    local code = tonumber(string.match(msg, "[Ee]rror [Cc]ode:?%s*(%d+)"))
    local low = string.lower(msg)
    if code then
        if RECONNECT_CODES[code] then
            rejoin(code)
        else
            log(("Bị ngắt kết nối (mã %d), không tự vào lại"):format(code))
        end
    elseif (string.find(low, "lost connection", 1, true) or string.find(low, "disconnected", 1, true))
        and not (string.find(low, "kick", 1, true) or string.find(low, "ban", 1, true)) then
        rejoin("?")
    end
end

pcall(function()
    table.insert(connections, GuiService.ErrorMessageChanged:Connect(onErrorMessage))
    onErrorMessage(GuiService:GetErrorMessage())
end)

-- ======================= MÀN HÌNH TIÊU ĐỀ -> VÀO LOBBY =======================
-- Ưu tiên từ trên xuống; retry = bao lâu thì được bấm lại cùng một nút
local TITLE_STEPS = {
    { path = { "Interface", "Warning", "Prompt", "Main", "No" }, label = "NO", retry = 0.5 },
    { path = { "Interface", "Title_Screen", "Slots", "A", "Select_A" }, label = "CHỌN slot A", retry = 0.5 },
    { path = { "Interface", "Title_Screen", "Buttons", "Play", "Interact" }, label = "PLAY", retry = 1 },
}

local function titleButtonVisible(step)
    local b = findByPath(step.path)
    if isButton(b) and visible(b) then
        return b
    end
    return nil
end

local function titleVisible()
    return titleButtonVisible(TITLE_STEPS[2]) ~= nil or titleButtonVisible(TITLE_STEPS[3]) ~= nil
end

-- Bấm liên tục nút nào đang hiện cho tới khi qua hẳn màn hình tiêu đề
local function enterLobby()
    log("Đang vào lobby...")
    local lastPress = {}
    local deadline = tick() + 30
    local goneSince
    while tick() < deadline and env.AOTR_SESSION == SESSION and autoEnabled do
        local found = false
        for i, step in ipairs(TITLE_STEPS) do
            local b = titleButtonVisible(step)
            if b then
                found = true
                if tick() - (lastPress[i] or 0) >= step.retry then
                    lastPress[i] = tick()
                    log("Bấm:", step.label)
                    pcall(press, b)
                end
                break
            end
        end
        if found then
            goneSince = nil
        else
            goneSince = goneSince or tick()
            if tick() - goneSince > 1.5 then
                return -- đã qua màn hình tiêu đề
            end
        end
        task.wait(0.1)
    end
end

local function lobbyVisible()
    if titleVisible() then
        return false -- còn ở màn hình slot / PLAY thì chưa phải lobby
    end
    -- Khác PlaceId của menu = đang trong mission -> tuyệt đối không tạo
    local lobbyId = CONFIG.LobbyPlaceId ~= 0 and CONFIG.LobbyPlaceId or state.lobbyPlaceId
    if lobbyId and game.PlaceId ~= lobbyId then
        return false
    end
    local b = findByPath(CONFIG.LOBBY_MARK)
    return isButton(b) and visible(b)
end

-- ======================= LÀM TIẾP KHI ĐANG DỞ DANG =======================
local function inLobbyPlace()
    local lobbyId = CONFIG.LobbyPlaceId ~= 0 and CONFIG.LobbyPlaceId or state.lobbyPlaceId
    return not lobbyId or game.PlaceId == lobbyId
end

local function stepShown(id)
    local st = STEPS[STEP_INDEX[id]]
    return st ~= nil and st.path ~= nil and shown(findByPath(st.path))
end

-- Đang đứng ở màn hình nào của quy trình tạo mission? Trả về id bước cần làm tiếp; nil = chưa bắt đầu (làm từ đầu)
-- Kiểm tra từ bước SAU cùng về trước để không nhầm với bảng cũ còn sót
local function detectResumeId()
    if stepShown("back") then
        return "mods" -- đang mở bảng modifier
    end
    if stepShown("start") and stepShown("modbtn") then
        -- bảng thông tin mission (đã CREATE). Nếu đã BACK rồi thì bấm START luôn, chưa thì vào chọn modifier
        if state.stage == "back" or state.stage == "kick" or state.stage == "start" then
            return "start"
        end
        return "modbtn"
    end
    if stepShown("create") then
        return "maxdiff" -- màn chọn độ khó, có nút CREATE
    end
    if stepShown("missions") then
        return "missions" -- màn chọn loại Missions
    end
    if stepShown("play") then
        return "play" -- bảng Gear_Up có nút PLAY
    end
    return nil
end

local function creationScreenVisible()
    return not titleVisible() and inLobbyPlace() and detectResumeId() ~= nil
end

local forceFresh = false -- làm tiếp mà vẫn lỗi thì lần sau làm lại từ đầu

createMission = function()
    if creating then
        return false
    end
    creating = true
    local success = true
    -- Ưu tiên vào lobby trước rồi mới tạo mission
    if titleVisible() then
        enterLobby()
        local deadline = tick() + 30
        while (titleVisible() or not lobbyVisible()) and tick() < deadline do
            task.wait(0.3)
        end
        if titleVisible() or not lobbyVisible() then
            log("Chưa vào được lobby, sẽ thử lại")
            nextCreate = tick() + 5
            creating = false
            return false
        end
    end
    -- Xác định bắt đầu từ bước nào: đang dở dang thì làm tiếp, không làm lại từ đầu
    local startIdx = 1
    if not forceFresh then
        local rid = detectResumeId()
        if rid and STEP_INDEX[rid] then
            startIdx = STEP_INDEX[rid]
        end
    end
    forceFresh = false
    if startIdx == 1 then
        state.stage = nil
        state.modDone = {}
        log("Đang tạo mission mới...")
    else
        if not (state.stage == "create" or state.stage == "modbtn" or state.stage == "mods") then
            state.modDone = {}
        end
        log("Đang dở dang, làm tiếp từ bước:", STEPS[startIdx].label)
    end
    for idx = startIdx, #STEPS do
        local step = STEPS[idx]
        task.wait(step.d or 0.5)
        if state.stopCreate or env.AOTR_SESSION ~= SESSION then
            success = false
            break
        end
        local runner = pressStep
        if step.special == "maxdiff" then
            runner = pressMaxDifficulty
        elseif step.special == "create" then
            runner = pressCreate
        elseif step.special == "mods" then
            runner = pressModifiers
        elseif step.special == "kick" then
            runner = pressKick
        elseif step.special == "start" then
            runner = pressStart
        end
        local ok, pressed = pcall(runner, step)
        if not ok then
            warn("[AOTR-Farm] Lỗi ở bước", step.label, tostring(pressed))
        end
        if ok and pressed and step.id then
            state.stage = step.id -- nhớ đã xong tới bước nào
            saveState()
        end
        if not (ok and pressed) then
            if step.careful and not state.stopCreate then
                log("Sót modifier:", step.label)
            end
            if step.crit and not state.stopCreate then
                log("Dừng: không thấy nút", step.label)
                success = false
                break
            end
        end
    end
    if state.stopCreate then
        success = false
        log("Đã ngắt tạo mission")
    end
    if not success and startIdx > 1 and not state.stopCreate then
        forceFresh = true
    end
    if success then
        state.modDone = {}
    end
    -- Sau START chờ game chuyển cảnh; lỗi thì thử lại sớm
    nextCreate = tick() + (success and 20 or 5)
    if success then
        state.inMission = true
        state.lobbyPlaceId = game.PlaceId -- tự nhớ PlaceId của menu
        saveState()
        log("Đã bấm START, đang vào mission")
    end
    firstCreateDone = true
    creating = false
    return success
end

-- ======================= KẾT THÚC MISSION =======================
local function endScreenVisible()
    local pg = playerGui()
    if not pg then
        return false
    end
    for _, d in ipairs(pg:GetDescendants()) do
        if d:IsA("TextLabel") and not isOwn(d) and d.Text ~= "" and containsAny(d.Text, CONFIG.EndKeywords) and visible(d) then
            return true
        end
    end
    -- Thấy nút LEAVE của bảng Rewards = mission đã xong
    local b = findByPath(CONFIG.LeavePath)
    if isButton(b) and visible(b) then
        return true
    end
    -- Dự phòng: thấy cả nút Tạo lại lẫn nút LEAVE
    return findButtonByText(CONFIG.RetryTexts) ~= nil and findLeaveButton() ~= nil
end

local wasEnd = false
local leaveTries = 0

local function handleEnd()
    if not wasEnd then
        wasEnd = true
        state.count += 1
        state.total = (state.total or 0) + 1
        saveState()
        log(("Xong mission %d/%d"):format(state.count, CONFIG.MissionsPerCycle))
    end
    local full = state.count >= CONFIG.MissionsPerCycle
    task.wait(full and CONFIG.LeaveDelay or 2)

    if full then
        local leave = findLeaveButton()
        if leave then
            log(("Đủ %d mission -> bấm LEAVE"):format(CONFIG.MissionsPerCycle))
            -- Lưu trước vì bấm xong có thể teleport ngay
            state.count = 0
            state.inMission = false
            saveState()
            press(leave)
            task.wait(3)
            if findLeaveButton() then
                -- Bấm chưa ăn: giữ mốc đủ số mission để vòng sau bấm lại (không bấm Tạo lại)
                state.count = CONFIG.MissionsPerCycle
                saveState()
                log("LEAVE chưa ăn, sẽ bấm lại")
            end
        else
            leaveTries += 1
            log("Không thấy nút LEAVE, thử lại...", leaveTries)
            if leaveTries >= 16 and CONFIG.LobbyPlaceId ~= 0 and game.PlaceId ~= CONFIG.LobbyPlaceId then
                log("Teleport thẳng về menu")
                state.count = 0
                state.inMission = false
                saveState()
                pcall(function()
                    TeleportService:Teleport(CONFIG.LobbyPlaceId, player)
                end)
                leaveTries = 0
            end
        end
    else
        local retry = findButtonByText(CONFIG.RetryTexts)
        if retry then
            log("Bấm Tạo lại")
            press(retry)
            task.wait(5)
        else
            log("Không thấy nút Tạo lại")
        end
    end
end

-- ======================= DEBUG =======================
-- Ở màn hình chọn độ khó / kết thúc mission gõ getgenv().AOTR_Dump() để in tên + đường dẫn các nút (gửi mình để chỉnh)
env.AOTR_Dump = function()
    print("PlaceId:", game.PlaceId)
    for _, o in ipairs(player.PlayerGui:GetDescendants()) do
        if (o:IsA("TextButton") or o:IsA("ImageButton") or o:IsA("TextLabel")) and visible(o) then
            local t = textOf(o)
            if t ~= "" or isButton(o) then
                print(o.ClassName, o:GetFullName(), "=>", t)
            end
        end
    end
end

-- ======================= TỰ BẤM YES "ARE YOU STILL PLAYING?" (quét mạnh) =======================
-- Quét cả PlayerGui lẫn CoreGui, bỏ thẻ RichText, thấy dòng hỏi là tìm nút YES và bấm bằng nhiều cách
local STILL_KEYS = { "still playing", "playing?", "you still", "are you there", "still there" }

local function cleanText(s)
    s = string.lower(tostring(s or ""))
    s = s:gsub("<[^>]+>", "") -- bỏ thẻ RichText
    s = s:gsub("%s+", " ")
    return s
end

-- Các nơi cần quét: PlayerGui (mỗi lần) + CoreGui (thỉnh thoảng)
local function scanRoots(includeCore)
    local roots = {}
    local pg = playerGui()
    if pg then
        table.insert(roots, pg)
    end
    if includeCore then
        pcall(function()
            table.insert(roots, game:GetService("CoreGui"))
        end)
    end
    return roots
end

local function findStillPrompt(includeCore)
    for _, root in ipairs(scanRoots(includeCore)) do
        for _, d in ipairs(root:GetDescendants()) do
            if (d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox")) and not isOwn(d) then
                local t = cleanText(d.Text)
                if t ~= "" and containsAny(t, STILL_KEYS) and visible(d) then
                    return d
                end
            end
        end
    end
    return nil
end

-- Lấy nút bấm từ 1 vật (chính nó, nút con, hoặc nút cha)
local function buttonOf(o)
    if isButton(o) then
        return o
    end
    for _, d in ipairs(o:GetDescendants()) do
        if isButton(d) and visible(d) then
            return d
        end
    end
    local a = o.Parent
    for _ = 1, 4 do
        if not a then
            break
        end
        if isButton(a) then
            return a
        end
        a = a.Parent
    end
    return nil
end

local function isYesObj(o)
    local n = string.lower(o.Name)
    if n == "yes" or n:match("^yes[_%s]") or n:match("[_%s]yes$") then
        return true
    end
    if o:IsA("TextLabel") or o:IsA("TextButton") then
        local t = cleanText(o.Text)
        t = t:gsub("[%s%p]", "")
        if t == "yes" then
            return true
        end
    end
    return false
end

-- Từ dòng chữ hỏi, leo dần lên các khung cha để tìm nút YES (khung gần nhất ưu tiên)
local function findYesNear(label)
    local box = label.Parent
    local anyBtn
    for _ = 1, 8 do
        if not box or box:IsA("PlayerGui") then
            break
        end
        for _, o in ipairs(box:GetDescendants()) do
            if o ~= label and visible(o) then
                if isYesObj(o) then
                    local b = buttonOf(o)
                    if b and visible(b) then
                        return b
                    end
                end
                if not anyBtn and isButton(o) then
                    anyBtn = o
                end
            end
        end
        if box:IsA("ScreenGui") then
            break
        end
        box = box.Parent
    end
    return anyBtn -- không thấy chữ YES thì lấy nút đầu tiên trong bảng
end

-- Bấm bằng nhiều cách liên tiếp cho tới khi bảng biến mất
local function forcePress(btn, label)
    local function gone()
        return not (label.Parent and visible(label)) or not (btn.Parent and visible(btn))
    end
    local function center()
        local p, s, i = btn.AbsolutePosition, btn.AbsoluteSize, GuiService:GetGuiInset()
        return p.X + s.X / 2, p.Y + s.Y / 2 + i.Y
    end
    local methods = {
        function() -- 1) gọi thẳng sự kiện của nút
            if typeof(firesignal) == "function" then
                pcall(firesignal, btn.Activated)
                pcall(firesignal, btn.MouseButton1Click)
                pcall(firesignal, btn.MouseButton1Down)
                pcall(firesignal, btn.MouseButton1Up)
            end
        end,
        function() -- 2) click chuột vào giữa nút
            local x, y = center()
            VIM:SendMouseMoveEvent(x, y, game)
            task.wait(0.05)
            VIM:SendMouseButtonEvent(x, y, 0, true, game, 1)
            task.wait(0.05)
            VIM:SendMouseButtonEvent(x, y, 0, false, game, 1)
        end,
        function() -- 3) điều hướng bằng phím: chọn nút rồi Enter
            ensureNav()
            GuiService.SelectedObject = btn
            task.wait(0.1)
            tap(Enum.KeyCode.Return)
        end,
    }
    for _ = 1, 3 do
        for _, m in ipairs(methods) do
            pcall(m)
            local t0 = tick()
            repeat
                task.wait(0.05)
            until gone() or tick() - t0 > 0.5
            if gone() then
                return true
            end
        end
    end
    return false
end

task.spawn(function()
    local lastPress = 0
    local coreTick = 0
    while env.AOTR_SESSION == SESSION do
        pcall(function()
            coreTick += 1
            local label = findStillPrompt(coreTick % 8 == 0)
            if label and tick() - lastPress > 1 then
                local btn = findYesNear(label)
                if btn then
                    log("Thấy 'Are you still playing?' -> bấm YES")
                    forcePress(btn, label)
                    lastPress = tick()
                else
                    log("Thấy 'still playing' nhưng chưa thấy nút YES")
                    print("[AOTR] Dòng chữ nằm ở:", label:GetFullName())
                    lastPress = tick() - 0.5
                end
            end
        end)
        task.wait(0.2)
    end
end)

-- ======================= KICK NGƯỜI CHƠI VỪA VÀO NGAY LẬP TỨC (chạy nền) =======================
-- Quét liên tục ~30 lần/giây. Có nút Kick hiện ra là bấm ngay.
-- Cách bấm đầu tiên KHÔNG đụng tới phím điều hướng nên không làm rối quá trình tạo mission.
local PLAYERS_PATH = { "Interface", "Missions", "Info", "Main", "Info", "Main", "Players" }

-- Ô của chính bạn thì bỏ qua (nếu có nút Kick nằm trong ô tên bạn)
local function isSelfSlot(slot)
    local n1, n2 = string.lower(player.Name), string.lower(player.DisplayName)
    for _, d in ipairs(slot:GetDescendants()) do
        if d:IsA("TextLabel") or d:IsA("TextButton") then
            local t = cleanText(d.Text)
            if t == n1 or t == n2 or t == "@" .. n1 then
                return true
            end
        end
    end
    return false
end

local function quickKickButtons(fallbackScan)
    local out = {}
    local root = findByPath(PLAYERS_PATH)
    if root then
        for _, slot in ipairs(root:GetChildren()) do
            local k = slot:FindFirstChild("Kick", true)
            if k and isButton(k) and shown(k) and not isSelfSlot(slot) then
                table.insert(out, k)
            end
        end
    elseif fallbackScan then
        -- không thấy khung Players theo đường dẫn: quét theo tên "Kick" trong Interface.Missions
        local m = findByPath({ "Interface", "Missions" })
        if m then
            for _, d in ipairs(m:GetDescendants()) do
                if d.Name == "Kick" and isButton(d) and shown(d) then
                    table.insert(out, d)
                end
            end
        end
    end
    return out
end

task.spawn(function()
    local attempts = setmetatable({}, { __mode = "k" })
    local lastTry = setmetatable({}, { __mode = "k" })
    local loops = 0
    while env.AOTR_SESSION == SESSION do
        loops += 1
        pcall(function()
            for _, b in ipairs(quickKickButtons(loops % 15 == 0)) do
                local n = attempts[b] or 0
                local gap = n < 6 and 0.15 or 1.5 -- bấm hụt nhiều thì giãn ra để khỏi spam
                if tick() - (lastTry[b] or 0) >= gap then
                    lastTry[b] = tick()
                    attempts[b] = n + 1
                    log("Kick người chơi vừa vào" .. (n > 0 and (" (lần " .. (n + 1) .. ")") or ""))
                    local method = n % 3
                    if method == 0 then
                        if typeof(firesignal) == "function" then
                            pcall(firesignal, b.Activated)
                            pcall(firesignal, b.MouseButton1Click)
                        end
                    elseif method == 1 then
                        local p, s, i = b.AbsolutePosition, b.AbsoluteSize, GuiService:GetGuiInset()
                        local x, y = p.X + s.X / 2, p.Y + s.Y / 2 + i.Y
                        VIM:SendMouseButtonEvent(x, y, 0, true, game, 1)
                        task.wait(0.03)
                        VIM:SendMouseButtonEvent(x, y, 0, false, game, 1)
                    else
                        ensureNav()
                        GuiService.SelectedObject = b
                        task.wait(0.05)
                        tap(Enum.KeyCode.Return)
                    end
                end
            end
        end)
        task.wait(0.03)
    end
end)

-- ======================= VÒNG LẶP CHÍNH =======================
task.spawn(function()
    local lobbySince
    -- Đang ở màn hình chọn slot thì chạy ngay, không chờ
    local startAt = tick() + 2
    while tick() < startAt and not titleVisible() do
        task.wait(0.1)
    end
    while env.AOTR_SESSION == SESSION do
        local ok, err = pcall(function()
            if not autoEnabled or creating then
                return
            end

            if titleVisible() then
                lobbySince = nil
                enterLobby()
                return
            end

            local leaveBtn = findByPath(CONFIG.LeavePath)
            local rewards = isButton(leaveBtn) and visible(leaveBtn)
            if rewards or (not lobbyVisible() and endScreenVisible()) then
                lobbySince = nil
                handleEnd()
                return
            end

            wasEnd = false
            leaveTries = 0

            if lobbyVisible() or creationScreenVisible() then
                lobbySince = lobbySince or tick()
                if not state.stopCreate and tick() - lobbySince >= CONFIG.LobbyDelay and tick() >= nextCreate then
                    -- Đang ở menu: đếm bao nhiêu cũng tạo phòng mới và đếm lại từ 0
                    lobbySince = nil
                    state.count = 0
                    state.inMission = false
                    saveState()
                    createMission()
                end
            else
                lobbySince = nil
            end
        end)
        if not ok then
            warn("[AOTR-Farm] Lỗi:", err)
        end
        task.wait(CONFIG.Tick)
    end
end)

-- Kiểm tra shadow ban ngay sau khi bật (~2 giây). Nếu chưa kết luận được (dữ liệu có thể chưa tải xong)
-- thì kiểm tra lại 1 lần sau khi tạo mission xong. Việc quét có nhường luồng nên chạy song song với tạo mission.
task.spawn(function()
    banStatus = "⏳ sắp kiểm tra..."
    task.wait(1.5)
    if env.AOTR_SESSION ~= SESSION then
        return
    end
    runCheck()
    if not banConclusive and env.AOTR_SESSION == SESSION then
        local t0 = tick()
        while not firstCreateDone and tick() - t0 < 120 and env.AOTR_SESSION == SESSION do
            task.wait(1)
        end
        task.wait(2)
        if env.AOTR_SESSION == SESSION then
            runCheck()
        end
    end
end)

log("Đã bật. Mission đã đếm:", state.count)
notify("Đã bật xong")
