-- Formatting of the history commit detail popup (pure, no windows).
local detail = require("codediff.ui.history.detail")

local FIXED_TS = 1737000000

local function make_detail(overrides)
  local value = {
    hash = "abcdef0123456789abcdef0123456789abcdef01",
    short_hash = "abcdef01",
    subject = "fix: something",
    ref_names = "HEAD -> main, tag: v1.0",
    author = "Jane Dev",
    author_email = "jane@example.com",
    date = FIXED_TS,
    date_relative = "2 days ago",
    committer_name = "Jane Dev",
    committer_email = "jane@example.com",
    commit_date = FIXED_TS,
    body = "first body line\nsecond body line",
    parents = { "1234567890abcdef1234567890abcdef12345678" },
    is_merge = false,
  }
  for key, value_ in pairs(overrides or {}) do
    value[key] = value_
  end
  return value
end

local FILES = {
  { path = "lua/main.lua", status = "M" },
  { path = "lua/new.lua", status = "A" },
  { path = "lua/renamed.lua", status = "R", old_path = "lua/old.lua" },
}

local function joined(lines)
  return table.concat(lines, "\n")
end

describe("history detail popup content", function()
  it("shows the full message, identity, date, parents and files", function()
    local lines, highlights = detail.build_lines(
      make_detail(),
      FILES,
      { files_changed = 3, insertions = 12, deletions = 4 }
    )
    local text = joined(lines)
    assert.equals("fix: something", lines[1])
    assert.is_not_nil(text:find("abcdef0123456789abcdef0123456789abcdef01", 1, true))
    assert.is_not_nil(text:find("HEAD -> main, tag: v1.0", 1, true))
    assert.is_not_nil(text:find("first body line", 1, true))
    assert.is_not_nil(text:find("second body line", 1, true))
    assert.is_not_nil(text:find("Jane Dev <jane@example.com>", 1, true))
    assert.is_not_nil(text:find(os.date("%Y-%m-%d %H:%M:%S", FIXED_TS), 1, true))
    assert.is_not_nil(text:find("(2 days ago)", 1, true))
    assert.is_not_nil(text:find("1234567", 1, true))
    assert.is_not_nil(text:find("3 files changed, +12 -4", 1, true))
    assert.is_not_nil(text:find("  M  lua/main.lua", 1, true))
    assert.is_not_nil(text:find("  A  lua/new.lua", 1, true))
    assert.is_not_nil(text:find("  R  lua/renamed.lua  (from lua/old.lua)", 1, true))
    assert.is_nil(text:find("Committer:", 1, true))
    assert.is_not_nil(highlights[1][1][3], "subject is highlighted")
    assert.equals("Title", highlights[1][1][3])
    local used_hl = {}
    for _, entries in ipairs(highlights) do
      for _, entry in ipairs(entries) do
        used_hl[entry[3]] = true
      end
    end
    assert.is_true(used_hl.DiagnosticOk, "insertions should be highlighted green")
    assert.is_true(used_hl.DiagnosticError, "deletions should be highlighted red")
  end)

  it("shows committer details only when the committer differs", function()
    local lines = detail.build_lines(
      make_detail({
        committer_name = "Release Bot",
        committer_email = "bot@example.com",
        commit_date = FIXED_TS + 3600,
      }),
      {},
      {}
    )
    local text = joined(lines)
    assert.is_not_nil(text:find("Committer:", 1, true))
    assert.is_not_nil(text:find("Release Bot <bot@example.com>", 1, true))
    assert.is_not_nil(text:find("CommitDate:", 1, true))
  end)

  it("marks merge commits and lists every parent", function()
    local lines = detail.build_lines(
      make_detail({
        parents = {
          "1111111111111111111111111111111111111111",
          "2222222222222222222222222222222222222222",
        },
        is_merge = true,
      }),
      {},
      {}
    )
    local text = joined(lines)
    assert.is_not_nil(text:find("1111111 2222222  (merge)", 1, true))
  end)

  it("handles body-less commits cleanly", function()
    local lines = detail.build_lines(make_detail({ body = "" }), {}, {})
    local text = joined(lines)
    assert.is_nil(text:find("\n\n\n", 1, true))
    assert.is_not_nil(text:find("Author:", 1, true))
  end)
end)
