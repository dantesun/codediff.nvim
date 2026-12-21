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
  local repo, saved_cwd, saved_columns

  before_each(function()
    saved_cwd = vim.fn.getcwd()
    saved_columns = vim.o.columns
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
    if saved_columns and vim.o.columns ~= saved_columns then
      vim.o.columns = saved_columns
    end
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
    local lines = vim.api.nvim_buf_get_lines(with_merges.bufnr, 0, -1, false)
    assert.is_nil(lines[1]:find("merges hidden", 1, true))
    local merge_row
    for _, line in ipairs(lines) do
      if line:find("Merge branch 'topic'", 1, true) then
        merge_row = line
        break
      end
    end
    assert.is_not_nil(merge_row, "merge commit row should be rendered:\n" .. panel_text(with_merges))
    assert.is_not_nil(merge_row:find("⑂", 1, true), "merge commit should carry the merge badge:\n" .. merge_row)
    assert.is_not_nil(merge_row:find("⎇ " .. main_branch, 1, true))
  end)

  it("keeps subject, refs and compact date in a narrow left panel", function()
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
    assert.is_nil(row:find(head:sub(1, 8), 1, true), "narrow panels remove the hash")
    assert.is_not_nil(row:find("⎇ " .. branch, 1, true))
    assert.is_not_nil(row:find(fmt.compact_relative(ts), 1, true))
    assert.is_nil(row:find("Test", 1, true), "author should be hidden in a narrow panel")
    assert.is_nil(row:find("▤", 1, true), "files count should be hidden in a narrow panel")
    assert.is_true(fmt.display_width(row) <= 44)
    local title_line = vim.api.nvim_buf_get_lines(history.bufnr, 0, 1, false)[1]
    assert.is_not_nil(title_line:find("merges hidden", 1, true))
  end)

  it("filters commits with / and keeps the filter across refreshes", function()
    vim.cmd("cd " .. vim.fn.fnameescape(repo.dir))
    vim.cmd("CodeDiff history")
    local history = wait_for_history()
    assert.is_not_nil(history)

    local function buffer_text()
      return table.concat(vim.api.nvim_buf_get_lines(history.bufnr, 0, -1, false), "\n")
    end

    local original_input = vim.fn.input
    vim.fn.input = function()
      return "base"
    end
    vim.api.nvim_set_current_win(history.winid)
    vim.api.nvim_feedkeys("/", "x", false)
    vim.fn.input = original_input

    local lines = vim.api.nvim_buf_get_lines(history.bufnr, 0, -1, false)
    assert.is_not_nil(lines[1]:find("Commit History (1 of 2)", 1, true))
    assert.is_not_nil(lines[1]:find('filter "base"', 1, true))
    local text = buffer_text()
    assert.is_not_nil(text:find("base commit", 1, true))
    assert.is_nil(text:find("fix: change a", 1, true))

    -- A refresh keeps the active filter.
    repo.write_file("b.txt", { "new" })
    repo.commit("base second")
    require("codediff.ui.refresh").request(history.tabpage, { full = true })
    assert.is_true(vim.wait(5000, function()
      return #history.data.commits == 3
    end, 50))
    assert.is_true(vim.wait(5000, function()
      return buffer_text():find("Commit History (2 of 3)", 1, true) ~= nil
    end, 50))
    assert.is_nil(buffer_text():find("fix: change a", 1, true))

    -- Empty input clears the filter.
    vim.fn.input = function()
      return ""
    end
    vim.api.nvim_set_current_win(history.winid)
    vim.api.nvim_feedkeys("/", "x", false)
    vim.fn.input = original_input
    lines = vim.api.nvim_buf_get_lines(history.bufnr, 0, -1, false)
    assert.is_not_nil(lines[1]:find("Commit History (3)", 1, true))
    assert.is_nil(lines[1]:find("filter", 1, true))
    assert.is_not_nil(buffer_text():find("fix: change a", 1, true))

    -- No matches shows a recovery hint.
    vim.fn.input = function()
      return "no-such-commit"
    end
    vim.api.nvim_set_current_win(history.winid)
    vim.api.nvim_feedkeys("/", "x", false)
    vim.fn.input = original_input
    lines = vim.api.nvim_buf_get_lines(history.bufnr, 0, -1, false)
    assert.is_not_nil(lines[1]:find("Commit History (0 of 3)", 1, true))
    assert.is_not_nil(buffer_text():find("No matching commits", 1, true))
  end)

  it("renders two-line cards and expands from the metadata line", function()
    require("codediff").setup({ history = { row_style = "card" } })
    vim.cmd("cd " .. vim.fn.fnameescape(repo.dir))
    vim.cmd("CodeDiff history")
    local history = wait_for_history()
    assert.is_not_nil(history)
    local lines = vim.api.nvim_buf_get_lines(history.bufnr, 0, -1, false)
    local branch = vim.trim(repo.command({ "branch", "--show-current" }))
    local head = vim.trim(repo.command({ "rev-parse", "HEAD" }))

    local newest, base
    for _, node in ipairs(history.tree:get_nodes()) do
      if node.data and node.data.type == "commit" then
        if node.data.subject == "fix: change a" then
          newest = node
        elseif node.data.subject == "base commit" then
          base = node
        end
      end
    end
    assert.is_not_nil(newest)
    assert.is_not_nil(base)
    local row1 = lines[newest._line]
    local row2 = lines[newest._line + 1]
    assert.is_not_nil(row1:find("fix: change a", 1, true))
    assert.is_nil(row1:find(head:sub(1, 8), 1, true), "card subject line should not carry metadata")
    assert.is_nil(row1:find("+1 -1", 1, true))
    assert.is_not_nil(row2:find("⎇ " .. branch, 1, true))
    assert.is_not_nil(row2:find(head:sub(1, 8), 1, true))
    assert.is_not_nil(row2:find("+1 -1", 1, true))
    assert.is_not_nil(row2:find("▤1", 1, true))
    assert.is_nil(row2:find("Test", 1, true), "medium card still hides the author")
    assert.equals(newest, history.tree:get_node(newest._line + 1), "metadata line maps to the commit node")

    assert.is_false(base:is_expanded())
    vim.api.nvim_set_current_win(history.winid)
    vim.api.nvim_win_set_cursor(history.winid, { base._line + 1, 0 })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert.is_true(vim.wait(5000, function()
      return base:is_expanded() and #base:get_child_ids() > 0
    end, 50), "selecting the metadata line should expand the commit")
  end)

  it("shows author initials only when there are multiple authors on a wide panel", function()
    repo.command({ "config", "user.name", "Jane Dev" })
    repo.command({ "config", "user.email", "jane@example.com" })
    repo.replace("a.txt", 1, "by jane")
    repo.commit("jane change")
    vim.o.columns = 120
    vim.cmd("cd " .. vim.fn.fnameescape(repo.dir))
    vim.cmd("CodeDiff history")
    local history = wait_for_history()
    assert.is_not_nil(history)
    local lines = vim.api.nvim_buf_get_lines(history.bufnr, 0, -1, false)
    local jane_row, base_row
    for _, line in ipairs(lines) do
      if line:find("jane change", 1, true) then
        jane_row = line
      elseif line:find("base commit", 1, true) then
        base_row = line
      end
    end
    assert.is_not_nil(jane_row)
    assert.is_not_nil(base_row)
    assert.is_not_nil(jane_row:find("JD", 1, true))
    assert.is_not_nil(base_row:find("TE", 1, true))
    assert.is_nil(jane_row:find("Jane Dev", 1, true), "wide rows use initials instead of full names")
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
