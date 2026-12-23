-- The start of every Lua program in Idle Pro: runs the file, tells the app about errors, and feeds the debugger
local main = arg[1]
local ch_w, ch_r = assert(io.open("/.idle/ch", "w")), assert(io.open("/.idle/ch", "r"))
ch_r:setvbuf("no")
local debugging = os.getenv("IDLE_DEBUG") == "1"
local getinfo, getlocal, setlocal, getupvalue, setupvalue, sethook =
  debug.getinfo, debug.getlocal, debug.setlocal, debug.getupvalue, debug.setupvalue, debug.sethook
local type, tostring, pairs, next, rawget, load, pcall, exit, sub, format, gsub, concat, mtype =
  type, tostring, pairs, next, rawget, load, pcall, os.exit, string.sub, string.format, string.gsub, table.concat, math.type
local getmetatable = debug.getmetatable
local BOOT = "@/.idle/boot.lua"

local newarg = { [0] = main }
for i = 2, #arg do newarg[i - 1] = arg[i] end
arg = newarg
package.path = "./?.lua;./?/init.lua"
io.stdout:setvbuf("line")
-- a question written with io.write shows before the program waits for the answer
do
  local out, stdin, methods = io.stdout, io.stdin, getmetatable(io.stdout).__index
  local read, lines, fread = io.read, io.lines, methods.read
  io.read = function(...) out:flush() return read(...) end
  io.lines = function(...) out:flush() return lines(...) end
  methods.read = function(f, ...) if f == stdin then out:flush() end return fread(f, ...) end
end

local function json(v)
  local t = type(v)
  if t == "string" then
    return '"' .. gsub(v, '[%c"\\]', function(c) return format("\\u%04x", c:byte()) end) .. '"'
  elseif t == "table" then
    local out = {}
    if v[1] ~= nil or next(v) == nil then
      for i = 1, #v do out[i] = json(v[i]) end
      return "[" .. concat(out, ",") .. "]"
    end
    for k, x in pairs(v) do out[#out + 1] = json(k) .. ":" .. json(x) end
    return "{" .. concat(out, ",") .. "}"
  end
  return tostring(v)
end

local function send(kind, v) ch_w:write(kind, json(v), "\n"); ch_w:flush() end

-- a value as text, like you'd write it: {1, 2, name = "x"}
local function show(v, depth, seen)
  local t = type(v)
  if t == "string" then
    local s = #v > 300 and sub(v, 1, 300) .. "…" or v
    return '"' .. gsub(gsub(s, "\n", "\\n"), '"', '\\"') .. '"'
  end
  if t ~= "table" then return tostring(v) end
  local mt = getmetatable(v)
  if type(mt) == "table" and rawget(mt, "__tostring") then
    local ok, s = pcall(tostring, v)
    if ok then return s end
  end
  if seen[v] then return "{…}" end
  if depth > 3 then return "{…}" end
  seen[v] = true
  local out, n, last = {}, 0, 0
  while rawget(v, last + 1) ~= nil do
    last = last + 1
    if last > 50 then out[#out + 1] = "…"; break end
    out[#out + 1] = show(rawget(v, last), depth + 1, seen)
  end
  for k, x in next, v do
    if not (mtype(k) == "integer" and k >= 1 and k <= last) then
      n = n + 1
      if n > 50 then out[#out + 1] = "…"; break end
      local name = type(k) == "string" and k:match("^[%a_][%w_]*$") and k or "[" .. show(k, depth + 1, seen) .. "]"
      out[#out + 1] = name .. " = " .. show(x, depth + 1, seen)
    end
  end
  seen[v] = nil
  return "{" .. concat(out, ", ") .. "}"
end
local function kind(v) return mtype(v) or type(v) end

local builtin = {}
for k in next, _G do builtin[k] = true end

local function clean(src) return (gsub(sub(src, 2), "^%./", "")) end

-- level: the one of the paused function, seen from the caller of this function
local function snapshot(level, line)
  level = level + 1
  local inf = getinfo(level, "Snf")
  local names, locals = {}, {}
  local function add(name, v)
    if names[name] then locals[names[name]] = { name, kind(v), show(v, 1, {}) } return end
    locals[#locals + 1] = { name, kind(v), show(v, 1, {}) }
    names[name] = #locals
  end
  local i = 1
  while true do
    local n, v = getlocal(level, i)
    if not n then break end
    if sub(n, 1, 1) ~= "(" then add(n, v) end
    i = i + 1
  end
  i = 1
  while true do
    local n, v = getupvalue(inf.func, i)
    if not n then break end
    if n ~= "_ENV" and n ~= "" and not names[n] then add(n, v) end
    i = i + 1
  end
  local globals = {}
  for k, v in next, _G do
    if type(k) == "string" and not builtin[k] then globals[#globals + 1] = { k, kind(v), show(v, 1, {}) } end
  end
  table.sort(globals, function(a, b) return a[1] < b[1] end)
  local stack, depth, l = {}, 0, level
  while true do
    local f = getinfo(l, "Snl")
    if not f then break end
    if sub(f.source, 1, 1) == "@" and f.source ~= BOOT then
      depth = depth + 1
      if depth <= 100 then
        local name = f.what == "main" and "main chunk" or f.name or "function <line " .. f.linedefined .. ">"
        stack[depth] = { name, f.currentline, clean(f.source) }
      end
    end
    l = l + 1
  end
  return { file = clean(inf.source), line = line, func = stack[1] and stack[1][1] or "?", depth = depth, raw = l - level,
           locals = locals, globals = globals, stack = stack }
end

-- an expression (its value) or a statement, in the paused function: it sees and changes its variables
local function evaluate(level, line, src)
  level = level + 1
  local inf = getinfo(level, "f")
  local where, value = {}, {}
  local i = 1
  while true do
    local n, v = getupvalue(inf.func, i)
    if not n then break end
    where[n] = { "up", i }; value[n] = v
    i = i + 1
  end
  i = 1
  while true do
    local n, v = getlocal(level, i)
    if not n then break end
    if sub(n, 1, 1) ~= "(" then where[n] = { "local", i }; value[n] = v end
    i = i + 1
  end
  local env = setmetatable({}, {
    __index = function(_, k) if where[k] then return value[k] end return _G[k] end,
    __newindex = function(_, k, v) if where[k] then value[k] = v; where[k].set = true else _G[k] = v end end })
  local f, e = load("return " .. src, "=eval", "t", env)
  local statement = not f
  if not f then f, e = load(src, "=eval", "t", env) end
  if not f then send("V", { (gsub(e, "^eval:1: ", "")), true, false }) return end
  local r = table.pack(pcall(f))
  for _, w in pairs(where) do
    if w.set then
      if w[1] == "local" then for n, x in pairs(where) do if x == w then setlocal(level, w[2], value[n]) end end
      else for n, x in pairs(where) do if x == w then setupvalue(inf.func, w[2], value[n]) end end end
    end
  end
  if not r[1] then send("V", { (gsub(tostring(r[2]), "^eval:1: ", "")), true, false }) return end
  local out = {}
  for k = 2, r.n do out[#out + 1] = show(r[k], 1, {}) end
  send("V", { (statement and r.n == 1) and "" or concat(out, ", "), false, snapshot(level, line) })
end

-- fast: a long loop is running, only the lines of the breakpoints (or a return to the function being stepped) are told
local fast
local function hook(_, line)
  if fast and not fast.lines[line] and (fast.raw < 0 or getinfo(2 + fast.raw, "l")) then return end
  local src = getinfo(2, "S").source
  if sub(src, 1, 1) ~= "@" or src == BOOT then return end
  if fast and not (fast.lines[line] and fast.lines[line][clean(src)]) and (fast.raw < 0 or getinfo(2 + fast.raw, "l")) then return end
  fast = nil
  send("L", snapshot(2, line))
  while true do
    local r = ch_r:read("l")
    if not r or r == "go" then return end
    if sub(r, 1, 5) == "fast:" then
      local part = {}
      for p in r:gmatch("\t([^\t]*)") do part[#part + 1] = p end
      fast = { raw = tonumber(part[1]), lines = {} }
      for i = 2, #part, 2 do
        for n in part[i + 1]:gmatch("%d+") do
          n = math.tointeger(n)
          fast.lines[n] = fast.lines[n] or {}
          fast.lines[n][part[i]] = true
        end
      end
      return
    end
    if r == "stop" then io.stdout:flush() exit(0) end
    if sub(r, 1, 5) == "eval:" then
      sethook()                          -- the functions called by the expression aren't debugged
      evaluate(2, line, sub(r, 6))
      sethook(hook, "l")
    end
  end
end

if debugging then
  -- coroutines have their own hook
  local create, resume = coroutine.create, coroutine.resume
  coroutine.create = function(f) local co = create(f) sethook(co, hook, "l") return co end
  coroutine.wrap = function(f)
    local co = coroutine.create(f)
    return function(...)
      local r = table.pack(resume(co, ...))
      if not r[1] then error(r[2], 0) end
      return table.unpack(r, 2, r.n)
    end
  end
end

local function report(msg, trace)
  io.stdout:flush()
  io.stderr:write("lua: ", msg, "\n", trace or "")
  io.stderr:flush()
  local file, line, text = msg:match("^([^:\n]+):(%d+): (.*)$")
  if file then send("E", { (gsub(file, "^%./", "")), math.tointeger(line), text }) end
  exit(1)
end

local f, e = loadfile(main)
if not f then report(e) end
local ok, r = xpcall(function(...) if debugging then sethook(hook, "l") end return f(...) end, function(m)
  sethook()
  local mt = getmetatable(m)
  if type(m) ~= "string" then
    if mt and mt.__tostring then m = tostring(m) else m = "(error object is a " .. type(m) .. " value)" end
  end
  -- the traceback without the lines of this file
  local lines = {}
  for l in debug.traceback("", 2):gmatch("[^\n]+") do
    if not l:find("/.idle/boot.lua", 1, true) and not l:find("[C]: in function 'xpcall'", 1, true)
       and not l:find("^%s*%[C%]: in %?") and not l:find("(...tail calls...)", 1, true) then lines[#lines + 1] = l end
  end
  return { m, concat(lines, "\n") .. "\n" }
end, table.unpack(arg))
sethook()
if not ok then report(r[1], r[2]) end
io.stdout:flush()
exit(0, true)
