describe("ActivityWatch heartbeat payload and warnings", function()
  local client
  local connection
  local originals
  local requests
  local notifications
  local scheduled
  local now

  before_each(function()
    client = require("activity_watch.client")
    originals = {
      spawn = vim.uv.spawn,
      new_pipe = vim.uv.new_pipe,
      now = vim.uv.now,
      schedule = vim.schedule,
      notify = vim.notify,
    }
    requests, notifications, scheduled = {}, {}, {}
    now = 60001
    vim.uv.now = function()
      return now
    end
    vim.schedule = function(callback)
      table.insert(scheduled, callback)
    end
    vim.notify = function(message, level)
      table.insert(notifications, { message = message, level = level })
    end
    vim.uv.new_pipe = function()
      return {
        read_start = function(_, callback)
          callback(nil, "200")
        end,
      }
    end
    vim.uv.spawn = function(_, options)
      table.insert(requests, options.args)
      return {}
    end
    connection = client.new({
      hostname = "test-host",
      bucket_name = "test-bucket",
      host = "127.0.0.1",
      port = 5600,
      ssl = false,
      pulsetime = 30,
    })
    connection.connected = true
  end)

  after_each(function()
    vim.uv.spawn = originals.spawn
    vim.uv.new_pipe = originals.new_pipe
    vim.uv.now = originals.now
    vim.schedule = originals.schedule
    vim.notify = originals.notify
  end)

  local function payload()
    assert.equals(1, #requests)
    assert.equals(connection.heartbeat_url, requests[1][3])
    for index, argument in ipairs(requests[1]) do
      if argument == "--data-raw" then
        return vim.fn.json_decode(requests[1][index + 1])
      end
    end
    error("heartbeat request has no JSON body")
  end

  it("preserves Unicode and JSON-special characters in activity fields", function()
    local activity = {
      file = '/tmp/项目/"quoted"\\file.lua',
      project = "project\nsecond line",
      branch = "feature/é",
      language = "lua",
    }
    local before = os.date("!%Y-%m-%dT%H:%M:%SZ")
    client.heartbeat(connection, activity)
    local after = os.date("!%Y-%m-%dT%H:%M:%SZ")
    local body = payload()
    assert.are.same(activity, body.data)
    assert.equals(0, body.duration)
    assert.is_true(body.timestamp == before or body.timestamp == after)
    assert.equals(0, #scheduled)
  end)

  it("serializes missing activity fields as empty strings", function()
    client.heartbeat(connection, {})
    assert.are.same({ file = "", project = "", branch = "", language = "" }, payload().data)
  end)

  it("does not carry optional fields over from an earlier heartbeat", function()
    client.heartbeat(connection, { file = "first.lua", project = "old", branch = "main", language = "lua" })
    requests = {}
    client.heartbeat(connection, { file = "second.txt", language = "text" })
    assert.are.same({ file = "second.txt", project = "", branch = "", language = "text" }, payload().data)
  end)

  it("defers disconnected warnings and throttles them across repeated calls", function()
    connection.connected = false
    client.heartbeat(connection, {})
    assert.equals(0, #requests)
    assert.equals(0, #notifications)
    assert.equals(1, #scheduled)
    scheduled[1]()
    assert.are.same({
      message = "[activity-watch] Not connected. Use :AWStart to reconnect.",
      level = vim.log.levels.WARN,
    }, notifications[1])
    now = now + 30000
    client.heartbeat(connection, {})
    assert.equals(1, #scheduled)
    now = now + 30001
    client.heartbeat(connection, {})
    assert.equals(2, #scheduled)
    assert.equals(now, connection.last_error_notify)
    assert.equals(0, #requests)
  end)
end)
