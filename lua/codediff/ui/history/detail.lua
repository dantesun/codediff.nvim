-- Commit detail popup for the history panel.
-- Shows the full commit metadata, message body and changed files without
-- crowding the commit list itself.
local M = {}

local fmt = require("codediff.ui.history.format")

local LABEL_WIDTH = 11
local STATUS_HL = {
  M = "CodeDiffStatusModified",
  A = "CodeDiffStatusAdded",
  D = "CodeDiffStatusDeleted",
  R = "CodeDiffStatusRenamed",
}

local function label(text)
  return string.format("%-" .. LABEL_WIDTH .. "s", text)
end

local function short_hash(hash)
  if not hash or hash == "" then
    return ""
  end
  return hash:sub(1, 7)
end

--- Build the popup lines and highlight spans from commit detail data.
---
--- Pure (no buffer/window state) so it can be unit-tested.
---@param detail table result of get_commit_detail
---@param files table[] result of get_commit_files
---@param stats? table { files_changed, insertions, deletions } from the list
---@return string[] lines
---@return table[] highlights one array per line of { start_byte, end_byte, hl }
function M.build_lines(detail, files, stats)
  local lines, highlights = {}, {}
  local function add_line(segs)
    local parts, entries, col = {}, {}, 0
    for _, seg in ipairs(segs) do
      local text, hl = seg[1] or "", seg[2]
      if text ~= "" then
        parts[#parts + 1] = text
        if hl and hl ~= "" then
          entries[#entries + 1] = { col, col + #text, hl }
        end
        col = col + #text
      end
    end
    local index = #lines + 1
    lines[index] = table.concat(parts)
    highlights[index] = entries
  end

  local function add_plain(text)
    add_line({ { text or "", nil } })
  end

  add_line({ { detail.subject or "", "Title" } })

  local hash_line = {}
  hash_line[#hash_line + 1] = { detail.hash or "", "Identifier" }
  if detail.ref_names and detail.ref_names ~= "" then
    hash_line[#hash_line + 1] = { "  " .. detail.ref_names, "String" }
  end
  add_line(hash_line)

  add_plain("")

  local body = detail.body or ""
  if body ~= "" then
    for _, body_line in ipairs(vim.split(body, "\n", { plain = true })) do
      add_plain(body_line)
    end
    add_plain("")
  end

  local author_text = detail.author or ""
  if detail.author_email and detail.author_email ~= "" then
    author_text = author_text .. " <" .. detail.author_email .. ">"
  end
  add_line({ { label("Author:"), "Comment" }, { author_text, "Normal" } })

  local date_text = fmt.absolute_date(detail.date)
  if detail.date_relative and detail.date_relative ~= "" then
    date_text = date_text .. " (" .. detail.date_relative .. ")"
  end
  add_line({ { label("Date:"), "Comment" }, { date_text, "Normal" } })

  local committer_changed = (detail.committer_name and detail.committer_name ~= detail.author)
    or (detail.committer_email and detail.committer_email ~= detail.author_email)
    or (detail.commit_date and detail.date and tonumber(detail.commit_date) ~= tonumber(detail.date))
  if committer_changed then
    local committer_text = detail.committer_name or ""
    if detail.committer_email and detail.committer_email ~= "" then
      committer_text = committer_text .. " <" .. detail.committer_email .. ">"
    end
    add_line({ { label("Committer:"), "Comment" }, { committer_text, "Normal" } })
    local commit_date_text = fmt.absolute_date(detail.commit_date)
    add_line({ { label("CommitDate:"), "Comment" }, { commit_date_text, "Normal" } })
  end

  local parents = detail.parents or {}
  if #parents > 0 then
    local parent_text = {}
    for _, parent in ipairs(parents) do
      parent_text[#parent_text + 1] = short_hash(parent)
    end
    local suffix = #parents > 1 and "  (merge)" or ""
    add_line({
      { label("Parents:"), "Comment" },
      { table.concat(parent_text, " ") .. suffix, "Normal" },
    })
  end

  local insertions = (stats and stats.insertions) or 0
  local deletions = (stats and stats.deletions) or 0
  local changed = (stats and (stats.files_changed or stats.file_count)) or #(files or {})
  if changed > 0 or insertions > 0 or deletions > 0 then
    local segs = { { label("Stats:"), "Comment" } }
    if changed > 0 then
      segs[#segs + 1] = { changed .. (changed == 1 and " file changed" or " files changed"), "Normal" }
    end
    if insertions > 0 or deletions > 0 then
      if changed > 0 then
        segs[#segs + 1] = { ", ", "Normal" }
      end
      if insertions > 0 then
        segs[#segs + 1] = { "+" .. insertions, "DiagnosticOk" }
        if deletions > 0 then
          segs[#segs + 1] = { " ", "Normal" }
        end
      end
      if deletions > 0 then
        segs[#segs + 1] = { "-" .. deletions, "DiagnosticError" }
      end
    end
    add_line(segs)
  end

  if files and #files > 0 then
    add_plain("")
    add_line({ { label("Files:"), "Comment" }, { tostring(#files), "Normal" } })
    for _, file in ipairs(files) do
      local status = file.status or "M"
      local status_hl = STATUS_HL[status] or "Normal"
      local path = file.path or ""
      if file.old_path and file.old_path ~= "" then
        path = path .. "  (from " .. file.old_path .. ")"
      end
      add_line({
        { "  ", nil },
        { status, status_hl },
        { "  " .. path, "Normal" },
      })
    end
  end

  return lines, highlights
end

-- Walk up from the current tree node (file/directory) to its commit node.
local function current_commit(history)
  local node = history.tree and history.tree:get_node()
  while node do
    if node.data and node.data.type == "commit" then
      return node
    end
    if not node._parent_id then
      return nil
    end
    node = history.tree:get_node(node._parent_id)
  end
  return nil
end

local function load_detail(history, node, done)
  local hash = node.data.hash
  local git_root = node.data.git_root or history.data.git_root
  local cache = history.data.details or {}
  history.data.details = cache
  if cache[hash] then
    done(nil, cache[hash])
    return
  end

  local result = { detail = nil, files = nil }
  local pending = 2
  local detail_err = nil
  local function settle()
    pending = pending - 1
    if pending == 0 then
      if detail_err then
        done(detail_err)
      else
        cache[hash] = result
        done(nil, result)
      end
    end
  end

  local git = require("codediff.core.git")
  git.get_commit_detail(hash, git_root, function(err, detail)
    vim.schedule(function()
      if err then
        detail_err = err
      else
        result.detail = detail
      end
      settle()
    end)
  end)

  local cached_files = history.data.files and history.data.files[hash]
  if cached_files then
    result.files = cached_files
    settle()
  else
    git.get_commit_files(hash, git_root, function(err, files)
      vim.schedule(function()
        if not err and files then
          local filter = require("codediff.ui.explorer.filter")
          local options = require("codediff.config").options.explorer.file_filter or {}
          files = filter.apply(files, options.ignore or {})
        end
        result.files = (not err and files) or {}
        settle()
      end)
    end)
  end
end

local DETAIL_NS = "codediff-history-detail"

local function reset_detail(history)
  history.detail_win = nil
  history.detail_buf = nil
  history.detail_hash = nil
  history.detail_meta = nil
  history.detail_loading = nil
  history.detail_token = (history.detail_token or 0) + 1
end

local function close(history)
  local win = history.detail_win
  reset_detail(history)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
end

local function write_content(buf, lines, highlights)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local ns = vim.api.nvim_create_namespace(DETAIL_NS)
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, entries in ipairs(highlights) do
    for _, entry in ipairs(entries) do
      pcall(vim.api.nvim_buf_set_extmark, buf, ns, i - 1, entry[1], { end_col = entry[2], hl_group = entry[3] })
    end
  end
  vim.bo[buf].modifiable = false
end

local show
local open_node

local function navigate(history, direction)
  local nodes = {}
  for _, node in ipairs(history.tree and history.tree:get_nodes() or {}) do
    if node.data and node.data.type == "commit" then
      nodes[#nodes + 1] = node
    end
  end
  if #nodes == 0 then
    return
  end
  local index = 0
  for i, node in ipairs(nodes) do
    if node.data.hash == history.detail_hash then
      index = i
      break
    end
  end
  if index == 0 then
    index = direction > 0 and 0 or (#nodes + 1)
  end
  local target = index + direction
  if target < 1 or target > #nodes then
    vim.notify(direction > 0 and "Last commit" or "First commit", vim.log.levels.INFO)
    return
  end
  open_node(history, nodes[target])
end

show = function(history, node, result)
  local detail = result.detail
  local lines, highlights = M.build_lines(detail, result.files or {}, node.data)
  local short = detail.short_hash or short_hash(detail.hash)
  local reuse_win, reuse_buf
  if
    history.detail_win
    and vim.api.nvim_win_is_valid(history.detail_win)
    and history.detail_buf
    and vim.api.nvim_buf_is_valid(history.detail_buf)
  then
    reuse_win, reuse_buf = history.detail_win, history.detail_buf
  end

  local buf
  if reuse_buf then
    buf = reuse_buf
    write_content(buf, lines, highlights)
  else
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = "codediff-history-detail"
    vim.bo[buf].bufhidden = "wipe"
    write_content(buf, lines, highlights)
  end

  history.detail_buf = buf
  history.detail_hash = node.data.hash
  history.detail_meta = { hash = detail.hash or node.data.hash, short = short }

  if reuse_win then
    vim.api.nvim_set_current_win(reuse_win)
    pcall(vim.api.nvim_win_set_cursor, reuse_win, { 1, 0 })
    pcall(vim.fn.winrestview, { topline = 1, lnum = 1, col = 0, leftcol = 0, curswant = 0 })
    return
  end

  local max_w = math.min(110, math.max(40, vim.o.columns - 8))
  local max_h = math.max(5, math.min(#lines, vim.o.lines - 6))
  local row = math.max(1, math.floor((vim.o.lines - max_h) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - max_w) / 2))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = max_w,
    height = max_h,
    row = row,
    col = col,
    border = "rounded",
    title = " Commit details ",
    title_pos = "center",
    footer = " q close · y yank · [ ] commit ",
    footer_pos = "center",
  })
  vim.wo[win].wrap = true
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].cursorline = false
  vim.wo[win].signcolumn = "no"

  vim.keymap.set("n", "q", function()
    close(history)
  end, { buffer = buf, silent = true, desc = "Close commit details" })
  vim.keymap.set("n", "<Esc>", function()
    close(history)
  end, { buffer = buf, silent = true, desc = "Close commit details" })
  vim.keymap.set("n", "y", function()
    local meta = history.detail_meta
    if not meta then
      return
    end
    vim.fn.setreg('"', meta.hash)
    vim.notify("Yanked commit " .. meta.short, vim.log.levels.INFO)
  end, { buffer = buf, silent = true, desc = "Yank full commit hash" })
  vim.keymap.set("n", "]", function()
    navigate(history, 1)
  end, { buffer = buf, silent = true, desc = "Next commit details" })
  vim.keymap.set("n", "[", function()
    navigate(history, -1)
  end, { buffer = buf, silent = true, desc = "Previous commit details" })

  history.detail_win = win
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if history.detail_win == win then
        reset_detail(history)
      end
    end,
  })
end

open_node = function(history, node)
  local hash = node.data.hash
  if history.detail_loading == hash then
    return
  end
  local token = (history.detail_token or 0) + 1
  history.detail_token = token
  history.detail_loading = hash
  load_detail(history, node, function(err, result)
    if history.detail_token ~= token then
      return
    end
    history.detail_loading = nil
    if err then
      vim.notify("Failed to load commit details: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    show(history, node, result)
  end)
end

--- Open the detail popup for the commit under the cursor (or toggle it).
---@param history table panel view created by ui.history.render.create
function M.toggle(history)
  local node = current_commit(history)
  if not node then
    vim.notify("No commit selected", vim.log.levels.INFO)
    return
  end
  local hash = node.data.hash
  if history.detail_win and vim.api.nvim_win_is_valid(history.detail_win) then
    local same = history.detail_hash == hash
    close(history)
    if same then
      return
    end
  end
  if history.detail_loading == hash then
    return
  end
  open_node(history, node)
end

--- Close the detail popup if it is open.
---@param history table
function M.close(history)
  close(history)
end

return M
