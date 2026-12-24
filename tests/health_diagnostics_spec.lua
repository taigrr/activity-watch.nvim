describe("ActivityWatch health diagnostics", function()
  local original_health
  local original_has
  local original_executable
  local original_aw
  local messages
  local aw
  local health
  local supported
  local executables

  local function report(level, message, advice)
    table.insert(messages, { level = level, message = message, advice = advice })
  end

  local function diagnostic(level, message)
    for _, entry in ipairs(messages) do
      if entry.level == level and entry.message == message then
        return entry
      end
    end
  end

  before_each(function()
    original_health = vim.health
    original_has = vim.fn.has
    original_executable = vim.fn.executable
    original_aw = package.loaded["activity_watch"]
    messages = {}
    supported = true
    executables = { curl = true, git = true }
    aw = {
      _enabled = true,
      _client = { connected = false, bucket_name = "diagnostic-bucket" },
      config = { server = { host = "aw.example", port = 5601 } },
    }
    package.loaded["activity_watch"] = aw
    vim.health = {}
    for _, level in ipairs({ "start", "ok", "warn", "error", "info" }) do
      local report_level = level
      vim.health[level] = function(message, advice)
        report(report_level, message, advice)
      end
    end
    vim.fn.has = function(feature)
      assert.equals("nvim-0.9", feature)
      return supported and 1 or 0
    end
    vim.fn.executable = function(command)
      return executables[command] and 1 or 0
    end
    health = require("activity_watch.health")
  end)

  after_each(function()
    vim.health = original_health
    vim.fn.has = original_has
    vim.fn.executable = original_executable
    package.loaded["activity_watch"] = original_aw
  end)

  it("reports supported Neovim and available dependencies", function()
    health.check()

    assert.is_not_nil(diagnostic("ok", "Neovim >= 0.9"))
    assert.is_not_nil(diagnostic("ok", "curl found"))
    assert.is_not_nil(diagnostic("ok", "git found (branch tracking enabled)"))
    assert.is_nil(diagnostic("error", "curl not found"))
  end)

  it("explains how to recover from unsupported Neovim and missing curl", function()
    supported = false
    executables.curl = false
    health.check()

    assert.are.same({ "Upgrade Neovim to 0.9 or later" }, diagnostic("error", "Neovim >= 0.9 required").advice)
    assert.are.same({
      "curl is required for communicating with ActivityWatch",
      "Install curl via your package manager",
    }, diagnostic("error", "curl not found").advice)
    assert.is_nil(diagnostic("ok", "curl found"))
    assert.is_nil(diagnostic("ok", "Neovim >= 0.9"))
  end)

  it("treats missing optional git as informational", function()
    executables.git = false
    health.check()

    assert.is_not_nil(diagnostic("info", "git not found (branch tracking disabled)"))
    for _, entry in ipairs(messages) do
      assert.is_not.equals("error", entry.level)
    end
  end)

  it("reports configured server and reconnect advice without a bucket when disconnected", function()
    health.check()

    assert.are.same({
      "Ensure ActivityWatch is running",
      "Check server settings: host=aw.example, port=5601",
      "Run :AWStart to reconnect",
    }, diagnostic("warn", "Not connected to ActivityWatch server").advice)
    assert.is_nil(diagnostic("ok", "Connected to ActivityWatch server"))
    assert.is_nil(diagnostic("info", "  Bucket: diagnostic-bucket"))
  end)

  it("explains how to resume paused tracking without inventing context", function()
    aw._enabled = false
    health.check()

    assert.is_not_nil(diagnostic("info", "Tracking is paused. Run :AWStart to resume."))
    for _, entry in ipairs(messages) do
      assert.is_nil(entry.message:match("^  Project:"))
      assert.is_nil(entry.message:match("^  Branch:"))
    end
  end)

  it("stops state diagnostics when uninitialized but still checks dependencies", function()
    aw._client = nil
    aw._enabled = false
    aw._project = "stale-project"
    aw._branch = "stale-branch"
    executables.curl = false
    health.check()

    assert.are.same(
      { "Call require('activity_watch').setup({}) in your config" },
      diagnostic("warn", "Plugin not initialized").advice
    )
    assert.is_not_nil(diagnostic("error", "curl not found"))
    assert.equals("Plugin not initialized", messages[#messages].message)
    assert.is_nil(diagnostic("warn", "Not connected to ActivityWatch server"))
    assert.is_nil(diagnostic("info", "Tracking is paused. Run :AWStart to resume."))
    assert.is_nil(diagnostic("info", "  Project: stale-project"))
    assert.is_nil(diagnostic("info", "  Branch: stale-branch"))
  end)
end)
