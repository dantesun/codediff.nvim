-- Node creation and formatting for file history panel
-- Handles commit nodes, file nodes, icons, and tree structure
local M = {}

local Tree = require("codediff.ui.lib.tree")
local Line = require("codediff.ui.lib.line")
local config = require("codediff.config")
local fmt = require("codediff.ui.history.format")

-- Status symbols and colors (reuse from explorer)
local STATUS_SYMBOLS = {
  M = { symbol = "M", color = "CodeDiffStatusModified" },
  A = { symbol = "A", color = "CodeDiffStatusAdded" },
  D = { symbol = "D", color = "CodeDiffStatusDeleted" },
  R = { symbol = "R", color = "CodeDiffStatusRenamed" },
}

-- Layout thresholds (terminal columns).
local NARROW_LIMIT = 60
local WIDE_LIMIT = 100

-- Ref decoration colors: HEAD stands out, tags and ordinary refs follow.
local REF_HL = {
  head = "CodeDiffHistoryRefHead",
  tag = "CodeDiffHistoryRefTag",
  branch = "CodeDiffHistoryRefBranch",
}
local REF_MORE_HL = "CodeDiffHistoryRefMore"

local COLUMN_ORDER = { "hash", "stats", "files", "author", "date" }
local COLUMN_DROP_ORDER = { "author", "files", "stats", "hash" }

local function short_hash_of(data)
  if data.short_hash and #data.short_hash >= 8 then
    return data.short_hash
  end
  if data.hash and #data.hash >= 8 then
    return data.hash:sub(1, 8)
  end
  return data.short_hash or data.hash or ""
end

local function history_settings()
  local history = config.options.history or {}
  local icon_mode = history.icons or "unicode"
  if icon_mode ~= "unicode" and icon_mode ~= "emoji" and icon_mode ~= "none" then
    icon_mode = "unicode"
  end
  return {
    icons = fmt.icons(icon_mode),
    icon_mode = icon_mode,
    card = history.row_style == "card",
    date_format = history.date_format or "%ar",
  }
end

local function date_text_for(data, width, settings)
  if settings.date_format == "%ar" and width < WIDE_LIMIT then
    return fmt.compact_relative(data.date) or data.date_relative or ""
  end
  return fmt.format_commit_date(data.date, data.date_relative, settings.date_format)
end

local function merge_badge_label(icons)
  return " " .. (icons.merge or "M") .. " "
end

local function merge_badge_width(icons)
  return fmt.display_width(merge_badge_label(icons))
end

local function ref_chip_label(ref, icons)
  local icon = ref.kind == "tag" and icons.tag or icons.branch
  if icon and icon ~= "" then
    return icon .. " " .. ref.name
  end
  return ref.name
end

local function ref_budget_for(width)
  local budget = math.min(math.max(13, math.floor(width * 0.30)), 30)
  if width < 20 then
    budget = math.min(budget, math.max(4, width - 2))
  end
  return budget
end

-- Build chip tokens for git's %D decorations within a display-width budget.
-- Returns a list of { text, hl, width } (width includes chip padding) and
-- their total width including one-space separators.
local function ref_chips(ref_names, icons, budget)
  local refs = fmt.parse_refs(ref_names)
  if #refs == 0 then
    return {}, 0
  end
  local chosen = {}
  local function total_width()
    local total = 0
    for i, chip in ipairs(chosen) do
      total = total + chip.width + (i > 1 and 1 or 0)
    end
    return total
  end

  for _, ref in ipairs(refs) do
    local label = ref_chip_label(ref, icons)
    local width = fmt.display_width(label) + 2
    local sep = #chosen > 0 and 1 or 0
    if total_width() + sep + width <= budget then
      chosen[#chosen + 1] = { text = label, hl = REF_HL[ref.kind] or REF_HL.branch, width = width }
    elseif #chosen == 0 then
      local room = math.max(1, budget - 2)
      local truncated = fmt.truncate(label, room)
      local truncated_width = fmt.display_width(truncated) + 2
      chosen[1] = { text = truncated, hl = REF_HL[ref.kind] or REF_HL.branch, width = truncated_width }
      break
    else
      break
    end
  end

  local omitted = #refs - #chosen
  while omitted > 0 do
    local more_label = "+" .. omitted
    local more = { text = more_label, hl = REF_MORE_HL, width = fmt.display_width(more_label) + 2 }
    if total_width() + (#chosen > 0 and 1 or 0) + more.width <= budget then
      chosen[#chosen + 1] = more
      break
    end
    if #chosen <= 1 then
      break
    end
    table.remove(chosen)
    omitted = omitted + 1
  end

  return chosen, total_width()
end

local function stats_segments(data)
  local insertions = data.insertions or 0
  local deletions = data.deletions or 0
  if insertions <= 0 and deletions <= 0 then
    return nil, 0
  end
  local segs = {}
  local ins_text = "+" .. insertions
  segs[#segs + 1] = { text = ins_text, hl = "DiagnosticOk" }
  local width = fmt.display_width(ins_text)
  if deletions > 0 then
    local del_text = "-" .. deletions
    segs[#segs + 1] = { text = " ", hl = "Normal" }
    segs[#segs + 1] = { text = del_text, hl = "DiagnosticError" }
    width = width + 1 + fmt.display_width(del_text)
  end
  return segs, width
end

local function files_label(data, icons, is_single_file_mode)
  if is_single_file_mode or data.file_path then
    return nil
  end
  local count = data.files_changed or data.file_count or 0
  if count <= 0 then
    return nil
  end
  if icons.files and icons.files ~= "" then
    return icons.files .. count
  end
  return count .. "f"
end

local function author_chip(data, settings)
  if not data.author or data.author == "" then
    return nil
  end
  local label = fmt.initials(data.author)
  if label == "" then
    return nil
  end
  if settings.icons.author and settings.icons.author ~= "" then
    label = settings.icons.author .. label
  end
  return {
    text = label,
    hl = "CodeDiffHistoryAuthor" .. fmt.author_slot(data.author),
    width = fmt.display_width(label) + 2,
  }
end

--- Compute fixed column widths for the visible commit rows at a given width.
---@param commits table[] commit node data tables
---@param width integer panel width in columns
---@param is_single_file_mode boolean
---@return table
function M.compute_columns(commits, width, is_single_file_mode)
  width = math.max(tonumber(width) or 120, 8)
  local settings = history_settings()
  local narrow = width < NARROW_LIMIT
  local wide = width >= WIDE_LIMIT
  local card = settings.card
  local ref_budget = ref_budget_for(width)

  local widths = { hash = 0, stats = 0, files = 0, author = 0, date = 0 }
  local has = { hash = false, stats = false, files = false, author = false, date = false }
  local authors, any_merge, ref_width = {}, false, 0

  for _, data in ipairs(commits or {}) do
    if data.is_merge then
      any_merge = true
    end
    if data.author and data.author ~= "" then
      authors[data.author] = true
    end
    local _, refw = ref_chips(data.ref_names, settings.icons, ref_budget)
    ref_width = math.max(ref_width, refw)

    local hash_text = short_hash_of(data)
    if hash_text ~= "" then
      has.hash = true
      widths.hash = math.max(widths.hash, fmt.display_width(hash_text))
    end
    local _, stats_w = stats_segments(data)
    if stats_w > 0 then
      has.stats = true
      widths.stats = math.max(widths.stats, stats_w)
    end
    local files_text = files_label(data, settings.icons, is_single_file_mode)
    if files_text then
      has.files = true
      widths.files = math.max(widths.files, fmt.display_width(files_text))
    end
    local author = author_chip(data, settings)
    if author then
      has.author = true
      widths.author = math.max(widths.author, author.width)
    end
    local date_text = date_text_for(data, width, settings)
    if date_text ~= "" then
      has.date = true
      widths.date = math.max(widths.date, fmt.display_width(date_text))
    end
  end

  local author_count = 0
  for _ in pairs(authors) do
    author_count = author_count + 1
  end
  local show_author = author_count > 1

  local selected = {}
  if card then
    selected.hash = has.hash and not narrow
    selected.stats = has.stats
    selected.files = has.files
    selected.author = has.author and wide and show_author
    selected.date = has.date
  elseif narrow then
    selected.date = has.date
  else
    selected.hash = has.hash
    selected.stats = has.stats
    selected.files = has.files
    selected.author = has.author and wide and show_author
    selected.date = has.date
  end

  local col_widths = {}
  local function tail_total_for(sel)
    local total, count = 0, 0
    for _, key in ipairs(COLUMN_ORDER) do
      if sel[key] and widths[key] > 0 then
        total = total + widths[key]
        count = count + 1
      end
    end
    if count > 1 then
      total = total + 2 * (count - 1)
    end
    return total
  end
  local function drop_lowest()
    for _, key in ipairs(COLUMN_DROP_ORDER) do
      if selected[key] then
        selected[key] = false
        return true
      end
    end
    return false
  end

  -- Worst-case prefix widths are used only to guarantee that a row with the
  -- widest refs/merge badge still keeps room for the subject. Ref and merge
  -- chips stay inline so rows without refs do not waste a blank column.
  local max_merge_width = any_merge and (merge_badge_width(settings.icons) + 1) or 0
  local max_ref_width = ref_width
  if card then
    local prefix = 2 + (max_ref_width > 0 and max_ref_width + 2 or 0)
    local budget_cols = width - 1 - prefix - 2
    while tail_total_for(selected) > budget_cols and drop_lowest() do
    end
  elseif not narrow then
    local prefix = 2 + max_merge_width + max_ref_width + (max_ref_width > 0 and 1 or 0)
    local min_subject = 18
    while true do
      local subject_budget = width - 1 - prefix - 2 - tail_total_for(selected)
      if subject_budget >= min_subject or not drop_lowest() then
        break
      end
    end
  end

  local order = {}
  for _, key in ipairs(COLUMN_ORDER) do
    if selected[key] and widths[key] > 0 then
      col_widths[key] = widths[key]
      order[#order + 1] = key
    end
  end
  local tail_width = 0
  for i, key in ipairs(order) do
    tail_width = tail_width + col_widths[key] + (i > 1 and 2 or 0)
  end

  return {
    narrow = narrow,
    wide = wide,
    card = card,
    icons = settings.icons,
    icon_mode = settings.icon_mode,
    date_format = settings.date_format,
    ref_budget = ref_budget,
    ref_width = max_ref_width,
    merge_width = max_merge_width,
    any_merge = any_merge,
    columns = col_widths,
    order = order,
    tail_width = tail_width,
    show_author = show_author,
  }
end

-- File icons (basic fallback)
function M.get_file_icon(path)
  local has_devicons, devicons = pcall(require, "nvim-web-devicons")
  if has_devicons then
    local icon, color = devicons.get_icon(path, nil, { default = true })
    return icon or "", color
  end
  return "", nil
end

-- Create commit node with its file children
-- commit: { hash, short_hash, author, date, date_relative, subject }
-- files: { { path, status, old_path }, ... }
-- git_root: absolute path to git repository root
function M.create_commit_node(commit, files, git_root)
  local file_nodes = {}

  for i, file in ipairs(files) do
    local icon, icon_color = M.get_file_icon(file.path)
    local status_info = STATUS_SYMBOLS[file.status] or { symbol = file.status, color = "Normal" }

    file_nodes[#file_nodes + 1] = Tree.Node({
      text = file.path,
      id = "file:" .. commit.hash .. ":" .. file.path,
      data = {
        type = "file",
        path = file.path,
        old_path = file.old_path,
        status = file.status,
        icon = icon,
        icon_color = icon_color,
        status_symbol = status_info.symbol,
        status_color = status_info.color,
        git_root = git_root,
        commit_hash = commit.hash,
        is_last = i == #files,
      },
    })
  end

  return Tree.Node({
    text = commit.subject,
    id = "commit:" .. commit.hash,
    data = {
      type = "commit",
      hash = commit.hash,
      short_hash = commit.short_hash,
      author = commit.author,
      date = commit.date,
      date_relative = commit.date_relative,
      subject = commit.subject,
      file_count = #files,
      git_root = git_root,
    },
  }, file_nodes)
end

-- Create flat list file nodes for a commit
-- files: array of { path, status, old_path }
-- commit_hash: the commit hash these files belong to
-- git_root: absolute path to git repository root
function M.create_list_file_nodes(files, commit_hash, git_root)
  local file_nodes = {}

  for i, file in ipairs(files) do
    local icon, icon_color = M.get_file_icon(file.path)
    local status_info = STATUS_SYMBOLS[file.status] or { symbol = file.status, color = "Normal" }

    file_nodes[#file_nodes + 1] = Tree.Node({
      id = "file:" .. commit_hash .. ":" .. file.path,
      text = file.path,
      data = {
        type = "file",
        path = file.path,
        old_path = file.old_path,
        status = file.status,
        icon = icon,
        icon_color = icon_color,
        status_symbol = status_info.symbol,
        status_color = status_info.color,
        git_root = git_root,
        commit_hash = commit_hash,
        is_last = i == #files,
        indent_state = { i == #files },
      },
    })
  end

  return file_nodes
end

-- Create tree file nodes for a commit (organized by directory)
-- files: array of { path, status, old_path }
-- commit_hash: the commit hash these files belong to
-- git_root: absolute path to git repository root
function M.create_tree_file_nodes(files, commit_hash, git_root)
  -- Build directory structure
  local dir_tree = {}

  for _, file in ipairs(files) do
    local parts = {}
    for part in file.path:gmatch("[^/]+") do
      parts[#parts + 1] = part
    end

    local current = dir_tree
    for i = 1, #parts - 1 do
      local dir_name = parts[i]
      if not current[dir_name] then
        current[dir_name] = { _is_dir = true, _children = {} }
      end
      current = current[dir_name]._children
    end

    -- Add file at leaf
    local filename = parts[#parts]
    current[filename] = {
      _is_dir = false,
      _file = file,
    }
  end

  -- Convert to Tree.Node recursively
  local function build_nodes(subtree, parent_path, indent_state)
    local nodes = {}
    local sorted_keys = {}

    for key in pairs(subtree) do
      sorted_keys[#sorted_keys + 1] = key
    end
    -- Sort: directories first, then files, alphabetically
    table.sort(sorted_keys, function(a, b)
      local a_is_dir = subtree[a]._is_dir
      local b_is_dir = subtree[b]._is_dir
      if a_is_dir ~= b_is_dir then
        return a_is_dir
      end
      return a < b
    end)

    local total = #sorted_keys
    for idx, key in ipairs(sorted_keys) do
      local item = subtree[key]
      local full_path = parent_path ~= "" and (parent_path .. "/" .. key) or key
      local is_last = (idx == total)

      -- Copy parent indent state and add current level
      local node_indent_state = {}
      for i, v in ipairs(indent_state) do
        node_indent_state[i] = v
      end
      node_indent_state[#node_indent_state + 1] = is_last

      if item._is_dir then
        -- Directory node
        local children = build_nodes(item._children, full_path, node_indent_state)
        nodes[#nodes + 1] = Tree.Node({
          id = "dir:" .. commit_hash .. ":" .. full_path,
          text = key,
          data = {
            type = "directory",
            name = key,
            dir_path = full_path,
            commit_hash = commit_hash,
            git_root = git_root,
            indent_state = node_indent_state,
          },
        }, children)
      else
        -- File node
        local file = item._file
        local icon, icon_color = M.get_file_icon(file.path)
        local status_info = STATUS_SYMBOLS[file.status] or { symbol = file.status, color = "Normal" }

        nodes[#nodes + 1] = Tree.Node({
          id = "file:" .. commit_hash .. ":" .. file.path,
          text = key,
          data = {
            type = "file",
            path = file.path,
            old_path = file.old_path,
            status = file.status,
            icon = icon,
            icon_color = icon_color,
            status_symbol = status_info.symbol,
            status_color = status_info.color,
            git_root = git_root,
            commit_hash = commit_hash,
            indent_state = node_indent_state,
          },
        })
      end
    end

    return nodes
  end

  return build_nodes(dir_tree, "", {})
end

local function is_chip_hl(name)
  return name
    and (name:match("^CodeDiffHistoryRef") or name == "CodeDiffHistoryMerge" or name:match("^CodeDiffHistoryAuthor"))
end

-- Prepare node for rendering (format display)
function M.prepare_node(node, max_width, selected_commit, selected_file, is_single_file_mode, columns)
  local line = Line()
  local data = node.data or {}

  if data.type == "title" then
    -- Title node - styled header. Parts after the base are meta suffixes;
    -- drop whole suffixes that do not fit so narrow panels stay readable.
    local parts = data.parts or { { data.title or "", "CodeDiffHistoryTitle" } }
    local width_limit = max_width and max_width > 0 and (max_width - 1) or nil
    local used = 0
    for i, part in ipairs(parts) do
      local text, hl = part[1] or "", part[2] or "CodeDiffHistoryTitle"
      local width = fmt.display_width(text)
      if not width_limit or used + width <= width_limit then
        line:append(text, hl)
        used = used + width
      elseif i == 1 then
        line:append(fmt.truncate(text, width_limit - used), hl)
        break
      else
        break
      end
    end
  elseif data.type == "info" then
    local width_limit = max_width and max_width > 0 and (max_width - 1) or nil
    local text = data.text or ""
    if width_limit then
      text = fmt.truncate(text, width_limit)
    end
    line:append(text, "Comment")
  elseif data.type == "commit" then
    local width = math.max(tonumber(max_width) or 120, 8)
    columns = columns or M.compute_columns({ data }, width, is_single_file_mode)
    local settings = {
      icons = columns.icons or history_settings().icons,
      date_format = columns.date_format or history_settings().date_format,
    }
    local is_selected = data.hash == selected_commit and (is_single_file_mode or not selected_file)
    local is_expanded = node:is_expanded()

    local selected_bg = nil
    if is_selected then
      local sel_hl = vim.api.nvim_get_hl(0, { name = "CodeDiffExplorerSelected", link = false })
      selected_bg = sel_hl.bg
    end

    local function get_hl(default)
      if not is_selected then
        return default or "Normal"
      end
      local base_hl_name = default or "Normal"
      local base_hl = vim.api.nvim_get_hl(0, { name = base_hl_name, link = false })
      local combined_name
      if is_chip_hl(base_hl_name) then
        combined_name = "CodeDiffHistorySelChip_" .. base_hl_name:gsub("[^%w]", "_")
        local bg = base_hl.bg
        if selected_bg and base_hl.fg then
          bg = fmt.mix_color(base_hl.fg, selected_bg, 0.22) or bg or selected_bg
        end
        if bg == nil then
          bg = selected_bg
        end
        vim.api.nvim_set_hl(0, combined_name, { fg = base_hl.fg, bg = bg, bold = base_hl.bold })
      else
        combined_name = "CodeDiffHistorySel_" .. base_hl_name:gsub("[^%w]", "_")
        vim.api.nvim_set_hl(0, combined_name, { fg = base_hl.fg, bg = selected_bg })
      end
      return combined_name
    end

    local function new_row()
      local row_line = Line()
      local row = { line = row_line, width = 0 }
      row.add = function(text, hl)
        if not text or text == "" then
          return
        end
        row_line:append(text, get_hl(hl))
        row.width = row.width + fmt.display_width(text)
      end
      row.add_segs = function(segs)
        for _, seg in ipairs(segs) do
          row.add(seg.text or seg[1], seg.hl or seg[2])
        end
      end
      row.pad = function(target, hl)
        local missing = target - row.width
        if missing > 0 then
          row.add(string.rep(" ", missing), hl or "Normal")
        end
      end
      return row
    end

    local icons = settings.icons
    local fold = is_expanded and "▾ " or "▸ "

    local function add_merge_badge(row)
      row.add(merge_badge_label(icons), "CodeDiffHistoryMerge")
    end

    local function add_refs(row)
      local chips, total = ref_chips(data.ref_names, icons, columns.ref_budget)
      for i, chip in ipairs(chips) do
        if i > 1 then
          row.add(" ", "Normal")
        end
        row.add(" " .. chip.text .. " ", chip.hl)
      end
      return total
    end

    local function add_tail(row)
      for index, key in ipairs(columns.order) do
        if index > 1 then
          row.add("  ", "Normal")
        end
        local col_width = columns.columns[key]
        if key == "hash" then
          local text = short_hash_of(data)
          if text == "" then
            row.add(string.rep(" ", col_width), "Normal")
          else
            row.add(text, "Comment")
            row.pad(row.width + col_width - fmt.display_width(text))
          end
        elseif key == "stats" then
          local segs, stats_w = stats_segments(data)
          if not segs or stats_w == 0 then
            row.add(string.rep(" ", col_width), "Normal")
          else
            row.add_segs(segs)
            row.pad(row.width + col_width - stats_w)
          end
        elseif key == "files" then
          local text = files_label(data, icons, is_single_file_mode)
          if not text then
            row.add(string.rep(" ", col_width), "Normal")
          else
            row.add(text, "Comment")
            row.pad(row.width + col_width - fmt.display_width(text))
          end
        elseif key == "author" then
          local chip = author_chip(data, settings)
          if not chip then
            row.add(string.rep(" ", col_width), "Normal")
          else
            row.add(" " .. chip.text .. " ", chip.hl)
            row.pad(row.width + col_width - chip.width)
          end
        elseif key == "date" then
          local text = date_text_for(data, width, settings)
          local text_w = fmt.display_width(text)
          if text_w == 0 then
            row.add(string.rep(" ", col_width), "Normal")
          else
            row.pad(row.width + col_width - text_w)
            row.add(text, "Comment")
          end
        end
      end
    end

    local function subject_text()
      local subject = data.subject or ""
      if subject == "" then
        return "[empty message]"
      end
      return subject
    end

    if columns.card then
      -- Two-line card: subject owns the first line, metadata the second.
      local row1 = new_row()
      row1.add(fold, "NonText")
      if data.is_merge then
        add_merge_badge(row1)
        row1.add(" ", "Normal")
      end
      local subject = fmt.truncate(subject_text(), math.max(0, width - 1 - row1.width))
      row1.add(subject, "Normal")
      if is_selected then
        row1.pad(width - 1)
      end

      local row2 = new_row()
      row2.add("  ", "Normal")
      local refs_w = add_refs(row2)
      if refs_w > 0 then
        row2.add("  ", "Normal")
      end
      local target_tail_start = width - 1 - columns.tail_width
      if row2.width < target_tail_start then
        row2.pad(target_tail_start)
      end
      if columns.tail_width > 0 then
        add_tail(row2)
      elseif is_selected then
        row2.pad(width - 1)
      end
      return { _rows = { row1.line, row2.line } }
    end

    if columns.narrow then
      -- Narrow single-line: fold, merge badge, refs, subject, compact date.
      local row = new_row()
      row.add(fold, "NonText")
      if data.is_merge then
        add_merge_badge(row)
        row.add(" ", "Normal")
      end
      local refs_w = add_refs(row)
      if refs_w > 0 then
        row.add(" ", "Normal")
      end
      local date_text = date_text_for(data, width, settings)
      local date_w = fmt.display_width(date_text)
      local date_reserve = date_w > 0 and (2 + date_w) or 0
      local subject_budget = math.max(0, width - 1 - row.width - date_reserve)
      local subject = fmt.truncate(subject_text(), subject_budget)
      row.add(subject, "Normal")
      if date_w > 0 then
        row.pad(width - 1 - date_w)
        row.add(date_text, "Comment")
      elseif is_selected then
        row.pad(width - 1)
      end
      return row.line
    end

    -- Medium/wide single-line: subject fills the space left of the right-
    -- anchored column grid; refs and merge chips sit inline before the subject.
    local row = new_row()
    row.add(fold, "NonText")
    if data.is_merge then
      add_merge_badge(row)
      row.add(" ", "Normal")
    end
    local refs_w = add_refs(row)
    if refs_w > 0 then
      row.add(" ", "Normal")
    end
    local target_tail_start = width - 1 - columns.tail_width
    local subject_budget = math.max(0, target_tail_start - row.width - 2)
    local subject = fmt.truncate(subject_text(), subject_budget)
    row.add(subject, "Normal")
    if columns.tail_width > 0 then
      if row.width < target_tail_start then
        row.pad(target_tail_start)
      end
      add_tail(row)
    elseif is_selected then
      row.pad(width - 1)
    end
    return row.line
  elseif data.type == "file" then
    -- File node format (diffview style):
    -- [tree char] [status] [icon] [path/]filename
    local is_selected = data.commit_hash == selected_commit and data.path == selected_file

    local selected_bg = nil
    if is_selected then
      local sel_hl = vim.api.nvim_get_hl(0, { name = "CodeDiffExplorerSelected", link = false })
      selected_bg = sel_hl.bg
    end

    local function get_hl(default)
      if not is_selected then
        return default or "Normal"
      end
      local base_hl_name = default or "Normal"
      local combined_name = "CodeDiffHistorySel_" .. base_hl_name:gsub("[^%w]", "_")
      local base_hl = vim.api.nvim_get_hl(0, { name = base_hl_name, link = false })
      local fg = base_hl.fg
      vim.api.nvim_set_hl(0, combined_name, { fg = fg, bg = selected_bg })
      return combined_name
    end

    -- Build tree line characters from indent_state (match explorer: 2-char per level)
    local indent_str = ""
    local indent_state = data.indent_state or {}
    for i, is_last in ipairs(indent_state) do
      if i == #indent_state then
        -- Current level - last item uses └, others use ├
        indent_str = indent_str .. (is_last and "└ " or "├ ")
      else
        -- Parent levels - use │ if parent wasn't last, space otherwise
        indent_str = indent_str .. (is_last and "  " or "│ ")
      end
    end
    line:append(indent_str, get_hl("Comment"))

    -- Status symbol
    line:append(data.status_symbol .. " ", get_hl(data.status_color))

    -- File icon
    if data.icon then
      line:append(data.icon .. " ", get_hl(data.icon_color))
    end

    -- In tree mode, just show filename; in list mode, show full path
    local filename
    if #indent_state > 1 then
      -- Tree mode: just filename
      filename = data.path:match("([^/]+)$") or data.path
      line:append(filename, get_hl("Normal"))
    else
      -- List mode: show full path with directory dimmed
      local full_path = data.path
      filename = full_path:match("([^/]+)$") or full_path
      local directory = full_path:sub(1, -(#filename + 2))
      if #directory > 0 then
        line:append(directory .. "/", get_hl("Comment"))
      end
      line:append(filename, get_hl("Normal"))
    end

    -- Pad with spaces to fill full line width when selected
    if is_selected and max_width then
      local current_len = fmt.display_width(line:content())
      if current_len < max_width then
        line:append(string.rep(" ", max_width - current_len), get_hl("Normal"))
      end
    end
  elseif data.type == "directory" then
    -- Directory node format (tree mode only):
    -- [tree chars] [folder icon] [name]
    local function get_hl(default)
      return default or "Normal"
    end

    -- Build tree line characters from indent_state (match explorer: 2-char per level)
    local indent_str = ""
    local indent_state = data.indent_state or {}
    for i, is_last in ipairs(indent_state) do
      if i == #indent_state then
        indent_str = indent_str .. (is_last and "└ " or "├ ")
      else
        indent_str = indent_str .. (is_last and "  " or "│ ")
      end
    end
    line:append(indent_str, get_hl("Comment"))

    -- Folder icon
    local explorer_config = config.options.explorer or {}
    local icons = explorer_config.icons or {}
    local is_expanded = node:is_expanded()
    local folder_icon = is_expanded and (icons.folder_open or "") or (icons.folder_closed or "")
    line:append(folder_icon .. " ", get_hl("Directory"))

    -- Directory name
    line:append(data.name, get_hl("Directory"))
  end

  return line
end

return M
