-- Commit row and title layout in the history panel. Exercises the real render
-- path (`prepare_node`) at different panel widths.
local nodes = require("codediff.ui.history.nodes")
local render = require("codediff.ui.history.render")
local fmt = require("codediff.ui.history.format")
local config = require("codediff.config")

local NOW = os.time()

local function make_node(overrides)
  local data = {
    type = "commit",
    hash = "abcdef0123456789abcdef0123456789abcdef01",
    short_hash = "abcdef01",
    author = "Jane Dev",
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
  return {
    data = data,
    is_expanded = function()
      return false
    end,
  }
end

local function render_row(overrides, width, single_file)
  local saved = config.options.history.date_format
  config.options.history.date_format = "%ar"
  local line = nodes.prepare_node(make_node(overrides), width, nil, nil, single_file or false)
  config.options.history.date_format = saved
  return line:content()
end

describe("history commit rows", function()
  it("shows the full metadata set on a wide panel", function()
    local content = render_row({}, 120)
    assert.is_not_nil(content:find("fix: something", 1, true))
    assert.is_not_nil(content:find("(main)", 1, true))
    assert.is_not_nil(content:find("abcdef01", 1, true))
    assert.is_not_nil(content:find("+12 -4", 1, true))
    assert.is_not_nil(content:find("3 files", 1, true))
    assert.is_not_nil(content:find("Jane Dev", 1, true))
    assert.is_not_nil(content:find("2 days ago", 1, true))
    assert.equals(119, fmt.display_width(content))
  end)

  it("keeps subject, hash and compact date on a 45-column panel", function()
    local content = render_row({}, 45)
    assert.is_not_nil(content:find("fix: something", 1, true))
    assert.is_not_nil(content:find("(main)", 1, true))
    assert.is_not_nil(content:find("abcdef01", 1, true))
    assert.is_not_nil(content:find("2d", 1, true))
    assert.is_nil(content:find("Jane Dev", 1, true), "author should be dropped first")
    assert.is_nil(content:find("3 files", 1, true))
    assert.is_nil(content:find("+12", 1, true))
    assert.equals(44, fmt.display_width(content))
  end)

  it("truncates a long subject with an ellipsis and never overflows", function()
    local content = render_row({ subject = string.rep("x", 120) }, 45)
    assert.is_not_nil(content:find("…", 1, true))
    assert.is_not_nil(content:find("2d", 1, true))
    assert.equals(44, fmt.display_width(content))
  end)

  it("survives a very narrow panel", function()
    local content = render_row({}, 20)
    assert.is_not_nil(content:find("fix: …", 1, true))
    assert.is_not_nil(content:find("2d", 1, true))
    assert.is_true(fmt.display_width(content) <= 19)
  end)

  it("marks merge commits", function()
    local content = render_row({
      is_merge = true,
      parents = { "1111111111111111", "2222222222222222" },
      subject = "Merge branch 'feature'",
    }, 80)
    local prefix = "▸ M "
    assert.is_true(content:sub(1, #prefix) == prefix, "merge badge should follow the fold marker: " .. content)
    assert.is_not_nil(content:find("Merge branch 'feature'", 1, true))
  end)

  it("compresses ref decorations with a +N suffix", function()
    local content = render_row({
      ref_names = "HEAD -> main, origin/main, feature/very-long-name",
    }, 80)
    assert.is_not_nil(content:find("(main, +2)", 1, true))
    assert.is_nil(content:find("origin/main", 1, true))
    assert.is_nil(content:find("feature/very-long-name", 1, true))
  end)

  it("omits the file count in single-file history", function()
    local content = render_row({}, 120, true)
    assert.is_nil(content:find("3 files", 1, true))
    assert.is_not_nil(content:find("+12 -4", 1, true))
  end)

  it("omits zero stats and zero file counts", function()
    local content = render_row({
      insertions = 0,
      deletions = 0,
      files_changed = 0,
      ref_names = nil,
    }, 120)
    assert.is_nil(content:find("+0", 1, true))
    assert.is_nil(content:find("0 files", 1, true))
    assert.is_nil(content:find("()", 1, true))
    assert.is_not_nil(content:find("fix: something", 1, true))
  end)

  it("honours a custom date_format", function()
    local saved = config.options.history.date_format
    config.options.history.date_format = "%Y/%m/%d"
    local content = nodes.prepare_node(make_node({}), 120, nil, nil, false):content()
    config.options.history.date_format = saved
    assert.is_not_nil(content:find(os.date("%Y/%m/%d", NOW - 2 * 86400), 1, true))
    assert.is_nil(content:find("2 days ago", 1, true))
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
end)
