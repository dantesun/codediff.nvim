-- Commit row, card row and title layout in the history panel. Exercises the
-- real render path (`prepare_node` + `compute_columns`) at several widths.
local nodes = require("codediff.ui.history.nodes")
local render = require("codediff.ui.history.render")
local fmt = require("codediff.ui.history.format")
local config = require("codediff.config")

local NOW = os.time()

local function make_data(overrides)
  local data = {
    type = "commit",
    hash = "abcdef0123456789abcdef0123456789abcdef01",
    short_hash = "abcdef01",
    author = "Jane Dev",
    author_email = "jane@example.com",
    date = NOW - 2 * 86400,
    date_relative = "2 days ago",
    subject = "fix: something",
    ref_names = "HEAD -> main",
    files_changed = 3,
    insertions = 12,
    deletions = 4,
    parents = { "1234567890abcdef1234567890abcdef12345678" },
    is_merge = false,
  }
  for key, value in pairs(overrides or {}) do
    data[key] = value
  end
  return data
end

local SECOND_AUTHOR = {
  author = "Rob Other",
  hash = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
  short_hash = "bbbbbbbb",
  subject = "second commit",
  ref_names = nil,
}

local function with_config(opts, fn)
  local history = config.options.history
  local saved = {
    row_style = history.row_style,
    icons = history.icons,
    date_format = history.date_format,
  }
  history.row_style = opts.row_style or "single"
  history.icons = opts.icons or "unicode"
  history.date_format = opts.date_format or "%ar"
  local ok, a, b = pcall(fn)
  history.row_style = saved.row_style
  history.icons = saved.icons
  history.date_format = saved.date_format
  if not ok then
    error(a)
  end
  return a, b
end

-- Render one commit row (or card rows). `columns_data` supplies the visible
-- commits used to compute shared column widths (and author uniqueness).
local function render_rows(overrides, width, opts)
  opts = opts or {}
  return with_config(opts, function()
    local data = make_data(overrides)
    local columns
    if opts.columns_data then
      columns = nodes.compute_columns(opts.columns_data, width, opts.single_file or false)
    end
    local node = {
      data = data,
      is_expanded = function()
        return false
      end,
    }
    local result = nodes.prepare_node(node, width, nil, nil, opts.single_file or false, columns)
    local lines = {}
    if result._rows then
      for _, row in ipairs(result._rows) do
        lines[#lines + 1] = row:content()
      end
    else
      lines[1] = result:content()
    end
    return lines
  end)
end

describe("history commit rows", function()
  it("shows the full metadata set on a wide panel", function()
    local rows = render_rows({}, 120, { columns_data = { make_data(), make_data(SECOND_AUTHOR) } })
    local content = rows[1]
    assert.is_not_nil(content:find("⎇ main", 1, true))
    assert.is_not_nil(content:find("fix: something", 1, true))
    assert.is_not_nil(content:find("abcdef01", 1, true))
    assert.is_not_nil(content:find("+12 -4", 1, true))
    assert.is_not_nil(content:find("▤3", 1, true))
    assert.is_not_nil(content:find("JD", 1, true))
    assert.is_not_nil(content:find("2 days ago", 1, true))
    assert.equals(119, fmt.display_width(content))
  end)

  it("omits the author column in a single-author repository", function()
    local rows = render_rows({}, 120, { columns_data = { make_data() } })
    assert.is_nil(rows[1]:find("JD", 1, true))
    assert.is_nil(rows[1]:find("Jane Dev", 1, true))
    assert.is_not_nil(rows[1]:find("fix: something", 1, true))
    assert.equals(119, fmt.display_width(rows[1]))
  end)

  it("keeps only refs, subject and compact date on a 45-column panel", function()
    local rows = render_rows({}, 45, { columns_data = { make_data(), make_data(SECOND_AUTHOR) } })
    local content = rows[1]
    assert.is_not_nil(content:find("fix: something", 1, true))
    assert.is_not_nil(content:find("⎇ main", 1, true))
    assert.is_not_nil(content:find("2d", 1, true))
    assert.is_nil(content:find("abcdef01", 1, true), "narrow panels drop the hash")
    assert.is_nil(content:find("Jane", 1, true))
    assert.is_nil(content:find("JD", 1, true))
    assert.is_nil(content:find("▤", 1, true))
    assert.is_nil(content:find("+12", 1, true))
    assert.equals(44, fmt.display_width(content))
  end)

  it("truncates a long subject with an ellipsis and never overflows", function()
    local rows = render_rows({ subject = string.rep("x", 120) }, 45, { columns_data = { make_data() } })
    assert.is_not_nil(rows[1]:find("…", 1, true))
    assert.is_not_nil(rows[1]:find("2d", 1, true))
    assert.equals(44, fmt.display_width(rows[1]))
  end)

  it("survives a very narrow panel", function()
    local rows = render_rows({}, 20, { columns_data = { make_data() } })
    assert.is_not_nil(rows[1]:find("…", 1, true))
    assert.is_true(fmt.display_width(rows[1]) <= 19)
  end)

  it("marks merge commits with the unicode merge badge", function()
    local rows = render_rows({
      is_merge = true,
      parents = { "1111111111111111", "2222222222222222" },
      subject = "Merge branch 'feature'",
    }, 80, { columns_data = { make_data() } })
    local content = rows[1]
    assert.equals("▸", vim.fn.strcharpart(content, 0, 1), "row should start with the fold marker: " .. content)
    assert.is_not_nil(content:find("⑂", 1, true))
    assert.is_not_nil(content:find("Merge branch 'feature'", 1, true))
    assert.equals(79, fmt.display_width(content))
  end)

  it("keeps the merge badge inside the width budget in a narrow panel", function()
    local rows = render_rows({
      is_merge = true,
      parents = { "1111111111111111", "2222222222222222" },
      subject = "Merge branch 'feature'",
    }, 45, { columns_data = { make_data() } })
    assert.is_not_nil(rows[1]:find("⑂", 1, true))
    assert.equals(44, fmt.display_width(rows[1]))
  end)

  it("aligns metadata columns across rows", function()
    local first = make_data()
    local second = make_data({
      hash = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
      short_hash = "bbbbbbbb",
      author = "Rob Other",
      subject = "another commit",
      ref_names = nil,
      insertions = 7,
      deletions = 1,
      files_changed = 2,
    })
    local columns = nodes.compute_columns({ first, second }, 120, false)
    local rows1 = with_config({}, function()
      return nodes.prepare_node({ data = first, is_expanded = function() return false end }, 120, nil, nil, false, columns):content()
    end)
    local rows2 = with_config({}, function()
      return nodes.prepare_node({ data = second, is_expanded = function() return false end }, 120, nil, nil, false, columns):content()
    end)
    assert.equals(119, fmt.display_width(rows1))
    assert.equals(119, fmt.display_width(rows2))
    assert.equals(rows1:find("abcdef01", 1, true), rows2:find("bbbbbbbb", 1, true), "hash column starts at the same offset")
    assert.equals(rows1:find("+12 -4", 1, true), rows2:find("+7 -1", 1, true), "stats column starts at the same offset")
  end)

  it("compresses extra ref decorations into a +N chip", function()
    local rows = render_rows({
      ref_names = "HEAD -> main, feature/very-long-branch-name, review/left",
    }, 60, { columns_data = { make_data() } })
    assert.is_not_nil(rows[1]:find("+2", 1, true))
    assert.is_nil(rows[1]:find("very-long", 1, true))
  end)

  it("supports emoji icons without breaking display width", function()
    local rows = render_rows({}, 120, {
      icons = "emoji",
      columns_data = { make_data(), make_data(SECOND_AUTHOR) },
    })
    local content = rows[1]
    assert.is_not_nil(content:find("🌿", 1, true))
    assert.is_not_nil(content:find("📄3", 1, true))
    assert.is_not_nil(content:find("👤JD", 1, true))
    assert.equals(119, fmt.display_width(content))
  end)

  it("supports icon-less mode with letter merge and f-suffixed file counts", function()
    local rows = render_rows({
      is_merge = true,
      parents = { "1111111111111111", "2222222222222222" },
    }, 120, {
      icons = "none",
      columns_data = { make_data(), make_data(SECOND_AUTHOR) },
    })
    local content = rows[1]
    assert.is_nil(content:find("⎇", 1, true))
    assert.is_nil(content:find("⑂", 1, true))
    assert.is_not_nil(content:find("M", 1, true))
    assert.is_not_nil(content:find("3f", 1, true))
    assert.equals(119, fmt.display_width(content))
  end)

  it("omits the file count in single-file history", function()
    local rows = render_rows({}, 120, {
      single_file = true,
      columns_data = { make_data() },
    })
    assert.is_nil(rows[1]:find("▤", 1, true))
    assert.is_not_nil(rows[1]:find("+12 -4", 1, true))
  end)

  it("omits zero stats and zero file counts", function()
    local rows = render_rows({
      insertions = 0,
      deletions = 0,
      files_changed = 0,
      ref_names = nil,
    }, 120, { columns_data = { make_data({ insertions = 0, deletions = 0, files_changed = 0, ref_names = nil }) } })
    assert.is_nil(rows[1]:find("+0", 1, true))
    assert.is_nil(rows[1]:find("▤0", 1, true))
    assert.is_not_nil(rows[1]:find("fix: something", 1, true))
  end)

  it("honours a custom date_format", function()
    local rows = render_rows({}, 120, {
      date_format = "%Y/%m/%d",
      columns_data = { make_data() },
    })
    assert.is_not_nil(rows[1]:find(os.date("%Y/%m/%d", NOW - 2 * 86400), 1, true))
    assert.is_nil(rows[1]:find("2 days ago", 1, true))
  end)
end)

describe("history card rows", function()
  it("puts the subject alone on line 1 and metadata on line 2", function()
    local rows = render_rows({}, 45, {
      row_style = "card",
      columns_data = { make_data(), make_data(SECOND_AUTHOR) },
    })
    assert.equals(2, #rows)
    assert.is_not_nil(rows[1]:find("fix: something", 1, true))
    assert.is_nil(rows[1]:find("abcdef01", 1, true))
    assert.is_nil(rows[1]:find("⎇ main", 1, true))
    assert.is_not_nil(rows[2]:find("⎇ main", 1, true))
    assert.is_not_nil(rows[2]:find("+12 -4", 1, true))
    assert.is_not_nil(rows[2]:find("▤3", 1, true))
    assert.is_not_nil(rows[2]:find("2d", 1, true))
    assert.is_nil(rows[2]:find("abcdef01", 1, true), "card narrow still drops the hash")
    assert.is_nil(rows[2]:find("Jane", 1, true))
    assert.equals(44, fmt.display_width(rows[2]))
  end)

  it("shows the full column grid on line 2 in a wide card", function()
    local rows = render_rows({}, 120, {
      row_style = "card",
      columns_data = { make_data(), make_data(SECOND_AUTHOR) },
    })
    assert.is_not_nil(rows[1]:find("fix: something", 1, true))
    assert.is_not_nil(rows[2]:find("abcdef01", 1, true))
    assert.is_not_nil(rows[2]:find("JD", 1, true))
    assert.is_not_nil(rows[2]:find("2 days ago", 1, true))
    assert.equals(119, fmt.display_width(rows[2]))
  end)

  it("keeps the merge badge on the subject line", function()
    local rows = render_rows({
      is_merge = true,
      parents = { "1111111111111111", "2222222222222222" },
      subject = "Merge branch 'topic'",
    }, 80, {
      row_style = "card",
      columns_data = { make_data() },
    })
    assert.is_not_nil(rows[1]:find("⑂", 1, true))
    assert.is_not_nil(rows[1]:find("Merge branch 'topic'", 1, true))
    assert.is_nil(rows[2]:find("⑂", 1, true))
  end)
end)

describe("history title", function()
  local commits = {
    {
      hash = "aaa",
      short_hash = "aaa",
      author = "Jane Dev",
      date = NOW,
      date_relative = "now",
      subject = "first",
      files_changed = 1,
      insertions = 1,
      deletions = 0,
    },
  }

  local function title_row(opts, width)
    local tree_nodes = render.build_tree_nodes(commits, "/repo", opts)
    return nodes.prepare_node(tree_nodes[1], width, nil, nil, false):content()
  end

  it("spells out the cap and hidden merges on a wide panel", function()
    local title = title_row({ limit = 100, merges_hidden = true }, 120)
    assert.is_not_nil(title:find("Commit History (1)", 1, true))
    assert.is_not_nil(title:find("merges hidden", 1, true))
    assert.is_nil(title:find("latest 100", 1, true), "cap only shown when reached")
  end)

  it("shows the cap when the commit count reaches the limit", function()
    local title = title_row({ limit = 1, merges_hidden = true }, 120)
    assert.is_not_nil(title:find("latest 1", 1, true))
  end)

  it("drops meta suffixes that do not fit rather than cutting them mid-word", function()
    local title = title_row({ limit = 100, merges_hidden = true }, 30)
    assert.is_not_nil(title:find("Commit History (1)", 1, true))
    assert.is_nil(title:find("merges hidden", 1, true))
    assert.is_true(fmt.display_width(title) <= 29)
  end)

  it("shows matched/total and keeps the active filter ahead of lower-priority meta", function()
    local title = title_row({ filter = "fix", total_commits = 5, merges_hidden = true }, 120)
    assert.is_not_nil(title:find("Commit History (1 of 5)", 1, true))
    assert.is_not_nil(title:find('filter "fix"', 1, true))
    assert.is_not_nil(title:find("merges hidden", 1, true))

    local narrow = title_row({ filter = "fix", total_commits = 5, merges_hidden = true }, 50)
    assert.is_not_nil(narrow:find('filter "fix"', 1, true))
    assert.is_nil(narrow:find("merges hidden", 1, true))
  end)

  it("renders a recovery hint when the filter matches nothing", function()
    local tree_nodes = render.build_tree_nodes({}, "/repo", { filter = "zzz", total_commits = 5 })
    assert.equals(2, #tree_nodes)
    assert.equals("info", tree_nodes[2].data.type)
    local line = nodes.prepare_node(tree_nodes[2], 120, nil, nil, false):content()
    assert.is_not_nil(line:find("No matching commits", 1, true))
    assert.is_not_nil(line:find("press /", 1, true))
    local narrow = nodes.prepare_node(tree_nodes[2], 28, nil, nil, false):content()
    assert.is_true(fmt.display_width(narrow) <= 27)
    assert.is_not_nil(narrow:find("…", 1, true))
  end)
end)
