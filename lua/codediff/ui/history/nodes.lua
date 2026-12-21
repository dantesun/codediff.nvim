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

-- Ref decoration colors: HEAD stands out, tags and ordinary refs follow.
local REF_HL = {
  head = "Special",
  tag = "Constant",
  branch = "String",
}

local function short_hash_of(data)
  if data.short_hash and #data.short_hash >= 8 then
    return data.short_hash
  end
  if data.hash and #data.hash >= 8 then
    return data.hash:sub(1, 8)
  end
  return data.short_hash or data.hash or ""
end

-- Build the "(refs)" prefix segments under a display-width budget.
-- Keeps whole refs in git order; when truncated appends "+N" for the rest.
-- Returns segments and their display width, or nil when there are no refs.
local function build_ref_segments(ref_names, budget)
  local refs = fmt.parse_refs(ref_names)
  if #refs == 0 then
    return nil, 0
  end

  local chosen, used = {}, 0
  for i, ref in ipairs(refs) do
    local extra = (#chosen > 0) and 2 or 0
    local width = fmt.display_width(ref.name)
    local rest = #refs - i
    local suffix_width = rest > 0 and fmt.display_width(string.format(", +%d", rest)) or 0
    -- 1 for "(" + 1 for ")" + 1 for the trailing space.
    if used + extra + width + suffix_width + 3 <= budget then
      chosen[#chosen + 1] = ref
      used = used + extra + width
    else
      break
    end
  end

  local omitted = #refs - #chosen
  if #chosen == 0 then
    local first = refs[1]
    local suffix_width = omitted > 1 and fmt.display_width(string.format(", +%d", omitted - 1)) or 0
    local room = math.max(1, budget - 3 - suffix_width)
    local name = fmt.truncate(first.name, room)
    chosen = { { name = name, kind = first.kind } }
    omitted = omitted - 1
    used = fmt.display_width(name)
  end

  local segs = { { "(", "NonText" } }
  for i, ref in ipairs(chosen) do
    if i > 1 then
      segs[#segs + 1] = { ", ", "NonText" }
    end
    segs[#segs + 1] = { ref.name, REF_HL[ref.kind] or "String" }
  end
  local suffix = omitted > 0 and string.format(", +%d", omitted) or ""
  if omitted > 0 then
    segs[#segs + 1] = { suffix, "NonText" }
  end
  segs[#segs + 1] = { ")", "NonText" }
  segs[#segs + 1] = { " ", "Normal" }
  local width = used + fmt.display_width(suffix) + 3
  return segs, width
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

-- Prepare node for rendering (format display)
-- Match diffview format: [fold] [file count] | [adds] [dels] | hash subject author, date
function M.prepare_node(node, max_width, selected_commit, selected_file, is_single_file_mode)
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
  elseif data.type == "commit" then
    -- Commit node: subject first, then right-aligned metadata that adapts to
    -- the panel width. Fold marker, merge badge and refs stay on the left.
    -- In single-file mode, highlight commit when hash matches (no file nodes exist)
    -- In multi-file mode, highlight commit only when no file is selected
    local width = math.max(tonumber(max_width) or 120, 8)
    local is_selected = data.hash == selected_commit and (is_single_file_mode or not selected_file)
    local is_expanded = node:is_expanded()

    -- Get selected background color once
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

    local line_width = 0
    local function add(text, hl)
      if not text or text == "" then
        return
      end
      line:append(text, get_hl(hl))
      line_width = line_width + fmt.display_width(text)
    end

    local function add_segments(segs)
      for _, seg in ipairs(segs) do
        add(seg[1], seg[2])
      end
    end

    -- Expand/collapse indicator
    add(is_expanded and "▾ " or "▸ ", "NonText")

    -- Merge badge
    if data.is_merge then
      add("M ", "Special")
    end

    -- Ref decorations (HEAD branch, tags, branches), compressed to budget
    local ref_budget = math.min(math.max(8, math.floor(width * 0.25)), 28)
    local ref_segs = build_ref_segments(data.ref_names, ref_budget)
    if ref_segs then
      add_segments(ref_segs)
    end

    local prefix_width = line_width

    -- Tail metadata items, ordered by how much they earn their horizontal
    -- space (date always kept, author dropped first).
    local date_format = (config.options.history and config.options.history.date_format) or "%ar"
    local date_text
    if date_format == "%ar" and width < 64 then
      date_text = fmt.compact_relative(data.date) or data.date_relative or ""
    else
      date_text = fmt.format_commit_date(data.date, data.date_relative, date_format)
    end

    local tail = {}
    if date_text ~= "" then
      tail[#tail + 1] = {
        key = "date",
        priority = 100,
        segs = { { date_text, "Comment" } },
        width = fmt.display_width(date_text),
      }
    end

    local hash_text = short_hash_of(data)
    if hash_text ~= "" then
      tail[#tail + 1] = {
        key = "hash",
        priority = 80,
        segs = { { hash_text, "Identifier" } },
        width = fmt.display_width(hash_text),
      }
    end

    local insertions, deletions = data.insertions or 0, data.deletions or 0
    local files_changed = data.files_changed or data.file_count or 0
    if insertions > 0 or deletions > 0 then
      local ins_text, del_text = "+" .. insertions, " -" .. deletions
      local stats_segs = { { ins_text, "DiagnosticOk" } }
      if deletions > 0 then
        stats_segs[#stats_segs + 1] = { del_text, "DiagnosticError" }
      end
      tail[#tail + 1] = {
        key = "stats",
        priority = 60,
        segs = stats_segs,
        width = fmt.display_width(ins_text) + (deletions > 0 and fmt.display_width(del_text) or 0),
      }
    end

    if not is_single_file_mode and not data.file_path and files_changed > 0 then
      local files_text = files_changed .. (files_changed == 1 and " file" or " files")
      tail[#tail + 1] = {
        key = "files",
        priority = 40,
        segs = { { files_text, "NonText" } },
        width = fmt.display_width(files_text),
      }
    end

    if data.author and data.author ~= "" then
      tail[#tail + 1] = {
        key = "author",
        priority = 20,
        segs = { { data.author, "Comment" } },
        width = fmt.display_width(data.author),
      }
    end

    local min_subject = math.min(24, math.max(4, math.floor(width * 0.45)))
    local available_tail = width - 1 - prefix_width - min_subject - 2
    local ranked = {}
    for _, item in ipairs(tail) do
      ranked[#ranked + 1] = item
    end
    table.sort(ranked, function(a, b)
      return a.priority > b.priority
    end)
    local chosen, total = {}, 0
    for _, item in ipairs(ranked) do
      local extra = total > 0 and 2 or 0
      if item.priority >= 100 or total + extra + item.width <= available_tail then
        chosen[item.key] = item
        total = total + extra + item.width
      end
    end

    -- Display order is fixed regardless of selection priority.
    local tail_items = {}
    for _, key in ipairs({ "hash", "stats", "files", "author", "date" }) do
      if chosen[key] then
        tail_items[#tail_items + 1] = chosen[key]
      end
    end

    local gap = total > 0 and 2 or 0
    local subject_budget = math.max(0, width - 1 - prefix_width - gap - total)
    local subject = data.subject or ""
    if subject == "" then
      subject = "[empty message]"
    end
    subject = fmt.truncate(subject, subject_budget)
    add(subject, "Normal")

    if #tail_items > 0 then
      local pad = width - 1 - (prefix_width + fmt.display_width(subject) + total)
      if pad < gap then
        pad = gap
      end
      add(string.rep(" ", pad), "Normal")
      for i, item in ipairs(tail_items) do
        if i > 1 then
          add("  ", "Normal")
        end
        add_segments(item.segs)
      end
    elseif is_selected then
      local pad = width - 1 - line_width
      if pad > 0 then
        add(string.rep(" ", pad), "Normal")
      end
    end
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
      local current_len = #line:content()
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
