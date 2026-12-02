-- unread-tabs: a searchable picker for Rex tabs that need attention.
--
-- Defines the `unread_tabs` action and binds it to alt+cmd+j. The action
-- walks every session on the server, asks each terminal for the status its
-- programs reported (OSC 7501), and shows the tabs that carry an
-- attention-worthy status in a searchable picker. Picking a tab switches to
-- it, across sessions.
--
-- Loading: dofile this file from ~/.config/rex/init.lua.
--
-- With `rex.ui.pick` (newer Rex servers) the picker is the command palette.
-- On servers without rex.ui it falls back to a floating terminal that runs
-- picker.sh (fzf, or a numbered menu when fzf is missing).

local TERMINAL = "com.superlogical.terminal"

-- Where this file lives, so picker.sh can be found next to it.
local source = (debug.getinfo(1, "S").source or "")
local dir = source:match("^@(.*)/") or (os.getenv("HOME") .. "/dev/rex-extensions/unread-tabs")

-- States that make a tab worth a look, best first. Programs report these
-- with OSC 7501; Rex's own activity indicators use the same states.
local STATE_PRIORITY = {
	blocked = 1,
	error = 2,
	done = 3,
	working = 4,
	idle = 5,
}

-- Parse an RFC 3339 timestamp such as 2026-12-02T20:52:19.44Z and return a
-- Unix timestamp, or nil when it doesn't parse.
local function parse_time(text)
	if type(text) ~= "string" then return nil end
	local y, mo, d, h, mi, s = text:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
	if not y then return nil end
	local t = os.time({ year = y, month = mo, day = d, hour = h, min = mi, sec = s })
	-- os.time read the fields as local time; correct them to UTC.
	return t + (t - os.time(os.date("!*t", t)))
end

local function age_text(seconds)
	if not seconds or seconds < 0 then seconds = 0 end
	if seconds < 60 then return "now" end
	if seconds < 3600 then return string.format("%dm", math.floor(seconds / 60)) end
	if seconds < 86400 then return string.format("%dh", math.floor(seconds / 3600)) end
	return string.format("%dd", math.floor(seconds / 86400))
end

local function truncate(text, width)
	if #text <= width then return text end
	return text:sub(1, width - 1) .. "…"
end

-- The title of a window's tab: the focused terminal's title when it has
-- one, else the window's label.
local function tab_title(session_id, window)
	local block_id = window.focused_block_id
	if block_id then
		local ok, t = pcall(rex.block.call, TERMINAL, "title",
			{ session_id = session_id, block_id = block_id })
		if ok and type(t) == "table" and type(t.title) == "string" and t.title ~= "" then
			return truncate(t.title, 60)
		end
	end
	return window.label or "tab"
end

-- Collect one item per window that holds a status record in `states`,
-- plus a map of each session's active window.
local function collect(states, max_age_seconds)
	local listed, err = rex.call("session.list")
	if not listed then return nil, err end

	local now = os.time()
	local items = {}
	local active = {}

	for _, s in ipairs(listed.sessions or {}) do
		local ok, view = pcall(rex.call, "session.view", { session_id = s.session_id })
		if ok and type(view) == "table" then
			active[s.session_id] = view.active_window_id
			for _, w in ipairs(view.windows or {}) do
				local window_states = {}
				local best
				for _, layer in ipairs(w.layers or {}) do
					for _, b in ipairs(layer.blocks or {}) do
						if b.creator_name == TERMINAL then
							local okps, ps = pcall(rex.block.call, TERMINAL, "program_status",
								{ session_id = s.session_id, block_id = b.block_id })
							if okps and type(ps) == "table" then
								for _, r in ipairs(ps.records or {}) do
									local state = r.state
									if states[state] then
										local ts = parse_time(r.updated_at)
										if not max_age_seconds or not ts
											or os.difftime(now, ts) <= max_age_seconds then
											window_states[state] = true
											local prio = STATE_PRIORITY[state] or 6
											local rank = ts or 0
											if best == nil or prio < best.prio
												or (prio == best.prio and rank > best.rank) then
												best = { prio = prio, rank = rank, record = r }
											end
										end
									end
								end
							end
						end
					end
				end
				if best then
					local states_text = {}
					for _, state in ipairs({ "blocked", "error", "done", "working", "idle" }) do
						if window_states[state] then states_text[#states_text + 1] = state end
					end
					local detail = best.record.title or best.record.app or ""
					detail = truncate(detail, 30)
					if detail ~= "" then detail = detail .. " " end
					if best.rank ~= 0 then
						detail = detail .. age_text(os.difftime(now, best.rank))
					end
					items[#items + 1] = {
						session_id = s.session_id,
						window_id = w.window_id,
						session_label = truncate(s.label or "session", 24),
						title = tab_title(s.session_id, w),
						states = table.concat(states_text, ","),
						detail = detail,
						prio = best.prio,
						rank = best.rank,
					}
				end
			end
		end
	end

	table.sort(items, function(a, b)
		if a.prio ~= b.prio then return a.prio < b.prio end
		if a.rank ~= b.rank then return a.rank > b.rank end
		return a.session_label < b.session_label
	end)
	return items, active
end

-- Show a short-lived floating note, used when there is nothing to pick.
local function note(text)
	rex.session.new_layer{
		bounds = { 0.36, 0.42, 0.28, 0.1 },
		focus = true,
		layout = rex.layout.block{
			flavor = TERMINAL .. ".shell",
			options = {
				command = { "sh", "-c", "printf '%s\\n' \"$0\"; sleep 2", text },
				shell = "none",
			},
		},
	}
end

local function go_to(session_id, window_id)
	-- Make the window active on the server, so the right tab is selected
	-- even when no app is watching.
	rex.session.focus_window{ session_id = session_id, window_id = window_id }
	-- Ask the app that ran the action to show the session and window.
	pcall(rex.client.queue, "session.select", { session_id = session_id, window_id = window_id })
end

rex.action{
	name = "unread_tabs",
	title = "Go to Unread Tab…",
	description = "List tabs whose programs reported a status that needs attention, search them, and switch to one.",
	category = "Tabs",
	keywords = "unread tabs activity attention blocked error done finished search switch jump go",
	args = {
		-- Include tabs whose programs are still working, or idle.
		working = "boolean?",
		idle = "boolean?",
		-- Only statuses updated within this many minutes.
		minutes = "number?",
	},
	run = function(ctx, args)
		local states = { blocked = true, error = true, done = true }
		if args.working then states.working = true end
		if args.idle then states.idle = true end
		local max_age = args.minutes and args.minutes * 60 or nil

		local items, active = collect(states, max_age)
		if not items then error(active, 0) end

		-- The window the action runs in is already on screen; skip it.
		local picked = {}
		for _, item in ipairs(items) do
			local on_screen = ctx.session_id ~= nil
				and item.session_id == ctx.session_id
				and item.window_id == active[ctx.session_id]
			if not on_screen then picked[#picked + 1] = item end
		end

		if #picked == 0 then
			note("No unread tabs")
			return { count = 0 }
		end

		-- Newer servers can ask through the command palette.
		if rex.ui and rex.ui.pick then
			local ui_items = {}
			for _, item in ipairs(picked) do
				ui_items[#ui_items + 1] = {
					id = item.session_id .. "|" .. item.window_id,
					title = item.title,
					subtitle = item.session_label,
					detail = item.states .. " · " .. item.detail,
					icon = "terminal",
				}
			end
			local id = rex.ui.pick{
				title = "Unread Tabs",
				placeholder = "Filter tabs",
				confirm = "Go to Tab",
				items = ui_items,
			}
			if id == nil then return end
			local session_id, window_id = id:match("^(.*)|(.*)$")
			go_to(session_id, window_id)
			return { count = #picked }
		end

		-- Fallback: a floating terminal running the fzf picker.
		local path = os.tmpname()
		local file = io.open(path, "w")
		if not file then error("unread_tabs: cannot write " .. path, 0) end
		for _, item in ipairs(picked) do
			file:write(string.format("%s\t%s\t%s\t%s\t%s\t%s\n",
				item.session_id, item.window_id, item.session_label,
				item.title, item.states, item.detail))
		end
		file:close()

		local layer, err = rex.session.new_layer{
			bounds = { 0.15, 0.15, 0.7, 0.7 },
			focus = true,
			layout = rex.layout.block{
				flavor = TERMINAL .. ".shell",
				options = {
					command = { "bash", dir .. "/picker.sh", path },
					shell = "none",
				},
			},
		}
		if not layer then
			os.remove(path)
			error("unread_tabs: " .. err, 0)
		end
		return { count = #picked, picker = "fzf" }
	end,
}

rex.bind("alt+cmd+j", "unread_tabs")
