-- Pure display helpers behind the history panel: width-aware truncation,
-- ref-decoration parsing and compact relative dates.
local fmt = require("codediff.ui.history.format")

describe("history display formatting", function()
  describe("display_width and truncate", function()
    it("counts wide CJK glyphs as two cells", function()
      assert.equals(6, fmt.display_width("中文ab"))
      assert.equals(0, fmt.display_width(""))
      assert.equals(0, fmt.display_width(nil))
    end)

    it("keeps text that fits untouched", function()
      assert.equals("hello", fmt.truncate("hello", 10))
      assert.equals("hello", fmt.truncate("hello", 5))
    end)

    it("appends an ellipsis when truncating", function()
      assert.equals("1234…", fmt.truncate("123456789", 5))
      assert.equals("…", fmt.truncate("abc", 1))
      assert.equals("", fmt.truncate("abc", 0))
    end)

    it("never splits a wide glyph in half", function()
      assert.equals("中文…", fmt.truncate("中文中文", 5))
      assert.is_true(fmt.display_width(fmt.truncate("中文中文", 5)) <= 5)
    end)

    it("right-pads to a display width", function()
      assert.equals("中文 ", fmt.pad("中文", 5))
      assert.equals("abc", fmt.pad("abc", 2))
    end)
  end)

  describe("parse_refs", function()
    it("classifies HEAD branches, tags and plain refs", function()
      local refs = fmt.parse_refs("HEAD -> main, tag: v1.2, review/left")
      assert.same({
        { name = "main", kind = "head" },
        { name = "v1.2", kind = "tag" },
        { name = "review/left", kind = "branch" },
      }, refs)
    end)

    it("drops remote default-branch pointers like origin/HEAD", function()
      local refs = fmt.parse_refs("HEAD -> main, origin/main, origin/HEAD, upstream/HEAD")
      assert.same({
        { name = "main", kind = "head" },
        { name = "origin/main", kind = "branch" },
      }, refs)
    end)

    it("treats a detached HEAD as a head chip", function()
      assert.same({
        { name = "HEAD", kind = "head" },
        { name = "v1", kind = "tag" },
      }, fmt.parse_refs("HEAD, tag: v1"))
    end)

    it("returns an empty list for missing decorations", function()
      assert.same({}, fmt.parse_refs(nil))
      assert.same({}, fmt.parse_refs(""))
    end)
  end)

  describe("compact_relative", function()
    local now = 1700000000
    local function ago(seconds)
      return fmt.compact_relative(now - seconds, now)
    end

    it("uses the shortest useful unit", function()
      assert.equals("now", ago(10))
      assert.equals("5m", ago(5 * 60))
      assert.equals("3h", ago(3 * 3600))
      assert.equals("2d", ago(2 * 86400))
      assert.equals("1w", ago(10 * 86400))
      assert.equals("3mo", ago(90 * 86400))
      assert.equals("1y", ago(400 * 86400))
    end)

    it("returns nil without a timestamp", function()
      assert.is_nil(fmt.compact_relative(nil, now))
    end)
  end)

  describe("filter_commits", function()
    local commits = {
      {
        subject = "feat: add filter",
        author = "Jane Dev",
        author_email = "jane@example.com",
        hash = "aaa1111111111111",
        short_hash = "aaa11111",
        ref_names = "HEAD -> main",
      },
      {
        subject = "fix: history row",
        author = "Rob",
        author_email = "rob@example.com",
        hash = "bbb2222222222222",
        short_hash = "bbb22222",
        ref_names = "tag: v1.0",
      },
      {
        subject = "docs: readme",
        author = "Jane Dev",
        author_email = "jane@example.com",
        hash = "ccc3333333333333",
        short_hash = "ccc33333",
      },
    }

    it("returns all commits for an empty query", function()
      assert.equals(commits, fmt.filter_commits(commits, ""))
      assert.equals(commits, fmt.filter_commits(commits, "   "))
      assert.equals(commits, fmt.filter_commits(commits, nil))
    end)

    it("matches the subject case-insensitively", function()
      local rows = fmt.filter_commits(commits, "FIX")
      assert.equals(1, #rows)
      assert.equals("fix: history row", rows[1].subject)
    end)

    it("requires every whitespace-separated term", function()
      assert.equals(1, #fmt.filter_commits(commits, "jane feat"))
      assert.equals(0, #fmt.filter_commits(commits, "jane fix"))
    end)

    it("matches author, hash and ref decorations", function()
      assert.equals(2, #fmt.filter_commits(commits, "jane"))
      assert.equals(1, #fmt.filter_commits(commits, "bbb222"))
      assert.equals(1, #fmt.filter_commits(commits, "v1.0"))
      assert.equals(1, #fmt.filter_commits(commits, "head"))
    end)
  end)

  describe("icons and author chips", function()
    it("exposes unicode, emoji and none icon sets", function()
      assert.equals("⎇", fmt.icons("unicode").branch)
      assert.equals("⚑", fmt.icons("unicode").tag)
      assert.equals("⑂", fmt.icons("unicode").merge)
      assert.equals("▤", fmt.icons("unicode").files)
      assert.equals("🌿", fmt.icons("emoji").branch)
      assert.equals("📄", fmt.icons("emoji").files)
      assert.is_nil(fmt.icons("none").branch)
      assert.equals("⎇", fmt.icons("unknown").branch, "unknown modes fall back to unicode")
    end)

    it("builds two-letter author initials", function()
      assert.equals("JD", fmt.initials("Jane Dev"))
      assert.equals("AL", fmt.initials("Alice"))
      assert.equals("", fmt.initials(""))
      assert.equals("", fmt.initials(nil))
    end)

    it("assigns a deterministic 1..6 color slot", function()
      local slot = fmt.author_slot("Jane Dev")
      assert.is_true(slot >= 1 and slot <= 6)
      assert.equals(slot, fmt.author_slot("Jane Dev"))
      assert.equals(slot, fmt.author_slot("jane dev"))
    end)

    it("mixes a color toward a background", function()
      assert.equals(0x808080, fmt.mix_color(0xffffff, 0x000000, 0.5))
      assert.is_nil(fmt.mix_color(nil, 0x000000, 0.5))
    end)
  end)
end)
