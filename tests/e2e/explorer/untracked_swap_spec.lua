-- Regression test: loading an untracked file preview must not raise E325 when
-- another Neovim instance is holding a swap file for the same path.
local h = require("tests.support")
h.ensure_plugin_loaded()

describe("untracked file with an existing swap file", function()
  local repo
  local lifecycle = require("codediff.ui.lifecycle")
  local child

  before_each(function()
    require("codediff").setup({})
    vim.opt.swapfile = true
    repo = h.create_temp_git_repo()
    repo.write_file("tracked.txt", { "hello world" })
    repo.git("add .")
    repo.git("commit -m initial")
    repo.write_file("untracked.txt", { "I am untracked" })
    vim.cmd("edit " .. repo.path("tracked.txt"))
  end)

  after_each(function()
    if child then
      pcall(child.kill, child, 15)
      pcall(child.wait, child, 2000)
      child = nil
    end
    vim.opt.swapfile = false
    h.close_extra_tabs()
    if repo then
      repo.cleanup()
    end
  end)

  local function find_untracked_line(explorer_buf)
    local function search()
      local lines = h.get_buffer_lines(explorer_buf)
      for i, line in ipairs(lines) do
        if line:find("untracked.txt", 1, true) then
          return i, lines
        end
      end
      return nil, lines
    end
    local line, lines = search()
    if line then
      return line
    end
    for i, l in ipairs(lines) do
      if l:find("ntracked") then
        vim.api.nvim_win_set_cursor(0, { i, 0 })
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "mx", false)
        vim.wait(500)
        break
      end
    end
    return (search())
  end

  it("loads an untracked file without E325 when another Neovim holds its swap", function()
    if vim.fn.has("win32") == 1 then
      pending("swap-file path/process handling is POSIX-only in this test")
    end
    local target = repo.path("untracked.txt")
    child = vim.system({ "nvim", "--headless", "--clean", "-u", "NONE", target, "-c", "sleep 10" }, { text = true }, function() end)
    local swap = vim.fn.stdpath("state") .. "/swap/" .. target:gsub("/", "%%") .. ".swp"
    assert.is_true(
      vim.wait(3000, function()
        return vim.fn.filereadable(swap) == 1
      end, 50),
      "child swap should exist: " .. swap
    )

    vim.cmd("CodeDiff")
    assert.is_true(h.wait_for_explorer(5000))
    assert.is_true(h.wait_for_diff_ready(5000))
    local explorer_win, explorer_buf = h.find_window_by_filetype("codediff-explorer")
    assert.is_not_nil(explorer_win)
    vim.api.nvim_set_current_win(explorer_win)
    local target_line = find_untracked_line(explorer_buf)
    assert.is_not_nil(target_line, "untracked.txt not found:\n" .. h.get_buffer_content(explorer_buf))
    vim.api.nvim_win_set_cursor(explorer_win, { target_line, 0 })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "mx", false)
    vim.wait(1000)

    local session = lifecycle.get_session(vim.api.nvim_get_current_tabpage())
    assert.is_not_nil(session)
    local bufnr = session.modified_bufnr
    assert.is_not_nil(bufnr, "modified buffer should be set")
    assert.is_true(vim.api.nvim_buf_is_loaded(bufnr), "untracked buffer should be loaded")
    assert.same({ "I am untracked" }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
    assert.is_false(vim.bo[bufnr].swapfile, "swapfile should be disabled for codediff-loaded buffer")
  end)
end)
