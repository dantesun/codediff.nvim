-- History panel display behavior with real Git data: adaptive commit rows,
-- title metadata, merge inclusion and the configured commit cap.
local h = require("tests.support")
local lifecycle = require("codediff.ui.lifecycle")
local config = require("codediff.config")

h.ensure_plugin_loaded()

local function wait_for_history(timeout)
  local found, tabpage
  local ok = vim.wait(timeout or 15000, function()
    for _, tp in ipairs(vim.api.nvim_list_tabpages()) do
      local session = lifecycle.get_session(tp)
      local view = session and session.panel and session.panel.view
      if view and view.tree and view.data and view.data.commits and #view.data.commits > 0 then
        found, tabpage = view, tp
        return true
      end
    end
    return false
  end, 50)
  return ok and found or nil, tabpage
end

local function panel_text(history)
  return table.concat(vim.api.nvim_buf_get_lines(history.bufnr, 0, -1, false), "\n")
end

describe("history panel display", function()
  local repo, saved_cwd

  before_each(function()
    saved_cwd = vim.fn.getcwd()
    config.options = vim.deepcopy(config.defaults)
    require("codediff").setup({})
    repo = h.create_temp_git_repo()
    repo.write_file("a.txt", { "base" })
    repo.commit("base commit")
    repo.replace("a.txt", 1, "changed")
    repo.commit("fix: change a")
  end)

  after_each(function()
    h.close_extra_tabs()
    if saved_cwd and vim.fn.isdirectory(saved_cwd) == 1 then
      pcall(vim.cmd, "cd " .. vim.fn.fnameescape(saved_cwd))
    end
    if repo then
      repo.cleanup()
    end
  end)

  it("puts the subject before metadata and describes the list in the title", function()
    vim.cmd("cd " .. vim.fn.fnameescape(repo.dir))
    vim.cmd("CodeDiff history")
    local history = wait_for_history()
    assert.is_not_nil(history, "history panel should open")

    local text = panel_text(history)
    local title_line = vim.api.nvim_buf_get_lines(history.bufnr, 0, 1, false)[1]
    assert.is_not_nil(title_line:find("Commit History (2)", 1, true))
    assert.is_not_nil(title_line:find("merges hidden", 1, true))

    local head = vim.trim(repo.command({ "rev-parse", "HEAD" }))
    local row
    for _, line in ipairs(vim.api.nvim_buf_get_lines(history.bufnr, 0, -1, false)) do
      if line:find("fix: change a", 1, true) then
        row = line
        break
      end
    end
    assert.is_not_nil(row, "newest commit row should contain its subject")
    local subject_at = row:find("fix: change a", 1, true)
    local hash_at = row:find(head:sub(1, 8), 1, true)
    assert.is_not_nil(hash_at, "row should include the short hash")
    assert.is_true(subject_at < hash_at, "subject should come before the hash: " .. row)
    assert.is_not_nil(text:find("base commit", 1, true))
  end)

  it("hides merge commits by default and includes them with show_merges", function()
    local main_branch = vim.trim(repo.command({ "branch", "--show-current" }))
    repo.command({ "checkout", "-b", "topic" })
    repo.write_file("topic.txt", { "topic work" })
    repo.commit("topic work")
    repo.command({ "checkout", main_branch })
    repo.write_file("main.txt", { "main work" })
    repo.commit("main work")
    repo.command({ "merge", "--no-ff", "topic", "-m", "Merge branch 'topic'" })

    vim.cmd("cd " .. vim.fn.fnameescape(repo.dir))
    vim.cmd("CodeDiff history")
    local history = wait_for_history()
    assert.is_not_nil(history)
    for _, commit in ipairs(history.data.commits) do
      assert.is_false(commit.is_merge == true, "merge commits should be hidden by default")
    end
    assert.is_nil(panel_text(history):find("Merge branch 'topic'", 1, true))

    h.close_extra_tabs()
    require("codediff").setup({ history = { show_merges = true } })
    vim.cmd("CodeDiff history")
    local with_merges = wait_for_history()
    assert.is_not_nil(with_merges)
    local merged = nil
    for _, commit in ipairs(with_merges.data.commits) do
      if commit.is_merge then
        merged = commit
        break
      end
    end
    assert.is_not_nil(merged, "show_merges should include the merge commit")
    assert.equals("Merge branch 'topic'", merged.subject)
    assert.equals(2, #merged.parents)
    local text = panel_text(with_merges)
    assert.is_nil(vim.api.nvim_buf_get_lines(with_merges.bufnr, 0, 1, false)[1]:find("merges hidden", 1, true))
    assert.is_not_nil(text:find("▸ M (main) Merge branch 'topic'", 1, true), "merge commit should carry the M badge:\n" .. text)
  end)

  it("keeps subject, refs, hash and compact date in a narrow left panel", function()
    require("codediff").setup({ history = { position = "left", width = 45 } })
    vim.cmd("cd " .. vim.fn.fnameescape(repo.dir))
    vim.cmd("CodeDiff history")
    local history = wait_for_history()
    assert.is_not_nil(history)
    local fmt = require("codediff.ui.history.format")
    local row
    for _, line in ipairs(vim.api.nvim_buf_get_lines(history.bufnr, 0, -1, false)) do
      if line:find("fix: change a", 1, true) then
        row = line
        break
      end
    end
    assert.is_not_nil(row, "commit row should contain the subject")
    local head = vim.trim(repo.command({ "rev-parse", "HEAD" }))
    local branch = vim.trim(repo.command({ "branch", "--show-current" }))
    local ts = tonumber(vim.trim(repo.command({ "show", "-s", "--format=%at", "HEAD" })))
    assert.is_not_nil(row:find(head:sub(1, 8), 1, true))
    assert.is_not_nil(row:find("(" .. branch .. ")", 1, true))
    assert.is_not_nil(row:find(fmt.compact_relative(ts), 1, true))
    assert.is_nil(row:find("Test", 1, true), "author should be hidden in a narrow panel")
    assert.is_true(fmt.display_width(row) <= 44)
    local title_line = vim.api.nvim_buf_get_lines(history.bufnr, 0, 1, false)[1]
    assert.is_not_nil(title_line:find("merges hidden", 1, true))
  end)

  it("honours history.limit and shows the cap in the title", function()
    require("codediff").setup({ history = { limit = 1 } })
    vim.cmd("cd " .. vim.fn.fnameescape(repo.dir))
    vim.cmd("CodeDiff history")
    local history = wait_for_history()
    assert.is_not_nil(history)
    assert.equals(1, #history.data.commits)
    local title_line = vim.api.nvim_buf_get_lines(history.bufnr, 0, 1, false)[1]
    assert.is_not_nil(title_line:find("latest 1", 1, true))
  end)
end)
