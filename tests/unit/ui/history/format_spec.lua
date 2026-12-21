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
end)
