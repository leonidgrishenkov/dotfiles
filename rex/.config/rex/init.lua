-- Container panes
--
-- When the focused pane is running `docker exec ... CONTAINER ...`, Cmd+D,
-- Shift+Cmd+D and Cmd+T open another `docker exec -it CONTAINER fish -l`, in the
-- directory you are in inside the container. In any other pane those keys do what
-- they normally do. It doesn't matter how the pane was opened.
--
-- "Open Docker Shell" in the command palette, or `rex do docker_shell
-- [container=NAME]`, opens a new container tab from anywhere.

local DEFAULT_CONTAINER = "devcr"
local TERMINAL = "com.superlogical.terminal"

-- `docker exec` options that take a value as the next word.
local VALUE_FLAGS = {
  ["-e"] = true, ["--env"] = true, ["--env-file"] = true,
  ["-u"] = true, ["--user"] = true,
  ["-w"] = true, ["--workdir"] = true,
  ["--detach-keys"] = true,
}

-- The container named in a `docker [...] exec [OPTIONS] CONTAINER ...` command line.
local function exec_container(cmdline)
  local words = {}
  for w in cmdline:gmatch("%S+") do words[#words + 1] = w end
  local i = 2
  while i <= #words and words[i] ~= "exec" do i = i + 1 end
  i = i + 1
  while i <= #words do
    local w = words[i]
    if w:sub(1, 1) ~= "-" then return w end
    i = i + (VALUE_FLAGS[w] and 2 or 1)
  end
  return nil
end

-- The path of a file:// URL, percent-decoded.
local function url_path(url)
  local path = url:match("^file://[^/]*(/.*)$")
  if path == nil then return nil end
  return (path:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- For a pane running `docker exec`, returns the container and the directory the
-- shell inside it last reported. Returns nil for any other pane.
local function detect(block_id)
  if block_id == nil then return nil end
  local b = rex.block(block_id, TERMINAL)
  if b == nil then return nil end
  local p = b:process{}
  local fg = p and p.foreground
  if fg == nil or fg.name ~= "docker" then return nil end

  local r = rex.exec({ "ps", "-ww", "-o", "args=", "-p", tostring(fg.pid) }, { timeout = 5 })
  if r == nil or not r.ok then return nil end
  local container = exec_container(r.stdout)
  if container == nil then return nil end

  -- Only trust a directory reported while docker was in the foreground, so a
  -- stale Mac path from before `docker exec` started is never used.
  local dir
  local w = b:pwd{}
  if w and w.pwd and w.owner and w.owner.pid == fg.pid then dir = url_path(w.pwd) end
  return container, dir
end

local function safe_detect(block_id)
  local ok, container, dir = pcall(detect, block_id)
  if ok then return container, dir end
  rex.log("warn", "container detection failed: " .. tostring(container))
  return nil
end

local function container_layout(container, dir)
  local cmd = { "docker", "exec", "-it" }
  if dir then
    cmd[#cmd + 1] = "-w"
    cmd[#cmd + 1] = dir
  end
  cmd[#cmd + 1] = container
  cmd[#cmd + 1] = "fish"
  cmd[#cmd + 1] = "-l"
  return rex.layout.block{
    flavor  = TERMINAL .. ".shell",
    options = { command = cmd },
  }
end

local function open_tab(container, dir)
  local _, err = rex.session.new_window{ layout = container_layout(container, dir), focus = true }
  if err ~= nil then error(err, 0) end
end

local function open_split(ctx, container, dir, direction)
  local _, err = rex.session.new_split{
    anchor_id = ctx.block_id,
    direction = direction,
    side      = "after",
    focus     = true,
    layout    = container_layout(container, dir),
  }
  if err ~= nil then error(err, 0) end
end

rex.action{
  name     = "docker_shell",
  title    = "Open Docker Shell",
  category = "Docker",
  keywords = "docker container exec " .. DEFAULT_CONTAINER,
  args     = { container = "string?" },
  run      = function(ctx, args)
    open_tab(args.container or DEFAULT_CONTAINER)
  end,
}

rex.action{
  name     = "docker_split_right",
  title    = "Split Pane Right (Container Aware)",
  category = "Docker",
  run      = function(ctx, args)
    local container, dir = safe_detect(ctx.block_id)
    if container then
      open_split(ctx, container, dir, "horizontal")
    else
      rex.client.queue("pane.split.right")
    end
  end,
}

rex.action{
  name     = "docker_split_down",
  title    = "Split Pane Down (Container Aware)",
  category = "Docker",
  run      = function(ctx, args)
    local container, dir = safe_detect(ctx.block_id)
    if container then
      open_split(ctx, container, dir, "vertical")
    else
      rex.client.queue("pane.split.down")
    end
  end,
}

rex.action{
  name     = "docker_new_tab",
  title    = "New Tab (Container Aware)",
  category = "Docker",
  run      = function(ctx, args)
    local container, dir = safe_detect(ctx.block_id)
    if container then
      open_tab(container, dir)
    else
      rex.client.queue("client.tab.new")
    end
  end,
}

rex.bind("cmd+d", "docker_split_right")
rex.bind("shift+cmd+d", "docker_split_down")
rex.bind("cmd+t", "docker_new_tab")
