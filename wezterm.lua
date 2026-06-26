-- WezTerm Config - Claude Code warm dark theme with session persistence
local wezterm = require 'wezterm'
local act = wezterm.action
local config = wezterm.config_builder()
local resurrect = wezterm.plugin.require('https://github.com/MLFlexer/resurrect.wezterm')

-- ==========================================================================
-- SESSION PERSISTENCE (Unix domain mux server)
-- ==========================================================================
config.unix_domains = { { name = 'unix' } }
config.default_gui_startup_args = { 'connect', 'unix' }
config.window_close_confirmation = 'NeverPrompt'

wezterm.on('mux-is-process-stateful', function()
  return false
end)

-- ==========================================================================
-- RESURRECT — saves session to disk, survives reboots + power outages
-- ==========================================================================
-- Auto-save every 15 minutes
resurrect.state_manager.periodic_save()

-- Track the active workspace in `current_state` so restore-on-startup
-- knows which workspace to reload. periodic_save does NOT do this itself.
wezterm.on('resurrect.state_manager.periodic_save.finished', function()
  local ws = wezterm.mux.get_active_workspace() or 'default'
  resurrect.state_manager.write_current_state(ws, 'workspace')
end)

-- After restore: in any idle-shell pane whose cwd has Claude Code session
-- files (~/.claude/projects/<cwd-with-slashes-as-dashes>/*.jsonl), send
-- `claude --dangerously-skip-permissions --continue`.
local function cwd_has_claude_sessions(path)
  if not path or path == '' then return false end
  local encoded = path:gsub('/', '-')
  local sessions_dir = os.getenv('HOME') .. '/.claude/projects/' .. encoded
  local quoted = "'" .. sessions_dir:gsub("'", "'\\''") .. "'"
  local f = io.popen('ls ' .. quoted .. '/*.jsonl 2>/dev/null | head -1')
  if not f then return false end
  local line = f:read('*line')
  f:close()
  return line ~= nil and line ~= ''
end

local function pane_cwd_path(pane)
  local cwd_uri = pane:get_current_working_dir()
  if not cwd_uri then return nil end
  if type(cwd_uri) == 'string' then
    return (cwd_uri:gsub('^file://[^/]*', ''))
  end
  return cwd_uri.file_path
end

local function is_idle_shell(pane)
  local proc = pane:get_foreground_process_name()
  if not proc or proc == '' then return false end
  local name = proc:match('([^/]+)$') or proc
  return name == 'zsh' or name == 'bash' or name == 'sh' or name == 'fish'
end

local function auto_resume_claude_in_panes()
  for _, mux_win in ipairs(wezterm.mux.all_windows()) do
    for _, tab in ipairs(mux_win:tabs()) do
      for _, pane in ipairs(tab:panes()) do
        if is_idle_shell(pane) then
          local cwd = pane_cwd_path(pane)
          if cwd and cwd_has_claude_sessions(cwd) then
            pane:send_text('claude --dangerously-skip-permissions --continue\r')
          end
        end
      end
    end
  end
end

-- Auto-restore on startup (when mux server isn't already running)
wezterm.on('gui-startup', function(cmd)
  resurrect.state_manager.resurrect_on_gui_startup()
  -- Give shells ~2s to spawn and emit OSC 7 before we probe cwd
  wezterm.time.call_after(2.0, auto_resume_claude_in_panes)
end)

-- ==========================================================================
-- WINDOW SIZE PERSISTENCE
-- ==========================================================================
local geo_file = os.getenv('HOME') .. '/.wezterm-geometry'

wezterm.on('window-resized', function(window, pane)
  local dims = window:get_dimensions()
  if not dims.is_full_screen then
    local f = io.open(geo_file, 'w')
    if f then
      f:write(string.format('%d\n%d\n', dims.pixel_width, dims.pixel_height))
      f:close()
    end
  end
end)

local size_restored = false
wezterm.on('window-config-reloaded', function(window, pane)
  if not size_restored then
    size_restored = true
    local f = io.open(geo_file, 'r')
    if f then
      local w = tonumber(f:read('*line'))
      local h = tonumber(f:read('*line'))
      f:close()
      if w and h then
        window:gui_window():set_inner_size(w, h)
      end
    end
  end
end)

-- ==========================================================================
-- FONT
-- ==========================================================================
config.font = wezterm.font('JetBrains Mono', { weight = 'Bold' })
config.font_size = 20.0
config.line_height = 1.3

-- ==========================================================================
-- WINDOW
-- ==========================================================================
config.window_decorations = 'RESIZE'
config.window_background_opacity = 1.0
config.window_padding = { left = 12, right = 12, top = 12, bottom = 12 }

-- ==========================================================================
-- TAB BAR
-- ==========================================================================
config.use_fancy_tab_bar = true
config.tab_bar_at_bottom = true
config.hide_tab_bar_if_only_one_tab = false
config.tab_max_width = 48
config.window_frame = {
  font = wezterm.font('JetBrains Mono', { weight = 'Bold' }),
  font_size = 20.0,
}

-- ==========================================================================
-- CLAUDE CODE WARM DARK THEME
-- ==========================================================================
config.colors = {
  foreground = '#00FF00',
  background = '#1C1917',
  cursor_bg = '#D97757',
  cursor_fg = '#1C1917',

  ansi = {
    '#292524', -- black
    '#EF5350', -- red
    '#81C784', -- green
    '#FFB74D', -- yellow
    '#64B5F6', -- blue
    '#CE93D8', -- magenta
    '#4DB6AC', -- cyan
    '#D6D3D1', -- white
  },
  brights = {
    '#78716C', -- bright black
    '#E57373', -- bright red
    '#A5D6A7', -- bright green
    '#FFD54F', -- bright yellow
    '#90CAF9', -- bright blue
    '#E1BEE7', -- bright magenta
    '#80CBC4', -- bright cyan
    '#F5E6D3', -- bright white
  },

  tab_bar = {
    background = '#1C1917',
    active_tab = {
      bg_color = '#292524',
      fg_color = '#D97757',
    },
    inactive_tab = {
      bg_color = '#1C1917',
      fg_color = '#78716C',
    },
    new_tab = {
      bg_color = '#1C1917',
      fg_color = '#D97757',
    },
  },
}

-- ==========================================================================
-- TAB TITLE SYSTEM (reads .wezterm/project.md per directory)
-- ==========================================================================
local function get_project_title(cwd)
  if not cwd or cwd == '' then return nil end
  local ok, file = pcall(io.open, cwd .. '/.wezterm/project.md', 'r')
  if ok and file then
    local first_line = file:read('*line')
    file:close()
    if first_line then
      local title = first_line:gsub('^#%s*', '')
      if title and #title > 0 then return title end
    end
  end
  return nil
end

local function get_project_color(cwd)
  if not cwd or cwd == '' then return nil end
  local ok, file = pcall(io.open, cwd .. '/.wezterm/project.md', 'r')
  if ok and file then
    file:read('*line')
    local second_line = file:read('*line')
    file:close()
    if second_line then
      local color = second_line:match('^#%x%x%x%x%x%x$')
      if color then return color end
    end
  end
  return nil
end

wezterm.on('format-tab-title', function(tab)
  local cwd_url = tab.active_pane.current_working_dir
  local title = nil
  local color = nil
  local default_color = '#D97757'

  if cwd_url then
    local path
    if type(cwd_url) == 'userdata' or type(cwd_url) == 'table' then
      path = cwd_url.file_path
    elseif type(cwd_url) == 'string' then
      path = cwd_url:gsub('^file://[^/]*', '')
    end
    if path then
      title = get_project_title(path)
      color = get_project_color(path)
    end
  end

  if not title or #title == 0 then
    if tab.tab_title and tab.tab_title ~= '' then
      title = tab.tab_title
    else
      local process = tab.active_pane.foreground_process_name
      if process and process ~= '' then
        local name = process:match('([^/]+)$')
        if name and name ~= '' then title = name end
      end
    end
    if not title or title == '' then title = 'Terminal' end
  end

  color = color or default_color

  if tab.is_active then
    return {
      { Foreground = { Color = color } },
      { Text = string.format(' \u{25cf} %s ', title) },
    }
  else
    return {
      { Foreground = { Color = color } },
      { Text = string.format('   %s ', title) },
    }
  end
end)

-- ==========================================================================
-- KEY BINDINGS
-- ==========================================================================
config.keys = {
  -- Claude Code multiline (CSI u sequence)
  { key = 'Enter', mods = 'SHIFT', action = act.SendString('\x1b[13;2u') },

  -- Tab navigation: CMD+1-9
  { key = '1', mods = 'CMD', action = act.ActivateTab(0) },
  { key = '2', mods = 'CMD', action = act.ActivateTab(1) },
  { key = '3', mods = 'CMD', action = act.ActivateTab(2) },
  { key = '4', mods = 'CMD', action = act.ActivateTab(3) },
  { key = '5', mods = 'CMD', action = act.ActivateTab(4) },
  { key = '6', mods = 'CMD', action = act.ActivateTab(5) },
  { key = '7', mods = 'CMD', action = act.ActivateTab(6) },
  { key = '8', mods = 'CMD', action = act.ActivateTab(7) },
  { key = '9', mods = 'CMD', action = act.ActivateTab(-1) },

  -- Relative tab navigation
  { key = 'h', mods = 'CMD|SHIFT', action = act.ActivateTabRelative(-1) },
  { key = 'l', mods = 'CMD|SHIFT', action = act.ActivateTabRelative(1) },

  -- Move tab left/right
  { key = 'LeftArrow',  mods = 'CMD|CTRL', action = act.MoveTabRelative(-1) },
  { key = 'RightArrow', mods = 'CMD|CTRL', action = act.MoveTabRelative(1) },

  -- Splits
  { key = 'd', mods = 'CMD', action = act.SplitHorizontal { domain = 'CurrentPaneDomain' } },
  { key = 'd', mods = 'CMD|SHIFT', action = act.SplitVertical { domain = 'CurrentPaneDomain' } },

  -- Navigate splits
  { key = 'LeftArrow',  mods = 'CMD|OPT', action = act.ActivatePaneDirection 'Left' },
  { key = 'RightArrow', mods = 'CMD|OPT', action = act.ActivatePaneDirection 'Right' },
  { key = 'UpArrow',    mods = 'CMD|OPT', action = act.ActivatePaneDirection 'Up' },
  { key = 'DownArrow',  mods = 'CMD|OPT', action = act.ActivatePaneDirection 'Down' },

  -- Session save/restore (resurrect)
  { key = 's', mods = 'CMD|SHIFT', action = wezterm.action_callback(function(win, pane)
    local state = resurrect.workspace_state.get_workspace_state()
    resurrect.state_manager.save_state(state)
    resurrect.state_manager.write_current_state(state.workspace, 'workspace')
    win:toast_notification('WezTerm', 'Session saved!', nil, 3000)
  end) },

  -- Utility
  { key = 'r', mods = 'CMD|SHIFT', action = act.ReloadConfiguration },
  { key = 'p', mods = 'CMD|SHIFT', action = act.ActivateCommandPalette },
  { key = 'f', mods = 'CMD|SHIFT', action = act.Search { CaseInSensitiveString = '' } },
}

return config
