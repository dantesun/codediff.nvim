-- Commit details popup: metadata/body retrieval and the K mapping on the
-- history panel.
local h = require("tests.support")
local lifecycle = require("codediff.ui.lifecycle")
local config = require("codediff.config")

h.ensure_plugin_loaded()

local function wait_for_history(timeout)
  local found
  local ok = vim.wait(timeout or 15000, function()
    for _, tp in ipairs(vim.api.nvim_list_tabpages()) do
      local session = lifecycle.get_session(tp)
      local view = session and session.panel and session.panel.view
      if view and view.tree and view.data and view.data.commits and #view.data.commits > 0 then
        found = view
        return true
      end
    end
    return false
  end, 50)
  return ok and found or nil
end

local function find_detail_window()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype == "codediff-history-detail" then
      return win, buf
    end
  end
  return nil
end

describe("history commit details", function()
  local repo, saved_cwd

  before_each(function()
    saved_cwd = vim.fn.getcwd()
    config.options = vim.deepcopy(config.defaults)
    require("codediff").setup({})
    repo = h.create_temp_git_repo()
    repo.write_file("a.txt", { "one" })
    repo.commit("base")
    repo.write_file("a.txt", { "two" })
    repo.write_file("added.txt", { "added" })
    repo.command({ "add", "-A" })
    repo.command({ "commit", "-m", "fix: add thing", "-m", "Body line one\nBody line two" })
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

  it("retrieves full commit metadata and body", function()
    local head = vim.trim(repo.command({ "rev-parse", "HEAD" }))
    local parent = vim.trim(repo.command({ "rev-parse", "HEAD^" }))
    local git = require("codediff.core.git")
    local detail, done = nil, false
    git.get_commit_detail(head, repo.dir, function(err, value)
      assert.is_nil(err)
      detail = value
      done = true
    end)
    assert.is_true(vim.wait(5000, function()
      return done
    end, 50))
    assert.equals(head, detail.hash)
    assert.equals("Test", detail.author)
    assert.equals("test@test.com", detail.author_email)
    assert.equals("fix: add thing", detail.subject)
    assert.equals("Body line one\nBody line two", detail.body)
    assert.same({ parent }, detail.parents)
    assert.is_false(detail.is_merge)
    assert.is_not_nil(detail.date)
  end)

  it("opens on K, shows message, metadata and files, and closes on q", function()
    vim.cmd("cd " .. vim.fn.fnameescape(repo.dir))
    vim.cmd("CodeDiff history")
    local history = wait_for_history()
    assert.is_not_nil(history, "history panel should open")

    local target
    for _, node in ipairs(history.tree:get_nodes()) do
      if node.data and node.data.type == "commit" and node.data.subject == "fix: add thing" then
        target = node
        break
      end
    end
    assert.is_not_nil(target, "newest commit node should exist")
    vim.api.nvim_set_current_win(history.winid)
    vim.api.nvim_win_set_cursor(history.winid, { target._line, 0 })
    vim.api.nvim_feedkeys("K", "x", false)

    local opened = vim.wait(10000, function()
      return find_detail_window() ~= nil
    end, 50)
    assert.is_true(opened, "K should open the commit details popup")
    local win, buf = find_detail_window()
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    local head = vim.trim(repo.command({ "rev-parse", "HEAD" }))
    local parent = vim.trim(repo.command({ "rev-parse", "HEAD^" }))
    assert.is_not_nil(text:find(head, 1, true), "full hash should be visible")
    assert.is_not_nil(text:find("Test <test@test.com>", 1, true))
    assert.is_not_nil(text:find("Body line one", 1, true))
    assert.is_not_nil(text:find("Body line two", 1, true))
    assert.is_not_nil(text:find(parent:sub(1, 7), 1, true))
    assert.is_not_nil(text:find("2 files changed, +2 -1", 1, true))
    assert.is_not_nil(text:find("  M  a.txt", 1, true))
    assert.is_not_nil(text:find("  A  added.txt", 1, true))

    vim.api.nvim_set_current_win(win)
    vim.api.nvim_feedkeys("y", "x", false)
    assert.equals(head, vim.fn.getreg('"'), "y should yank the full commit hash")

    vim.api.nvim_set_current_win(win)
    vim.api.nvim_feedkeys("q", "x", false)
    local closed = vim.wait(2000, function()
      return find_detail_window() == nil
    end, 50)
    assert.is_true(closed, "q should close the details popup")
  end)

  it("steps through adjacent commits with [ and ] in the detail popup", function()
    vim.cmd("cd " .. vim.fn.fnameescape(repo.dir))
    vim.cmd("CodeDiff history")
    local history = wait_for_history()
    assert.is_not_nil(history)
    local target
    for _, node in ipairs(history.tree:get_nodes()) do
      if node.data and node.data.type == "commit" and node.data.subject == "fix: add thing" then
        target = node
        break
      end
    end
    assert.is_not_nil(target)
    vim.api.nvim_set_current_win(history.winid)
    vim.api.nvim_win_set_cursor(history.winid, { target._line, 0 })
    vim.api.nvim_feedkeys("K", "x", false)
    assert.is_true(vim.wait(10000, function()
      return find_detail_window() ~= nil
    end, 50))

    local win, buf = find_detail_window()
    local function text()
      return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    end
    local head = vim.trim(repo.command({ "rev-parse", "HEAD" }))
    local parent = vim.trim(repo.command({ "rev-parse", "HEAD^" }))
    assert.is_not_nil(text():find("fix: add thing", 1, true))

    vim.api.nvim_set_current_win(win)
    vim.api.nvim_feedkeys("]", "x", false)
    assert.is_true(vim.wait(5000, function()
      return text():find(parent, 1, true) ~= nil and text():find("base", 1, true) ~= nil
    end, 50), "should move to the older commit:\n" .. text())
    assert.is_nil(text():find(head, 1, true))
    assert.is_nil(text():find("Body line one", 1, true))

    vim.api.nvim_set_current_win(win)
    vim.api.nvim_feedkeys("[", "x", false)
    assert.is_true(vim.wait(5000, function()
      return text():find(head, 1, true) ~= nil
    end, 50), "should return to the newer commit:\n" .. text())
    assert.is_not_nil(text():find("Body line one", 1, true))
  end)
end)
