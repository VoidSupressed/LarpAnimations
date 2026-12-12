--[[
	LarpAnimations  ·  v1.0
	------------------------------------------------------------------
	Emote browser with live 3D previews, built on top of the Syde UI
	library (vendored at lib/syde.lua and loaded from this repo at runtime).

	  * grid of cards, each one running the emote on a clone of your
	    own character inside its own ViewportFrame
	  * click a card to play the emote on your real character
	  * a floating playback bar appears at the bottom center while an
	    emote runs: live preview, progress, speed, loop, pause, restart,
	    prev/next, favourite, copy id and stop
	  * star = favourite, filters + search, no pagination
	  * Packs tab swaps the Animate script animation ids
	  * Configs can switch the preview between silhouette and your
	    character, change speed, and add emotes by asset id

	Everything it remembers lives under one folder:

	  LarpAnimations/
	    Emotes/   custom ids, favourites, ignored ids
	    Packs/    the movement pack in use
	    Configs/  preview mode, toggles, speed, notification slot
	    System/   syde theme, autoload flag and the boot caches

	Toggle the window with RightShift (Syde default).
]]

local APP_NAME = "LarpAnimations"
local APP_VERSION = "v1.0"

local BRAND = {
	-- brand mark: turned into a local asset at boot so the loader and the
	-- window can draw it (Roblox itself cannot load a web URL)
	icon = "https://media.discordapp.net/attachments/1526773425841111142/1581065740713463808/125bbf22ef74bb744838569a1fb845a9.png?ex=6b1dc1b7&is=6b1c7037&hm=69ea0c0f1761e5d5046f476a2b511ef7eeb1535e38eacdf72c3017a81bfda211&format=webp&quality=lossless",
	fallbackIcon = "110221114597158",
	discord = "https://discord.gg/8dFnsMKSGM",
	github = "https://github.com/VoidSupressed?tab=repositories",
}

-- vendored copy of the library, served from this repo so the hub does not
-- depend on the upstream project staying online
local SYDE_URL = "https://raw.githubusercontent.com/VoidSupressed/LarpAnimations/main/lib/syde.lua"

-- if the vendored file ever goes missing the hub still loads the original
-- source, and only then falls back to the on-disk cache
local SYDE_FALLBACK_URL = "https://raw.githubusercontent.com/essencejs/syde/refs/heads/main/source"

-- the library source is cached across reloads; it is only re-downloaded when
-- the cache is older than this, so reloading the hub is instant
local SYDE_CACHE_TTL = 15 * 60

-- bump this whenever lib/syde.lua changes: a re-executed script must not keep
-- running the previous source that getgenv is still holding
local SYDE_REVISION = 2

---------------------------------------------------------------------
-- BOOT CACHE
---------------------------------------------------------------------

-- survives a reload: the source is not downloaded twice and the brand icon
-- is not fetched twice either, so re-executing the script is instant
local BOOT = getgenv().LarpAnimationsBoot
if type(BOOT) ~= "table" then
	BOOT = {}
	getgenv().LarpAnimationsBoot = BOOT
end

local function httpBody(url)
	local request = (syn and syn.request) or (http and http.request) or http_request or request
	if type(request) == "function" then
		local ok, response = pcall(request, { Url = url, Method = "GET" })
		if ok and response and type(response.Body) == "string" and #response.Body > 0 then
			return response.Body
		end
	end
	local ok, body = pcall(function() return game:HttpGet(url, true) end)
	if ok and type(body) == "string" and #body > 0 then
		return body
	end
	return nil
end

-- discord serves the .png path as webp, which Roblox cannot decode, so the
-- image is converted through a public proxy first; the raw link is the fallback
local function urlEncode(value)
	return (value:gsub("[^%w%-%._~]", function(char)
		return string.format("%%%02X", string.byte(char))
	end))
end

local function iconCandidates()
	return {
		"https://images.weserv.nl/?url=" .. urlEncode(BRAND.icon) .. "&output=png",
		BRAND.icon,
	}
end

-- webp is rejected on purpose: Roblox does not decode it, so a webp cache
-- entry would render as an empty box
local function looksLikeImage(body)
	if type(body) ~= "string" or #body < 512 then return false end
	local head = body:sub(1, 4)
	return head == "\137PNG" or body:sub(1, 3) == "\255\216\255" or head == "GIF8"
end

-- everything the hub writes sits under one folder, including its caches
local DATA_ROOT = APP_NAME
local SYSTEM_DIR = DATA_ROOT .. "/System"
local ICON_FILE = SYSTEM_DIR .. "/icon.png"
local LEGACY_ICON_FILE = APP_NAME .. "_icon.png"
local SYDE_FILE = SYSTEM_DIR .. "/syde_source.lua"

-- the folder may not exist yet at boot, so it is created on demand here
local function ensureFolder(path)
	if type(isfolder) ~= "function" or type(makefolder) ~= "function" then return end
	if isfolder(path) then return end
	-- makefolder builds the parents too on every executor worth using
	pcall(makefolder, path)
end

local function resolveIcon()
	if type(BOOT.iconAsset) == "string" and BOOT.iconAsset ~= "" then
		return BOOT.iconAsset
	end

	local custom = getcustomasset or getsynasset
	if type(custom) ~= "function" or type(writefile) ~= "function" then
		return BRAND.fallbackIcon
	end

	ensureFolder(SYSTEM_DIR)

	local usable = false

	-- a half written or webp file makes Roblox draw nothing, so the cache is
	-- validated instead of trusted
	if type(isfile) == "function" and isfile(ICON_FILE) and type(readfile) == "function" then
		local ok, content = pcall(readfile, ICON_FILE)
		usable = ok and looksLikeImage(content)
		if not usable and type(delfile) == "function" then
			pcall(delfile, ICON_FILE)
		end
	end

	-- builds before the folder existed kept the png in the root
	if not usable and type(isfile) == "function" and isfile(LEGACY_ICON_FILE) then
		local ok, content = pcall(readfile, LEGACY_ICON_FILE)
		if ok and looksLikeImage(content) then
			usable = pcall(writefile, ICON_FILE, content)
			if usable and type(delfile) == "function" then
				pcall(delfile, LEGACY_ICON_FILE)
			end
		end
	end

	if not usable then
		for _, url in ipairs(iconCandidates()) do
			local body = httpBody(url)
			if looksLikeImage(body) then
				local ok = pcall(writefile, ICON_FILE, body)
				if ok then
					usable = true
					break
				end
			end
		end
	end
	if not usable then
		return BRAND.fallbackIcon
	end

	local ok, path = pcall(custom, ICON_FILE)
	if ok and type(path) == "string" and path ~= "" then
		BOOT.iconAsset = path
		return path
	end
	return BRAND.fallbackIcon
end

local function readSydeDiskCache()
	if type(isfile) ~= "function" or not isfile(SYDE_FILE) then return nil end
	if type(readfile) ~= "function" then return nil end
	local ok, content = pcall(readfile, SYDE_FILE)
	if ok and type(content) == "string" and #content > 10000 then return content end
	return nil
end

local function writeSydeDiskCache(source)
	if type(writefile) ~= "function" then return end
	ensureFolder(SYSTEM_DIR)
	pcall(writefile, SYDE_FILE, source)
end

local function fetchSydeSource()
	local cached = BOOT.sydeSource
	local age = os.time() - (tonumber(BOOT.sydeFetchedAt) or 0)
	if type(cached) == "string" and #cached > 10000 and age < SYDE_CACHE_TTL
		and tonumber(BOOT.sydeRevision) == SYDE_REVISION then
		return cached
	end

	local source
	for _, url in ipairs({ SYDE_URL, SYDE_FALLBACK_URL }) do
		local ok, body = pcall(function() return game:HttpGet(url, true) end)
		if ok and type(body) == "string" and #body > 10000 then
			source = body
			break
		end
	end

	if not source then
		-- both raw links are gone or the network is down: the hub still boots
		source = readSydeDiskCache()
		if not source then
			error("could not download the syde source")
		end
		warn("[" .. APP_NAME .. "] network down, using the cached syde source")
		BOOT.sydeSource = source
		BOOT.sydeFetchedAt = os.time()
		return source
	end

	BOOT.sydeSource = source
	BOOT.sydeFetchedAt = os.time()
	BOOT.sydeRevision = SYDE_REVISION
	writeSydeDiskCache(source)
	return source
end

-- the loader builds itself inside syde:Load, so the brand mark is painted
-- onto it while it is on screen instead of after the fact
local function patchLoaderIcon(icon)
	if type(icon) ~= "string" or icon == "" then return end
	-- a bare id needs its prefix; a custom asset path is already complete
	local image = icon:match("^%d+$") and ("rbxassetid://" .. icon) or icon
	task.spawn(function()
		local core = (gethui and gethui()) or game:GetService("CoreGui")
		local deadline = os.clock() + 10
		while os.clock() < deadline do
			local loader = nil
			for _, child in ipairs(core:GetChildren()) do
				local frame = child:FindFirstChild("loader")
				if frame and frame:FindFirstChild("profile") then
					loader = frame
					break
				end
			end
			if loader then
				local profile = loader:FindFirstChild("profile")
				pcall(function() profile.Image = image end)
				for _, item in ipairs(profile:GetDescendants()) do
					if item:IsA("ImageLabel") or item:IsA("ImageButton") then
						pcall(function() item.Image = image end)
					end
				end
			end
			task.wait(0.1)
		end
	end)
end

-- a silent `return` made a failed boot look like a dead script, so the
-- reason is now drawn on screen in a tiny card
local function showBootError(reason)
	warn("[" .. APP_NAME .. "] boot failed: " .. tostring(reason))
	local ok = pcall(function()
		local core = (gethui and gethui()) or game:GetService("CoreGui")
		local gui = Instance.new("ScreenGui")
		gui.Name = APP_NAME .. "_BootError"
		gui.IgnoreGuiInset = true
		gui.ResetOnSpawn = false
		gui.DisplayOrder = 999999
		gui.Parent = core

		local card = Instance.new("Frame")
		card.AnchorPoint = Vector2.new(0.5, 0.5)
		card.Position = UDim2.fromScale(0.5, 0.5)
		card.Size = UDim2.fromOffset(340, 112)
		card.BackgroundColor3 = Color3.fromRGB(18, 18, 18)
		card.BorderSizePixel = 0
		card.Parent = gui
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 12)
		corner.Parent = card

		local title = Instance.new("TextLabel")
		title.BackgroundTransparency = 1
		title.Position = UDim2.fromOffset(16, 14)
		title.Size = UDim2.new(1, -32, 0, 18)
		title.Font = Enum.Font.GothamBold
		title.TextSize = 13
		title.TextXAlignment = Enum.TextXAlignment.Left
		title.TextColor3 = Color3.fromRGB(255, 255, 255)
		title.Text = APP_NAME .. "  ·  could not start"
		title.Parent = card

		local body = Instance.new("TextLabel")
		body.BackgroundTransparency = 1
		body.Position = UDim2.fromOffset(16, 38)
		body.Size = UDim2.new(1, -32, 0, 58)
		body.Font = Enum.Font.Gotham
		body.TextSize = 11
		body.TextWrapped = true
		body.TextXAlignment = Enum.TextXAlignment.Left
		body.TextYAlignment = Enum.TextYAlignment.Top
		body.TextColor3 = Color3.fromRGB(150, 150, 150)
		body.Text = tostring(reason)
		body.Parent = card

		task.delay(9, function()
			pcall(function() gui:Destroy() end)
		end)
	end)
	if not ok then return end
end

---------------------------------------------------------------------
-- SINGLE INSTANCE
---------------------------------------------------------------------

-- a second copy of the hub would run a second AnimationPlayed watcher and
-- raise a duplicate notification for every emote, so the previous copy is
-- always torn down before this one boots
local function teardownPrevious()
	local cleanup = getgenv().LarpAnimationsCleanup or getgenv().AnimHubCleanup
	if type(cleanup) == "function" then
		pcall(cleanup)
	end
	local core = (gethui and gethui()) or game:GetService("CoreGui")
	for _, child in ipairs(core:GetChildren()) do
		if child.Name == "sydeUILoader" or child.Name == APP_NAME .. "_BootError"
			or child.Name == APP_NAME .. "_Overlay"
			or child.Name == APP_NAME .. "_Config" then
			pcall(function() child:Destroy() end)
		elseif child:FindFirstChild("sydeUILoader") then
			for _, note in ipairs(child:GetDescendants()) do
				if note.Name == "DetectedAnimation" then
					pcall(function() note:Destroy() end)
				end
			end
		end
	end
end

teardownPrevious()

---------------------------------------------------------------------
-- BOOT
---------------------------------------------------------------------

local ICON = resolveIcon()
patchLoaderIcon(ICON)

pcall(function()
	local probe = Instance.new("ImageLabel")
	probe.Image = ICON
	game:GetService("ContentProvider"):PreloadAsync({ probe })
	probe:Destroy()
end)

local okBoot, syde = pcall(function()
	return (loadstring or load)(fetchSydeSource())()
end)

if not okBoot or type(syde) ~= "table" then
	showBootError(syde)
	return
end

local Players     = game:GetService("Players")
local RunService  = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local LP = Players.LocalPlayer

local Font = Font.new
local FONT_FAMILY = "rbxasset://fonts/families/GothamSSm.json"
local function fontFace(weight)
	return Font(FONT_FAMILY, weight or Enum.FontWeight.Medium)
end

local WEIGHT = Enum.FontWeight

local COLORS = {
	card   = Color3.fromRGB(18, 18, 18),
	cardHover = Color3.fromRGB(26, 26, 26),
	inner  = Color3.fromRGB(11, 11, 11),
	text   = Color3.fromRGB(255, 255, 255),
	sub    = Color3.fromRGB(118, 118, 118),
	dim    = Color3.fromRGB(74, 74, 74),
	good   = Color3.fromRGB(120, 225, 160),
	paid   = Color3.fromRGB(245, 205, 120),
	gold   = Color3.fromRGB(255, 200, 70),
	black  = Color3.fromRGB(0, 0, 0),
}

local ACCENT = syde.theme.Accent

---------------------------------------------------------------------
-- DATA
---------------------------------------------------------------------

local Emotes = {
	{ A = "507770239"; N = "Wave";    V = "Free" };
	{ A = "507770453"; N = "Point";   V = "Free" };
	{ A = "507770677"; N = "Cheer";   V = "Free" };
	{ A = "507770818"; N = "Laugh";   V = "Free" };
	{ A = "507771019"; N = "Dance 1"; V = "Free" };
	{ A = "507776043"; N = "Dance 2"; V = "Free" };
	{ A = "507777268"; N = "Dance 3"; V = "Free" };
}

local Bundles = {
	{ N = "Adidas"; V = "??? Robux"; P = "Walk"; A = {
		Walk = "122150855457006"; Run = "82598234841035"; Fall = "98600215928904";
		Jump = "75290611992385"; Climb = "88763136693023"; Swim = "133308483266208";
		IdleSwim = "109346520324160"; Idle1 = "122257458498464"; Idle2 = "102357151005774";
	} };
	{ N = "Endless Aura Floating"; V = "??? Robux"; P = "Idle1"; A = {
		Walk = "84782014405060"; Run = "84782014405060"; Fall = nil;
		Jump = "140300561900880"; Climb = nil; Swim = nil;
		IdleSwim = nil; Idle1 = "133226513780673"; Idle2 = "133226513780673";
	} };
	{ N = "Christmas Nonchalant Ice Skating"; V = "300 Robux"; P = "Walk"; A = {
		Walk = "128900487498941"; Run = "128900487498941"; Fall = nil;
		Jump = "126349690225759"; Climb = nil; Swim = nil;
		IdleSwim = nil; Idle1 = "133226513780673"; Idle2 = "100221409582971";
	} };
	{ N = "Vampire Animation"; V = "??? Robux"; P = "Walk"; A = {
		Walk = "10921326949"; Run = "10921320299"; Fall = "10921321317";
		Jump = "10921322186"; Climb = "10921314188"; Swim = "10921324408";
		IdleSwim = "10921325443"; Idle1 = "10921315373"; Idle2 = "10921316709";
		Pose = "10921317792";
	} };
	{ N = "Ninja Animation"; V = "??? Robux"; P = "Walk"; A = {
		Walk = "10921162768"; Run = "10921157929"; Fall = "10921159222";
		Jump = "10921160088"; Climb = "10921154678"; Swim = "10921161002";
		IdleSwim = "10922757002"; Idle1 = "10921155160"; Idle2 = "10921155867";
		Pose = "10921156883";
	} };
	{ N = "Maliss's"; V = "??? Robux"; P = "Walk"; A = {
		Walk = "81931167118728"; Run = "118375157537412"; Fall = "10921159222";
		Jump = "10921160088"; Climb = "10921154678"; Swim = "10921161002";
		IdleSwim = "10922757002"; Idle1 = "85735421117197"; Idle2 = "136463789054516";
		Pose = "10921156883";
	} };
}

-- Animate script slot targeted by each bundle id
local KEYPATH = {
	Swim     = { "swim", "Swim" };
	Run      = { "run", "RunAnim" };
	Walk     = { "walk", "WalkAnim" };
	Fall     = { "fall", "FallAnim" };
	Jump     = { "jump", "JumpAnim" };
	Climb    = { "climb", "ClimbAnim" };
	Idle1    = { "idle", "Animation1" };
	Idle2    = { "idle", "Animation2" };
	Idle3    = { "idle", "Animation3" };
	IdleSwim = { "swimidle", "SwimIdle" };
}

local function cleanId(id)
	return (tostring(id or ""):gsub("[^%d]", ""))
end

for _, emote in ipairs(Emotes) do
	emote.A = cleanId(emote.A)
end

---------------------------------------------------------------------
-- STATE
---------------------------------------------------------------------

-- animation ids the hub already knows about: the watcher never prompts twice
local knownIds = {}
local ignoredByUser = {}
local defaultIds = {}
local hubConnections = {}   -- everything the cleanup has to disconnect
local hubRunning = true     -- flipped off by the cleanup, stops background loops
local playbackPaused = false -- shared by the playback bar and the speed slider

local function rememberAnim(id)
	id = cleanId(id)
	if id ~= "" then knownIds[id] = true end
	return id
end

local Hub = {
	emotes    = {},
	bundles   = Bundles,
	favorites = {},
	favOrder  = {},   -- favourites newest-first, used by the Fav filter
	filter    = "All",
	search    = "",
	ignored   = {},
	ownTracks = {},
	playing   = nil,
	equipped  = nil,
	renders   = {},
	settings  = {
		mode       = "My Character", -- Silhouette | My Character
		spin       = true,
		stopOnMove = true,
		speed      = 1,
		loop       = true,           -- replay an emote when it reaches the end
		watch      = true,           -- detect animations you start yourself
		notifyPos  = "bottom-right", -- where detected animations pop up
	},
}

for index, emote in ipairs(Emotes) do
	Hub.emotes[index] = emote
	rememberAnim(emote.A)
end

for _, bundle in ipairs(Bundles) do
	for _, id in pairs(bundle.A) do
		rememberAnim(id)
	end
end

local function itemName(item)
	return item.N or item.Name or "?"
end

local function itemValue(item)
	return item.V or item.Value or "Free"
end

---------------------------------------------------------------------
-- STORAGE  (LarpAnimations/<Folder>/<file>.json)
---------------------------------------------------------------------

-- everything the hub remembers lives on disk, one folder per concern:
--   Emotes/  custom emotes, favourites, ignored ids
--   Packs/   which core movement pack is equipped
--   Configs/ preview mode, toggles, speed, notification slot
--   System/  the syde interface theme, its autoload flag and the boot caches
local FS = {
	root    = DATA_ROOT,
	emotes  = DATA_ROOT .. "/Emotes",
	packs   = DATA_ROOT .. "/Packs",
	configs = DATA_ROOT .. "/Configs",
	system  = SYSTEM_DIR,
	icon    = ICON_FILE,
	syde    = SYDE_FILE,
}

local HttpService = game:GetService("HttpService")

local Storage = { ready = true }

for _, name in ipairs({ "isfolder", "makefolder", "isfile", "readfile", "writefile" }) do
	if type(getfenv()[name]) ~= "function" then
		Storage.ready = false
	end
end

function Storage.ensure()
	if not Storage.ready then return false end
	for _, folder in ipairs({ FS.root, FS.emotes, FS.packs, FS.configs, FS.system }) do
		if not isfolder(folder) then
			local ok = pcall(makefolder, folder)
			if not ok or not isfolder(folder) then
				Storage.ready = false
				return false
			end
		end
	end
	return true
end

function Storage.read(path)
	if not Storage.ready or not isfile(path) then return nil end
	local ok, content = pcall(readfile, path)
	if not ok or type(content) ~= "string" or content == "" then return nil end
	local success, result = pcall(function() return HttpService:JSONDecode(content) end)
	if success and type(result) == "table" then return result end
	return nil
end

function Storage.write(path, data)
	if not Storage.ready then return false end
	local ok = pcall(function()
		writefile(path, HttpService:JSONEncode(data))
	end)
	return ok
end

Storage.ensure()

local function itemKey(item)
	if not item then return nil end
	if type(item.A) == "string" then
		return "emote:" .. item.A
	end
	return "pack:" .. tostring(itemName(item))
end

local function findItemByKey(key)
	if type(key) ~= "string" then return nil end
	for _, emote in ipairs(Hub.emotes) do
		if itemKey(emote) == key then return emote end
	end
	for _, bundle in ipairs(Hub.bundles) do
		if itemKey(bundle) == key then return bundle end
	end
	return nil
end

local Persist = { pendingPack = nil }

-- custom emotes keep the order they were added in
do
	local data = Storage.read(FS.emotes .. "/custom.json")
	if data and type(data.emotes) == "table" then
		for index = #data.emotes, 1, -1 do
			local entry = data.emotes[index]
			if type(entry) == "table" and entry.A then
				local id = cleanId(entry.A)
				local exists = false
				for _, emote in ipairs(Hub.emotes) do
					if emote.A == id then exists = true break end
				end
				if id ~= "" and not exists then
					table.insert(Hub.emotes, 1, {
						A = id,
						N = entry.N or ("Animation " .. id),
						V = "Custom",
					})
					rememberAnim(id)
				end
			end
		end
	end
end

-- favourites are stored as keys, then resolved back into the live items
do
	local data = Storage.read(FS.emotes .. "/favorites.json")
	if data and type(data.order) == "table" then
		for _, key in ipairs(data.order) do
			local item = findItemByKey(key)
			if item and not Hub.favorites[item] then
				Hub.favorites[item] = true
				table.insert(Hub.favOrder, item)
			end
		end
	end
end

do
	local data = Storage.read(FS.emotes .. "/ignored.json")
	if data and type(data.ids) == "table" then
		for _, id in ipairs(data.ids) do
			id = cleanId(id)
			if id ~= "" then
				ignoredByUser[id] = true
				rememberAnim(id)
			end
		end
	end
end

do
	local data = Storage.read(FS.packs .. "/selected.json")
	if data and type(data.key) == "string" and data.key ~= "" then
		Persist.pendingPack = data.key
	end
end

local savedConfig = Storage.read(FS.configs .. "/hub.json")

---------------------------------------------------------------------
-- SYSTEM FOLDER  (syde interface theme + autoload flag)
---------------------------------------------------------------------

function Persist.autoloadPath()
	return FS.system .. "/_autoload.txt"
end

function Persist.getAutoload()
	if not Storage.ready or not isfile(Persist.autoloadPath()) then return nil end
	local ok, content = pcall(readfile, Persist.autoloadPath())
	if not ok or type(content) ~= "string" then return nil end
	return content:match("^%s*(.-)%s*$") == "1"
end

function Persist.setAutoload(on)
	if not Storage.ready then return false end
	return (pcall(writefile, Persist.autoloadPath(), on and "1" or "0"))
end

-- the interface half of the System folder. syde keeps most of the theme page in
-- SettingsFlags and the element flags in Flags, so one file holds both:
--   interface.json     { _version, settings = {...}, <element flags> }
--   SettingsConfig.lua  the SettingsFlags alone, the format syde's drawer reads
function Persist.flagValue(flag)
	if flag.Type == "ColorPicker" then
		return flag.Color and syde:ColorPack(flag.Color) or nil
	end
	if flag.V ~= nil then return flag.V end
	if flag.Color then return syde:ColorPack(flag.Color) end
	if flag.StarterValue ~= nil then return flag.StarterValue end
	return nil
end

function Persist.saveInterface()
	local data = { _version = 1, settings = {} }

	for name, flag in pairs(syde.Flags or {}) do
		local value = Persist.flagValue(flag)
		if value ~= nil then data[name] = value end
	end

	for name, flag in pairs(syde.SettingsFlags or {}) do
		local value = Persist.flagValue(flag)
		if value ~= nil then data.settings[name] = value end
	end

	Storage.write(FS.system .. "/interface.json", data)
	return Storage.write(FS.system .. "/SettingsConfig.lua", data.settings)
end

local function applyFlag(flag, value)
	if not flag then return false end
	if flag.Type == "ColorPicker" then
		local ok, color = pcall(function() return syde:ColorUnpack(value) end)
		if not ok or not color then return false end
		if flag.Set then pcall(function() flag:Set(color, true) end) end
		flag.Color = color
		return true
	end
	if flag.Set then
		pcall(function() flag:Set(value, true) end)
		return true
	end
	if flag.V ~= nil then
		flag.V = value
		return true
	end
	return false
end

function Persist.loadInterface()
	local data = Storage.read(FS.system .. "/interface.json")
	local touched = false

	for name, value in pairs((data and data.settings) or {}) do
		if applyFlag(syde.SettingsFlags and syde.SettingsFlags[name], value) then
			touched = true
		end
	end

	for name, value in pairs(data or {}) do
		if name ~= "_version" and name ~= "settings" then
			if applyFlag(syde.Flags and syde.Flags[name], value) then
				touched = true
			end
		end
	end

	-- older folders only have the syde-format file
	if not data then
		for name, value in pairs(Storage.read(FS.system .. "/SettingsConfig.lua") or {}) do
			if applyFlag(syde.SettingsFlags and syde.SettingsFlags[name], value) then
				touched = true
			end
		end
	end

	return touched
end

-- a favourite only counts while its card is still in the list, so a removed
-- custom emote cannot leave a dangling key behind in favorites.json
local function isLive(item)
	for _, emote in ipairs(Hub.emotes) do
		if emote == item then return true end
	end
	for _, bundle in ipairs(Hub.bundles) do
		if bundle == item then return true end
	end
	return false
end

function Persist.pruneFavorites()
	local kept = {}
	for _, item in ipairs(Hub.favOrder) do
		if isLive(item) and Hub.favorites[item] then
			table.insert(kept, item)
		else
			Hub.favorites[item] = nil
		end
	end
	Hub.favOrder = kept
end

function Persist.saveEmotes()
	Persist.pruneFavorites()
	local custom = {}
	for _, emote in ipairs(Hub.emotes) do
		if itemValue(emote) == "Custom" then
			table.insert(custom, { A = emote.A, N = itemName(emote) })
		end
	end

	local order = {}
	for _, item in ipairs(Hub.favOrder) do
		local key = itemKey(item)
		if key and Hub.favorites[item] then table.insert(order, key) end
	end
	local ignored = {}
	for id in pairs(ignoredByUser) do
		table.insert(ignored, tostring(id))
	end

	Storage.write(FS.emotes .. "/custom.json", { emotes = custom })
	Storage.write(FS.emotes .. "/favorites.json", { order = order })
	Storage.write(FS.emotes .. "/ignored.json", { ids = ignored })
end

function Persist.savePacks()
	Storage.write(FS.packs .. "/selected.json", { key = itemKey(Hub.equipped) or "" })
end

function Persist.saveConfig()
	local settings = Hub.settings
	Storage.write(FS.configs .. "/hub.json", {
		filter = Hub.filter,
		settings = {
			mode = settings.mode,
			spin = settings.spin,
			stopOnMove = settings.stopOnMove,
			speed = settings.speed,
			loop = settings.loop,
			watch = settings.watch,
			notifyPos = settings.notifyPos,
		},
	})
end

local saveQueue = {}
local saveScheduled = false

local SAVE_JOBS = {
	emotes = Persist.saveEmotes,
	packs = Persist.savePacks,
	configs = Persist.saveConfig,
}

-- one debounce for the whole script: a burst of changes writes once
function Persist.save(...)
	if not Storage.ready then return end
	for _, scope in ipairs({ ... }) do
		saveQueue[scope] = true
	end
	if saveScheduled then return end
	saveScheduled = true
	task.delay(0.6, function()
		saveScheduled = false
		for scope in pairs(saveQueue) do
			saveQueue[scope] = nil
			local job = SAVE_JOBS[scope]
			if job then pcall(job) end
		end
	end)
end

function Persist.applyConfig(source, onlySettings)
	local data = source or savedConfig
	if type(data) ~= "table" then return false end
	local settings = data.settings
	if type(settings) == "table" then
		if settings.mode == "Silhouette" or settings.mode == "My Character" then
			Hub.settings.mode = settings.mode
		end
		if type(settings.spin) == "boolean" then Hub.settings.spin = settings.spin end
		if type(settings.stopOnMove) == "boolean" then Hub.settings.stopOnMove = settings.stopOnMove end
		if type(settings.speed) == "number" then
			Hub.settings.speed = math.clamp(settings.speed, 0.25, 2)
		end
		if type(settings.loop) == "boolean" then Hub.settings.loop = settings.loop end
		if type(settings.watch) == "boolean" then Hub.settings.watch = settings.watch end
		if type(settings.notifyPos) == "string" then
			-- mirrors NOTIFY_POSITIONS, which is declared further down
			local valid = {
				["top-left"] = true, ["top"] = true, ["top-right"] = true,
				["left"] = true, ["right"] = true,
				["bottom-left"] = true, ["bottom"] = true, ["bottom-right"] = true,
				["syde"] = true,
			}
			if valid[settings.notifyPos] then
				Hub.settings.notifyPos = settings.notifyPos
			end
		end
	end
	if onlySettings ~= true then
		if data.filter == "Favorites" or data.filter == "Free"
			or data.filter == "Custom" or data.filter == "All" then
			Hub.filter = data.filter
		elseif data.filter == "Paid" then
			-- paid emotes are gone from the shipped list, old saves fall back
			Hub.filter = "All"
		end
	end
	return true
end

Persist.applyConfig()

local function isFree(item)
	return itemValue(item) == "Free"
end

local function isBundle(item)
	return type(item.A) == "table" or item.Anims ~= nil
end

-- keeps the favourites list ordered by the moment you starred something:
-- the newest favourite always shows up first inside the Fav filter
local function setFavOrder(item, on)
	for index = #Hub.favOrder, 1, -1 do
		if Hub.favOrder[index] == item then
			table.remove(Hub.favOrder, index)
		end
	end
	if on then
		table.insert(Hub.favOrder, 1, item)
	end
end

local function previewAnimId(item)
	if type(item.A) == "string" then return item.A end
	if item.Anim then return item.Anim end
	local anims = item.A or item.Anims or {}
	return anims[item.P or "Walk"] or anims.Idle1 or anims.Walk or ""
end

---------------------------------------------------------------------
-- EMOTE SETTINGS  (per-emote bind / speed / loop / name)
---------------------------------------------------------------------

-- the right-click panel writes into this table, keyed by asset id so a
-- setting survives renames, reorders and reloads
local EmoteConfig = {
	data = {},
	capturing = false,
	path = FS.emotes .. "/settings.json",
}

-- the card badge has room for seven characters and nothing else
local KEY_SHORT = {
	LeftShift = "LSHIFT", RightShift = "RSHIFT",
	LeftControl = "LCTRL", RightControl = "RCTRL",
	LeftAlt = "LALT", RightAlt = "RALT",
	LeftMeta = "LMETA", RightMeta = "RMETA",
	Backspace = "BKSP", Delete = "DEL", Return = "ENTER",
	CapsLock = "CAPS", Space = "SPACE", Escape = "ESC",
}

local function bindKeyCode(name)
	if type(name) ~= "string" or name == "" then return nil end
	local ok, key = pcall(function() return Enum.KeyCode[name] end)
	if ok and key and key ~= Enum.KeyCode.Unknown then return key end
	return nil
end

local function configFor(item, create)
	if not item then return nil end
	local key = itemKey(item)
	if not key then return nil end
	local config = EmoteConfig.data[key]
	if not config and create then
		config = {}
		EmoteConfig.data[key] = config
	end
	return config
end
EmoteConfig.configFor = configFor

-- readers used all over the script: card previews, playEmote and the bar
function EmoteConfig.speedOf(item)
	local config = configFor(item)
	if config and type(config.speed) == "number" then return config.speed end
	return Hub.settings.speed
end

function EmoteConfig.hasSpeed(item)
	local config = configFor(item)
	return config ~= nil and type(config.speed) == "number"
end

function EmoteConfig.loopOf(item)
	local config = configFor(item)
	if config and type(config.loop) == "boolean" then return config.loop end
	return Hub.settings.loop ~= false
end

function EmoteConfig.hasLoop(item)
	local config = configFor(item)
	return config ~= nil and type(config.loop) == "boolean"
end

function EmoteConfig.bindOf(item)
	local config = configFor(item)
	return config and bindKeyCode(config.bind) or nil
end

function EmoteConfig.bindLabel(item)
	local key = EmoteConfig.bindOf(item)
	return key and key.Name or nil
end

function EmoteConfig.shortLabel(item)
	local key = EmoteConfig.bindOf(item)
	if not key then return nil end
	local name = KEY_SHORT[key.Name] or string.upper(key.Name)
	if #name > 7 then name = string.sub(name, 1, 7) end
	return name
end

function EmoteConfig.itemForBind(key)
	if not key or key == Enum.KeyCode.Unknown then return nil end
	for _, item in ipairs(Hub.emotes) do
		local bound = EmoteConfig.bindOf(item)
		if bound and bound == key then return item end
	end
	return nil
end

-- takes one record exactly as it is stored on disk, so the boot loader and
-- the config importer agree on what a valid entry looks like
function EmoteConfig.applyRecord(key, raw)
	if type(key) ~= "string" or type(raw) ~= "table" then return false end

	local config = {}
	if bindKeyCode(raw.bind) then config.bind = raw.bind end
	if type(raw.speed) == "number" then
		config.speed = math.clamp(math.floor(raw.speed * 20 + 0.5) / 20, 0.25, 2)
	end
	if type(raw.loop) == "boolean" then config.loop = raw.loop end
	if type(raw.name) == "string" and raw.name ~= "" then config.name = raw.name end

	if not next(config) then
		EmoteConfig.data[key] = nil
		return false
	end

	EmoteConfig.data[key] = config

	local item = findItemByKey(key)
	if item and config.name then
		-- `base` is the name before the first rename, kept so RESET can
		-- restore it even when the custom name was already saved to disk
		config.base = type(raw.base) == "string" and raw.base or item.N
		item.N = config.name
	end

	return true
end

do
	local data = Storage.read(EmoteConfig.path)
	local saved = type(data) == "table" and data.emotes or nil
	if type(saved) == "table" then
		for key, raw in pairs(saved) do
			EmoteConfig.applyRecord(key, raw)
		end
	end
end

---------------------------------------------------------------------
-- ANIMATION PLUMBING
---------------------------------------------------------------------

local function normId(id)
	id = tostring(id or "")
	if string.find(id, "rbxassetid://", 1, true) or string.find(id, "http", 1, true) then
		return id
	end
	return "rbxassetid://" .. id
end

local function getAnimator()
	local char = LP.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum then return end
	return hum:FindFirstChildOfClass("Animator") or Instance.new("Animator", hum)
end

local function toast(message)
	pcall(function()
		syde:Toast({ Content = tostring(message), Duration = 2 })
	end)
end

local function refreshStyles()
	for _, render in ipairs(Hub.renders) do
		if type(render) == "table" and type(render.style) == "function" then
			pcall(render.style, render)
		end
	end
end

local function stopEmote()
	local playing = Hub.playing
	if not playing then return false end
	Hub.playing = nil
	playbackPaused = false
	pcall(function() playing.track:Stop(0.15) end)
	task.delay(0.2, function()
		pcall(function() playing.track:Destroy() end)
	end)
	refreshStyles()
	return true
end

local function playEmote(item, quiet)
	if Hub.playing and Hub.playing.item == item then
		stopEmote()
		return
	end

	stopEmote()

	local animator = getAnimator()
	if not animator then
		if not quiet then toast("No character to animate") end
		return
	end

	local animation = Instance.new("Animation")
	animation.AnimationId = normId(item.A)

	local ok, track = pcall(function()
		return animator:LoadAnimation(animation)
	end)

	if not ok or not track then
		if not quiet then toast("Couldn't load " .. itemName(item)) end
		return
	end

	track.Priority = Enum.AnimationPriority.Action4
	track.Looped = EmoteConfig.loopOf(item)
	playbackPaused = false
	-- flagged before playing so the watcher knows it came from the hub
	Hub.ownTracks[track] = true
	track:Play(0.2)
	track:AdjustSpeed(EmoteConfig.speedOf(item))

	Hub.playing = { item = item, track = track }

	track.Stopped:Connect(function()
		Hub.ownTracks[track] = nil
		if Hub.playing and Hub.playing.track == track then
			Hub.playing = nil
			refreshStyles()
		end
	end)

	refreshStyles()
	if not quiet then
		toast("Playing  " .. itemName(item))
	end
end

local function rebuildGrids()
	for _, render in ipairs(Hub.renders) do
		if type(render) == "table" and type(render.renderCards) == "function" then
			pcall(render.renderCards, render)
		end
	end
end

function Hub.addEmote(id, name, silent)
	id = cleanId(id)
	if id == "" then return end

	-- "507770239", "rbxassetid://507770239" and plain junk all land here, so a
	-- short id is almost always a paste mistake and would only cost a bad card
	if #id < 5 then
		if silent ~= true then
			toast("That doesn't look like an asset id")
		end
		return
	end

	for _, emote in ipairs(Hub.emotes) do
		if emote.A == id then
			if silent ~= true then
				toast("Already in the list")
			end
			return
		end
	end

	local entry = { A = id, N = name or ("Animation " .. id), V = "Custom" }
	table.insert(Hub.emotes, 1, entry)
	rememberAnim(id)
	rebuildGrids()
	Persist.save("emotes")

	if silent == true then
		return entry
	end

	-- glide back to the top so the new card is actually in view
	task.defer(function()
		for _, render in ipairs(Hub.renders) do
			local scroller = render.scroller
			if scroller and scroller.CanvasPosition.Y > 4 then
				pcall(function()
					TweenService:Create(scroller,
						TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
						{ CanvasPosition = Vector2.new(scroller.CanvasPosition.X, 0) }):Play()
				end)
			end
		end
	end)

	toast("Added  " .. itemName(entry))
	return entry
end

-- only emotes added by id can leave the list; the default ones are always there
function Hub.removeEmote(id)
	id = cleanId(id)
	if id == "" then return false end

	for index, emote in ipairs(Hub.emotes) do
		if emote.A == id and itemValue(emote) == "Custom" then
			table.remove(Hub.emotes, index)
			Hub.favorites[emote] = nil

			local order = {}
			for _, other in ipairs(Hub.favOrder) do
				if other ~= emote then table.insert(order, other) end
			end
			Hub.favOrder = order

			Persist.save("emotes")
			rebuildGrids()
			toast("Removed  " .. itemName(emote))
			return true
		end
	end
	return false
end

function Hub.ignoreEmote(id)
	id = cleanId(id)
	if id == "" then return end
	ignoredByUser[id] = true
	rememberAnim(id)
	Persist.save("emotes")
	toast("Ignored  " .. id)
end

function Hub.forgetIgnored()
	for id in pairs(ignoredByUser) do
		ignoredByUser[id] = nil
		if not defaultIds[id] then
			knownIds[id] = nil
		end
	end
	Persist.save("emotes")
	toast("Ignored list cleared")
end

---------------------------------------------------------------------
-- CORE MOVEMENT
---------------------------------------------------------------------

local defaultAnimIds = {}

local function findAnim(animate, path)
	if not path then return nil end
	local node = animate
	for _, key in ipairs(path) do
		node = node and node:FindFirstChild(key)
	end
	return (node and node:IsA("Animation")) and node or nil
end

local function cacheDefaults(char, animate)
	local cached = defaultAnimIds[char]
	if cached then return cached end
	cached = {}
	for key, path in pairs(KEYPATH) do
		local animation = findAnim(animate, path)
		if animation and animation.AnimationId ~= "" then
			cached[key] = animation.AnimationId
		end
	end
	if next(cached) then
		defaultAnimIds[char] = cached
	end
	return cached
end

local function stopAllTracks(char)
	stopEmote()
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local animator = hum and hum:FindFirstChildOfClass("Animator")
	if animator then
		for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
			pcall(function() track:Stop(0); track:Destroy() end)
		end
	end
end

local function restartAnimate(char)
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum then return end
	stopAllTracks(char)
	pcall(function()
		local env = getsenv(char:FindFirstChild("Animate"))
		if type(env) == "table" and type(env.stopAllAnimations) == "function" then
			env.stopAllAnimations()
		end
	end)
	if hum.Health > 0 then
		local previous = hum:GetState()
		pcall(function() hum:ChangeState(Enum.HumanoidStateType.PlatformStanding) end)
		task.wait(0.22)
		pcall(function()
			local resume = previous == Enum.HumanoidStateType.PlatformStanding
				and Enum.HumanoidStateType.Running or previous
			hum:ChangeState(resume)
		end)
	end
end

local function setBundle(bundle, silent)
	local char = LP.Character
	local animate = char and (char:FindFirstChild("Animate") or char:WaitForChild("Animate", 8))
	if not animate then
		toast("Animate script not found")
		return false
	end

	stopEmote()
	local defaults = cacheDefaults(char, animate)

	for key, path in pairs(KEYPATH) do
		local animation = findAnim(animate, path)
		if animation and defaults[key] then
			animation.AnimationId = defaults[key]
		end
	end

	if bundle and bundle.A then
		for key, id in pairs(bundle.A) do
			local animation = findAnim(animate, KEYPATH[key])
			if animation and id then
				animation.AnimationId = normId(id)
			end
		end
	end

	Hub.equipped = bundle
	Persist.pendingPack = itemKey(bundle)
	restartAnimate(char)
	refreshStyles()
	Persist.save("packs")

	if silent ~= true then
		toast(bundle and ("Equipped  " .. itemName(bundle)) or "Default animations restored")
	end
	return true
end

---------------------------------------------------------------------
-- PREVIEW MODELS
---------------------------------------------------------------------

local function makeSilhouette(model)
	for _, part in ipairs(model:GetDescendants()) do
		if part:IsA("BasePart") then
			part.Color = Color3.fromRGB(212, 212, 218)
			part.Material = Enum.Material.SmoothPlastic
			if part:IsA("MeshPart") then
				pcall(function() part.TextureID = "" end)
			end
		elseif part:IsA("SpecialMesh") then
			pcall(function() part.TextureId = "" end)
		elseif part:IsA("Decal") or part:IsA("Texture") or part:IsA("Shirt")
			or part:IsA("Pants") or part:IsA("ShirtGraphic") or part:IsA("BodyColors")
			or part:IsA("SurfaceAppearance") then
			part:Destroy()
		end
	end
end

-- one clean copy of the local character, reused as the source for every card
local function buildTemplate()
	local char = LP.Character
	if not char then return nil end

	char.Archivable = true
	local ok, clone = pcall(function() return char:Clone() end)
	if not ok or not clone then return nil end

	for _, descendant in ipairs(clone:GetDescendants()) do
		if descendant:IsA("BaseScript") then
			descendant:Destroy()
		end
	end

	local hum = clone:FindFirstChildOfClass("Humanoid")
	if not hum or not clone:FindFirstChild("HumanoidRootPart") then
		clone:Destroy()
		return nil
	end

	hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None

	if Hub.settings.mode == "Silhouette" then
		makeSilhouette(clone)
	end

	return clone
end

-- every live card viewport registers here so a single heartbeat can spin them
local livePreviews = {}

table.insert(hubConnections, RunService.Heartbeat:Connect(function(delta)
	if not Hub.settings.spin then return end
	for index = #livePreviews, 1, -1 do
		local entry = livePreviews[index]
		if not entry.model.Parent or not entry.viewport.Parent then
			table.remove(livePreviews, index)
		else
			entry.angle += delta * 0.45
			entry.model:PivotTo(CFrame.Angles(0, entry.angle, 0))
		end
	end
end))

local function attachPreview(viewport, template, item, angleOffset)
	local model = template:Clone()
	local world = Instance.new("WorldModel")
	world.Parent = viewport

	model.Parent = world
	model:PivotTo(CFrame.new(0, 0, 0))

	local root = model:FindFirstChild("HumanoidRootPart")
	if root then
		root.Anchored = true
	end

	local _, bounds = model:GetBoundingBox()
	local maxDimension = math.max(bounds.X, bounds.Y, bounds.Z)
	-- extra room on purpose: looping emotes throw arms / legs past the bind pose
	local distance = maxDimension * 1.95

	local camera = Instance.new("Camera")
	camera.FieldOfView = 40
	camera.Parent = viewport
	camera.CFrame = CFrame.lookAt(
		Vector3.new(0, 0.35, -distance),
		Vector3.new(0, -0.15, 0)
	)
	viewport.CurrentCamera = camera

	local hum = model:FindFirstChildOfClass("Humanoid")
	local id = previewAnimId(item)
	if hum and id and id ~= "" then
		local animator = hum:FindFirstChildOfClass("Animator") or Instance.new("Animator", hum)
		local animation = Instance.new("Animation")
		animation.AnimationId = normId(id)
		local ok, track = pcall(function() return animator:LoadAnimation(animation) end)
		if ok and track then
			track.Looped = true
			track.Priority = Enum.AnimationPriority.Action4
			track:Play(0.2)
			-- the preview honours the emote's own speed when one is pinned
			track:AdjustSpeed(EmoteConfig.speedOf(item))
		end
	end

	table.insert(livePreviews, {
		model = model,
		viewport = viewport,
		angle = angleOffset or 0,
		item = item,
	})
end

-- the global default: emotes with their own pinned speed keep it
local function applySpeed(value)
	value = math.clamp(tonumber(value) or 1, 0.25, 2)
	value = math.floor(value * 20 + 0.5) / 20
	Hub.settings.speed = value

	if Hub.playing and not playbackPaused and not EmoteConfig.hasSpeed(Hub.playing.item) then
		pcall(function() Hub.playing.track:AdjustSpeed(value) end)
	end

	for _, entry in ipairs(livePreviews) do
		EmoteConfig.applyToPreview(entry, EmoteConfig.speedOf(entry.item))
	end

	Persist.save("configs")
	return value
end

---------------------------------------------------------------------
-- EMOTE SETTINGS: WRITES
---------------------------------------------------------------------

-- every change has to land on the live track and on the matching card
-- previews at the same time, then repaint whatever shows that value
function EmoteConfig.changed(item)
	refreshStyles()
	if EmoteConfig.onChanged then
		pcall(EmoteConfig.onChanged, item)
	end
end

function EmoteConfig.snapshot()
	local out = {}
	for key, config in pairs(EmoteConfig.data) do
		out[key] = {
			bind = config.bind,
			speed = config.speed,
			loop = config.loop,
			name = config.name,
			base = config.base,
		}
	end
	return out
end

function EmoteConfig.saveFile()
	Storage.write(EmoteConfig.path, { emotes = EmoteConfig.snapshot() })
end

function EmoteConfig.save()
	Persist.save("emotesettings")
end

SAVE_JOBS.emotesettings = EmoteConfig.saveFile

function EmoteConfig.applyToPreview(entry, speed)
	if not entry or not entry.model then return end
	for _, descendant in ipairs(entry.model:GetDescendants()) do
		if descendant:IsA("Animator") then
			for _, track in ipairs(descendant:GetPlayingAnimationTracks()) do
				pcall(function() track:AdjustSpeed(speed) end)
			end
		end
	end
end

function EmoteConfig.setSpeed(item, value)
	local config = configFor(item, true)
	if not config then return end

	value = math.clamp(tonumber(value) or 1, 0.25, 2)
	value = math.floor(value * 20 + 0.5) / 20
	config.speed = value

	for _, entry in ipairs(livePreviews) do
		if entry.item == item then EmoteConfig.applyToPreview(entry, value) end
	end
	if Hub.playing and Hub.playing.item == item and not playbackPaused then
		pcall(function() Hub.playing.track:AdjustSpeed(value) end)
	end

	EmoteConfig.save()
	EmoteConfig.changed(item)
end

-- drop the pinned speed so the emote follows the global slider again
function EmoteConfig.clearSpeed(item)
	local config = configFor(item)
	if config then config.speed = nil end

	local speed = EmoteConfig.speedOf(item)
	for _, entry in ipairs(livePreviews) do
		if entry.item == item then EmoteConfig.applyToPreview(entry, speed) end
	end
	if Hub.playing and Hub.playing.item == item and not playbackPaused then
		pcall(function() Hub.playing.track:AdjustSpeed(speed) end)
	end

	EmoteConfig.save()
	EmoteConfig.changed(item)
end

function EmoteConfig.setLoop(item, value)
	local config = configFor(item, true)
	if not config then return end

	config.loop = value and true or false
	if Hub.playing and Hub.playing.item == item then
		pcall(function() Hub.playing.track.Looped = config.loop end)
	end

	EmoteConfig.save()
	EmoteConfig.changed(item)
end

function EmoteConfig.setBind(item, key)
	local config = configFor(item, true)
	if not config then return end

	if key then
		-- one key fires one emote: stealing it clears the previous owner
		for otherKey, other in pairs(EmoteConfig.data) do
			if otherKey ~= itemKey(item) and other.bind == key.Name then
				other.bind = nil
			end
		end
		config.bind = key.Name
	else
		config.bind = nil
	end

	EmoteConfig.save()
	EmoteConfig.changed(item)
end

function EmoteConfig.rename(item, name)
	local config = configFor(item, true)
	if not config then return end

	name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if #name > 32 then name = string.sub(name, 1, 32) end

	if name == "" then
		if config.base then item.N = config.base end
		config.base = nil
		config.name = nil
	else
		if not config.base then config.base = item.N end
		item.N = name
		config.name = name
	end

	EmoteConfig.save()
	EmoteConfig.changed(item)
end

function EmoteConfig.reset(item)
	local key = itemKey(item)
	local config = key and EmoteConfig.data[key]
	if config and config.base then item.N = config.base end
	if key then EmoteConfig.data[key] = nil end

	local speed = EmoteConfig.speedOf(item)
	for _, entry in ipairs(livePreviews) do
		if entry.item == item then EmoteConfig.applyToPreview(entry, speed) end
	end
	if Hub.playing and Hub.playing.item == item then
		pcall(function()
			Hub.playing.track.Looped = EmoteConfig.loopOf(item)
			if not playbackPaused then Hub.playing.track:AdjustSpeed(speed) end
		end)
	end

	EmoteConfig.save()
	EmoteConfig.changed(item)
end

function EmoteConfig.resetAll()
	for key, config in pairs(EmoteConfig.data) do
		if config.base then
			local item = findItemByKey(key)
			if item then item.N = config.base end
		end
	end
	EmoteConfig.data = {}
	EmoteConfig.saveFile()
end

---------------------------------------------------------------------
-- SMALL UI HELPERS
---------------------------------------------------------------------

local function corner(parent, radius)
	local instance = Instance.new("UICorner")
	instance.CornerRadius = UDim.new(0, radius or 12)
	instance.Parent = parent
	return instance
end

local function stroke(parent, transparency, thickness, color)
	local instance = Instance.new("UIStroke")
	instance.Color = color or Color3.new(1, 1, 1)
	instance.Transparency = transparency or 0.88
	instance.Thickness = thickness or 1
	instance.Parent = parent
	return instance
end

local function label(parent, options)
	local text = Instance.new("TextLabel")
	text.BackgroundTransparency = 1
	text.Text = options.Text or ""
	text.TextColor3 = options.Color or COLORS.text
	text.TextSize = options.TextSize or 13
	text.FontFace = fontFace(options.Weight or WEIGHT.Medium)
	text.TextXAlignment = options.Align or Enum.TextXAlignment.Left
	text.TextYAlignment = options.VAlign or Enum.TextYAlignment.Center
	text.TextTruncate = options.Truncate or Enum.TextTruncate.AtEnd
	text.TextWrapped = options.Wrapped or false
	text.Position = options.Position or UDim2.new()
	text.Size = options.Size or UDim2.new(0, 100, 0, 20)
	text.Parent = parent
	return text
end

local function button(parent, options)
	local btn = Instance.new("TextButton")
	btn.AutoButtonColor = false
	btn.BackgroundColor3 = options.Color or COLORS.inner
	btn.BackgroundTransparency = options.Transparency or 0
	btn.BorderSizePixel = 0
	btn.Text = options.Text or ""
	btn.TextColor3 = options.TextColor or COLORS.text
	btn.TextSize = options.TextSize or 12
	btn.FontFace = fontFace(options.Weight or WEIGHT.Bold)
	btn.Position = options.Position or UDim2.new()
	btn.Size = options.Size or UDim2.new(0, 40, 0, 28)
	btn.Parent = parent
	corner(btn, options.Radius or 8)
	return btn
end

local function tween(instance, properties, time)
	TweenService:Create(instance, TweenInfo.new(time or 0.18, Enum.EasingStyle.Quart), properties):Play()
end

local function pagesFrame()
	local core = (gethui and gethui()) or game:GetService("CoreGui")
	local gui = core:FindFirstChild("sydeUILoader")
	return gui and gui:FindFirstChild("main") and gui.main:FindFirstChild("pages")
end

local function uiRoot()
	local core = (gethui and gethui()) or game:GetService("CoreGui")
	return core:FindFirstChild("sydeUILoader")
end

local function applyZIndex(root, base)
	root.ZIndex = base
	for _, descendant in ipairs(root:GetDescendants()) do
		if descendant:IsA("GuiObject") then
			descendant.ZIndex = base + 1
		end
	end
end

---------------------------------------------------------------------
-- ANIMATION WATCHER
---------------------------------------------------------------------

local MarketPlace = game:GetService("MarketplaceService")

local function rememberDefaults(character)
	local animate = character and character:FindFirstChild("Animate")
	if not animate then return end
	for _, path in pairs(KEYPATH) do
		local animation = findAnim(animate, path)
		if animation and animation.AnimationId ~= "" then
			local id = rememberAnim(animation.AnimationId)
			defaultIds[id] = true
		end
	end
end

local function resolveAnimName(id)
	local ok, info = pcall(function()
		return MarketPlace:GetProductInfo(tonumber(id), Enum.InfoType.Asset)
	end)
	if ok and type(info) == "table" and type(info.Name) == "string" and info.Name ~= "" then
		return info.Name
	end
	return "Animation " .. tostring(id)
end

---------------------------------------------------------------------
-- DETECTED ANIMATION CARD
---------------------------------------------------------------------

local Notify = {}
Notify.__index = Notify
local notifyList = {}

local NOTIFY_WIDTH = 328
local NOTIFY_HEIGHT = 112
local NOTIFY_GAP = 10
local NOTIFY_STEP = NOTIFY_HEIGHT + NOTIFY_GAP
local NOTIFY_MARGIN = 16

-- 3x3 grid of screen anchors + a slot that lives inside the syde window
local NOTIFY_POSITIONS = {
	{ key = "top-left",     label = "Top Left",     ax = 0,   ay = 0 };
	{ key = "top",          label = "Top",          ax = 0.5, ay = 0 };
	{ key = "top-right",    label = "Top Right",    ax = 1,   ay = 0 };
	{ key = "left",         label = "Left",         ax = 0,   ay = 0.5 };
	{ key = "right",        label = "Right",        ax = 1,   ay = 0.5 };
	{ key = "bottom-left",  label = "Bottom Left",  ax = 0,   ay = 1 };
	{ key = "bottom",       label = "Bottom",       ax = 0.5, ay = 1 };
	{ key = "bottom-right", label = "Bottom Right", ax = 1,   ay = 1 };
	{ key = "syde",         label = "Inside Syde" };
}

local function positionFromKey(key)
	for _, entry in ipairs(NOTIFY_POSITIONS) do
		if entry.key == key then return entry end
	end
	return NOTIFY_POSITIONS[8]
end


local function mainFrame()
	local root = uiRoot()
	return root and root:FindFirstChild("main")
end

-- syde's own drag uses a short Quint tween restarted on every mouse move:
-- the element trails the cursor and settles instead of snapping to it.
local DRAG_TIME = 0.55

local function makeDraggable(holder, note, surfaces)
	local function scaleTo(value, time)
		if not note.pull then return end
		pcall(function()
			TweenService:Create(note.pull,
				TweenInfo.new(time, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
				{ Scale = value }):Play()
		end)
	end

	local function glow(on, time)
		if not note.stroke then return end
		pcall(function()
			TweenService:Create(note.stroke,
				TweenInfo.new(time, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
				{
					Transparency = on and 0.62 or 0.88,
					Thickness = on and 1.4 or 1,
				}):Play()
		end)
	end

	-- syde grabs the mouse through UserInputService: mouse events come back in
	-- the GUI coordinate space, touch events in screen space
	local function inputPoint(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			return Vector2.new(input.Position.X, input.Position.Y)
		end
		return UserInputService:GetMouseLocation()
	end

	local function beginDrag(input)
		if note.dragging then return end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end

		-- a click that lands on one of the buttons belongs to that button
		local target = input.Target
		if target and target ~= holder and target:IsA("TextButton") then
			return
		end

		note.dragging = true
		note.dragged = true
		glow(true, 0.3)

		local startPoint = inputPoint(input)
		local startPos = holder.Position

		local moveConn
		moveConn = UserInputService.InputChanged:Connect(function(moveInput)
			if moveInput.UserInputType ~= Enum.UserInputType.MouseMovement
				and moveInput.UserInputType ~= Enum.UserInputType.Touch then
				return
			end

			local delta = inputPoint(moveInput) - startPoint
			local target2 = UDim2.new(
				startPos.X.Scale, startPos.X.Offset + delta.X,
				startPos.Y.Scale, startPos.Y.Offset + delta.Y
			)

			pcall(function()
				holder:TweenPosition(target2,
					Enum.EasingDirection.Out, Enum.EasingStyle.Quint, DRAG_TIME, true)
			end)
		end)

		local endConn
		endConn = UserInputService.InputEnded:Connect(function(endInput)
			if endInput.UserInputType ~= input.UserInputType then return end
			if moveConn then moveConn:Disconnect() end
			if endConn then endConn:Disconnect() end

			note.dragging = nil
			if note.hovered then
				scaleTo(1.012, 0.45)
				glow(true, 0.45)
			else
				scaleTo(1, 0.45)
				glow(false, 0.45)
			end
		end)
	end

	-- every visible part of the card is a handle: whichever child the click
	-- lands on, the drag still starts
	for _, surface in ipairs(surfaces or { holder }) do
		if surface then
			surface.InputBegan:Connect(beginDrag)
		end
	end

	holder.MouseEnter:Connect(function()
		note.hovered = true
		if note.dragging then return end
		scaleTo(1.012, 0.35)
		glow(true, 0.35)
	end)

	holder.MouseLeave:Connect(function()
		note.hovered = nil
		if note.dragging then return end
		scaleTo(1, 0.45)
		glow(false, 0.45)
	end)
end

-- returns target position + anchor point for the index-th slot, or nil when
-- the slot cannot be shown (window closed while docked to syde)
local function computeSlot(position, index, total, blockHeight)
	if position.key == "syde" then
		local main = mainFrame()
		if not main or not main.Visible then return nil end
		local size = main.AbsoluteSize
		local pos = main.AbsolutePosition
		local bottom = pos.Y + size.Y - 14
		local right = pos.X + size.X - 14
		local offsetY = bottom - blockHeight + (index - 1) * NOTIFY_STEP
		return UDim2.fromOffset(right - NOTIFY_WIDTH, offsetY), Vector2.new(0, 0)
	end
	local ax, ay = position.ax, position.ay
	local offsetX = (ax == 0 and NOTIFY_MARGIN) or (ax == 1 and -NOTIFY_MARGIN) or 0
	local offsetY
	if ay == 0 then
		offsetY = NOTIFY_MARGIN + (index - 1) * NOTIFY_STEP
	elseif ay == 1 then
		offsetY = -NOTIFY_MARGIN - blockHeight + (index - 1) * NOTIFY_STEP
	else
		offsetY = -blockHeight / 2 + (index - 1) * NOTIFY_STEP
	end

	return UDim2.new(ax, offsetX, ay, offsetY), Vector2.new(ax, ay)
end

local function layoutNotifies(instant)
	-- drop anything that vanished without going through close()
	for index = #notifyList, 1, -1 do
		local note = notifyList[index]
		if note.closed or not note.holder or not note.holder.Parent then
			table.remove(notifyList, index)
		end
	end

	local position = positionFromKey(Hub.settings.notifyPos)

	-- only notes that were not dragged take part in the automatic stack
	local free = {}
	for _, note in ipairs(notifyList) do
		if not note.dragged then
			free[#free + 1] = note
		end
	end

	local total = #free
	local blockHeight = total * NOTIFY_HEIGHT + math.max(0, total - 1) * NOTIFY_GAP

	for index, note in ipairs(free) do
		local holder = note.holder
		local target, anchor = computeSlot(position, index, total, blockHeight)

		if not target then
			holder.Visible = false
			continue
		end

		holder.Visible = true
		holder.AnchorPoint = anchor

		if instant then
			holder.Position = target
		else
			pcall(function()
				holder:TweenPosition(target, Enum.EasingDirection.Out, Enum.EasingStyle.Quart, 0.22, true)
			end)
		end
	end
end

-- quick, clean dissolve: every text/background/stroke goes to full
-- transparency, nothing slides around
local function fadeRoot(root, time, mode)
	local targets = {}

	local function collect(gui)
		targets[#targets + 1] = { gui, "BackgroundTransparency" }
		if gui:IsA("TextBox") then
			targets[#targets + 1] = { gui, "TextTransparency" }
			targets[#targets + 1] = { gui, "PlaceholderTextTransparency" }
		elseif gui:IsA("TextLabel") or gui:IsA("TextButton") then
			targets[#targets + 1] = { gui, "TextTransparency" }
		elseif gui:IsA("ImageLabel") or gui:IsA("ImageButton") then
			targets[#targets + 1] = { gui, "ImageTransparency" }
		end
	end

	collect(root)
	for _, descendant in ipairs(root:GetDescendants()) do
		if descendant:IsA("GuiObject") then
			collect(descendant)
		elseif descendant:IsA("UIStroke") then
			targets[#targets + 1] = { descendant, "Transparency" }
		elseif descendant:IsA("ViewportFrame") and mode ~= "in" then
			pcall(function() descendant.CurrentCamera = nil end)
		end
	end

	local info = TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	for _, pair in ipairs(targets) do
		local object, property = pair[1], pair[2]
		local ok, current = pcall(function() return object[property] end)
		if ok and type(current) == "number" then
			pcall(function()
				if mode == "in" then
					object[property] = 1
					TweenService:Create(object, info, { [property] = current }):Play()
				else
					TweenService:Create(object, info, { [property] = 1 }):Play()
				end
			end)
		end
	end
end

local function fadeOut(root, time)
	fadeRoot(root, time or 0.15, "out")
end

function Notify.find(id)
	for _, note in ipairs(notifyList) do
		if note.id == id then return note end
	end
end

function Notify:close(instant)
	if self.closed then return end
	self.closed = true

	for index = #notifyList, 1, -1 do
		if notifyList[index] == self then
			table.remove(notifyList, index)
		end
	end

	local holder = self.holder
	if instant or not holder or not holder.Parent then
		if holder then holder:Destroy() end
	else
		self.dragged = true -- out of the auto layout while it dissolves
		fadeOut(holder, 0.15)
		task.delay(0.17, function()
			holder:Destroy()
		end)
	end

	layoutNotifies()
end

function Notify.new(id)
	local self = setmetatable({}, Notify)
	self.id = id
	self.name = "Animation " .. tostring(id)
	self.closed = false

	local root = uiRoot() or game:GetService("CoreGui")
	local holder = Instance.new("Frame")
	holder.Name = "DetectedAnimation"
	holder.AnchorPoint = Vector2.new(1, 1)
	holder.Size = UDim2.new(0, NOTIFY_WIDTH, 0, NOTIFY_HEIGHT)
	holder.Position = UDim2.new(1, 30, 1, -(150 + NOTIFY_HEIGHT))
	holder.BackgroundColor3 = COLORS.card
	holder.BorderSizePixel = 0
	-- a plain Frame only gets InputBegan when it is Active; hover events work
	-- either way, which is why the card highlighted but would not drag
	holder.Active = true
	holder.Parent = root
	corner(holder, 14)
	stroke(holder, 0.88, 1)
	self.holder = holder

	-- live preview of the character doing the detected animation
	local previewFrame = Instance.new("Frame")
	previewFrame.Name = "Preview"
	previewFrame.Size = UDim2.new(0, 88, 0, 88)
	previewFrame.Position = UDim2.new(0, 10, 0, 12)
	previewFrame.BackgroundColor3 = COLORS.inner
	previewFrame.BorderSizePixel = 0
	previewFrame.ClipsDescendants = true
	previewFrame.Parent = holder
	corner(previewFrame, 10)
	stroke(previewFrame, 0.9, 1)

	local viewport = Instance.new("ViewportFrame")
	viewport.Size = UDim2.new(1, 0, 1, 0)
	viewport.BackgroundTransparency = 1
	viewport.Ambient = Color3.fromRGB(175, 175, 182)
	viewport.LightColor = Color3.new(1, 1, 1)
	viewport.Parent = previewFrame

	local template = buildTemplate()
	if template then
		attachPreview(viewport, template, { A = id }, 0)
		template:Destroy()
	end

	self.title = label(holder, {
		Text = self.name, TextSize = 12, Weight = WEIGHT.SemiBold,
		Position = UDim2.new(0, 110, 0, 10),
		Size = UDim2.new(1, -122, 0, 32),
		Wrapped = true, VAlign = Enum.TextYAlignment.Top,
	})

	local subtitle = label(holder, {
		Text = "new animation detected  ·  " .. tostring(id),
		TextSize = 10, Color = COLORS.sub,
		Position = UDim2.new(0, 110, 0, 44),
		Size = UDim2.new(1, -122, 0, 14),
	})
	subtitle.Name = "Subtitle"

	local closeBtn = button(holder, {
		Text = "×", TextSize = 13, Weight = WEIGHT.Bold,
		Color = COLORS.black, Transparency = 1, TextColor = COLORS.sub,
		Position = UDim2.new(1, -24, 0, 8), Size = UDim2.new(0, 16, 0, 16), Radius = 6,
	})
	closeBtn.Name = "Close"
	closeBtn.Activated:Connect(function() self:close() end)

	local addBtn = button(holder, {
		Text = "Add", TextSize = 11, Weight = WEIGHT.Bold,
		Color = ACCENT, TextColor = Color3.fromRGB(20, 20, 20),
		Position = UDim2.new(0, 110, 0, 74), Size = UDim2.new(0, 64, 0, 26), Radius = 8,
	})
	addBtn.Name = "Add"
	local ignoreBtn = button(holder, {
		Text = "Ignore", TextSize = 11, Weight = WEIGHT.Bold,
		Color = COLORS.inner, TextColor = COLORS.sub,
		Position = UDim2.new(0, 180, 0, 74), Size = UDim2.new(0, 64, 0, 26), Radius = 8,
	})
	ignoreBtn.Name = "Ignore"
	local cancelBtn = button(holder, {
		Text = "Cancel", TextSize = 11, Weight = WEIGHT.Bold,
		Color = COLORS.inner, TextColor = COLORS.sub,
		Position = UDim2.new(0, 250, 0, 74), Size = UDim2.new(0, 64, 0, 26), Radius = 8,
	})
	cancelBtn.Name = "Cancel"

	-- syde buttons ease their colour instead of snapping
	local function hoverButton(btn, base, hover)
		btn.MouseEnter:Connect(function()
			tween(btn, { BackgroundColor3 = hover }, 0.25)
		end)
		btn.MouseLeave:Connect(function()
			tween(btn, { BackgroundColor3 = base }, 0.3)
		end)
	end

	hoverButton(addBtn, ACCENT, Color3.fromRGB(255, 176, 236))
	hoverButton(ignoreBtn, COLORS.inner, COLORS.cardHover)
	hoverButton(cancelBtn, COLORS.inner, COLORS.cardHover)
	closeBtn.MouseEnter:Connect(function()
		closeBtn.BackgroundColor3 = COLORS.inner
		tween(closeBtn, { BackgroundTransparency = 0, TextColor3 = COLORS.text }, 0.2)
	end)
	closeBtn.MouseLeave:Connect(function()
		tween(closeBtn, { BackgroundTransparency = 1, TextColor3 = COLORS.sub }, 0.3)
	end)

	self.addBtn = addBtn
	self.ignoreBtn = ignoreBtn

	addBtn.Activated:Connect(function()
		if self.closed then return end
		Hub.addEmote(self.id, self.name)
		self:close()
	end)

	ignoreBtn.Activated:Connect(function()
		if self.closed then return end
		Hub.ignoreEmote(self.id)
		self:close()
	end)

	cancelBtn.Activated:Connect(function()
		self:close()
	end)

	-- lift the whole tree above the window (ScreenGui uses global ZIndex)
	applyZIndex(holder, 700)
	makeDraggable(holder, self, { holder, previewFrame, viewport, self.title, subtitle })

	-- no entrance animation: it just appears on its slot
	local position = positionFromKey(Hub.settings.notifyPos)
	local blockHeight = NOTIFY_HEIGHT
	local target, anchor = computeSlot(position, 1, 1, blockHeight)

	if target and anchor then
		holder.AnchorPoint = anchor
		holder.Position = target
	else
		holder.AnchorPoint = Vector2.new(0, 0)
		holder.Position = UDim2.fromOffset(-500, -500)
	end

	-- syde entrance: a short grow + dissolve in, no travelling across screen
	local scale = Instance.new("UIScale")
	scale.Scale = 0.94
	scale.Parent = holder
	self.pull = scale
	self.stroke = holder:FindFirstChildOfClass("UIStroke")
	TweenService:Create(scale,
		TweenInfo.new(0.4, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{ Scale = 1 }):Play()
	fadeRoot(holder, 0.28, "in")

	return self
end

function Notify.spawn(id)
	if not Hub.settings.watch then return end
	if Notify.find(id) then return end

	-- one card on screen at a time
	for index = #notifyList, 1, -1 do
		notifyList[index]:close(true)
	end

	local note = Notify.new(id)
	notifyList[#notifyList + 1] = note
	layoutNotifies(true)

	task.spawn(function()
		local name = resolveAnimName(id)
		if note.closed then return end
		note.name = name
		if note.title then
			note.title.Text = name
		end
	end)

	return note
end

function Notify.relayout(instant)
	for _, note in ipairs(notifyList) do
		note.dragged = nil
	end
	layoutNotifies(instant)
end

-- keep the notifications glued to the window / screen while those move
task.defer(function()
	local root = uiRoot()
	if root then
		root:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			layoutNotifies(true)
		end)
	end

	local main = mainFrame()
	if main then
		main:GetPropertyChangedSignal("AbsolutePosition"):Connect(function()
			layoutNotifies(true)
		end)
		main:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			layoutNotifies(true)
		end)
		main:GetPropertyChangedSignal("Visible"):Connect(function()
			layoutNotifies(true)
		end)
	end
end)

---------------------------------------------------------------------
-- WINDOW
---------------------------------------------------------------------

syde:Load({
	Name = APP_NAME,
	Logo = BRAND.fallbackIcon,
	Status = "Preview",
	Accent = Color3.fromRGB(255, 151, 227),
	HitBox = Color3.fromRGB(255, 151, 227),
	-- syde keeps the interface theme in LarpAnimations/System, next to the
	-- autoload flag, so window/accent tweaks survive a rejoin
	ConfigurationSaving = {
		Enabled = true,
		FolderName = FS.system,
		FileName = "interface",
	},
})

local window = syde:Init({
	Title = APP_NAME,
	SubTitle = APP_VERSION,
	SubText = APP_VERSION,
	Home = { Enabled = false },
	QuickActions = false,
})

-- the brand mark sits in front of the window title, the same way the loader
-- draws it, so the app is recognisable at a glance
pcall(function()
	local root = uiRoot()
	local main = root and root:FindFirstChild("main")
	local top = main and main:FindFirstChild("top")
	local title = top and top:FindFirstChild("title")
	if not title then return end

	local mark = Instance.new("ImageLabel")
	mark.Name = "Brand"
	mark.BackgroundTransparency = 1
	mark.Image = ICON
	mark.ImageTransparency = 1
	mark.Position = UDim2.new(0, 17, 0, 15)
	mark.Size = UDim2.fromOffset(19, 19)
	mark.Parent = top

	title.Position = UDim2.new(
		title.Position.X.Scale, title.Position.X.Offset + 25,
		title.Position.Y.Scale, title.Position.Y.Offset
	)

	TweenService:Create(mark,
		TweenInfo.new(0.8, Enum.EasingStyle.Exponential, Enum.EasingDirection.Out),
		{ ImageTransparency = 0 }):Play()
end)

---------------------------------------------------------------------
-- CARD GRID
---------------------------------------------------------------------

local CARD_HEIGHT = 164
local GRID_GAP = 8
local MIN_CELL = 138

-- syde moves everything with a single easing curve; the grid follows the
-- same language so adding / filtering / resizing feels like one library
local REFLOW = TweenInfo.new(0.45, Enum.EasingStyle.Exponential, Enum.EasingDirection.Out)

local function cellSize(columns)
	return UDim2.new(1 / columns, -GRID_GAP * (1 - 1 / columns), 0, CARD_HEIGHT)
end

local function cellPosition(index, columns)
	local column = (index - 1) % columns
	local row = math.floor((index - 1) / columns)
	return UDim2.new(
		column / columns,
		column * GRID_GAP * (1 - 1 / columns),
		0,
		row * (CARD_HEIGHT + GRID_GAP)
	)
end

local CardGrid = {}
CardGrid.__index = CardGrid

function CardGrid.new(options)
	local self = setmetatable({}, CardGrid)

	self.getItems = options.getItems
	self.onActivate = options.onActivate
	self.onSecondary = options.onSecondary
	self.isActive = options.isActive
	self.showPrice = options.showPrice ~= false
	self.columns = 3
	self.footerUpdate = options.footerUpdate
	self.scroller = options.scroller
	self.page = options.page
	self.dirty = false
	self.mounted = {}
	self.count = 0

	local host = Instance.new("Frame")
	host.Name = "CardGrid"
	host.BackgroundTransparency = 1
	host.Size = UDim2.new(1, -6, 0, CARD_HEIGHT)
	host.Parent = options.parent or options.page

	self.host = host

	host:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		self:updateColumns()
	end)

	-- only the active tab keeps clones alive: hidden pages drop their models
	if self.page then
		self.page:GetPropertyChangedSignal("Visible"):Connect(function()
			if not self.page.Visible then
				self.mounted = {}
				for _, child in ipairs(self.host:GetChildren()) do
					if child:IsA("GuiObject") then
						child:Destroy() end
				end
				self.dirty = true
			elseif self.dirty then
				self.dirty = false
				self:renderCards()
			end
		end)
	end

	Hub.renders[#Hub.renders + 1] = self
	return self
end

-- places every card, optionally sliding the ones that were already there
-- (instant = following a window resize, animated = list changed)
function CardGrid:applyLayout(instant)
	local columns = self.columns
	local size = cellSize(columns)

	for index, entry in ipairs(self.mounted) do
		local card = entry.card
		if card and card.Parent then
			local target = cellPosition(index, columns)
			card.Size = size

			if instant or entry.fresh then
				entry.fresh = nil
				card.Position = target
			else
				pcall(function()
					TweenService:Create(card, REFLOW, { Position = target }):Play()
				end)
			end
		end
	end
end

function CardGrid:updateColumns()
	local width = self.host.AbsoluteSize.X
	if width <= 0 then return end

	local columns = math.clamp(math.floor((width + GRID_GAP) / (MIN_CELL + GRID_GAP)), 1, 6)
	if columns == self.columns then return end

	self.columns = columns
	self:layoutHeight()
	-- no tween while the window is being dragged: the cells have to follow
	-- the cursor, not chase it
	self:applyLayout(true)
end

function CardGrid:layoutHeight()
	local rows = math.max(1, math.ceil(math.max(1, self.count) / self.columns))
	local hostHeight = rows * CARD_HEIGHT + (rows - 1) * GRID_GAP
	self.host.Size = UDim2.new(1, -8, 0, hostHeight)
	if self.scroller then
		self.scroller.CanvasSize = UDim2.new(0, 0, 0, hostHeight + 6)
	end
end

function CardGrid:buildCard(item, order, template, angleOffset)
	local active = self.isActive and self.isActive(item)
	local liked = Hub.favorites[item]

	local card = Instance.new("TextButton")
	card.Name = itemName(item)
	card.AutoButtonColor = false
	card.Text = ""
	card.LayoutOrder = order
	card.BackgroundColor3 = COLORS.card
	card.BorderSizePixel = 0
	card.Size = cellSize(self.columns)
	card.Position = cellPosition(order, self.columns)
	card.Parent = self.host
	corner(card, 14)

	-- syde never pops things in: the card grows into its cell
	local pop = Instance.new("UIScale")
	pop.Scale = 0.9
	pop.Parent = card
	TweenService:Create(pop, TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Scale = 1 }):Play()

	local cardStroke = stroke(card, active and 0.12 or 0.88, 1,
		active and ACCENT or Color3.new(1, 1, 1))

	-- second, thicker stroke sitting on top of the first one: this is the ring
	-- that fades in only while this card is the one playing
	local cardGlow = Instance.new("UIStroke")
	cardGlow.Color = ACCENT
	cardGlow.Thickness = 2.6
	cardGlow.Transparency = active and 0.05 or 1
	cardGlow.LineJoinMode = Enum.LineJoinMode.Round
	cardGlow.Parent = card

	-- preview area
	local preview = Instance.new("Frame")
	preview.Name = "Preview"
	preview.Position = UDim2.new(0, 6, 0, 6)
	preview.Size = UDim2.new(1, -12, 0, 96)
	preview.BackgroundColor3 = COLORS.inner
	preview.BackgroundTransparency = 0
	preview.BorderSizePixel = 0
	preview.ClipsDescendants = true
	preview.Parent = card
	corner(preview, 10)
	local innerStroke = stroke(preview, active and 0.72 or 0.94, 1,
		active and ACCENT or Color3.new(1, 1, 1))

	local viewport = Instance.new("ViewportFrame")
	viewport.Name = "Viewport"
	viewport.Size = UDim2.new(1, 0, 1, 0)
	viewport.BackgroundTransparency = 1
	viewport.Ambient = Color3.fromRGB(175, 175, 182)
	viewport.LightColor = Color3.new(1, 1, 1)
	viewport.Parent = preview

	if template then
		attachPreview(viewport, template, item, angleOffset)
	end

	-- bound key badge, bottom-left of the preview
	local chip = label(preview, {
		Text = "", TextSize = 9, Weight = WEIGHT.Bold,
		Color = ACCENT,
		Align = Enum.TextXAlignment.Center,
		VAlign = Enum.TextYAlignment.Center,
		Position = UDim2.new(0, 6, 1, -19),
		Size = UDim2.fromOffset(42, 13),
	})
	chip.BackgroundColor3 = Color3.fromRGB(8, 8, 10)
	chip.BackgroundTransparency = 0.15
	chip.ZIndex = 4
	chip.Visible = false
	corner(chip, 4)

	local boundLabel = EmoteConfig.shortLabel(item)
	if boundLabel then
		chip.Text = boundLabel
		chip.Visible = true
	end

	-- favourite star
	local fav = button(card, {
		Text = "★", TextSize = 15, Weight = WEIGHT.Bold,
		Color = COLORS.black, Transparency = 1,
		TextColor = liked and COLORS.gold or Color3.fromRGB(150, 150, 150),
		Position = UDim2.new(1, -26, 0, 8),
		Size = UDim2.new(0, 18, 0, 18),
		Radius = 6,
	})
	fav.Activated:Connect(function()
		local now = not Hub.favorites[item]
		Hub.favorites[item] = now or nil
		setFavOrder(item, now)
		Persist.save("emotes")
		tween(fav, { TextColor3 = now and COLORS.gold or Color3.fromRGB(150, 150, 150) }, 0.25)
		if Hub.filter == "Favorites" then
			self:renderCards()
		end
	end)

	-- custom emotes get a remove button next to the star, everything else does not
	if itemValue(item) == "Custom" then
		local remove = button(card, {
			Text = "×", TextSize = 15, Weight = WEIGHT.Bold,
			Color = COLORS.black, Transparency = 1,
			TextColor = Color3.fromRGB(150, 150, 150),
			Position = UDim2.new(1, -47, 0, 8),
			Size = UDim2.new(0, 18, 0, 18),
			Radius = 6,
		})
		remove.Activated:Connect(function()
			Hub.removeEmote(item.A)
		end)
	end

	-- divider
	local divider = Instance.new("Frame")
	divider.BackgroundColor3 = Color3.new(1, 1, 1)
	divider.BackgroundTransparency = 0.9
	divider.BorderSizePixel = 0
	divider.Position = UDim2.new(0, 10, 0, 104)
	divider.Size = UDim2.new(1, -20, 0, 1)
	divider.Parent = card

	local titleLabel = label(card, {
		Text = itemName(item),
		TextSize = 13, Weight = WEIGHT.SemiBold,
		Color = active and ACCENT or COLORS.text,
		Align = Enum.TextXAlignment.Center,
		Position = UDim2.new(0, 8, 0, 106),
		Size = UDim2.new(1, -16, 0, 32),
		Wrapped = true,
		VAlign = Enum.TextYAlignment.Center,
		Truncate = Enum.TextTruncate.AtEnd,
	})

	if self.showPrice then
		local value = itemValue(item)
		local custom = value == "Custom"
		label(card, {
			Text = isBundle(item) and (value .. "  ·  bundle") or (custom and "custom" or value),
			TextSize = 11, Weight = WEIGHT.Medium,
			Color = isFree(item) and COLORS.good or (custom and COLORS.sub or COLORS.paid),
			Align = Enum.TextXAlignment.Center,
			Position = UDim2.new(0, 8, 0, 140),
			Size = UDim2.new(1, -16, 0, 14),
		})
	end

	card.MouseEnter:Connect(function()
		local isActiveNow = self.isActive and self.isActive(item)
		cardStroke.Transparency = isActiveNow and 0.12 or 0.45
		tween(card, { BackgroundColor3 = COLORS.cardHover }, 0.22)
	end)

	card.MouseLeave:Connect(function()
		local isActiveNow = self.isActive and self.isActive(item)
		cardStroke.Transparency = isActiveNow and 0.12 or 0.88
		tween(card, { BackgroundColor3 = COLORS.card }, 0.3)
	end)

	card.Activated:Connect(function()
		if self.onActivate then
			self.onActivate(item)
		end
	end)

	-- right click opens the per-emote settings panel
	card.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton2 and self.onSecondary then
			self.onSecondary(item, card)
		end
	end)

	self.mounted[#self.mounted + 1] = {
		item = item,
		card = card,
		stroke = cardStroke,
		glow = cardGlow,
		inner = innerStroke,
		title = titleLabel,
		fav = fav,
		chip = chip,
		fresh = true,
	}

	return card
end

-- reconcile instead of rebuild: only cards that are actually new get a
-- preview built, everything else keeps its model and just slides around.
-- that's what makes "Add" from a notification stop freezing the window.
function CardGrid:renderCards()
	if self.page and not self.page.Visible then
		self.dirty = true
		return
	end

	self.dirty = false

	local items = self.getItems()
	local wanted = {}
	for index, item in ipairs(items) do
		wanted[item] = index
	end

	local existing = {}
	for _, entry in ipairs(self.mounted) do
		if entry.card and entry.card.Parent then
			existing[entry.item] = entry
		end
	end

	local mounted = {}
	local template

	for index, item in ipairs(items) do
		local entry = existing[item]
		if entry then
			existing[item] = nil
			entry.card.LayoutOrder = index
			mounted[index] = entry
		else
			if not template then
				template = buildTemplate()
			end
			-- buildCard appends to self.mounted, so give it a scratch table
			local previous = self.mounted
			self.mounted = {}
			local card = self:buildCard(item, index, template, (index - 1) * 0.55)
			local fresh = self.mounted[1]
			self.mounted = previous
			if fresh then
				fresh.card = card
				mounted[index] = fresh
			end
		end
	end

	-- anything still in the map fell out of the filter/search
	for _, entry in pairs(existing) do
		if entry.card then
			entry.card:Destroy()
		end
	end

	self.mounted = mounted
	self.count = #items

	if template then
		template:Destroy()
	end

	local stale = self.scroller and self.scroller:FindFirstChild("EmptyState")
	local emptyText = self.emptyText
	if type(emptyText) == "function" then
		emptyText = emptyText()
	end
	emptyText = emptyText or "nothing here"

	if #items == 0 then
		if not stale then
			local parent = self.scroller or self.host
			stale = label(parent, {
				Text = emptyText,
				TextSize = 12, Color = COLORS.dim,
				Wrapped = true,
				Align = Enum.TextXAlignment.Center,
				Position = UDim2.new(0, 16, 0, 30),
				Size = UDim2.new(1, -32, 0, 40),
			})
			stale.Name = "EmptyState"
			stale.ZIndex = 3
		else
			-- the reason for the empty grid changed, keep the message honest
			stale.Text = emptyText
		end
	elseif stale then
		stale:Destroy()
	end

	self:layoutHeight()
	self:applyLayout(false)

	if self.footerUpdate then
		self.footerUpdate(#items)
	end
end

-- hard refresh: throws the previews away too, used when the preview mode
-- (silhouette / my character) changes and the clones have to be redone
function CardGrid:rebuild()
	self.mounted = {}

	for _, child in ipairs(self.host:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end

	if self.scroller then
		local stale = self.scroller:FindFirstChild("EmptyState")
		if stale then
			stale:Destroy()
		end
	end

	self:renderCards()
end

function CardGrid:style()
	-- cheap in-place refresh: cards keep their previews, only the state
	-- decoration changes, eased like everything else in syde
	for _, entry in ipairs(self.mounted) do
		local active = self.isActive and self.isActive(entry.item)
		local info = TweenInfo.new(0.3, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		pcall(function()
			TweenService:Create(entry.stroke, info, {
				Color = active and ACCENT or Color3.new(1, 1, 1),
				Transparency = active and 0.12 or 0.88,
				Thickness = 1,
			}):Play()
			if entry.glow then
				TweenService:Create(entry.glow, info, {
					Transparency = active and 0.05 or 1,
					Thickness = active and 2.6 or 1,
				}):Play()
			end
			if entry.inner then
				TweenService:Create(entry.inner, info, {
					Color = active and ACCENT or Color3.new(1, 1, 1),
					Transparency = active and 0.72 or 0.94,
				}):Play()
			end
			TweenService:Create(entry.title, info, {
				TextColor3 = active and ACCENT or COLORS.text,
			}):Play()
			if entry.title.Text ~= itemName(entry.item) then
				entry.title.Text = itemName(entry.item)
			end
			if entry.chip then
				local bound = EmoteConfig.shortLabel(entry.item)
				entry.chip.Visible = bound ~= nil
				if bound then entry.chip.Text = bound end
			end
			if entry.fav then
				TweenService:Create(entry.fav, info, {
					TextColor3 = Hub.favorites[entry.item] and COLORS.gold or Color3.fromRGB(150, 150, 150),
				}):Play()
			end
		end)
	end
end

---------------------------------------------------------------------
-- SEARCH / FILTER BAR + PAGER
---------------------------------------------------------------------

local function mountBrowser(page, getGrid, options)
	options = options or {}

	-- syde restacks / recalcs every direct child of a tab page, so the whole
	-- browser lives in one wrapper frame and the internals are laid out here
	page.ScrollingEnabled = false
	page.ScrollBarThickness = 0
	page.AutomaticCanvasSize = Enum.AutomaticSize.None
	page.CanvasSize = UDim2.new()

	local body = Instance.new("Frame")
	body.Name = "Browser"
	body.BackgroundTransparency = 1
	body.Size = UDim2.new(1, 0, 1, 0)
	body.Parent = page

	local scroller

	local function render()
		local grid = getGrid()
		if not grid then return end

		grid:renderCards()

		-- a new filter / search means a new result set, so it starts at the top
		if scroller and grid.count > 0 and scroller.CanvasPosition.Y > 4 then
			TweenService:Create(scroller,
				TweenInfo.new(0.3, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
				{ CanvasPosition = Vector2.new(scroller.CanvasPosition.X, 0) }):Play()
		end
	end

	-- top row: search + filter pills
	local bar = Instance.new("Frame")
	bar.Name = "FilterBar"
	bar.BackgroundTransparency = 1
	bar.Position = UDim2.new(0, 0, 0, 0)
	bar.Size = UDim2.new(1, -14, 0, 32)
	bar.Parent = body

	if options.search ~= false then
		local searchFrame = Instance.new("Frame")
		searchFrame.BackgroundColor3 = COLORS.card
		searchFrame.BorderSizePixel = 0
		searchFrame.Size = UDim2.new(1, -124, 1, 0)
		searchFrame.Parent = bar
		corner(searchFrame, 9)
		local searchStroke = stroke(searchFrame, 0.88, 1)

		local textBox = Instance.new("TextBox")
		textBox.BackgroundTransparency = 1
		textBox.Size = UDim2.new(1, -36, 1, 0)
		textBox.Position = UDim2.new(0, 9, 0, 0)
		textBox.Text = ""
		textBox.PlaceholderText = "search emotes..."
		textBox.PlaceholderColor3 = COLORS.dim
		textBox.TextColor3 = COLORS.text
		textBox.TextSize = 12
		textBox.FontFace = fontFace(WEIGHT.Medium)
		textBox.TextXAlignment = Enum.TextXAlignment.Left
		textBox.ClearTextOnFocus = false
		textBox.Parent = searchFrame

		local pills = { "All", "Free", "Mine", "Fav" }
		local group = Instance.new("Frame")
		group.BackgroundTransparency = 1
		group.Position = UDim2.new(1, -116, 0, 0)
		group.Size = UDim2.new(0, 116, 1, 0)
		group.Parent = bar

		local pillButtons = {}

		local function stylePills()
			for index, pill in ipairs(pillButtons) do
				local selected = Hub.filter == pills[index]
					or (pills[index] == "Fav" and Hub.filter == "Favorites")
					or (pills[index] == "Mine" and Hub.filter == "Custom")
				pill.BackgroundColor3 = selected and ACCENT or COLORS.card
				pill.TextColor3 = selected and Color3.fromRGB(20, 20, 20) or COLORS.sub
			end
		end

		for index, name in ipairs(pills) do
			local pill = button(group, {
				Text = name, TextSize = 10,
				Position = UDim2.new(0, (index - 1) * 29, 0, 2),
				Size = UDim2.new(0, 27, 0, 28),
				Radius = 8,
			})
			pillButtons[index] = pill
			pill.Activated:Connect(function()
				Hub.filter = (name == "Fav") and "Favorites"
					or (name == "Mine") and "Custom"
					or name
				Persist.save("configs")
				local info = TweenInfo.new(0.28, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
				for other, button_ in ipairs(pillButtons) do
					local selected = button_ == pill
					pcall(function()
						TweenService:Create(button_, info, {
							BackgroundColor3 = selected and ACCENT or COLORS.card,
							TextColor3 = selected and Color3.fromRGB(20, 20, 20) or COLORS.sub,
						}):Play()
					end)
				end
				render()
			end)
		end
		stylePills()

		-- clear button: invisible until there is something to clear, then it
		-- fades in where the text ends
		local clear = button(searchFrame, {
			Text = "×", TextSize = 14, Weight = WEIGHT.Bold,
			Transparency = 1, TextColor = COLORS.dim,
			Position = UDim2.new(1, -30, 0, 4),
			Size = UDim2.new(0, 22, 1, -8),
			Radius = 7,
		})
		clear.TextTransparency = 1
		clear.Active = false
		clear.MouseEnter:Connect(function()
			tween(clear, { TextColor3 = COLORS.text }, 0.16)
		end)
		clear.MouseLeave:Connect(function()
			tween(clear, { TextColor3 = COLORS.dim }, 0.2)
		end)

		local pending

		local function applySearch()
			if pending then
				task.cancel(pending)
				pending = nil
			end
			Hub.search = string.lower(textBox.Text)
			render()
		end

		local function syncClear()
			local has = textBox.Text ~= ""
			clear.Active = has
			tween(clear, { TextTransparency = has and 0.35 or 1 }, 0.2)
		end

		clear.Activated:Connect(function()
			if textBox.Text == "" then return end
			textBox.Text = ""
			applySearch()
		end)

		-- exposed so Ctrl+F and Esc can drive the same box from anywhere
		Hub.searchBox = textBox
		Hub.focusSearch = function()
			if not page.Visible then return false end
			if not window or not window.Visible then return false end
			textBox:CaptureFocus()
			return true
		end
		Hub.clearSearch = function()
			local had = textBox.Text ~= ""
			if not had and not textBox:IsFocused() then return false end
			textBox.Text = ""
			textBox:ReleaseFocus()
			applySearch()
			return had
		end

		syncClear()

		textBox:GetPropertyChangedSignal("Text"):Connect(function()
			syncClear()
			if pending then task.cancel(pending) end
			pending = task.delay(0.22, function()
				pending = nil
				Hub.search = string.lower(textBox.Text)
				render()
			end)
		end)

		textBox.Focused:Connect(function()
			tween(searchFrame, { BackgroundColor3 = COLORS.cardHover }, 0.25)
			tween(searchStroke, { Transparency = 0.62 }, 0.25)
		end)
		textBox.FocusLost:Connect(function()
			tween(searchFrame, { BackgroundColor3 = COLORS.card }, 0.3)
			tween(searchStroke, { Transparency = 0.88 }, 0.3)
		end)
	elseif options.note then
		label(bar, {
			Text = options.note, TextSize = 11, Color = COLORS.dim,
			Wrapped = true, VAlign = Enum.TextYAlignment.Top,
			Size = UDim2.new(1, 0, 0, 32),
		})
	end

	-- scrollable card area: everything on one long list, no pagination
	scroller = Instance.new("ScrollingFrame")
	scroller.Name = "GridScroll"
	scroller.BackgroundTransparency = 1
	scroller.BorderSizePixel = 0
	scroller.Position = UDim2.new(0, 0, 0, 40)
	scroller.Size = UDim2.new(1, -8, 1, -72)
	scroller.CanvasSize = UDim2.new()
	scroller.AutomaticCanvasSize = Enum.AutomaticSize.None
	scroller.ScrollBarThickness = 4
	scroller.ScrollBarImageColor3 = Color3.fromRGB(44, 44, 44)
	scroller.ScrollBarImageTransparency = 0
	scroller.ScrollingDirection = Enum.ScrollingDirection.Y
	scroller.ElasticBehavior = Enum.ElasticBehavior.Never
	scroller.Parent = body

	-- slim footer: how many entries are in the list
	local footer = Instance.new("Frame")
	footer.Name = "Footer"
	footer.BackgroundTransparency = 1
	footer.Position = UDim2.new(0, 0, 1, -22)
	footer.Size = UDim2.new(1, -14, 0, 18)
	footer.Parent = body

	local countLabel = label(footer, {
		Text = "", TextSize = 10, Color = COLORS.dim,
		Size = UDim2.new(0.55, 0, 1, 0),
	})
	local hint = label(footer, {
		Text = "scroll for more", TextSize = 10, Color = COLORS.dim,
		Align = Enum.TextXAlignment.Right,
		Position = UDim2.new(0.45, 0, 0, 0), Size = UDim2.new(0.55, 0, 1, 0),
	})

	local function refreshHint()
		local overflowing = scroller.AbsoluteCanvasSize.Y > scroller.AbsoluteSize.Y + 4
		hint.Visible = overflowing
	end

	scroller:GetPropertyChangedSignal("AbsoluteCanvasSize"):Connect(refreshHint)
	scroller:GetPropertyChangedSignal("AbsoluteSize"):Connect(refreshHint)

	local function update(count)
		countLabel.Text = ("%d %s"):format(count, options.unit or (count == 1 and "entry" or "entries"))
		refreshHint()
	end
	update(0)

	return {
		body = body,
		scroller = scroller,
		footer = update,
		render = render,
	}
end

---------------------------------------------------------------------
-- TAB: EMOTES
---------------------------------------------------------------------

local emotesTab = window:InitTab({ Title = "Emotes" })
local emotesPage = pagesFrame():FindFirstChild("Emotes")

local function emoteItems()
	local out = {}
	local live = {}
	for _, emote in ipairs(Hub.emotes) do
		live[emote] = true
	end

	-- the favourites view is driven by the starring order (newest first)
	local source = (Hub.filter == "Favorites") and Hub.favOrder or Hub.emotes
	for _, item in ipairs(source) do
		local pass = live[item] == true
		if Hub.filter == "Free" and not isFree(item) then pass = false end
		if Hub.filter == "Custom" and itemValue(item) ~= "Custom" then pass = false end
		if Hub.filter == "Favorites" and not Hub.favorites[item] then pass = false end
		if pass and Hub.search ~= "" then
			local id = type(item.A) == "string" and item.A or ""
			local haystack = string.lower(itemName(item) .. " " .. itemValue(item) .. " " .. id)
			if not string.find(haystack, Hub.search, 1, true) then
				-- a pasted rbxassetid:// link still lands on the right card
				local digits = cleanId(Hub.search)
				if digits == "" or not string.find(haystack, digits, 1, true) then
					pass = false
				end
			end
		end
		if pass then out[#out + 1] = item end
	end
	return out
end

local emoteGrid
local emoteChrome = mountBrowser(emotesPage, function() return emoteGrid end)

emoteGrid = CardGrid.new({
	page = emotesPage,
	parent = emoteChrome.scroller,
	scroller = emoteChrome.scroller,
	getItems = emoteItems,
	isActive = function(item)
		return Hub.playing ~= nil and Hub.playing.item == item
	end,
	onActivate = playEmote,
	onSecondary = function(item, card)
		if Hub.openEmoteConfig then
			Hub.openEmoteConfig(item, card)
		end
	end,
	emptyText = function()
		if Hub.search ~= "" then
			return ("nothing matches  \"%s\""):format(Hub.search)
		end
		if Hub.filter == "Favorites" then
			return "no favourites yet  ·  tap the star on a card"
		end
		if Hub.filter == "Free" then
			return "no free emotes in this list"
		end
		if Hub.filter == "Custom" then
			return "no custom emotes yet  ·  add one from Configs"
		end
		return "nothing here yet  ·  add one from Configs"
	end,
})

emoteGrid.footerUpdate = emoteChrome.footer
emoteGrid:renderCards()

---------------------------------------------------------------------
-- PLAYBACK BAR (floating, bottom center)
---------------------------------------------------------------------

-- shows up whenever an emote is running: live preview, progress, speed,
-- loop, pause, restart, prev/next, favourite, copy id and stop, all in
-- one place so you never have to open the hub mid-emote
local PlaybackBar = {
	item = nil,
	lastTrack = nil,
	dismissed = false,
}

local PANEL_WIDTH = 560
local PANEL_HEIGHT = 132
local PANEL_BOTTOM = 96
local SPEED_MIN = 0.25
local SPEED_MAX = 2

-- same dissolve as fadeRoot, but the viewport camera is left alone so the
-- preview keeps rendering until the frame is actually hidden
local function fadePanel(root, time, mode)
	local targets = {}

	local function collect(gui)
		targets[#targets + 1] = { gui, "BackgroundTransparency" }
		if gui:IsA("TextBox") then
			targets[#targets + 1] = { gui, "TextTransparency" }
			targets[#targets + 1] = { gui, "PlaceholderTextTransparency" }
		elseif gui:IsA("TextLabel") or gui:IsA("TextButton") then
			targets[#targets + 1] = { gui, "TextTransparency" }
		elseif gui:IsA("ImageLabel") or gui:IsA("ImageButton") then
			targets[#targets + 1] = { gui, "ImageTransparency" }
		end
	end

	collect(root)
	for _, descendant in ipairs(root:GetDescendants()) do
		if descendant:IsA("GuiObject") then
			collect(descendant)
		elseif descendant:IsA("UIStroke") then
			targets[#targets + 1] = { descendant, "Transparency" }
		end
	end

	local info = TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	for _, pair in ipairs(targets) do
		local object, property = pair[1], pair[2]
		local ok, current = pcall(function() return object[property] end)
		if ok and type(current) == "number" then
			pcall(function()
				if mode == "in" then
					object[property] = 1
					TweenService:Create(object, info, { [property] = current }):Play()
				else
					TweenService:Create(object, info, { [property] = 1 }):Play()
				end
			end)
		end
	end
end

-- the fade leaves every transparency at 1, so the natural values are
-- captured before it runs and written back before the next fade-in
local function snapshotPanel(root)
	local list = {}

	local function take(object, property)
		local ok, value = pcall(function() return object[property] end)
		if ok and type(value) == "number" then
			list[#list + 1] = { object, property, value }
		end
	end

	take(root, "BackgroundTransparency")
	for _, descendant in ipairs(root:GetDescendants()) do
		if descendant:IsA("GuiObject") then
			take(descendant, "BackgroundTransparency")
			if descendant:IsA("TextBox") then
				take(descendant, "TextTransparency")
				take(descendant, "PlaceholderTextTransparency")
			elseif descendant:IsA("TextLabel") or descendant:IsA("TextButton") then
				take(descendant, "TextTransparency")
			elseif descendant:IsA("ImageLabel") or descendant:IsA("ImageButton") then
				take(descendant, "ImageTransparency")
			end
		elseif descendant:IsA("UIStroke") then
			take(descendant, "Transparency")
		end
	end

	return list
end

local function restorePanel(list)
	for _, entry in ipairs(list or {}) do
		pcall(function() entry[1][entry[2]] = entry[3] end)
	end
end

local function buildPlaybackBar()
	local core = (gethui and gethui()) or game:GetService("CoreGui")

	local gui = Instance.new("ScreenGui")
	gui.Name = APP_NAME .. "_Overlay"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 60
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = core

	local root = Instance.new("Frame")
	root.Name = "PlaybackBar"
	root.AnchorPoint = Vector2.new(0.5, 1)
	root.Position = UDim2.new(0.5, 0, 1, -PANEL_BOTTOM)
	root.Size = UDim2.fromOffset(PANEL_WIDTH, PANEL_HEIGHT)
	root.BackgroundColor3 = COLORS.card
	root.BorderSizePixel = 0
	root.Visible = false
	root.Parent = gui
	corner(root, 16)

	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(29, 27, 31)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(14, 14, 16)),
	})
	gradient.Parent = root

	local rootStroke = stroke(root, 0.7, 1.2, ACCENT)
	rootStroke.LineJoinMode = Enum.LineJoinMode.Round

	local uiscale = Instance.new("UIScale")
	uiscale.Scale = 1
	uiscale.Parent = root

	-- preview
	local preview = Instance.new("Frame")
	preview.Name = "Preview"
	preview.Position = UDim2.fromOffset(12, 12)
	preview.Size = UDim2.fromOffset(108, 108)
	preview.BackgroundColor3 = COLORS.inner
	preview.BorderSizePixel = 0
	preview.ClipsDescendants = true
	preview.Parent = root
	corner(preview, 12)
	stroke(preview, 0.78, 1, ACCENT)

	local viewport = Instance.new("ViewportFrame")
	viewport.Name = "Viewport"
	viewport.Size = UDim2.fromScale(1, 1)
	viewport.BackgroundTransparency = 1
	viewport.Ambient = Color3.fromRGB(175, 175, 182)
	viewport.LightColor = Color3.new(1, 1, 1)
	viewport.Parent = preview

	local badge = Instance.new("Frame")
	badge.Name = "Badge"
	badge.Position = UDim2.new(0, 6, 1, -20)
	badge.Size = UDim2.fromOffset(54, 14)
	badge.BackgroundColor3 = ACCENT
	badge.BackgroundTransparency = 0.78
	badge.BorderSizePixel = 0
	badge.Parent = preview
	corner(badge, 7)

	local badgeText = label(badge, {
		Text = "LIVE", TextSize = 8, Weight = WEIGHT.Bold,
		Color = ACCENT, Align = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
	})

	-- title + meta
	local title = label(root, {
		Text = "Emote", TextSize = 15, Weight = WEIGHT.SemiBold,
		Color = COLORS.text,
		Position = UDim2.fromOffset(136, 9),
		Size = UDim2.new(1, -204, 0, 20),
	})

	local meta = label(root, {
		Text = "", TextSize = 11, Weight = WEIGHT.Medium,
		Color = COLORS.sub,
		Position = UDim2.fromOffset(136, 31),
		Size = UDim2.new(1, -240, 0, 14),
	})

	local timeLabel = label(root, {
		Text = "0.0s / 0.0s", TextSize = 10, Weight = WEIGHT.Medium,
		Color = COLORS.sub, Align = Enum.TextXAlignment.Right,
		Position = UDim2.new(1, -96, 0, 31),
		Size = UDim2.fromOffset(84, 14),
	})

	-- progress
	local progressTrack = Instance.new("Frame")
	progressTrack.Name = "Progress"
	progressTrack.Position = UDim2.fromOffset(136, 49)
	progressTrack.Size = UDim2.new(1, -148, 0, 4)
	progressTrack.BackgroundColor3 = COLORS.inner
	progressTrack.BorderSizePixel = 0
	progressTrack.Parent = root
	corner(progressTrack, 2)

	local progressFill = Instance.new("Frame")
	progressFill.Name = "Fill"
	progressFill.Size = UDim2.new(0, 0, 1, 0)
	progressFill.BackgroundColor3 = ACCENT
	progressFill.BorderSizePixel = 0
	progressFill.Parent = progressTrack
	corner(progressFill, 2)

	-- speed
	label(root, {
		Text = "SPEED", TextSize = 10, Weight = WEIGHT.Bold,
		Color = COLORS.sub,
		Position = UDim2.fromOffset(136, 61),
		Size = UDim2.fromOffset(44, 18),
	})

	local speedValue = label(root, {
		Text = "1.00×", TextSize = 11, Weight = WEIGHT.Bold,
		Color = ACCENT, Align = Enum.TextXAlignment.Right,
		Position = UDim2.new(1, -88, 0, 60),
		Size = UDim2.fromOffset(76, 20),
	})

	local speedHit = button(root, {
		Text = "", Color = COLORS.inner, Transparency = 1,
		Position = UDim2.fromOffset(184, 60),
		Size = UDim2.new(1, -280, 0, 18),
		Radius = 8,
	})

	local speedTrack = Instance.new("Frame")
	speedTrack.Position = UDim2.new(0, 0, 0.5, -2)
	speedTrack.Size = UDim2.new(1, 0, 0, 4)
	speedTrack.BackgroundColor3 = COLORS.inner
	speedTrack.BorderSizePixel = 0
	speedTrack.Parent = speedHit
	corner(speedTrack, 2)

	local speedFill = Instance.new("Frame")
	speedFill.Size = UDim2.new(0, 0, 1, 0)
	speedFill.BackgroundColor3 = ACCENT
	speedFill.BorderSizePixel = 0
	speedFill.Parent = speedTrack
	corner(speedFill, 2)

	local speedKnob = Instance.new("Frame")
	speedKnob.AnchorPoint = Vector2.new(0.5, 0.5)
	speedKnob.Position = UDim2.new(0, 0, 0.5, 0)
	speedKnob.Size = UDim2.fromOffset(12, 12)
	speedKnob.BackgroundColor3 = Color3.new(1, 1, 1)
	speedKnob.BorderSizePixel = 0
	speedKnob.ZIndex = 3
	speedKnob.Parent = speedTrack
	corner(speedKnob, 6)
	stroke(speedKnob, 0.35, 1, ACCENT)

	-- controls
	local loopBtn = button(root, {
		Text = "LOOP", TextSize = 10, Color = COLORS.inner,
		TextColor = COLORS.sub,
		Position = UDim2.fromOffset(136, 94),
		Size = UDim2.fromOffset(82, 26), Radius = 8,
	})
	local loopStroke = stroke(loopBtn, 0.92, 1)

	local pauseBtn = button(root, {
		Text = "PAUSE", TextSize = 9, Color = COLORS.inner,
		TextColor = COLORS.text,
		Position = UDim2.fromOffset(224, 94),
		Size = UDim2.fromOffset(52, 26), Radius = 8,
	})

	local restartBtn = button(root, {
		Text = "RST", TextSize = 9, Color = COLORS.inner,
		TextColor = COLORS.text,
		Position = UDim2.fromOffset(282, 94),
		Size = UDim2.fromOffset(44, 26), Radius = 8,
	})

	local prevBtn = button(root, {
		Text = "<", TextSize = 14, Color = COLORS.inner,
		TextColor = COLORS.text,
		Position = UDim2.fromOffset(332, 94),
		Size = UDim2.fromOffset(26, 26), Radius = 8,
	})

	local nextBtn = button(root, {
		Text = ">", TextSize = 14, Color = COLORS.inner,
		TextColor = COLORS.text,
		Position = UDim2.fromOffset(364, 94),
		Size = UDim2.fromOffset(26, 26), Radius = 8,
	})

	local copyBtn = button(root, {
		Text = "ID", TextSize = 9, Color = COLORS.inner,
		TextColor = COLORS.text,
		Position = UDim2.fromOffset(396, 94),
		Size = UDim2.fromOffset(36, 26), Radius = 8,
	})

	local stopBtn = button(root, {
		Text = "STOP", TextSize = 11, Color = ACCENT,
		TextColor = COLORS.black,
		Position = UDim2.new(1, -116, 0, 94),
		Size = UDim2.fromOffset(104, 26), Radius = 8,
	})

	local favBtn = button(root, {
		Text = "★", TextSize = 15, Color = COLORS.black, Transparency = 1,
		TextColor = Color3.fromRGB(150, 150, 150),
		Position = UDim2.new(1, -62, 0, 8),
		Size = UDim2.fromOffset(22, 22), Radius = 6,
	})

	local closeBtn = button(root, {
		Text = "×", TextSize = 15, Color = COLORS.black, Transparency = 1,
		TextColor = Color3.fromRGB(150, 150, 150),
		Position = UDim2.new(1, -34, 0, 8),
		Size = UDim2.fromOffset(22, 22), Radius = 6,
	})

	local function hover(btn, base, hot)
		btn.MouseEnter:Connect(function()
			tween(btn, { BackgroundColor3 = hot }, 0.14)
		end)
		btn.MouseLeave:Connect(function()
			tween(btn, { BackgroundColor3 = base }, 0.2)
		end)
	end

	hover(pauseBtn, COLORS.inner, COLORS.cardHover)
	hover(restartBtn, COLORS.inner, COLORS.cardHover)
	hover(prevBtn, COLORS.inner, COLORS.cardHover)
	hover(nextBtn, COLORS.inner, COLORS.cardHover)
	hover(copyBtn, COLORS.inner, COLORS.cardHover)
	hover(stopBtn, ACCENT, ACCENT:Lerp(Color3.new(1, 1, 1), 0.18))

	loopBtn.MouseEnter:Connect(function()
		if not Hub.settings.loop then loopStroke.Transparency = 0.55 end
	end)
	loopBtn.MouseLeave:Connect(function()
		PlaybackBar.paintLoop()
	end)

	favBtn.MouseEnter:Connect(function()
		favBtn.TextColor3 = COLORS.gold
	end)
	favBtn.MouseLeave:Connect(function()
		PlaybackBar.paintFav()
	end)

	closeBtn.MouseEnter:Connect(function()
		closeBtn.TextColor3 = Color3.new(1, 1, 1)
	end)
	closeBtn.MouseLeave:Connect(function()
		closeBtn.TextColor3 = Color3.fromRGB(150, 150, 150)
	end)

	-- slider: press anywhere on the strip, drag to scrub
	local speedDragging = false

	local function commitSpeed(input)
		local width = math.max(1, speedTrack.AbsoluteSize.X)
		local rel = math.clamp((input.Position.X - speedTrack.AbsolutePosition.X) / width, 0, 1)
		local value = SPEED_MIN + rel * (SPEED_MAX - SPEED_MIN)
		if PlaybackBar.item then
			EmoteConfig.setSpeed(PlaybackBar.item, value)
		else
			applySpeed(value)
		end
		PlaybackBar.paintSpeed()
	end

	speedHit.InputBegan:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end

		speedDragging = true
		commitSpeed(input)

		local moveConn, endConn
		moveConn = UserInputService.InputChanged:Connect(function(move)
			if not speedDragging then return end
			if move.UserInputType == Enum.UserInputType.MouseMovement
				or move.UserInputType == Enum.UserInputType.Touch then
				commitSpeed(move)
			end
		end)
		endConn = UserInputService.InputEnded:Connect(function(done)
			if done.UserInputType ~= input.UserInputType then return end
			speedDragging = false
			if moveConn then moveConn:Disconnect() end
			if endConn then endConn:Disconnect() end
		end)
	end)

	-- hand the pieces to the controller
	PlaybackBar.root = root
	PlaybackBar.scale = uiscale
	PlaybackBar.viewport = viewport
	PlaybackBar.title = title
	PlaybackBar.meta = meta
	PlaybackBar.time = timeLabel
	PlaybackBar.fill = progressFill
	PlaybackBar.badge = badge
	PlaybackBar.badgeText = badgeText
	PlaybackBar.speedFill = speedFill
	PlaybackBar.speedKnob = speedKnob
	PlaybackBar.speedValue = speedValue
	PlaybackBar.loopBtn = loopBtn
	PlaybackBar.loopStroke = loopStroke
	PlaybackBar.pauseBtn = pauseBtn
	PlaybackBar.favBtn = favBtn

	-- wiring
	loopBtn.Activated:Connect(function()
		local item = PlaybackBar.item
		if item then
			EmoteConfig.setLoop(item, not EmoteConfig.loopOf(item))
		else
			Hub.settings.loop = not Hub.settings.loop
			Persist.save("configs")
		end
		PlaybackBar.paintLoop()
	end)

	pauseBtn.Activated:Connect(function()
		PlaybackBar.togglePause()
	end)

	restartBtn.Activated:Connect(function()
		if not Hub.playing then return end
		pcall(function() Hub.playing.track.TimePosition = 0 end)
	end)

	prevBtn.Activated:Connect(function() PlaybackBar.cycle(-1) end)
	nextBtn.Activated:Connect(function() PlaybackBar.cycle(1) end)

	favBtn.Activated:Connect(function()
		local item = PlaybackBar.item
		if not item then return end
		local now = not Hub.favorites[item]
		Hub.favorites[item] = now or nil
		setFavOrder(item, now)
		Persist.save("emotes")
		refreshStyles()
		rebuildGrids()
		PlaybackBar.paintFav()
	end)

	copyBtn.Activated:Connect(function()
		local item = PlaybackBar.item
		if not item then return end
		local id = tostring(previewAnimId(item))
		local ok, copied = pcall(function() return syde:SetClipboard(id) end)
		if ok and copied then
			toast("Copied " .. id)
		else
			toast("Could not copy")
		end
	end)

	stopBtn.Activated:Connect(function()
		stopEmote()
	end)

	closeBtn.Activated:Connect(function()
		-- hiding the bar must not leave a frozen emote behind
		if playbackPaused then
			PlaybackBar.togglePause()
		end
		PlaybackBar.dismissed = true
		PlaybackBar.hide()
	end)

	return gui
end

function PlaybackBar.fit()
	local camera = workspace.CurrentCamera
	if not camera then return end
	local size = camera.ViewportSize
	if PlaybackBar.viewportSize == size then return end
	PlaybackBar.viewportSize = size
	if PlaybackBar.scale then
		PlaybackBar.scale.Scale = math.clamp((size.X - 48) / PANEL_WIDTH, 0.55, 1)
	end
end

function PlaybackBar.paintSpeed()
	local item = PlaybackBar.item
	local value = item and EmoteConfig.speedOf(item) or Hub.settings.speed
	local span = SPEED_MAX - SPEED_MIN
	local ratio = math.clamp((value - SPEED_MIN) / span, 0, 1)
	if PlaybackBar.speedFill then
		PlaybackBar.speedFill.Size = UDim2.new(ratio, 0, 1, 0)
	end
	if PlaybackBar.speedKnob then
		PlaybackBar.speedKnob.Position = UDim2.new(ratio, 0, 0.5, 0)
	end
	if PlaybackBar.speedValue then
		PlaybackBar.speedValue.Text = string.format("%.2f×", value)
		PlaybackBar.speedValue.TextColor3 = item and EmoteConfig.hasSpeed(item) and ACCENT or COLORS.sub
	end
	PlaybackBar.speedShown = value
end

function PlaybackBar.paintLoop()
	local item = PlaybackBar.item
	local on = item and EmoteConfig.loopOf(item) or Hub.settings.loop ~= false
	if PlaybackBar.loopBtn then
		PlaybackBar.loopBtn.TextColor3 = on and ACCENT or COLORS.sub
		PlaybackBar.loopBtn.BackgroundColor3 = on
			and Color3.fromRGB(42, 26, 36) or COLORS.inner
	end
	if PlaybackBar.loopStroke then
		PlaybackBar.loopStroke.Color = on and ACCENT or Color3.new(1, 1, 1)
		PlaybackBar.loopStroke.Transparency = on and 0.45 or 0.92
	end
	PlaybackBar.loopShown = on
end

function PlaybackBar.paintPause()
	local paused = playbackPaused
	if PlaybackBar.pauseBtn then
		PlaybackBar.pauseBtn.Text = paused and "PLAY" or "PAUSE"
		PlaybackBar.pauseBtn.TextColor3 = paused and ACCENT or COLORS.text
	end
	if PlaybackBar.badge then
		PlaybackBar.badge.BackgroundColor3 = paused and Color3.fromRGB(38, 38, 42) or ACCENT
		PlaybackBar.badge.BackgroundTransparency = paused and 0.2 or 0.78
	end
	if PlaybackBar.badgeText then
		PlaybackBar.badgeText.Text = paused and "PAUSED" or "LIVE"
		PlaybackBar.badgeText.TextColor3 = paused and COLORS.sub or ACCENT
	end
	PlaybackBar.pausedShown = paused
end

function PlaybackBar.paintFav()
	local item = PlaybackBar.item
	if not item or not PlaybackBar.favBtn then return end
	PlaybackBar.favBtn.TextColor3 = Hub.favorites[item]
		and COLORS.gold or Color3.fromRGB(150, 150, 150)
end

function PlaybackBar.paintInfo()
	local item = PlaybackBar.item
	if not item then return end
	if PlaybackBar.title then
		PlaybackBar.title.Text = itemName(item)
	end
	if PlaybackBar.meta then
		local value = itemValue(item)
		PlaybackBar.meta.Text = (value == "Custom" and "custom emote" or value)
			.. "   ·   " .. tostring(previewAnimId(item))
	end
	PlaybackBar.paintFav()
end

function PlaybackBar.paintProgress(track)
	local position, length = 0, 0
	if track then
		local okPos, value = pcall(function() return track.TimePosition end)
		if okPos then position = value or 0 end
		local okLen, total = pcall(function() return track.Length end)
		if okLen then length = total or 0 end
	end

	local ratio = 0
	if length > 0.01 then
		ratio = math.clamp(position / length, 0, 1)
	end
	if PlaybackBar.fill then
		PlaybackBar.fill.Size = UDim2.new(ratio, 0, 1, 0)
	end
	if PlaybackBar.time then
		PlaybackBar.time.Text = string.format("%.1fs / %.1fs", position, length)
	end
end

function PlaybackBar.togglePause()
	if not Hub.playing then return end
	playbackPaused = not playbackPaused
	pcall(function()
		local resume = EmoteConfig.speedOf(Hub.playing.item)
		Hub.playing.track:AdjustSpeed(playbackPaused and 0 or resume)
	end)
	PlaybackBar.paintPause()
end

function PlaybackBar.cycle(delta)
	local list = emoteItems()
	if #list == 0 then list = Hub.emotes end
	if #list == 0 then return end

	local current = PlaybackBar.item
	local index = 0
	for position, entry in ipairs(list) do
		if entry == current then
			index = position
			break
		end
	end
	-- when the playing emote is not in the visible list, next starts at the
	-- top and prev starts at the bottom
	if index == 0 then
		index = delta > 0 and 0 or 1
	end

	local nextIndex = ((index - 1 + delta) % #list) + 1
	playEmote(list[nextIndex], true)
end

function PlaybackBar.unmountPreview()
	local viewport = PlaybackBar.viewport
	if not viewport then return end
	for _, child in ipairs(viewport:GetChildren()) do
		pcall(function() child:Destroy() end)
	end
end

function PlaybackBar.mountPreview(item)
	PlaybackBar.unmountPreview()
	if not PlaybackBar.viewport or not item then return end

	local template = buildTemplate()
	if not template then return end
	pcall(attachPreview, PlaybackBar.viewport, template, item, 0)
	template:Destroy()
end

function PlaybackBar.refreshPreview()
	if PlaybackBar.item then
		PlaybackBar.mountPreview(PlaybackBar.item)
	end
end

function PlaybackBar.show(item)
	PlaybackBar.item = item
	PlaybackBar.dismissed = false

	-- undo the previous fade-out before anything is measured or painted
	restorePanel(PlaybackBar.base)

	PlaybackBar.mountPreview(item)
	PlaybackBar.paintInfo()
	PlaybackBar.paintSpeed()
	PlaybackBar.paintLoop()
	PlaybackBar.paintPause()

	local root = PlaybackBar.root
	if not root then return end

	-- capture the natural values now, before the fade-in knocks them to 1
	PlaybackBar.base = snapshotPanel(root)

	root.Visible = true
	root.Position = UDim2.new(0.5, 0, 1, -PANEL_BOTTOM + 20)
	fadePanel(root, 0.22, "in")
	TweenService:Create(root,
		TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{ Position = UDim2.new(0.5, 0, 1, -PANEL_BOTTOM) }):Play()
end

function PlaybackBar.hide()
	if not PlaybackBar.item then return end
	PlaybackBar.item = nil

	local root = PlaybackBar.root
	if not root then return end

	fadePanel(root, 0.16, "out")
	TweenService:Create(root,
		TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ Position = UDim2.new(0.5, 0, 1, -PANEL_BOTTOM + 16) }):Play()

	task.delay(0.2, function()
		if PlaybackBar.item ~= nil then return end
		root.Visible = false
		PlaybackBar.unmountPreview()
	end)
end

function PlaybackBar.reset()
	PlaybackBar.item = nil
	PlaybackBar.lastTrack = nil
	PlaybackBar.dismissed = false
	PlaybackBar.viewportSize = nil
	restorePanel(PlaybackBar.base)
	if PlaybackBar.root then
		PlaybackBar.root.Visible = false
	end
	PlaybackBar.unmountPreview()
end

function PlaybackBar.tick()
	PlaybackBar.fit()

	local playing = Hub.playing
	local track = playing and playing.track

	-- a fresh track means a fresh emote: a bar the user dismissed comes back
	if track ~= PlaybackBar.lastTrack then
		PlaybackBar.lastTrack = track
		PlaybackBar.dismissed = false
	end

	if playing and not PlaybackBar.dismissed then
		if PlaybackBar.item ~= playing.item then
			if PlaybackBar.item then
				-- switching emotes should not replay the entry animation
				PlaybackBar.item = playing.item
				PlaybackBar.mountPreview(playing.item)
				PlaybackBar.paintInfo()
				PlaybackBar.paintPause()
			else
				PlaybackBar.show(playing.item)
			end
		end

		PlaybackBar.paintProgress(track)

		local item = PlaybackBar.item
		local wantSpeed = item and EmoteConfig.speedOf(item) or Hub.settings.speed
		if PlaybackBar.speedShown ~= wantSpeed then
			PlaybackBar.paintSpeed()
		end
		local wantLoop = item and EmoteConfig.loopOf(item) or Hub.settings.loop ~= false
		if PlaybackBar.loopShown ~= wantLoop then
			PlaybackBar.paintLoop()
		end
		if PlaybackBar.pausedShown ~= playbackPaused then
			PlaybackBar.paintPause()
		end
	elseif PlaybackBar.item then
		PlaybackBar.hide()
	end
end

buildPlaybackBar()
table.insert(hubConnections, RunService.Heartbeat:Connect(function()
	if hubRunning then
		PlaybackBar.tick()
	end
end))

---------------------------------------------------------------------
-- EMOTE CONFIG POPUP  (right-click a card)
---------------------------------------------------------------------

-- the little window that right-click opens: bind, default speed, loop,
-- name, copy id, reset and (for custom emotes) remove. Everything it
-- writes goes through EmoteConfig, so the bar and the cards follow live.
local EmoteConfigPanel = {
	item = nil,
	isOpen = false,
	captureConn = nil,
}

local CONFIG_WIDTH = 344
local CONFIG_HEIGHT = 262

local function paintToggle(track, knob, textLabel, on)
	if track then
		track.BackgroundColor3 = on and ACCENT or Color3.fromRGB(45, 45, 48)
	end
	if knob then
		TweenService:Create(knob,
			TweenInfo.new(0.16, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
			{ Position = UDim2.fromOffset(on and 24 or 4, 3) }):Play()
	end
	if textLabel then
		textLabel.Text = on and "on" or "off"
		textLabel.TextColor3 = on and ACCENT or COLORS.sub
	end
end

local function buildConfigPanel()
	local core = (gethui and gethui()) or game:GetService("CoreGui")

	local gui = Instance.new("ScreenGui")
	gui.Name = APP_NAME .. "_Config"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 62
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = core

	local panel = Instance.new("Frame")
	panel.Name = "EmoteConfig"
	panel.Size = UDim2.fromOffset(CONFIG_WIDTH, CONFIG_HEIGHT)
	panel.Position = UDim2.fromOffset(0, 0)
	panel.BackgroundColor3 = COLORS.card
	panel.BorderSizePixel = 0
	panel.Active = true
	panel.Visible = false
	panel.Parent = gui
	corner(panel, 14)

	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(27, 25, 29)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(13, 13, 15)),
	})
	gradient.Parent = panel

	stroke(panel, 0.55, 1.2, ACCENT)

	local scale = Instance.new("UIScale")
	scale.Scale = 1
	scale.Parent = panel

	local heading = label(panel, {
		Text = "EMOTE CONFIG", TextSize = 9, Weight = WEIGHT.Bold,
		Color = COLORS.sub,
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -70, 0, 12),
	})
	local nameLabel = label(panel, {
		Text = "Emote", TextSize = 15, Weight = WEIGHT.SemiBold,
		Color = COLORS.text,
		Position = UDim2.fromOffset(14, 20),
		Size = UDim2.new(1, -70, 0, 18),
		Truncate = Enum.TextTruncate.AtEnd,
	})

	local closeBtn = button(panel, {
		Text = "×", TextSize = 16, Color = COLORS.black, Transparency = 1,
		TextColor = Color3.fromRGB(150, 150, 150),
		Position = UDim2.new(1, -34, 0, 8),
		Size = UDim2.fromOffset(22, 22), Radius = 6,
	})

	local function divider(y)
		local line = Instance.new("Frame")
		line.BackgroundColor3 = Color3.new(1, 1, 1)
		line.BackgroundTransparency = 0.9
		line.BorderSizePixel = 0
		line.Position = UDim2.new(0, 14, 0, y)
		line.Size = UDim2.new(1, -28, 0, 1)
		line.Parent = panel
		return line
	end

	local function rowLabel(text, y)
		return label(panel, {
			Text = text, TextSize = 10, Weight = WEIGHT.Bold,
			Color = COLORS.sub,
			Position = UDim2.fromOffset(14, y),
			Size = UDim2.fromOffset(82, 26),
			VAlign = Enum.TextYAlignment.Center,
		})
	end

	divider(45)

	-- name
	rowLabel("NAME", 54)
	local nameBox = Instance.new("TextBox")
	nameBox.Name = "Name"
	nameBox.Position = UDim2.fromOffset(100, 54)
	nameBox.Size = UDim2.new(1, -114, 0, 26)
	nameBox.BackgroundColor3 = COLORS.inner
	nameBox.BorderSizePixel = 0
	nameBox.Text = ""
	nameBox.PlaceholderText = "emote name"
	nameBox.PlaceholderColor3 = COLORS.dim
	nameBox.TextColor3 = COLORS.text
	nameBox.TextSize = 12
	nameBox.FontFace = fontFace(WEIGHT.Medium)
	nameBox.TextXAlignment = Enum.TextXAlignment.Left
	nameBox.ClearTextOnFocus = false
	nameBox.Parent = panel
	corner(nameBox, 8)
	local nameStroke = stroke(nameBox, 0.9, 1)
	local namePad = Instance.new("UIPadding")
	namePad.PaddingLeft = UDim.new(0, 9)
	namePad.PaddingRight = UDim.new(0, 9)
	namePad.Parent = nameBox

	-- bind
	rowLabel("BIND", 88)
	local bindBtn = button(panel, {
		Text = "unbound", TextSize = 11, Color = COLORS.inner,
		TextColor = COLORS.sub,
		Position = UDim2.fromOffset(100, 88),
		Size = UDim2.fromOffset(196, 26), Radius = 8,
	})
	local bindStroke = stroke(bindBtn, 0.9, 1)
	local clearBind = button(panel, {
		Text = "×", TextSize = 14, Color = COLORS.black, Transparency = 1,
		TextColor = Color3.fromRGB(140, 140, 140),
		Position = UDim2.fromOffset(302, 88),
		Size = UDim2.fromOffset(26, 26), Radius = 7,
	})

	-- default speed
	rowLabel("SPEED", 122)
	local speedHit = button(panel, {
		Text = "", Color = COLORS.inner, Transparency = 1,
		Position = UDim2.fromOffset(100, 122),
		Size = UDim2.fromOffset(170, 26), Radius = 8,
	})
	local speedTrack = Instance.new("Frame")
	speedTrack.Name = "SpeedTrack"
	speedTrack.Position = UDim2.new(0, 0, 0.5, -2)
	speedTrack.Size = UDim2.new(1, 0, 0, 4)
	speedTrack.BackgroundColor3 = Color3.fromRGB(32, 32, 35)
	speedTrack.BorderSizePixel = 0
	speedTrack.Parent = speedHit
	corner(speedTrack, 2)

	local speedFill = Instance.new("Frame")
	speedFill.Size = UDim2.new(0, 0, 1, 0)
	speedFill.BackgroundColor3 = ACCENT
	speedFill.BorderSizePixel = 0
	speedFill.Parent = speedTrack
	corner(speedFill, 2)

	local speedKnob = Instance.new("Frame")
	speedKnob.AnchorPoint = Vector2.new(0.5, 0.5)
	speedKnob.Position = UDim2.new(0, 0, 0.5, 0)
	speedKnob.Size = UDim2.fromOffset(12, 12)
	speedKnob.BackgroundColor3 = Color3.new(1, 1, 1)
	speedKnob.BorderSizePixel = 0
	speedKnob.ZIndex = 3
	speedKnob.Parent = speedTrack
	corner(speedKnob, 6)
	stroke(speedKnob, 0.35, 1, ACCENT)

	local speedValue = button(panel, {
		Text = "1.00×", TextSize = 11, Color = COLORS.black, Transparency = 1,
		TextColor = COLORS.sub,
		Position = UDim2.fromOffset(274, 122),
		Size = UDim2.fromOffset(56, 26), Radius = 7,
	})

	-- loop
	rowLabel("LOOP", 156)
	local switchTrack = button(panel, {
		Text = "", Color = Color3.fromRGB(45, 45, 48),
		Position = UDim2.fromOffset(100, 156),
		Size = UDim2.fromOffset(44, 22), Radius = 11,
	})
	local switchKnob = Instance.new("Frame")
	switchKnob.Name = "Knob"
	switchKnob.Position = UDim2.fromOffset(4, 3)
	switchKnob.Size = UDim2.fromOffset(16, 16)
	switchKnob.BackgroundColor3 = Color3.new(1, 1, 1)
	switchKnob.BorderSizePixel = 0
	switchKnob.Parent = switchTrack
	corner(switchKnob, 8)

	local switchText = label(panel, {
		Text = "on", TextSize = 10, Weight = WEIGHT.Bold,
		Color = ACCENT,
		Position = UDim2.fromOffset(152, 156),
		Size = UDim2.fromOffset(60, 22),
	})

	divider(190)

	-- actions
	local copyBtn = button(panel, {
		Text = "COPY ID", TextSize = 9, Color = COLORS.inner,
		TextColor = COLORS.text,
		Position = UDim2.fromOffset(14, 198),
		Size = UDim2.fromOffset(96, 28), Radius = 8,
	})
	local resetBtn = button(panel, {
		Text = "RESET", TextSize = 9, Color = COLORS.inner,
		TextColor = COLORS.text,
		Position = UDim2.fromOffset(116, 198),
		Size = UDim2.fromOffset(84, 28), Radius = 8,
	})
	local removeBtn = button(panel, {
		Text = "REMOVE", TextSize = 9, Color = COLORS.inner,
		TextColor = Color3.fromRGB(235, 110, 110),
		Position = UDim2.fromOffset(206, 198),
		Size = UDim2.fromOffset(96, 28), Radius = 8,
	})

	label(panel, {
		Text = "click a value to reset it  ·  esc closes",
		TextSize = 9, Weight = WEIGHT.Medium, Color = COLORS.dim,
		Position = UDim2.fromOffset(14, 236),
		Size = UDim2.new(1, -28, 0, 14),
	})

	EmoteConfigPanel.gui = gui
	EmoteConfigPanel.root = panel
	EmoteConfigPanel.scale = scale
	EmoteConfigPanel.nameLabel = nameLabel
	EmoteConfigPanel.nameBox = nameBox
	EmoteConfigPanel.nameStroke = nameStroke
	EmoteConfigPanel.bindBtn = bindBtn
	EmoteConfigPanel.bindStroke = bindStroke
	EmoteConfigPanel.clearBind = clearBind
	EmoteConfigPanel.speedFill = speedFill
	EmoteConfigPanel.speedKnob = speedKnob
	EmoteConfigPanel.speedValue = speedValue
	EmoteConfigPanel.switchTrack = switchTrack
	EmoteConfigPanel.switchKnob = switchKnob
	EmoteConfigPanel.switchText = switchText
	EmoteConfigPanel.removeBtn = removeBtn

	-- hover polish
	local function hover(target, base, hot)
		target.MouseEnter:Connect(function()
			tween(target, { BackgroundColor3 = hot }, 0.14)
		end)
		target.MouseLeave:Connect(function()
			tween(target, { BackgroundColor3 = base }, 0.2)
		end)
	end
	hover(copyBtn, COLORS.inner, COLORS.cardHover)
	hover(resetBtn, COLORS.inner, COLORS.cardHover)
	hover(removeBtn, COLORS.inner, COLORS.cardHover)

	closeBtn.MouseEnter:Connect(function()
		closeBtn.TextColor3 = Color3.new(1, 1, 1)
	end)
	closeBtn.MouseLeave:Connect(function()
		closeBtn.TextColor3 = Color3.fromRGB(150, 150, 150)
	end)
	closeBtn.Activated:Connect(function()
		EmoteConfigPanel.close()
	end)

	-- drag by the header
	local function attachDrag(surface)
		surface.InputBegan:Connect(function(input)
			if input.UserInputType ~= Enum.UserInputType.MouseButton1
				and input.UserInputType ~= Enum.UserInputType.Touch then
				return
			end

			local startPoint = input.UserInputType == Enum.UserInputType.Touch
				and Vector2.new(input.Position.X, input.Position.Y)
				or UserInputService:GetMouseLocation()
			local startPos = panel.Position

			local moveConn, endConn
			moveConn = UserInputService.InputChanged:Connect(function(move)
				local point
				if move.UserInputType == Enum.UserInputType.MouseMovement then
					point = UserInputService:GetMouseLocation()
				elseif move.UserInputType == Enum.UserInputType.Touch then
					point = Vector2.new(move.Position.X, move.Position.Y)
				else
					return
				end
				local delta = point - startPoint
				panel.Position = UDim2.new(
					startPos.X.Scale, startPos.X.Offset + delta.X,
					startPos.Y.Scale, startPos.Y.Offset + delta.Y)
			end)
			endConn = UserInputService.InputEnded:Connect(function(done)
				if done.UserInputType ~= input.UserInputType then return end
				if moveConn then moveConn:Disconnect() end
				if endConn then endConn:Disconnect() end
			end)
		end)
	end
	attachDrag(panel)
	attachDrag(heading)
	attachDrag(nameLabel)

	-- name edits
	local function applyName()
		local item = EmoteConfigPanel.item
		if not item then return end
		if nameBox.Text ~= itemName(item) then
			EmoteConfig.rename(item, nameBox.Text)
		end
		EmoteConfigPanel.paint()
	end
	nameBox.FocusLost:Connect(applyName)

	-- bind capture
	bindBtn.Activated:Connect(function()
		if EmoteConfig.capturing then
			EmoteConfigPanel.stopCapture()
		else
			EmoteConfigPanel.startCapture()
		end
	end)
	clearBind.Activated:Connect(function()
		local item = EmoteConfigPanel.item
		if not item then return end
		EmoteConfig.setBind(item, nil)
		EmoteConfigPanel.stopCapture(true)
		EmoteConfigPanel.paint()
	end)

	-- speed slider
	local dragging = false
	local function commitSpeed(input)
		local item = EmoteConfigPanel.item
		if not item then return end
		local width = math.max(1, speedTrack.AbsoluteSize.X)
		local rel = math.clamp((input.Position.X - speedTrack.AbsolutePosition.X) / width, 0, 1)
		EmoteConfig.setSpeed(item, SPEED_MIN + rel * (SPEED_MAX - SPEED_MIN))
	end

	speedHit.InputBegan:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		dragging = true
		commitSpeed(input)

		local moveConn, endConn
		moveConn = UserInputService.InputChanged:Connect(function(move)
			if not dragging then return end
			if move.UserInputType == Enum.UserInputType.MouseMovement
				or move.UserInputType == Enum.UserInputType.Touch then
				commitSpeed(move)
			end
		end)
		endConn = UserInputService.InputEnded:Connect(function(done)
			if done.UserInputType ~= input.UserInputType then return end
			dragging = false
			if moveConn then moveConn:Disconnect() end
			if endConn then endConn:Disconnect() end
		end)
	end)

	-- tapping the value drops the pin and goes back to the global speed
	speedValue.Activated:Connect(function()
		local item = EmoteConfigPanel.item
		if not item then return end
		if EmoteConfig.hasSpeed(item) then
			EmoteConfig.clearSpeed(item)
			EmoteConfigPanel.paint()
		else
			toast("Following the global speed")
		end
	end)

	switchTrack.Activated:Connect(function()
		local item = EmoteConfigPanel.item
		if not item then return end
		EmoteConfig.setLoop(item, not EmoteConfig.loopOf(item))
	end)

	copyBtn.Activated:Connect(function()
		local item = EmoteConfigPanel.item
		if not item then return end
		local id = tostring(previewAnimId(item))
		local ok, copied = pcall(function() return syde:SetClipboard(id) end)
		if ok and copied then
			toast("Copied " .. id)
		else
			toast("Could not copy")
		end
	end)

	resetBtn.Activated:Connect(function()
		local item = EmoteConfigPanel.item
		if not item then return end
		EmoteConfig.reset(item)
		EmoteConfigPanel.paint()
		toast("Emote settings reset")
	end)

	removeBtn.Activated:Connect(function()
		local item = EmoteConfigPanel.item
		if not item or itemValue(item) ~= "Custom" then return end
		EmoteConfigPanel.close()
		Hub.removeEmote(item.A)
	end)

	return gui
end

function EmoteConfigPanel.paint()
	local item = EmoteConfigPanel.item
	if not item then return end

	EmoteConfigPanel.nameLabel.Text = itemName(item)
	local focused = UserInputService:GetFocusedTextBox()
	if focused ~= EmoteConfigPanel.nameBox then
		EmoteConfigPanel.nameBox.Text = itemName(item)
	end

	local bind = EmoteConfig.bindLabel(item)
	EmoteConfigPanel.bindBtn.Text = bind or "unbound"
	EmoteConfigPanel.bindBtn.TextColor3 = bind and COLORS.text or COLORS.sub
	EmoteConfigPanel.bindStroke.Transparency = bind and 0.7 or 0.9
	EmoteConfigPanel.clearBind.Visible = bind ~= nil

	local speed = EmoteConfig.speedOf(item)
	local ratio = math.clamp((speed - SPEED_MIN) / (SPEED_MAX - SPEED_MIN), 0, 1)
	EmoteConfigPanel.speedFill.Size = UDim2.new(ratio, 0, 1, 0)
	EmoteConfigPanel.speedKnob.Position = UDim2.new(ratio, 0, 0.5, 0)
	EmoteConfigPanel.speedValue.Text = string.format("%.2f×", speed)
	EmoteConfigPanel.speedValue.TextColor3 = EmoteConfig.hasSpeed(item)
		and ACCENT or COLORS.sub

	paintToggle(EmoteConfigPanel.switchTrack, EmoteConfigPanel.switchKnob,
		EmoteConfigPanel.switchText, EmoteConfig.loopOf(item))

	EmoteConfigPanel.removeBtn.Visible = itemValue(item) == "Custom"
end

function EmoteConfigPanel.stopCapture(silent)
	EmoteConfig.capturing = false
	if EmoteConfigPanel.captureConn then
		pcall(function() EmoteConfigPanel.captureConn:Disconnect() end)
		EmoteConfigPanel.captureConn = nil
	end
	if not silent then
		EmoteConfigPanel.paint()
	end
end

function EmoteConfigPanel.startCapture()
	local item = EmoteConfigPanel.item
	if not item then return end

	EmoteConfigPanel.stopCapture(true)
	EmoteConfig.capturing = true
	EmoteConfigPanel.bindBtn.Text = "press a key..."
	EmoteConfigPanel.bindBtn.TextColor3 = ACCENT

	EmoteConfigPanel.captureConn = UserInputService.InputBegan:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
		if not EmoteConfig.capturing then return end

		local key = input.KeyCode
		EmoteConfig.capturing = false

		if key == Enum.KeyCode.Escape then
			EmoteConfigPanel.stopCapture()
			return
		end

		if key == Enum.KeyCode.Backspace or key == Enum.KeyCode.Delete then
			EmoteConfig.setBind(item, nil)
		elseif key ~= Enum.KeyCode.Unknown then
			EmoteConfig.setBind(item, key)
		end

		EmoteConfigPanel.stopCapture(true)
		EmoteConfigPanel.paint()
	end)
end

-- opens next to the cursor, like a context menu; flips and clamps so it is
-- never half off-screen. `card` is accepted for callers that pass it.
function EmoteConfigPanel.show(item, card)
	if not item then return end

	if EmoteConfigPanel.item ~= item then
		EmoteConfigPanel.stopCapture(true)
		EmoteConfigPanel.item = item
	end
	EmoteConfigPanel.isOpen = true
	EmoteConfigPanel.paint()

	local panel = EmoteConfigPanel.root
	if not panel then return end

	local camera = workspace.CurrentCamera
	local viewport = camera and camera.ViewportSize or Vector2.new(1280, 720)

	local point = UserInputService:GetMouseLocation()
	local anchor = card and card.AbsolutePosition or point

	local x = point.X + 10
	local y = point.Y + 12
	if x + CONFIG_WIDTH > viewport.X - 12 then
		x = math.max(12, anchor.X - CONFIG_WIDTH - 10)
	end
	if y + CONFIG_HEIGHT > viewport.Y - 12 then
		y = math.max(12, point.Y - CONFIG_HEIGHT - 12)
	end
	x = math.clamp(x, 12, math.max(12, viewport.X - CONFIG_WIDTH - 12))
	y = math.clamp(y, 12, math.max(12, viewport.Y - CONFIG_HEIGHT - 12))

	panel.Position = UDim2.fromOffset(math.floor(x), math.floor(y))
	panel.Visible = true

	EmoteConfigPanel.scale.Scale = 0.96
	TweenService:Create(EmoteConfigPanel.scale,
		TweenInfo.new(0.18, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{ Scale = 1 }):Play()
end

function EmoteConfigPanel.close()
	EmoteConfigPanel.stopCapture(true)
	EmoteConfigPanel.isOpen = false
	EmoteConfigPanel.item = nil
	if EmoteConfigPanel.root then
		EmoteConfigPanel.root.Visible = false
	end
end

buildConfigPanel()

-- every write from the panel lands on the bar and back on the panel, so
-- both stay in sync no matter who changed the value
EmoteConfig.onChanged = function(item)
	if PlaybackBar.item and PlaybackBar.item == item then
		PlaybackBar.paintSpeed()
		PlaybackBar.paintLoop()
	end
	if EmoteConfigPanel.isOpen and EmoteConfigPanel.item == item then
		EmoteConfigPanel.paint()
	end
end

-- right-click is the entry point for every card
Hub.openEmoteConfig = EmoteConfigPanel.show

-- outside click / Esc closes the popup
table.insert(hubConnections, UserInputService.InputBegan:Connect(function(input)
	if not EmoteConfigPanel.isOpen then return end

	if input.UserInputType == Enum.UserInputType.Keyboard then
		if input.KeyCode == Enum.KeyCode.Escape and not EmoteConfig.capturing then
			EmoteConfigPanel.close()
		end
		return
	end

	if input.UserInputType ~= Enum.UserInputType.MouseButton1
		and input.UserInputType ~= Enum.UserInputType.MouseButton2
		and input.UserInputType ~= Enum.UserInputType.Touch then
		return
	end

	local panel = EmoteConfigPanel.root
	if not panel or not panel.Visible then return end

	local point = input.UserInputType == Enum.UserInputType.Touch
		and Vector2.new(input.Position.X, input.Position.Y)
		or UserInputService:GetMouseLocation()
	local position, size = panel.AbsolutePosition, panel.AbsoluteSize

	local inside = point.X >= position.X and point.X <= position.X + size.X
		and point.Y >= position.Y and point.Y <= position.Y + size.Y

	if not inside then
		EmoteConfigPanel.close()
	end
end))

-- bound keys fire from anywhere in the game, as long as nothing is typing
local MODIFIER_KEYS = {
	[Enum.KeyCode.LeftControl] = true, [Enum.KeyCode.RightControl] = true,
	[Enum.KeyCode.LeftAlt] = true, [Enum.KeyCode.RightAlt] = true,
	[Enum.KeyCode.LeftShift] = true, [Enum.KeyCode.RightShift] = true,
}

table.insert(hubConnections, UserInputService.InputBegan:Connect(function(input, processed)
	if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
	if EmoteConfig.capturing or EmoteConfigPanel.isOpen then return end
	if processed then return end
	if UserInputService:GetFocusedTextBox() then return end

	local key = input.KeyCode

	-- Ctrl+F is the search shortcut, not an emote bind with a modifier on top
	if not MODIFIER_KEYS[key] then
		if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)
			or UserInputService:IsKeyDown(Enum.KeyCode.LeftAlt)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightAlt) then
			return
		end
	end

	local item = EmoteConfig.itemForBind(key)
	if item then
		playEmote(item)
	end
end))

---------------------------------------------------------------------
-- TAB: PACKS
---------------------------------------------------------------------

local bundlesTab = window:InitTab({ Title = "Packs" })
local bundlesPage = pagesFrame():FindFirstChild("Packs")

local bundleGrid
local bundleChrome = mountBrowser(bundlesPage, function() return bundleGrid end, {
	search = false,
	note = "swap the ids inside your Animate script. click again to restore the defaults.",
})

bundleGrid = CardGrid.new({
	page = bundlesPage,
	parent = bundleChrome.scroller,
	scroller = bundleChrome.scroller,
	getItems = function() return Hub.bundles end,
	isActive = function(item) return Hub.equipped == item end,
	onActivate = function(item)
		if Hub.equipped == item then
			setBundle(nil)
		else
			setBundle(item)
		end
	end,
})

bundleGrid.footerUpdate = bundleChrome.footer
bundleGrid:renderCards()

---------------------------------------------------------------------
-- TAB: SETTINGS
---------------------------------------------------------------------

local settingsTab = window:InitTab({ Title = "Configs" })
local settingsPage = pagesFrame() and pagesFrame():FindFirstChild("Configs")

-- the shipped Dropdown template in the loader asset no longer stacks its
-- options (they all land on 0,0 and you only see the top one), so this is a
-- self-contained replacement: click the row, every option expands under it
-- and the rest of the page (handled by syde:updateLayout) slides down.
local function settingsDropdown(page, options)
	if not page then return end

	local items = options.Options or {}
	local selected = options.StarterOption or items[1] or ""
	local open = false

	local row = Instance.new("Frame")
	row.Name = options.Title or "Dropdown"
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, -35, 0, 40)
	row.Parent = page

	local header = Instance.new("TextButton")
	header.Name = "Header"
	header.AutoButtonColor = false
	header.Text = ""
	header.BackgroundColor3 = COLORS.card
	header.BorderSizePixel = 0
	header.Size = UDim2.new(1, 0, 0, 40)
	header.Parent = row
	corner(header, 10)
	local headerStroke = stroke(header, 0.86, 1)

	label(header, {
		Text = options.Title or "", TextSize = 12, Weight = WEIGHT.Medium,
		Color = COLORS.text,
		Position = UDim2.new(0, 12, 0, 0), Size = UDim2.new(1, -140, 1, 0),
	})

	local valueLabel = label(header, {
		Text = tostring(selected), TextSize = 11, Weight = WEIGHT.Medium,
		Color = COLORS.sub, Align = Enum.TextXAlignment.Right,
		Position = UDim2.new(1, -116, 0, 0), Size = UDim2.new(0, 90, 1, 0),
	})

	local chevron = label(header, {
		Text = "▾", TextSize = 12, Weight = WEIGHT.Bold, Color = COLORS.sub,
		Align = Enum.TextXAlignment.Center,
		Position = UDim2.new(1, -24, 0, 0), Size = UDim2.new(0, 16, 1, 0),
	})

	local list = Instance.new("Frame")
	list.Name = "Options"
	list.BackgroundTransparency = 1
	list.Visible = false
	list.Position = UDim2.new(0, 0, 0, 44)
	list.Size = UDim2.new(1, 0, 0, math.max(1, #items) * 34 - 4)
	list.Parent = row

	local buttons = {}

	local function paint()
		for text, btn in pairs(buttons) do
			local on = text == selected
			btn.BackgroundColor3 = on and COLORS.cardHover or COLORS.inner
			btn.TextColor3 = on and ACCENT or COLORS.sub
		end
	end

	local function setOpen(state)
		open = state
		list.Visible = open
		chevron.Text = open and "▴" or "▾"
		row.Size = UDim2.new(1, -35, 0, open and (48 + list.Size.Y.Offset) or 40)
		-- syde only listens to size/visibility changes, nudge it once more
		task.defer(function()
			pcall(function() syde:updateLayout(page, 7) end)
		end)
	end

	for index, text in ipairs(items) do
		text = tostring(text)
		local option = button(list, {
			Text = text, TextSize = 11, Weight = WEIGHT.Medium,
			Color = COLORS.inner, TextColor = COLORS.sub,
			Position = UDim2.new(0, 0, 0, (index - 1) * 34),
			Size = UDim2.new(1, 0, 0, 30), Radius = 8,
		})
		option.TextXAlignment = Enum.TextXAlignment.Left
		local padding = Instance.new("UIPadding")
		padding.PaddingLeft = UDim.new(0, 10)
		padding.Parent = option
		buttons[text] = option

		option.MouseEnter:Connect(function()
			option.BackgroundColor3 = COLORS.cardHover
		end)
		option.MouseLeave:Connect(function()
			option.BackgroundColor3 = (text == selected) and COLORS.cardHover or COLORS.inner
		end)

		option.Activated:Connect(function()
			if not open then return end
			selected = text
			valueLabel.Text = text
			paint()
			setOpen(false)
			if options.OnSelect then options.OnSelect(text) end
		end)
	end

	paint()

	header.Activated:Connect(function() setOpen(not open) end)
	header.MouseEnter:Connect(function() headerStroke.Transparency = 0.6 end)
	header.MouseLeave:Connect(function() headerStroke.Transparency = 0.86 end)

	return row
end

settingsTab:Section("Preview")
settingsDropdown(settingsPage, {
	Title = "Preview Model",
	Options = { "Silhouette", "My Character" },
	StarterOption = Hub.settings.mode,
	OnSelect = function(value)
		Hub.settings.mode = value or "My Character"
		Persist.save("configs")
		-- the clones are baked with the current mode, so they have to be rebuilt
		if emoteGrid then emoteGrid:rebuild() end
		if bundleGrid then bundleGrid:rebuild() end
		PlaybackBar.refreshPreview()
	end,
})

settingsTab:Toggle({
	Title = "Spin The Models",
	Description = "slow rotation on every preview card",
	Value = Hub.settings.spin,
	CallBack = function(value)
		Hub.settings.spin = value
		Persist.save("configs")
	end,
})

settingsTab:Toggle({
	Title = "Stop On Move",
	Description = "cancel the emote when you start walking",
	Value = Hub.settings.stopOnMove,
	CallBack = function(value)
		Hub.settings.stopOnMove = value
		Persist.save("configs")
	end,
})

settingsTab:Toggle({
	Title = "Loop Playback",
	Description = "keep the emote running when it reaches the end",
	Value = Hub.settings.loop ~= false,
	CallBack = function(value)
		Hub.settings.loop = value
		if Hub.playing and not EmoteConfig.hasLoop(Hub.playing.item) then
			pcall(function() Hub.playing.track.Looped = value end)
		end
		Persist.save("configs")
		PlaybackBar.paintLoop()
	end,
})

settingsTab:Slider({
	Title = "Playback Speed",
	Sliders = {
		{
			Title = "Speed",
			Increment = 0.05,
			Range = { 0.25, 2 },
			StarterValue = Hub.settings.speed,
			CallBack = function(value)
				applySpeed(value)
			end,
		},
	},
})

settingsTab:Section("Emotes")
settingsTab:TextInput({
	Title = "Add By Asset ID",
	PlaceHolder = "animation id, e.g. 507770239",
	NumberOnly = true,
	ClearOnLost = true,
	CallBack = function(text)
		local id = cleanId(text)
		if #id < 5 then
			toast("That doesn't look like an asset id")
			return
		end
		local entry = Hub.addEmote(id)
		if not entry then return end

		-- the marketplace knows the real name, the card should not stay "Animation <id>"
		task.spawn(function()
			local name = resolveAnimName(id)
			if name and name ~= "" and name ~= entry.N then
				entry.N = name
				Persist.save("emotes")
				rebuildGrids()
			end
		end)
	end,
})

settingsTab:Button({
	Title = "Clear Custom Emotes",
	Description = "removes everything added by id",
	Type = "Default",
	CallBack = function()
		for index = #Hub.emotes, 1, -1 do
			if itemValue(Hub.emotes[index]) == "Custom" then
				table.remove(Hub.emotes, index)
			end
		end
		rebuildGrids()
		Persist.save("emotes")
		toast("Custom emotes cleared")
	end,
})

settingsTab:Section("Animation Watcher")

local positionLabels = {}
for _, entry in ipairs(NOTIFY_POSITIONS) do
	positionLabels[#positionLabels + 1] = entry.label
end

settingsDropdown(settingsPage, {
	Title = "Notification Position",
	Options = positionLabels,
	StarterOption = positionFromKey(Hub.settings.notifyPos).label,
	OnSelect = function(value)
		for _, entry in ipairs(NOTIFY_POSITIONS) do
			if entry.label == value then
				Hub.settings.notifyPos = entry.key
				break
			end
		end
		Persist.save("configs")
		Notify.relayout(true)
	end,
})

settingsTab:Toggle({
	Title = "Watch My Animations",
	Description = "offer to save any animation you play yourself",
	Value = Hub.settings.watch,
	CallBack = function(value)
		Hub.settings.watch = value
		Persist.save("configs")
	end,
})

settingsTab:Button({
	Title = "Forget Ignored Animations",
	Description = "ignored ids can be offered again (defaults stay ignored)",
	Type = "Default",
	CallBack = function()
		Hub.forgetIgnored()
	end,
})

settingsTab:Section("Packs")
settingsTab:Button({
	Title = "Restore Default Animations",
	Description = "put the original Animate ids back",
	Type = "Default",
	CallBack = function()
		setBundle(nil)
	end,
})

settingsTab:Section("Links")

local function openLink(url)
	local opened = false
	if type(openbrowser) == "function" then
		opened = pcall(openbrowser, url)
	end
	if not opened then
		pcall(function() setclipboard(url) end)
	end
	if opened then
		toast("opening  " .. url)
	else
		toast("link copied  ·  " .. url)
	end
end

settingsTab:Button({
	Title = "Discord",
	Description = BRAND.discord,
	Type = "Default",
	CallBack = function() openLink(BRAND.discord) end,
})

settingsTab:Button({
	Title = "GitHub",
	Description = BRAND.github,
	Type = "Default",
	CallBack = function() openLink(BRAND.github) end,
})

settingsTab:Paragraph({
	Title = APP_NAME .. "  ·  " .. APP_VERSION,
	Content = "Discord for support and updates, GitHub for the source of my other projects. RightShift hides the window, the × closes it, Ctrl+F jumps to the search box and Esc empties it.",
})

settingsTab:Section("Storage")

-- first run: the interface autoloads, that is what it is there for
local interfaceAutoload = Persist.getAutoload()
if interfaceAutoload == nil and Storage.ready then
	Persist.setAutoload(true)
	interfaceAutoload = true
end

settingsTab:Button({
	Title = "Save Everything",
	Description = Storage.ready and "writes Emotes, Packs, Configs and System"
		or "this executor has no file access",
	Type = "Default",
	CallBack = function()
		Persist.saveEmotes()
		Persist.savePacks()
		Persist.saveConfig()
		EmoteConfig.saveFile()
		Persist.saveInterface()
		toast(Storage.ready and ("Saved to  " .. FS.root) or "This executor has no file access")
	end,
})

settingsTab:Button({
	Title = "Save Interface",
	Description = "stores the syde theme in System/interface.json",
	Type = "Default",
	CallBack = function()
		if not Storage.ready then
			toast("This executor has no file access")
			return
		end
		if Persist.saveInterface() then
			toast("Interface saved")
		else
			toast("Could not save the interface")
		end
	end,
})

settingsTab:Button({
	Title = "Load Interface",
	Description = "applies the saved syde theme right now",
	Type = "Default",
	CallBack = function()
		if Persist.loadInterface() then
			toast("Interface applied")
		else
			toast("No saved interface in  " .. FS.system)
		end
	end,
})

settingsTab:Button({
	Title = "Interface Autoload",
	Description = (interfaceAutoload and "on  ·  " or "off  ·  ") .. FS.system .. "/_autoload.txt",
	Type = "Default",
	CallBack = function()
		interfaceAutoload = not interfaceAutoload
		if not Persist.setAutoload(interfaceAutoload) then
			toast("This executor has no file access")
			return
		end
		toast("Interface autoload  " .. (interfaceAutoload and "on" or "off"))
	end,
})

settingsTab:Button({
	Title = "Copy Data Folder",
	Description = FS.root .. "/   ·   Emotes, Packs, Configs, System",
	Type = "Default",
	CallBack = function()
		pcall(function() setclipboard(FS.root) end)
		toast("Copied  " .. FS.root)
	end,
})

--------------------------------------------------------------------------------
-- one json blob holds everything worth carrying to another account
--------------------------------------------------------------------------------

local function exportConfig()
	local payload = {
		app = APP_NAME,
		version = APP_VERSION,
		emotes = {},
		favorites = {},
		ignored = {},
		pack = itemKey(Hub.equipped) or "",
		settings = {
			mode = Hub.settings.mode,
			spin = Hub.settings.spin,
			stopOnMove = Hub.settings.stopOnMove,
			speed = Hub.settings.speed,
			loop = Hub.settings.loop,
			watch = Hub.settings.watch,
			notifyPos = Hub.settings.notifyPos,
		},
		emoteSettings = EmoteConfig.snapshot(),
	}

	for _, emote in ipairs(Hub.emotes) do
		if itemValue(emote) == "Custom" then
			table.insert(payload.emotes, { A = emote.A, N = itemName(emote) })
		end
	end

	for _, item in ipairs(Hub.favOrder) do
		local key = itemKey(item)
		if key and Hub.favorites[item] then table.insert(payload.favorites, key) end
	end

	for id in pairs(ignoredByUser) do
		table.insert(payload.ignored, tostring(id))
	end

	local ok, json = pcall(function() return HttpService:JSONEncode(payload) end)
	if not ok or type(json) ~= "string" then
		toast("Could not build the config")
		return
	end

	if type(setclipboard) ~= "function" then
		toast("This executor has no clipboard")
		return
	end
	pcall(setclipboard, json)
	toast("Config copied  ·  " .. #json .. " chars")
end

local function applyImportedConfig(data)
	if type(data) ~= "table" then return false end

	local added = 0
	for _, entry in ipairs(type(data.emotes) == "table" and data.emotes or {}) do
		if type(entry) == "table" and entry.A then
			local name = type(entry.N) == "string" and entry.N or nil
			if Hub.addEmote(entry.A, name, true) then added = added + 1 end
		end
	end

	local order = {}
	for _, key in ipairs(type(data.favorites) == "table" and data.favorites or {}) do
		local item = findItemByKey(key)
		if item then
			Hub.favorites[item] = true
			table.insert(order, item)
		end
	end
	if #order > 0 then Hub.favOrder = order end

	for _, id in ipairs(type(data.ignored) == "table" and data.ignored or {}) do
		id = cleanId(id)
		if id ~= "" then
			ignoredByUser[id] = true
			rememberAnim(id)
		end
	end

	if type(data.pack) == "string" and data.pack ~= "" then
		Persist.pendingPack = data.pack
		local pack = findItemByKey(data.pack)
		if pack then pcall(setBundle, pack, true) end
	end

	if type(data.settings) == "table" then
		Persist.applyConfig({ settings = data.settings }, true)
	end

	if type(data.emoteSettings) == "table" then
		for key, raw in pairs(data.emoteSettings) do
			EmoteConfig.applyRecord(key, raw)
		end
	end

	Persist.save("emotes")
	Persist.save("packs")
	Persist.save("configs")
	Persist.save("emotesettings")
	rebuildGrids()
	Notify.relayout(true)
	return true, added
end

settingsTab:Button({
	Title = "Copy Config To Clipboard",
	Description = "custom emotes, favourites, pack and toggles as one json",
	Type = "Default",
	CallBack = exportConfig,
})

settingsTab:Button({
	Title = "Paste Config From Clipboard",
	Description = "merges the json above, no restart needed",
	Type = "Default",
	CallBack = function()
		local text
		if type(getclipboard) == "function" then
			local ok, value = pcall(getclipboard)
			if ok and type(value) == "string" and value ~= "" then text = value end
		end
		-- executors without a clipboard reader can drop the file instead
		if not text and type(readfile) == "function" and isfile(FS.configs .. "/import.json") then
			local ok, value = pcall(readfile, FS.configs .. "/import.json")
			if ok and type(value) == "string" and value ~= "" then text = value end
		end
		if not text then
			toast("Clipboard empty  ·  or drop Configs/import.json")
			return
		end

		local ok, data = pcall(function() return HttpService:JSONDecode(text) end)
		if not ok or type(data) ~= "table" then
			toast("That json is not a hub config")
			return
		end

		local applied, added = applyImportedConfig(data)
		if applied then
			toast("Config imported  ·  " .. tostring(added or 0) .. " emotes")
		else
			toast("Could not import that config")
		end
	end,
})

settingsTab:Button({
	Title = "Reload Saved Settings",
	Description = "re-applies Configs/hub.json without restarting",
	Type = "Default",
	CallBack = function()
		local data = Storage.read(FS.configs .. "/hub.json")
		if not data then
			toast("No saved settings in  " .. FS.configs)
			return
		end
		Persist.applyConfig(data, true)
		-- the preview mode changes the baked clones, so the cards are rebuilt
		if emoteGrid then emoteGrid:rebuild() end
		if bundleGrid then bundleGrid:rebuild() end
		Notify.relayout(true)
		toast("Settings reloaded")
	end,
})

settingsTab:Button({
	Title = "Reset Hub Data",
	Description = "clears Emotes, Packs and Configs  ·  the System folder stays",
	Type = "Default",
	CallBack = function()
		if not Storage.ready then
			toast("This executor has no file access")
			return
		end

		for index = #Hub.emotes, 1, -1 do
			if itemValue(Hub.emotes[index]) == "Custom" then
				table.remove(Hub.emotes, index)
			end
		end

		Hub.favorites = {}
		Hub.favOrder = {}
		ignoredByUser = {}
		Hub.equipped = nil
		Persist.pendingPack = nil
		Hub.search = ""

		-- ignored ids can be offered again, the default animations stay silent
		for id in pairs(knownIds) do
			if not defaultIds[id] then knownIds[id] = nil end
		end

		stopEmote()

		-- drop every per-emote bind/speed/loop/name and restore the names
		EmoteConfig.resetAll()

		local defaults = {
			mode = "My Character", spin = true, stopOnMove = true,
			speed = 1, loop = true, watch = true, notifyPos = "bottom-right",
		}
		for key, value in pairs(defaults) do
			Hub.settings[key] = value
		end

		for _, file in ipairs({
			FS.emotes .. "/custom.json",
			FS.emotes .. "/favorites.json",
			FS.emotes .. "/ignored.json",
			FS.emotes .. "/settings.json",
			FS.packs .. "/selected.json",
			FS.configs .. "/hub.json",
		}) do
			if type(delfile) == "function" then
				pcall(delfile, file)
			end
		end

		rebuildGrids()
		Notify.relayout(true)
		toast("Hub data reset")
	end,
})

settingsTab:Paragraph({
	Title = "Saved Folders",
	Content = table.concat({
		"Emotes/custom.json  ·  custom emotes you added by id",
		"Emotes/favorites.json  ·  starred cards, newest first",
		"Emotes/ignored.json  ·  ids you tapped Ignore on",
		"Emotes/settings.json  ·  per-emote bind, speed, loop and name",
		"Packs/selected.json  ·  the movement pack in use",
		"Configs/hub.json  ·  preview mode, toggles, speed, notification slot",
		"System/interface.json  ·  syde theme, written by the buttons above",
		"System/SettingsConfig.lua  ·  the theme drawer values",
		"System/_autoload.txt  ·  1 to apply the theme on every boot",
		"System/icon.png  ·  the brand mark, converted to png",
		"System/syde_source.lua  ·  library fallback when the raw link is down",
	}, "\n"),
})

settingsTab:Paragraph({
	Title = "Notes",
	Content = "Every card runs the emote on a clone of your character. Click a card to play it for real, click again to stop. Right-click a card for bind, default speed, loop, name and removal. Ids are animation assets, not catalog items.",
})

---------------------------------------------------------------------
-- PLAYER HOOKS
---------------------------------------------------------------------

local function handleCharacter(isRespawn)
	stopEmote()
	PlaybackBar.reset()
	Hub.equipped = nil
	for index = #livePreviews, 1, -1 do
		table.remove(livePreviews, index)
	end
	-- stale clones die with the old avatar
	for _, note in ipairs(notifyList) do
		note:close(true)
	end
	refreshStyles()

	-- wait for the new avatar to be fully assembled before cloning it again
	if isRespawn then
		task.delay(0.7, rebuildGrids)
	end
end

local function bindWatcher(character)
	local hum = character:WaitForChild("Humanoid", 10)
	if not hum then return end

	rememberDefaults(character)

	local animator = hum:FindFirstChildOfClass("Animator")
	if not animator then
		animator = hum:WaitForChild("Animator", 5) or Instance.new("Animator", hum)
	end

	table.insert(hubConnections, animator.AnimationPlayed:Connect(function(track)
		if not Hub.settings.watch then return end
		if Hub.ownTracks[track] then return end

		local animation = track.Animation
		if not animation then return end

		local id = cleanId(animation.AnimationId)
		if #id < 5 then return end
		if knownIds[id] then return end

		Notify.spawn(id)
	end))
end

local function bindCharacter(character, isRespawn)
	local hum = character and character:WaitForChild("Humanoid", 10)
	handleCharacter(isRespawn)
	if not hum then return end

	-- the pack chosen last session is re-applied to the fresh Animate script
	if Persist.pendingPack then
		task.delay(1, function()
			local pack = findItemByKey(Persist.pendingPack)
			if pack and character.Parent and character:FindFirstChild("Animate") then
				pcall(setBundle, pack, true)
			end
		end)
	end

	table.insert(hubConnections, hum.Running:Connect(function(speed)
		if Hub.settings.stopOnMove and speed > 0.5 and Hub.playing then
			stopEmote()
		end
	end))
end

table.insert(hubConnections, LP.CharacterAdded:Connect(function(character)
	task.spawn(bindCharacter, character, true)
	task.spawn(bindWatcher, character)
end))

if LP.Character then
	task.spawn(bindCharacter, LP.Character, false)
	task.spawn(bindWatcher, LP.Character)
end

---------------------------------------------------------------------
-- INTERFACE AUTOSAVE
---------------------------------------------------------------------

-- syde's theme page mutates its own flags, so instead of hooking every
-- widget the flag set is diffed and System/interface.json follows it
task.spawn(function()
	if not Storage.ready then return end

	local function snapshot()
		local parts = {}
		for name, flag in pairs(syde.Flags or {}) do
			parts[#parts + 1] = "F:" .. name .. "=" .. tostring(Persist.flagValue(flag))
		end
		for name, flag in pairs(syde.SettingsFlags or {}) do
			parts[#parts + 1] = "S:" .. name .. "=" .. tostring(Persist.flagValue(flag))
		end
		table.sort(parts)
		return table.concat(parts, ";")
	end

	local last = snapshot()
	while hubRunning do
		task.wait(1.5)
		local now = snapshot()
		if now ~= last then
			last = now
			Persist.saveInterface()
		end
	end
end)

-- a reload calls this first, so the old copy stops watching animations and
-- stops drawing its own notifications
	getgenv().LarpAnimationsCleanup = function()
	hubRunning = false
	for _, connection in ipairs(hubConnections) do
		pcall(function() connection:Disconnect() end)
	end
	hubConnections = {}

	if EmoteConfigPanel.stopCapture then
		pcall(EmoteConfigPanel.stopCapture, true)
	end

	for index = #notifyList, 1, -1 do
		local note = notifyList[index]
		notifyList[index] = nil
		if note.holder then
			pcall(function() note.holder:Destroy() end)
		end
	end

	local root = uiRoot()
	if root then
		pcall(function() root:Destroy() end)
	end

	local core = (gethui and gethui()) or game:GetService("CoreGui")
	for _, name in ipairs({ APP_NAME .. "_Overlay", APP_NAME .. "_Config" }) do
		local holder = core:FindFirstChild(name)
		if holder then
			pcall(function() holder:Destroy() end)
		end
	end
end

-- older builds registered AnimHubCleanup; keep the alias so a previous copy
-- of the script still gets shut down cleanly
getgenv().AnimHubCleanup = getgenv().LarpAnimationsCleanup

---------------------------------------------------------------------
-- BOOT: INTERFACE AUTOLOAD
---------------------------------------------------------------------

-- System/_autoload.txt is the switch. off means "do nothing on boot", which is
-- what you want while tweaking the theme by hand
if Persist.getAutoload() then
	task.delay(1, function()
		if not hubRunning then return end
		local ok, applied = pcall(Persist.loadInterface)
		if ok and applied then
			pcall(Persist.saveInterface)
		end
	end)
end

local api = {
	Hub = Hub,
	window = window,
	render = refreshStyles,
	play = playEmote,
	add = Hub.addEmote,
	remove = Hub.removeEmote,
	ignore = Hub.ignoreEmote,
	notify = Notify.spawn,
	bar = PlaybackBar,
	emoteSettings = EmoteConfig,
	emoteConfig = EmoteConfigPanel,
	openEmoteConfig = EmoteConfigPanel.show,
	destroy = getgenv().LarpAnimationsCleanup,
	notifyPosition = function(key)
		Hub.settings.notifyPos = key
		Notify.relayout(true)
	end,
	emoteGrid = emoteGrid,
	bundleGrid = bundleGrid,
	version = APP_VERSION,
	icon = ICON,
	syde = syde,
	paths = FS,
	save = function()
		Persist.saveEmotes()
		Persist.savePacks()
		Persist.saveConfig()
		EmoteConfig.saveFile()
		Persist.saveInterface()
	end,
	export = exportConfig,
	searchBox = Hub.searchBox,
	focusSearch = function()
		return Hub.focusSearch and Hub.focusSearch() or false
	end,
	clearSearch = function()
		return Hub.clearSearch and Hub.clearSearch() or false
	end,
	reloadSettings = function()
		local data = Storage.read(FS.configs .. "/hub.json")
		if not data then return false end
		Persist.applyConfig(data, true)
		rebuildGrids()
		return true
	end,
}

getgenv().LarpAnimations = api
getgenv().AnimHub = api

---------------------------------------------------------------------
-- KEYBOARD
---------------------------------------------------------------------

-- Ctrl+F drops the caret straight into the search box, Esc empties it.
-- the box itself swallows keys while focused, so gameProcessed is ignored
-- when the focus belongs to us
table.insert(hubConnections, UserInputService.InputBegan:Connect(function(input, processed)
	if not window or not window.Visible then return end

	local focused = UserInputService:GetFocusedTextBox()
	local ours = focused ~= nil and focused == Hub.searchBox

	if processed and not ours then return end

	if input.KeyCode == Enum.KeyCode.F then
		if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightControl) then
			if Hub.focusSearch then Hub.focusSearch() end
		end
	elseif input.KeyCode == Enum.KeyCode.Escape then
		-- first Esc clears the field, a second one is left to the game
		if Hub.clearSearch and Hub.clearSearch() then
			toast("Search cleared")
		end
	end
end))
