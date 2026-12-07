--[[
  Mark Photos by Filename
  Finds photos in the Lightroom Classic catalog by file name and gives them
  a star rating, color label, Pick flag, keyword and/or puts them in a collection.

  Matching ignores upper/lower case, folders and file extensions, so an export
  "IMG_1234.jpg" finds the original "IMG_1234.CR2" wherever it is stored.
]]

local LrApplication     = import 'LrApplication'
local LrDialogs         = import 'LrDialogs'
local LrView            = import 'LrView'
local LrBinding         = import 'LrBinding'
local LrFunctionContext = import 'LrFunctionContext'
local LrTasks           = import 'LrTasks'
local LrPathUtils       = import 'LrPathUtils'
local LrFileUtils       = import 'LrFileUtils'
local LrProgressScope   = import 'LrProgressScope'
local LrPrefs           = import 'LrPrefs'

local prefs = LrPrefs.prefsForPlugin()

local REVIEW_COLLECTION = "Mark by filename - check multiple matches"

-- Partial matching: search text must be at least this long, and one search
-- text may hit at most this many photos (otherwise it is skipped as too vague)
local MIN_PARTIAL = 4
local MAX_PARTIAL = 50

-- Files in an export folder that are not photos
local SKIP_EXT = { xmp = true, ini = true, db = true, txt = true, thm = true,
                   lrv = true, aae = true, pp3 = true, dop = true, ["ds_store"] = true }

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- "C:\Exports\IMG_1234.jpg" -> "img_1234"
local function strictKey(name)
	name = trim(name)
	name = name:gsub('^"', ''):gsub('"$', '')
	name = name:match("[^/\\]+$") or name
	-- strip an extension of 1-5 letters/digits (".jpg", ".CR2", ".tiff")
	local base = name:match("^(.+)%.%w%w?%w?%w?%w?$") or name
	return trim(base):lower()
end

-- Also drops typical export/copy endings: "IMG_1234-Edit-2 (1)" -> "img_1234"
local function stripWords(key)
	local changed = true
	while changed do
		local before = key
		key = key:gsub("%s*%(%d+%)$", "")         -- " (1)"
		key = key:gsub("%s+%-%s+kopie$", "")       -- " - kopie"
		key = key:gsub("%s+%-%s+copy$", "")        -- " - copy"
		key = key:gsub("[-_ ]edit$", "")           -- "-Edit"
		key = key:gsub("[-_ ]bewerkt$", "")        -- "_bewerkt"
		key = key:gsub("[-_ ]hdr$", "")            -- "-HDR"
		key = key:gsub("[-_ ]pano$", "")           -- "-Pano"
		key = trim(key)
		changed = (before ~= key)
	end
	return key
end

local function looseKey(key)
	key = stripWords(key)
	-- one "-2" / "-12" ending (Lightroom adds these to duplicate export names);
	-- only once, so a name like "2015-06-01" is not chopped down further
	key = key:gsub("%-%d%d?$", "")
	return stripWords(key)
end

-- Find all photos whose (lower-case, extension-less) file name contains `needle`.
-- Returns: list of photos, or nil; second value true if there were too many hits.
-- True if `needle` occurs in `k` without a number being cut in half:
-- "r6__3813" is in "2019 r6__3813" but NOT in "r6__38130".
local function containsWhole(k, needle)
	local startsDigit = needle:sub(1, 1):match("%d") ~= nil
	local endsDigit = needle:sub(-1):match("%d") ~= nil
	local init = 1
	while true do
		local s, e = k:find(needle, init, true)
		if not s then return false end
		local before = s > 1 and k:sub(s - 1, s - 1) or ""
		local after = k:sub(e + 1, e + 1)
		if not (startsDigit and before:match("%d")) and not (endsDigit and after:match("%d")) then
			return true
		end
		init = s + 1
	end
end

local function partialFind(index, allKeys, needle)
	if #needle < MIN_PARTIAL then return nil, false end
	local result, n = {}, 0
	for _, k in ipairs(allKeys) do
		if containsWhole(k, needle) then
			for _, ph in ipairs(index[k]) do
				n = n + 1
				if n > MAX_PARTIAL then return nil, true end
				result[n] = ph
			end
		end
	end
	if n == 0 then return nil, false end
	return result, false
end

local function normPath(p)
	p = p:gsub("\\", "/"):lower()
	p = p:gsub("/+$", "")
	return p
end

---------------------------------------------------------------------------
-- Dialog
---------------------------------------------------------------------------

local function defaultsInto(p)
	local function pref(name, default)
		if prefs[name] == nil then return default end
		return prefs[name]
	end
	p.names          = ""
	-- (new setting names, so an old "use folder" choice doesn't carry over)
	p.useFolder      = pref('useExportFolder', false)
	p.folder         = pref('exportFolder', "")
	p.useScope       = pref('useScope', false)
	p.scopeFolder    = pref('scopeFolder', prefs.folder or "")
	p.recursive      = pref('recursive', true)
	p.excludeFolder  = pref('excludeFolder', true)
	p.loose          = pref('loose', true)
	p.partial        = pref('partial', true)
	p.doRating       = pref('doRating', true)
	p.rating         = pref('rating', 3)
	p.onlyRaise      = pref('onlyRaise', true)
	p.doColor        = pref('doColor', false)
	p.color          = pref('color', "green")
	p.doPick         = pref('doPick', false)
	p.doKeyword      = pref('doKeyword', false)
	p.keyword        = pref('keyword', "selected-acdsee")
	p.doCollection   = pref('doCollection', true)
	p.collectionName = pref('collectionName', "Selected (from exports)")
	p.ambiguous      = pref('ambiguous', "all")
	p.dryRun         = pref('dryRun', true)
end

local SAVED_KEYS = { 'useFolder', 'folder', 'useScope', 'scopeFolder', 'recursive', 'excludeFolder',
	'loose', 'partial', 'doRating', 'rating', 'onlyRaise', 'doColor', 'color', 'doPick',
	'doKeyword', 'keyword', 'doCollection', 'collectionName', 'ambiguous', 'dryRun' }

-- dialog field name -> name under which it is remembered
local PREF_NAME = { useFolder = 'useExportFolder', folder = 'exportFolder' }

local function chooseFolder(title)
	local r = LrDialogs.runOpenPanel {
		title = title,
		canChooseFiles = false,
		canChooseDirectories = true,
		allowsMultipleSelection = false,
	}
	return r and r[1]
end

local function showDialog(context)
	local f = LrView.osFactory()
	local bind = LrView.bind
	local p = LrBinding.makePropertyTable(context)
	defaultsInto(p)

	local contents = f:column {
		bind_to_object = p,
		spacing = f:control_spacing(),
		fill_horizontal = 1,

		f:group_box {
			title = "1. What to look for?",
			fill_horizontal = 1,
			f:static_text {
				title = "Type or paste file names or parts of names. Separate them with ; or , (Enter starts the search)\n"
					.. "or paste a list with one name per line.   Example:  R6__3813; IMG_1234; DSC_0042",
				width_in_chars = 80, height_in_lines = 2,
			},
			f:edit_field {
				value = bind 'names', height_in_lines = 6, width_in_chars = 80,
				immediate = true,
			},
			f:row {
				f:checkbox { title = "Also use the names of all files in this folder (e.g. old exports):", value = bind 'useFolder' },
			},
			f:row {
				f:spacer { width = 20 },
				f:edit_field { value = bind 'folder', width_in_chars = 50, enabled = bind 'useFolder' },
				f:push_button {
					title = "Browse...",
					enabled = bind 'useFolder',
					action = function()
						local r = chooseFolder("Choose the folder with exported (selected) photos")
						if r then p.folder = r end
					end,
				},
			},
			f:row {
				f:spacer { width = 20 },
				f:column {
					f:checkbox { title = "Include subfolders", value = bind 'recursive', enabled = bind 'useFolder' },
					f:checkbox {
						title = "Don't mark the files in this folder themselves (in case you also imported the exports)",
						value = bind 'excludeFolder', enabled = bind 'useFolder',
					},
				},
			},
		},

		f:group_box {
			title = "2. Where and how to look?",
			fill_horizontal = 1,
			f:checkbox {
				title = "Only search catalog photos inside this folder (and its subfolders):",
				value = bind 'useScope',
			},
			f:row {
				f:spacer { width = 20 },
				f:edit_field { value = bind 'scopeFolder', width_in_chars = 50, enabled = bind 'useScope' },
				f:push_button {
					title = "Browse...",
					enabled = bind 'useScope',
					action = function()
						local r = chooseFolder("Only search catalog photos inside this folder")
						if r then p.scopeFolder = r end
					end,
				},
			},
			f:static_text { title = "Not ticked = search the whole catalog." },
			f:checkbox {
				title = "If no exact match: also try without endings like -Edit, -2, (1), - copy",
				value = bind 'loose',
			},
			f:checkbox {
				title = "If still no match: find file names that CONTAIN the text (e.g. R6__3813 finds \"2019 R6__3813.CR3\")",
				value = bind 'partial',
			},
			f:static_text {
				title = "     (text must be at least " .. MIN_PARTIAL .. " characters; more than " .. MAX_PARTIAL .. " hits = skipped as too vague)",
			},
		},

		f:group_box {
			title = "3. What should happen to the photos that are found?",
			fill_horizontal = 1,
			f:row {
				f:checkbox { title = "Star rating:", value = bind 'doRating', width = LrView.share 'lbl' },
				f:popup_menu {
					value = bind 'rating', enabled = bind 'doRating',
					items = {
						{ title = "1 star", value = 1 }, { title = "2 stars", value = 2 },
						{ title = "3 stars", value = 3 }, { title = "4 stars", value = 4 },
						{ title = "5 stars", value = 5 },
					},
				},
				f:checkbox { title = "never lower an existing rating", value = bind 'onlyRaise', enabled = bind 'doRating' },
			},
			f:row {
				f:checkbox { title = "Color label:", value = bind 'doColor', width = LrView.share 'lbl' },
				f:popup_menu {
					value = bind 'color', enabled = bind 'doColor',
					items = {
						{ title = "Red", value = "red" }, { title = "Yellow", value = "yellow" },
						{ title = "Green", value = "green" }, { title = "Blue", value = "blue" },
						{ title = "Purple", value = "purple" },
					},
				},
			},
			f:checkbox { title = "Flag as Pick", value = bind 'doPick' },
			f:row {
				f:checkbox { title = "Keyword:", value = bind 'doKeyword', width = LrView.share 'lbl' },
				f:edit_field { value = bind 'keyword', width_in_chars = 30, enabled = bind 'doKeyword' },
			},
			f:row {
				f:checkbox { title = "Add to collection:", value = bind 'doCollection', width = LrView.share 'lbl' },
				f:edit_field { value = bind 'collectionName', width_in_chars = 30, enabled = bind 'doCollection' },
			},
		},

		f:group_box {
			title = "4. Options",
			fill_horizontal = 1,
			f:row {
				f:static_text { title = "If one name matches several photos:" },
				f:popup_menu {
					value = bind 'ambiguous',
					items = {
						{ title = "Mark all of them", value = "all" },
						{ title = "Skip them (only report)", value = "skip" },
					},
				},
			},
			f:static_text {
				title = "Photos with several matches are also put in the collection \"" .. REVIEW_COLLECTION .. "\" so you can check them.",
				width_in_chars = 70, height_in_lines = 2,
			},
			f:checkbox {
				title = "TEST RUN - change nothing, only show what would happen",
				value = bind 'dryRun',
			},
		},
	}

	local result = LrDialogs.presentModalDialog {
		title = "Mark photos by filename",
		contents = contents,
		actionVerb = "Start",
	}
	if result ~= "ok" then return nil end

	local s = {}
	for _, k in ipairs(SAVED_KEYS) do
		s[k] = p[k]
		prefs[PREF_NAME[k] or k] = p[k]
	end
	s.names = p.names or ""
	return s
end

---------------------------------------------------------------------------
-- Work
---------------------------------------------------------------------------

local function collectInputs(s)
	local list, seen = {}, {}
	local function add(name)
		local k = strictKey(name)
		if k ~= "" and not seen[k] then
			seen[k] = true
			list[#list + 1] = { name = trim(name), key = k, loose = looseKey(k) }
		end
	end

	-- separators: new line, ; , and tab
	for line in s.names:gmatch("[^\r\n;,\t]+") do
		if trim(line) ~= "" then add(line) end
	end

	if s.useFolder and trim(s.folder or "") ~= "" then
		if LrFileUtils.exists(s.folder) ~= "directory" then
			error("The folder does not exist:\n" .. s.folder)
		end
		local iter = s.recursive and LrFileUtils.recursiveFiles or LrFileUtils.files
		for path in iter(s.folder) do
			local leaf = LrPathUtils.leafName(path)
			local ext = (LrPathUtils.extension(path) or ""):lower()
			if leaf:sub(1, 1) ~= "." and not SKIP_EXT[ext] and leaf:lower() ~= "thumbs.db" then
				add(leaf)
			end
		end
	end
	return list
end

local function writeReport(text)
	local ok, path = pcall(function()
		local dir = LrPathUtils.getStandardFilePath('desktop')
		local file = LrPathUtils.child(dir, "Mark by filename - report.txt")
		local fh = io.open(file, "w")
		if not fh then return nil end
		fh:write(text)
		fh:close()
		return file
	end)
	if ok then return path end
	return nil
end

local function run(context)
	LrDialogs.attachErrorDialogToFunctionContext(context)
	local catalog = LrApplication.activeCatalog()

	local s = showDialog(context)
	if not s then return end

	if not (s.doRating or s.doColor or s.doPick or s.doKeyword or s.doCollection) then
		LrDialogs.message("Nothing to do", "Tick at least one action in section 3.", "info")
		return
	end
	if s.doKeyword and trim(s.keyword) == "" then
		LrDialogs.message("Keyword is empty", "Please type a keyword.", "warning"); return
	end
	if s.doCollection and trim(s.collectionName) == "" then
		LrDialogs.message("Collection name is empty", "Please type a collection name.", "warning"); return
	end

	local scope = nil
	if s.useScope then
		if trim(s.scopeFolder or "") == "" then
			LrDialogs.message("No search folder", "Choose the folder to search in (section 2), or untick that option.", "warning")
			return
		end
		scope = normPath(trim(s.scopeFolder)) .. "/"
	end

	local inputs = collectInputs(s)
	if #inputs == 0 then
		LrDialogs.message("No file names", "Type some file names or choose a folder that contains files.", "warning")
		return
	end

	local progress = LrProgressScope { title = "Mark photos by filename", functionContext = context }

	-- 1. Index the catalog by file name ---------------------------------
	progress:setCaption("Reading catalog...")
	local photos = catalog:getAllPhotos()
	local meta = catalog:batchGetRawMetadata(photos, { 'path', 'isVirtualCopy' })
	local exclude = (s.useFolder and s.excludeFolder and trim(s.folder or "") ~= "")
		and (normPath(s.folder) .. "/") or nil

	local index = {}
	for i, photo in ipairs(photos) do
		local m = meta[photo]
		if m and m.path and not m.isVirtualCopy then
			local np = normPath(m.path)
			local outsideScope = scope and np:sub(1, #scope) ~= scope
			local excluded = exclude and np:sub(1, #exclude) == exclude
			if not outsideScope and not excluded then
				local k = strictKey(LrPathUtils.leafName(m.path))
				local bucket = index[k]
				if not bucket then bucket = {}; index[k] = bucket end
				bucket[#bucket + 1] = photo
			end
		end
		if i % 1000 == 0 then
			progress:setPortionComplete(i, #photos * 2)
			if progress:isCanceled() then return end
			LrTasks.yield()
		end
	end

	-- 2. Match ----------------------------------------------------------
	progress:setCaption("Matching file names...")
	local targets, targetSet = {}, {}
	local review, reviewSet = {}, {}
	local notFound, multi, looseHits, partialHits, tooMany = {}, {}, {}, {}, {}
	local exactCount = 0

	-- all catalog file names, for partial matching
	local allKeys = {}
	if s.partial then
		for k in pairs(index) do allKeys[#allKeys + 1] = k end
	end

	local function addTarget(photo)
		if not targetSet[photo] then targetSet[photo] = true; targets[#targets + 1] = photo end
	end

	for i, inp in ipairs(inputs) do
		local how = "exact"
		local found = index[inp.key]
		local vague = false

		if not found and s.loose and inp.loose ~= inp.key and inp.loose ~= "" then
			found = index[inp.loose]
			if found then how = "loose" end
		end

		if not found and s.partial then
			found, vague = partialFind(index, allKeys, inp.key)
			if not found and not vague and s.loose and inp.loose ~= inp.key and inp.loose ~= "" then
				found, vague = partialFind(index, allKeys, inp.loose)
			end
			if found then how = "partial" end
		end

		if i % 20 == 0 then
			if progress:isCanceled() then return end
			LrTasks.yield()
		end

		if not found then
			if vague then
				tooMany[#tooMany + 1] = inp.name
			else
				notFound[#notFound + 1] = inp.name
			end
		elseif #found == 1 then
			addTarget(found[1])
			local line = inp.name .. "  ->  " .. meta[found[1]].path
			if how == "loose" then
				looseHits[#looseHits + 1] = line
			elseif how == "partial" then
				partialHits[#partialHits + 1] = line
			else
				exactCount = exactCount + 1
			end
		else
			local label = (how == "exact") and "" or (", " .. how .. " match")
			local lines = { inp.name .. "  (" .. #found .. " matches" .. label .. ")" }
			for _, ph in ipairs(found) do
				lines[#lines + 1] = "      " .. meta[ph].path
				if not reviewSet[ph] then reviewSet[ph] = true; review[#review + 1] = ph end
				if s.ambiguous == "all" then addTarget(ph) end
			end
			multi[#multi + 1] = table.concat(lines, "\n")
		end
	end
	progress:setPortionComplete(3, 4)

	-- 3. Apply ----------------------------------------------------------
	local raisedSkipped = 0
	if not s.dryRun and (#targets > 0 or #review > 0) then
		progress:setCaption("Updating photos...")
		local keyword, collection, reviewCollection

		catalog:withWriteAccessDo("Mark by filename (prepare)", function()
			if s.doKeyword then
				keyword = catalog:createKeyword(trim(s.keyword), {}, true, nil, true)
			end
			if s.doCollection and #targets > 0 then
				collection = catalog:createCollection(trim(s.collectionName), nil, true)
			end
			if #review > 0 then
				reviewCollection = catalog:createCollection(REVIEW_COLLECTION, nil, true)
			end
		end, { timeout = 60 })

		catalog:withWriteAccessDo("Mark photos by filename", function()
			for _, photo in ipairs(targets) do
				if s.doRating then
					local current = photo:getRawMetadata('rating') or 0
					if s.onlyRaise and current >= s.rating then
						raisedSkipped = raisedSkipped + 1
					else
						photo:setRawMetadata('rating', s.rating)
					end
				end
				if s.doColor then photo:setRawMetadata('colorNameForLabel', s.color) end
				if s.doPick then photo:setRawMetadata('pickStatus', 1) end
				if keyword then photo:addKeyword(keyword) end
			end
			if collection and #targets > 0 then collection:addPhotos(targets) end
			if reviewCollection then reviewCollection:addPhotos(review) end
		end, { timeout = 120 })
	end
	progress:done()

	-- 4. Report ---------------------------------------------------------
	local r = {}
	r[#r + 1] = s.dryRun and "TEST RUN - nothing was changed." or "Done."
	r[#r + 1] = "Searched in:                   " .. (s.useScope and trim(s.scopeFolder) or "whole catalog")
	r[#r + 1] = ""
	r[#r + 1] = "File names checked:            " .. #inputs
	r[#r + 1] = "Found exactly:                 " .. exactCount
	r[#r + 1] = "Found via loose matching:      " .. #looseHits
	r[#r + 1] = "Found via partial match:       " .. #partialHits
	r[#r + 1] = "Names with several matches:    " .. #multi
	r[#r + 1] = "Too vague (>" .. MAX_PARTIAL .. " partial hits):   " .. #tooMany
	r[#r + 1] = "Not found:                     " .. #notFound
	r[#r + 1] = (s.dryRun and "Photos that would be marked:   " or "Photos marked:                 ") .. #targets
	if raisedSkipped > 0 then
		r[#r + 1] = "Rating kept (already higher):  " .. raisedSkipped
	end
	if #notFound > 0 then
		r[#r + 1] = ""; r[#r + 1] = "=== NOT FOUND ==="
		for _, n in ipairs(notFound) do r[#r + 1] = n end
	end
	if #multi > 0 then
		r[#r + 1] = ""
		r[#r + 1] = "=== SEVERAL MATCHES (" .. (s.ambiguous == "all" and "all were marked" or "skipped") .. ") ==="
		for _, n in ipairs(multi) do r[#r + 1] = n end
	end
	if #looseHits > 0 then
		r[#r + 1] = ""; r[#r + 1] = "=== FOUND VIA LOOSE MATCHING (please check) ==="
		for _, n in ipairs(looseHits) do r[#r + 1] = n end
	end
	if #partialHits > 0 then
		r[#r + 1] = ""; r[#r + 1] = "=== FOUND VIA PARTIAL MATCH (please check) ==="
		for _, n in ipairs(partialHits) do r[#r + 1] = n end
	end
	if #tooMany > 0 then
		r[#r + 1] = ""
		r[#r + 1] = "=== TOO VAGUE - more than " .. MAX_PARTIAL .. " partial matches, skipped (make the text longer) ==="
		for _, n in ipairs(tooMany) do r[#r + 1] = n end
	end
	local text = table.concat(r, "\n")
	local reportFile = writeReport(text)

	-- Show the report in a scrollable window. Very long reports are cut
	-- off on screen; the full text is always in the report file.
	local MAX_SHOWN, WRAP = 2000, 120
	local shown, lineCount = {}, 0
	for i, line in ipairs(r) do
		if i > MAX_SHOWN then
			shown[#shown + 1] = ""
			shown[#shown + 1] = "... " .. (#r - MAX_SHOWN) .. " more lines - see the report file."
			lineCount = lineCount + 2
			break
		end
		shown[#shown + 1] = line
		lineCount = lineCount + math.max(1, math.ceil(#line / WRAP))
	end

	local f = LrView.osFactory()
	LrDialogs.presentModalDialog {
		title = "Mark photos by filename - result",
		contents = f:column {
			spacing = f:control_spacing(),
			f:static_text {
				title = reportFile and ("Full report saved to: " .. reportFile) or "Report:",
			},
			f:scrolled_view {
				width = 950,
				height = 500,
				horizontal_scroller = false,
				vertical_scroller = true,
				f:static_text {
					title = table.concat(shown, "\n"),
					selectable = true,
					width_in_chars = WRAP,
					height_in_lines = lineCount + 1,
				},
			},
		},
		cancelVerb = "< exclude >",
		actionVerb = "Close",
	}
end

LrTasks.startAsyncTask(function()
	LrFunctionContext.callWithContext("markPhotosByFilename", run)
end)
