-- Pure formatting helpers for the history panel.
--
-- Everything here is display-width aware (CJK and other wide glyphs count as
-- two cells) and free of buffer/window state so it can be unit-tested.
local M = {}

--- Display width of a string in terminal cells.
---@param text? string
---@return integer
function M.display_width(text)
  if not text or text == "" then
    return 0
  end
  return vim.fn.strdisplaywidth(text)
end

--- Truncate text to a maximum display width, appending an ellipsis when cut.
---@param text? string
---@param max_width integer
---@return string
function M.truncate(text, max_width)
  if not text or text == "" or max_width <= 0 then
    return ""
  end
  if M.display_width(text) <= max_width then
    return text
  end
  if max_width == 1 then
    return "…"
  end
  local budget = max_width - 1 -- leave one cell for the ellipsis
  local pieces, used = {}, 0
  -- Iterating characters (not bytes) keeps multi-byte glyphs intact.
  for _, char in ipairs(vim.fn.split(text, "\\zs")) do
    local width = M.display_width(char)
    if used + width > budget then
      break
    end
    pieces[#pieces + 1] = char
    used = used + width
  end
  return table.concat(pieces) .. "…"
end

--- Right-pad text with spaces to a target display width.
---@param text string
---@param width integer
---@return string
function M.pad(text, width)
  local missing = width - M.display_width(text)
  if missing <= 0 then
    return text
  end
  return text .. string.rep(" ", missing)
end

--- Parse git's `%D` ref decoration string into ordered ref chips.
---
--- Drops `origin/HEAD`-style remote default branch pointers, which are noise
--- for history scanning. Order follows git (HEAD first, then tags/branches).
---@param ref_names? string
---@return table[] { { name: string, kind: "head"|"tag"|"branch" }, ... }
function M.parse_refs(ref_names)
  local refs = {}
  if not ref_names or ref_names == "" then
    return refs
  end
  for _, raw in ipairs(vim.split(ref_names, ",", { plain = true })) do
    local item = vim.trim(raw)
    local kind, name
    local branch = item:match("^HEAD %-> (.+)$")
    if branch then
      kind, name = "head", branch
    elseif item == "HEAD" then
      kind, name = "head", "HEAD"
    elseif item:sub(1, 5) == "tag: " then
      kind, name = "tag", item:sub(6)
    elseif item ~= "" then
      kind, name = "branch", item
    end
    if name and not name:match("/HEAD$") then
      refs[#refs + 1] = { name = name, kind = kind }
    end
  end
  return refs
end

--- Compact relative time ("now", "5m", "3h", "2d", "2w", "3mo", "1y").
---@param timestamp? number|string
---@param now? number
---@return string|nil
function M.compact_relative(timestamp, now)
  local ts = tonumber(timestamp)
  if not ts then
    return nil
  end
  now = now or os.time()
  local seconds = math.max(0, now - ts)
  if seconds < 60 then
    return "now"
  end
  local minutes = math.floor(seconds / 60)
  if minutes < 60 then
    return minutes .. "m"
  end
  local hours = math.floor(minutes / 60)
  if hours < 24 then
    return hours .. "h"
  end
  local days = math.floor(hours / 24)
  if days < 7 then
    return days .. "d"
  end
  if days < 30 then
    return math.floor(days / 7) .. "w"
  end
  if days < 365 then
    return math.floor(days / 30) .. "mo"
  end
  return math.floor(days / 365) .. "y"
end

--- Render a commit date according to the configured `history.date_format`.
--- Semantics mirror git's placeholders:
---   "%ar" (default) → git's own relative string ("6 months ago")
---   "%ai"           → ISO 8601 like "2026-01-15 12:34:56 -0500"
---   "%ad"           → git's baseline default ("Fri Feb 17 12:34:56 2023 -0500")
---   any other       → treated as an os.date/strftime format string
---@param timestamp? number|string
---@param date_relative? string
---@param fmt? string
---@return string
function M.format_commit_date(timestamp, date_relative, fmt)
  fmt = fmt or "%ar"
  if fmt == "%ar" then
    return date_relative or ""
  end
  local ts = tonumber(timestamp)
  if not ts then
    return date_relative or ""
  end
  if fmt == "%ai" then
    return os.date("%Y-%m-%d %H:%M:%S %z", ts)
  end
  if fmt == "%ad" then
    return os.date("%a %b %e %H:%M:%S %Y %z", ts)
  end
  return os.date(fmt, ts)
end

--- Full absolute timestamp for the detail popup.
---@param timestamp? number|string
---@return string
function M.absolute_date(timestamp)
  local ts = tonumber(timestamp)
  if not ts then
    return ""
  end
  return os.date("%Y-%m-%d %H:%M:%S %z", ts)
end

-- Icon sets for history rows. Unicode uses single-width text glyphs; emoji
-- occupy two cells and must participate in width budgeting like any other
-- character; none keeps the merge marker as a letter.
local ICONS = {
  unicode = { branch = "⎇", tag = "⚑", merge = "⑂", files = "▤", author = nil },
  emoji = { branch = "🌿", tag = "🏷", merge = "🔀", files = "📄", author = "👤" },
  none = { branch = nil, tag = nil, merge = nil, files = nil, author = nil },
}

---@param mode? string
---@return table
function M.icons(mode)
  return ICONS[mode] or ICONS.unicode
end

--- Short author initials for chips (two characters, uppercase).
---@param name? string
---@return string
function M.initials(name)
  if not name or name == "" then
    return ""
  end
  local words = {}
  for word in name:gmatch("%S+") do
    words[#words + 1] = word
    if #words == 2 then
      break
    end
  end
  local text
  if #words >= 2 then
    text = vim.fn.strcharpart(words[1], 0, 1) .. vim.fn.strcharpart(words[2], 0, 1)
  else
    text = vim.fn.strcharpart(words[1] or name, 0, 2)
  end
  return text:upper()
end

--- Deterministic color slot (1..6) for an author name.
---@param name? string
---@return integer
function M.author_slot(name)
  local value = (name or ""):lower()
  local hash = 0
  for i = 1, #value do
    hash = (hash * 31 + value:byte(i)) % 6
  end
  return hash + 1
end

--- Blend a foreground color toward a background color (0 = bg, 1 = fg).
---@param foreground? integer
---@param background? integer
---@param ratio? number
---@return integer|nil
function M.mix_color(foreground, background, ratio)
  if type(foreground) ~= "number" or type(background) ~= "number" then
    return nil
  end
  ratio = ratio or 0.2
  local fr = math.floor(foreground / 65536) % 256
  local fg = math.floor(foreground / 256) % 256
  local fb = foreground % 256
  local br = math.floor(background / 65536) % 256
  local bg = math.floor(background / 256) % 256
  local bb = background % 256
  local r = math.floor(br + (fr - br) * ratio + 0.5)
  local g = math.floor(bg + (fg - bg) * ratio + 0.5)
  local b = math.floor(bb + (fb - bb) * ratio + 0.5)
  return r * 65536 + g * 256 + b
end

local function commit_haystack(commit)
  return table.concat({
    commit.subject or "",
    commit.author or "",
    commit.author_email or "",
    commit.committer_name or "",
    commit.hash or "",
    commit.short_hash or "",
    commit.ref_names or "",
  }, "\n"):lower()
end

--- Filter commits by whitespace-separated, case-insensitive terms (AND).
--- Terms match against subject, authors, hash and ref decorations.
---@param commits table[]
---@param query? string
---@return table[] visible
function M.filter_commits(commits, query)
  query = vim.trim(query or "")
  if query == "" then
    return commits
  end
  local terms = vim.split(query:lower(), "%s+", { trimempty = true })
  if #terms == 0 then
    return commits
  end
  local matched = {}
  for _, commit in ipairs(commits) do
    local haystack = commit_haystack(commit)
    local keep = true
    for _, term in ipairs(terms) do
      if not haystack:find(term, 1, true) then
        keep = false
        break
      end
    end
    if keep then
      matched[#matched + 1] = commit
    end
  end
  return matched
end

return M
