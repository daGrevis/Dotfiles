-- Part of https://dagrev.is/Dotfiles

-- Based on kickstart.nvim as of 5bdde24

-- If you experience any errors, start with running `:checkhealth`.

local function close_all_floating_windows()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative == 'win' then
      vim.api.nvim_win_close(win, false)
    end
  end
end

-- Vim has this abstract button called Leader. Sets Leader to Space.
-- This means that <leader>w mapping can be invoked by pressing <Space>w.
vim.g.mapleader = ' '
vim.g.maplocalleader = ' '

-- Show absolute line number or current line, but relative number everywhere else.
-- This makes it easy to jump to a specific line by doing something like 10j or 17k.
vim.opt.number = true
vim.opt.relativenumber = true

-- Default to 2 spaces for indentation.
vim.opt.tabstop = 2
vim.opt.softtabstop = 2
vim.opt.shiftwidth = 2
vim.opt.expandtab = true

-- Enables mouse mode support.
-- Sometimes useful for scrolling, resizing splits and selecting something.
vim.opt.mouse = 'a'

-- The right mouse button should extend the selection, NOT open up select dialog.
vim.opt.mousemodel = 'extend'

-- Don't show the mode, since it's already in the status line
vim.opt.showmode = false

-- Don't show startup message.
vim.opt.shortmess:append 'I'

-- Don't show ins-completion-menu messages.
vim.opt.shortmess:append 'c'

-- Do create undo files.
vim.opt.undofile = true

-- Do NOT create swap files.
vim.opt.swapfile = false

-- Ignore case when all characters are in lower case.
vim.opt.ignorecase = true
vim.opt.smartcase = true

-- Match globally (avoid /g in s/foo/bar/g).
vim.opt.gdefault = true

-- Keep signcolumn on by default
vim.opt.signcolumn = 'yes'

-- Decrease update time
vim.opt.updatetime = 250

-- Decrease mapped sequence wait time
vim.opt.timeoutlen = 300

-- Configure how new splits should be opened
vim.opt.splitright = true
vim.opt.splitbelow = true

-- Sets replacements for certain characters like tabs and trailing spaces.
vim.opt.list = true
vim.opt.listchars = { tab = '» ', trail = '·', nbsp = '␣' }

-- Adds - to the list of keyword characters. Used for w and * mapping among other things.
vim.opt.iskeyword:append '-'

-- Preview substitutions live, as you type!
vim.opt.inccommand = 'split'

-- Show which line your cursor is on.
-- Helps finding the cursor.
vim.opt.cursorline = true

-- Minimal number of screen lines to keep above and below the cursor.
-- Keeps cursor at the center region of screen.
vim.opt.scrolloff = 25

-- Folds start open. A closed fold shows its first line and then the line count.
vim.opt.foldlevel = 99
vim.opt.foldtext = 'v:lua.fold_text()'
-- Fold column only in windows with folds, and it marks only the first line of each fold.
vim.opt.foldcolumn = 'auto:1'
vim.opt.fillchars = { fold = ' ', foldopen = '▾', foldclose = '▸', foldsep = ' ', foldinner = ' ' }

function _G.fold_text()
  local line = vim.fn.getline(vim.v.foldstart)
  local hl = vim.bo.filetype == 'markdown' and line:match '^#+%s' and 'FoldedHeading' or 'FoldedText'
  return { { line, hl }, { '    ' .. (vim.v.foldend - vim.v.foldstart + 1) .. ' lines', 'FoldedText' } }
end

-- Dimmed fold colors (closed folds and fold column): the heading and fold colors mixed halfway into the fold background.
vim.api.nvim_create_autocmd('ColorScheme', {
  callback = function()
    local bg = vim.api.nvim_get_hl(0, { name = 'Folded', link = false }).bg
    local function dim(name)
      local fg = vim.api.nvim_get_hl(0, { name = name, link = false }).fg
      if not (fg and bg) then
        return fg
      end
      local mixed = 0
      for _, shift in ipairs { 0x10000, 0x100, 1 } do
        mixed = mixed + math.floor((math.floor(fg / shift) % 256 + math.floor(bg / shift) % 256) / 2) * shift
      end
      return mixed
    end
    vim.api.nvim_set_hl(0, 'FoldedHeading', { fg = dim 'Title', bg = bg, bold = true })
    vim.api.nvim_set_hl(0, 'FoldedText', { fg = dim 'Folded', bg = bg })
    vim.api.nvim_set_hl(0, 'FoldColumn', { fg = dim 'Folded' })
  end,
})

-- Closed folds stay closed after a reload or a restart. Each one is saved by the text of its first line,
-- so a fold opens again only when that line changes. Manual and diff folds are not saved.
local closed_folds_path = vim.fn.stdpath 'state' .. '/closed-folds.json'

local function read_closed_folds()
  local ok, closed_folds = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(closed_folds_path), '\n'))
  end)
  return ok and closed_folds or {}
end

local function save_closed_folds(buf)
  -- A window in any tab page, because Neovim can quit from another tab page.
  local win = vim.fn.win_findbuf(buf)[1] or -1
  local path = vim.api.nvim_buf_get_name(buf)
  if win == -1 or path == '' or vim.bo[buf].buftype ~= '' or not vim.b[buf].closed_folds_restored then
    return
  end
  if vim.wo[win].foldmethod == 'manual' or vim.wo[win].diff then
    return
  end
  local lines = {}
  vim.api.nvim_win_call(win, function()
    local view = vim.fn.winsaveview()
    -- Open each closed fold to find the closed folds inside it, then close them all again.
    local lnums = {}
    local lnum = 1
    while lnum <= vim.fn.line '$' do
      if vim.fn.foldclosed(lnum) == lnum then
        table.insert(lnums, lnum)
        vim.cmd(lnum .. 'foldopen')
      else
        lnum = lnum + 1
      end
    end
    for i = #lnums, 1, -1 do
      vim.cmd(lnums[i] .. 'foldclose')
      table.insert(lines, vim.fn.getline(lnums[i]))
    end
    vim.fn.winrestview(view)
  end)
  local closed_folds = read_closed_folds()
  closed_folds[path] = #lines > 0 and lines or nil
  vim.fn.writefile({ vim.json.encode(closed_folds) }, closed_folds_path)
end

local function restore_closed_folds(buf)
  -- A window in any tab page, because a session or 'nvim -p' opens buffers in other tab pages.
  local win = vim.fn.win_findbuf(buf)[1] or -1
  -- A buffer loaded without a window (for example, by bufload()) waits for its window.
  if win == -1 then
    return
  end
  local lines = read_closed_folds()[vim.api.nvim_buf_get_name(buf)]
  if vim.wo[win].foldmethod == 'manual' or vim.wo[win].diff then
    vim.b[buf].closed_folds_restored = true
    return
  end
  -- A session file can set an old 'foldlevel' that closes all folds, so open them all first.
  vim.wo[win].foldlevel = 99
  if not lines then
    vim.b[buf].closed_folds_restored = true
    return
  end
  local closed = {}
  for _, line in ipairs(lines) do
    closed[line] = true
  end
  local function restore()
    if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf then
      return
    end
    vim.api.nvim_win_call(win, function()
      vim.cmd 'normal! zX'
      -- From the bottom up, so that the folds inside a fold close before it.
      for lnum = vim.fn.line '$', 1, -1 do
        if closed[vim.fn.getline(lnum)] then
          vim.cmd('silent! ' .. lnum .. 'foldclose')
          -- The line is not the first line of a fold, so open the fold again.
          if vim.fn.foldclosed(lnum) ~= lnum then
            vim.cmd('silent! ' .. lnum .. 'foldopen')
          end
        end
      end
    end)
    vim.b[buf].closed_folds_restored = true
  end
  -- Treesitter can compute the folds later, so wait for the parse.
  local parser = vim.treesitter.get_parser(buf, nil, { error = false })
  if parser and vim.wo[win].foldexpr:find 'treesitter' then
    parser:parse(nil, function(err)
      if not err then
        vim.schedule(restore)
      end
    end)
  else
    restore()
  end
end

-- BufWinEnter does not come after an 'autoread' reload. Neovim keeps the folds then.
vim.api.nvim_create_autocmd('BufWinEnter', {
  callback = function(args)
    if vim.b[args.buf].closed_folds_restored then
      return
    end
    -- Wait for the session file, which can open and close folds by line number.
    vim.schedule(function()
      if vim.api.nvim_buf_is_valid(args.buf) then
        restore_closed_folds(args.buf)
      end
    end)
  end,
})

vim.api.nvim_create_autocmd({ 'BufWinLeave', 'BufUnload', 'FocusLost' }, {
  callback = function(args)
    save_closed_folds(args.buf)
    if args.event == 'BufUnload' then
      vim.b[args.buf].closed_folds_restored = false
    end
  end,
})

vim.keymap.set('n', '<C-c>', function()
  close_all_floating_windows()
end)

vim.keymap.set('n', '<C-l>', function()
  vim.cmd 'nohlsearch'
  close_all_floating_windows()
end)

vim.keymap.set('n', '<leader>d', vim.diagnostic.setloclist, { desc = 'Open diagnostic [Q]uickfix list' })

-- Go to prev/next diagnostic.
vim.keymap.set('n', '[l', function()
  vim.diagnostic.goto_prev()
end)
vim.keymap.set('n', ']l', function()
  vim.diagnostic.goto_next()
end)
-- Go to prev/next error.
vim.keymap.set('n', '[L', function()
  vim.diagnostic.goto_prev { severity = vim.diagnostic.severity.ERROR }
end)
vim.keymap.set('n', ']L', function()
  vim.diagnostic.goto_next { severity = vim.diagnostic.severity.ERROR }
end)

-- Move to start of line with H.
vim.keymap.set({ 'n', 'v' }, 'H', '^')
-- Move to end of line with L.
vim.keymap.set({ 'n', 'v' }, 'L', '$')

-- Just like regular * and #, but doesn't move.
-- TODO: Add this to visual mode.
vim.keymap.set('n', '*', 'g*N')
vim.keymap.set('n', '#', 'g#N')

-- Just like regular ~, but doesn't move.
vim.keymap.set('n', '~', function()
  vim.api.nvim_feedkeys('~', 'n', true)
  -- Move one character left if we are not on the last character of current line.
  if #vim.api.nvim_get_current_line() ~= vim.fn.virtcol '.' then
    vim.api.nvim_feedkeys('h', 'n', true)
  end
end)

-- Indent visually selected text without leaving selection.
vim.keymap.set('v', '>', '>gv')
vim.keymap.set('v', '<', '<gv')

-- Character-wise marks.
vim.keymap.set('n', "'", '`')

-- Run macro called q.
vim.keymap.set('n', 'Q', '@q')

-- Yank X, delete Y, paste X with ""p.
-- http://stackoverflow.com/a/1504373
vim.keymap.set('n', '""', '"0')

-- Join lines with <Leader>j.
vim.keymap.set({ 'n', 'v' }, '<leader>j', ':join<cr>')

-- Treat an image like many lines too: j, k, <C-d> and <C-u> scroll through it one screen line at a
-- time. snacks.nvim draws an image as virtual lines, and the cursor cannot be on a virtual line, so
-- while the view is in an image, the window gets 'scrolloff' 0 and the cursor stays on a text line
-- next to the image. Without that, 'scrolloff' makes the view jump over the image.

-- Screen lines above the window, virtual lines included.
local function rows_above_window(view)
  return vim.api.nvim_win_text_height(0, { end_row = view.topline - 1, end_vcol = 0 }).all - view.topfill
end

-- Virtual lines between line lnum - 1 and line lnum.
local function virtual_lines_above(lnum)
  if lnum < 1 or lnum > vim.fn.line '$' then
    return 0
  end
  return vim.api.nvim_win_text_height(0, { start_row = lnum - 1, end_row = lnum - 1 }).fill
end

local function begin_image_scroll()
  vim.wo.scrolloff = 0
  vim.w.image_scroll_cursor = vim.api.nvim_win_get_cursor(0)
end

local function end_image_scroll()
  vim.wo.scrolloff = -1
  vim.w.image_scroll_cursor = nil
end

-- Any other motion ends the image scroll, and the global 'scrolloff' applies again.
vim.api.nvim_create_autocmd('CursorMoved', {
  callback = function()
    local pos = vim.w.image_scroll_cursor
    if pos and not vim.deep_equal(pos, vim.api.nvim_win_get_cursor(0)) then
      end_image_scroll()
    end
  end,
})

-- Treat a wrapped-line like many lines when navigating with j and k.
local function step(down)
  if vim.v.count > 0 then
    vim.cmd('normal! ' .. vim.v.count .. (down and 'j' or 'k'))
    return
  end
  local key = down and 'gj' or 'gk'
  local lnum = vim.fn.line '.'
  if vim.wo.diff or (not vim.w.image_scroll_cursor and virtual_lines_above(down and lnum + 1 or lnum) == 0) then
    vim.cmd('normal! ' .. key)
    return
  end
  -- Move, and keep the move if the view scrolled at most one screen line.
  local view = vim.fn.winsaveview()
  end_image_scroll()
  vim.cmd('normal! ' .. key)
  if math.abs(rows_above_window(vim.fn.winsaveview()) - rows_above_window(view)) <= 1 then
    return
  end
  -- Else go back, and scroll one screen line into the image.
  vim.wo.scrolloff = 0
  vim.fn.winrestview(view)
  vim.cmd('normal! ' .. (down and '\5' or '\25'))
  -- <C-y> can move the cursor off a line with virtual lines above it, even if the line is still in
  -- the window.
  if vim.fn.line '.' ~= view.lnum and view.lnum >= vim.fn.line 'w0' and view.lnum <= vim.fn.line 'w$' then
    vim.fn.winrestview { lnum = view.lnum, col = view.col, coladd = view.coladd, curswant = view.curswant }
  end
  begin_image_scroll()
end
vim.keymap.set('n', 'j', function()
  step(true)
end)
vim.keymap.set('n', 'k', function()
  step(false)
end)

local function half_page(down)
  local key = down and '\4' or '\21'
  if vim.v.count > 0 then
    vim.wo.scroll = vim.v.count
  end
  -- Without an image in or near the window, scroll smoothly. The terminal cannot redraw an image fast
  -- enough for the animation.
  local first = math.max(vim.fn.line 'w0' - 2 - vim.wo.scroll, 0)
  local last = math.min(vim.fn.line 'w$' + vim.wo.scroll, vim.fn.line '$') - 1
  if vim.wo.diff or #vim.api.nvim_buf_get_extmarks(0, -1, { first, 0 }, { last, -1 }, { type = 'virt_lines', limit = 1 }) == 0 then
    require('neoscroll')[down and 'ctrl_d' or 'ctrl_u'] { duration = 250 }
    return
  end
  local top = rows_above_window(vim.fn.winsaveview())
  local rows = down and vim.api.nvim_win_text_height(0, {}).all - top - vim.api.nvim_win_get_height(0) or top
  rows = math.min(vim.wo.scroll, rows)
  -- At the end of the buffer, the built-in key moves the cursor.
  if rows <= 0 then
    vim.cmd('normal! ' .. key)
    return
  end
  -- Keep the cursor on its window row, in the rows that the global 'scrolloff' allows.
  local height = vim.api.nvim_win_get_height(0)
  local so = math.min(vim.go.scrolloff, math.floor((height - 1) / 2))
  local row = math.max(so + 1, math.min(vim.fn.winline(), height - so))
  vim.wo.scrolloff = 0
  vim.cmd('normal! ' .. rows .. (down and '\5' or '\25'))
  -- If that row is in an image, use the nearest text line.
  local winrow = vim.fn.win_screenpos(0)[1]
  local target, distance = vim.fn.line '.', math.huge
  for l = vim.fn.line 'w0', vim.fn.line 'w$' do
    local d = math.abs(vim.fn.screenpos(0, l, 1).row - winrow + 1 - row)
    if d < distance then
      target, distance = l, d
    end
  end
  local lnum = vim.fn.line '.'
  if target ~= lnum then
    vim.cmd('normal! ' .. math.abs(target - lnum) .. (target > lnum and 'j' or 'k'))
  end
  begin_image_scroll()
end
vim.keymap.set('n', '<C-d>', function()
  half_page(true)
end)
vim.keymap.set('n', '<C-u>', function()
  half_page(false)
end)

-- Switch to adjacent tab with J or K.
vim.keymap.set('n', 'J', 'gt')
vim.keymap.set('n', 'K', 'gT')

-- Switch to specific tab with leader + N.
vim.keymap.set('n', '<leader>1', ':tabnext 1<CR>')
vim.keymap.set('n', '<leader>2', ':tabnext 2<CR>')
vim.keymap.set('n', '<leader>3', ':tabnext 3<CR>')
vim.keymap.set('n', '<leader>4', ':tabnext 4<CR>')
vim.keymap.set('n', '<leader>5', ':tabnext 5<CR>')
vim.keymap.set('n', '<leader>6', ':tabnext 6<CR>')
vim.keymap.set('n', '<leader>7', ':tabnext 7<CR>')
vim.keymap.set('n', '<leader>8', ':tabnext 8<CR>')
vim.keymap.set('n', '<leader>9', ':tabnext 9<CR>')
vim.keymap.set('n', '<leader>0', ':tabnext 10<CR>')

-- Switch to previous tab with double leader.
vim.g.previous_tab = 1
vim.api.nvim_set_keymap('n', '<leader><leader>', ':lua vim.cmd("tabn " .. vim.g.previous_tab)<CR>', {})
vim.api.nvim_create_autocmd('TabLeave', {
  callback = function()
    vim.g.previous_tab = vim.fn.tabpagenr()
  end,
})

-- Don't create undo files for `pass edit` temp files.
vim.api.nvim_create_autocmd({ 'BufNewFile', 'BufReadPre' }, {
  pattern = { '/dev/shm/pass.*/*', '/tmp/pass.*/*' },
  callback = function()
    vim.opt_local.undofile = false
  end,
})

-- Create directory of current file if it doesn't exist.
vim.api.nvim_create_autocmd('BufNewFile', {
  pattern = '*',
  callback = function()
    local bufname = vim.fn.bufname '%'
    local dir = vim.fn.fnamemodify(bufname, ':p:h')
    vim.fn.mkdir(dir, 'p')
  end,
})

-- Save and close buffer.
vim.keymap.set('n', '<leader>q', 'ZZ')

-- Save buffer.
vim.keymap.set('n', '<leader>w', ':w<CR>')

-- Prefill command to edit buffer.
vim.keymap.set('n', '<leader>e', ':e ')

-- Reload buffer.
vim.keymap.set('n', '<leader>ee', ':e!<CR>')

-- Prefill command to edit buffer from current directory.
vim.keymap.set('n', '<leader>r', function()
  local dir = vim.fn.expand '%:h'
  vim.api.nvim_feedkeys(':e ' .. dir .. '/', 'n', true)
end)

-- Prefill command to open a new tab.
vim.keymap.set('n', '<leader>t', ':tabe ')

-- Prefill command to open a new tab from current directory.
vim.keymap.set('n', '<leader>y', function()
  local dir = vim.fn.expand '%:h'
  vim.api.nvim_feedkeys(':tabe ' .. dir .. '/', 'n', true)
end)

-- Select line without newline at the end.
vim.keymap.set('n', '<leader>c', '^v$h')

-- Select buffer without newline at end.
vim.keymap.set('n', '<leader>v', 'ggVG')

-- Open buffer in a new tab.
vim.keymap.set('n', '<leader>o', '<C-W>T')

-- Open help.
vim.keymap.set('n', '<leader>h', ':help ')

-- Copy to system clipboard with <C-c>.
vim.keymap.set('v', '<C-c>', '"*ygv"+y')

-- Paste from system clipboard with <C-v>.
vim.keymap.set('i', '<C-v>', '<Esc>"+pi')
vim.keymap.set('c', '<C-v>', '<C-r>+')

-- Common typos.
vim.cmd 'command! Q q'
vim.cmd 'command! Wqa wqa'
vim.cmd 'command! Wq wq'
vim.cmd 'command! Qa qa'

-- Highlight when yanking (copying) text
vim.api.nvim_create_autocmd('TextYankPost', {
  desc = 'Highlight when yanking (copying) text',
  group = vim.api.nvim_create_augroup('highlight-yank', { clear = true }),
  callback = function()
    vim.highlight.on_yank()
  end,
})

-- Auto-save buffer.
vim.api.nvim_create_autocmd({ 'BufLeave', 'FocusLost', 'VimLeavePre' }, {
  callback = function(event)
    if event.file == '' then
      return
    end

    local buf = event.buf
    if vim.api.nvim_get_option_value('modified', { buf = buf }) then
      vim.schedule(function()
        vim.api.nvim_buf_call(buf, function()
          vim.cmd 'silent! write'
        end)
      end)
    end
  end,
})

-- Exit when the UI is gone (for example, the terminal closed). If an error occurs at exit (for example,
-- E136 from the ShaDa write), the --embed server waits for a key at the hit-enter prompt forever. It
-- keeps its LSP servers and queues all their messages, so it grows to gigabytes.
-- Remove after an upgrade to a release with https://github.com/neovim/neovim/pull/42494.
vim.api.nvim_create_autocmd('VimLeave', {
  callback = function()
    if vim.v.exiting ~= 0 and #vim.api.nvim_list_uis() == 0 and vim.tbl_contains(vim.v.argv, '--embed') then
      os.exit(vim.v.exiting)
    end
  end,
})

-- Tabline on top.

-- Always show the tabline.
vim.opt.showtabline = 2

-- Generate unique labels for paths by shortening them.
local function generate_unique_tabline_labels(paths, segments)
  segments = segments or 1

  local seen = {} -- [path] = true
  local unique_paths = {} -- Deduplicated list.
  local path_to_indices = {} -- [path] = { original_index1, original_index2, ... }

  for i, path in ipairs(paths) do
    if not seen[path] then
      seen[path] = true
      table.insert(unique_paths, path)
      path_to_indices[path] = { i }
    else
      table.insert(path_to_indices[path], i)
    end
  end

  local groups = {} -- [subpath] = { index1, index2, ... }

  for i, path in ipairs(unique_paths) do
    -- Split path by '/'.
    local parts = {}
    for part in string.gmatch(path, '([^/]+)') do
      table.insert(parts, part)
    end

    -- Take the last 'segments' parts of the path safely.
    local sub = #parts >= segments and table.concat({ unpack(parts, #parts - segments + 1) }, '/') or path

    -- Group by suffix.
    groups[sub] = groups[sub] or {}
    table.insert(groups[sub], i)
  end

  local unique_labels = {}

  for sub, indices in pairs(groups) do
    if #indices == 1 then
      unique_labels[indices[1]] = sub
    else
      -- If multiple paths share the same suffix, we recurse.
      local conflicting_paths = {}
      for _, i in ipairs(indices) do
        conflicting_paths[#conflicting_paths + 1] = unique_paths[i]
      end
      local resolved = generate_unique_tabline_labels(conflicting_paths, segments + 1)
      for j, i in ipairs(indices) do
        unique_labels[i] = resolved[j]
      end
    end
  end

  for i, label in ipairs(unique_labels) do
    -- Check to append "/" only when needed.
    if '/' .. label == unique_paths[i] then
      unique_labels[i] = '/' .. label
    end
  end

  -- Map back to original paths.
  local final_labels = {} -- Indexed like `paths`.
  for i, path in ipairs(unique_paths) do
    for _, original_index in ipairs(path_to_indices[path]) do
      final_labels[original_index] = unique_labels[i]
    end
  end

  return final_labels
end

-- Get paths for each tab’s active buffer and shorten them.
local function get_tabline_labels(tabs)
  local paths = {}

  for _, tab in ipairs(tabs) do
    local win = vim.api.nvim_tabpage_get_win(tab)
    local buf = vim.api.nvim_win_get_buf(win)
    local name = vim.api.nvim_buf_get_name(buf)
    table.insert(paths, name ~= '' and name or '[No Name]')
  end

  return generate_unique_tabline_labels(paths)
end

-- Tabs to keep visible on each side of the current tab before the tabline scrolls, like 'scrolloff'.
local TABLINE_SCROLLOFF = 2

-- First visible tab, kept between renders, so the tabline only scrolls when it must.
local tabline_first = 1

-- Cut a tab text to at most `width` columns and keep its padding, so the spacing stays even.
-- Keep the start of the text if `keep_start`, else keep the end.
local function cut_tab_text(text, width, keep_start)
  local inner = text:sub(2, -2)
  local n = vim.fn.strchars(inner)
  while n > 0 and vim.fn.strdisplaywidth(inner) > width - 2 do
    n = n - 1
    inner = keep_start and vim.fn.strcharpart(inner, 0, n) or vim.fn.strcharpart(inner, vim.fn.strchars(inner) - n)
  end
  inner = vim.trim(inner)
  if inner == '' then
    return ''
  end
  return ' ' .. inner .. ' '
end

-- Tabline rendering function.
function _G.my_tabline()
  local s = ''
  local tabs = vim.api.nvim_list_tabpages()
  local current = vim.api.nvim_get_current_tabpage()

  local labels = get_tabline_labels(tabs)

  local texts = {}
  local widths = {}
  local total = 0
  local cur = 1
  for i, tab in ipairs(tabs) do
    texts[i] = ' ' .. i .. ' ' .. labels[i] .. ' '
    widths[i] = vim.fn.strdisplaywidth(texts[i])
    total = total + widths[i]
    if tab == current then
      cur = i
    end
  end

  -- If the tabs do not fit, show a window of tabs between the '< ' and ' >' markers. Scroll it only
  -- when the current tab comes nearer than TABLINE_SCROLLOFF tabs to an edge, and then only as far as necessary.
  local first, last = 1, #tabs
  if total > vim.o.columns then
    -- Last tab that fits when the window starts at `from`.
    local function fill_right(from)
      local free = vim.o.columns - (from > 1 and 2 or 0)
      local used, to = 0, from - 1
      while to < #tabs and used + widths[to + 1] + (to + 1 < #tabs and 2 or 0) <= free do
        to = to + 1
        used = used + widths[to]
      end
      return math.max(to, from)
    end

    -- First tab that fits when the window ends at `to`.
    local function fill_left(to)
      local free = vim.o.columns - (to < #tabs and 2 or 0)
      local used, from = 0, to + 1
      while from > 1 and used + widths[from - 1] + (from - 1 > 1 and 2 or 0) <= free do
        from = from - 1
        used = used + widths[from]
      end
      return math.min(from, to)
    end

    first = math.min(tabline_first, #tabs)

    -- Scroll left.
    first = math.min(first, math.max(cur - TABLINE_SCROLLOFF, 1))

    -- Scroll right.
    local want_last = math.min(cur + TABLINE_SCROLLOFF, #tabs)
    if fill_right(first) < want_last then
      first = math.min(fill_left(want_last), cur)
    end

    -- Fill empty space at the end, for example after tabs close.
    first = math.min(first, fill_left(#tabs))

    last = fill_right(first)
  end
  tabline_first = first

  -- Fill the free space next to the markers with the cut tabs before and after the window, so it is
  -- clear that more tabs follow.
  local left_text, right_text = '', ''
  if first > 1 or last < #tabs then
    local room = vim.o.columns - (first > 1 and 2 or 0) - (last < #tabs and 2 or 0)
    for i = first, last do
      room = room - widths[i]
    end

    -- Cut the tab before `f`, or the tab after `l`, to at most `width` columns.
    local function cut_before(f, width)
      return f > 1 and cut_tab_text(texts[f - 1], math.min(width, widths[f - 1] - 1), false) or ''
    end

    local function cut_after(l, width)
      return l < #tabs and cut_tab_text(texts[l + 1], math.min(width, widths[l + 1] - 1), true) or ''
    end

    -- Split `free` columns between the cuts around the full tabs `f` to `l`. A cut needs 3 columns and
    -- loses a column if it ends at a space, so try the splits from the middle outward and take the
    -- first one that fills the columns.
    local function split(f, l, free)
      if f == 1 or l == #tabs then
        local lt, rt = cut_before(f, free), cut_after(l, free)
        return vim.fn.strdisplaywidth(lt) + vim.fn.strdisplaywidth(rt), lt, rt
      end
      local best, best_lt, best_rt = -1, '', ''
      local half = math.floor(free / 2)
      for d = 0, free do
        for _, width in ipairs { half - d, half + d } do
          if width >= 0 and width <= free then
            local lt, rt = cut_before(f, width), cut_after(l, free - width)
            local used = vim.fn.strdisplaywidth(lt) + vim.fn.strdisplaywidth(rt)
            if used > best then
              best, best_lt, best_rt = used, lt, rt
            end
          end
        end
        if best == free then
          break
        end
      end
      return best, best_lt, best_rt
    end

    local used
    used, left_text, right_text = split(first, last, room)

    -- If no split fills the room, also cut the last or the first full tab, if it is not the current
    -- tab. If that does not fill the room either, up to 2 columns stay free at the end.
    if used < room and first > 1 and last < #tabs then
      for _, try in ipairs { { first, last - 1, last }, { first + 1, last, first } } do
        local f, l, extra = try[1], try[2], try[3]
        if extra ~= cur then
          local u, lt, rt = split(f, l, room + widths[extra])
          if u == room + widths[extra] then
            first, last, left_text, right_text = f, l, lt, rt
            break
          end
        end
      end
    end
  end

  if first > 1 then
    s = s .. '%#TabLineFill#< '
  end

  if left_text ~= '' then
    s = s .. '%#TabLine#%' .. (first - 1) .. 'T' .. left_text
  end

  for i = first, last do
    local hl = (tabs[i] == current) and '%#TabLineSel#' or '%#TabLine#'
    s = s .. hl
    s = s .. '%' .. i .. 'T'
    s = s .. texts[i]
  end

  if right_text ~= '' then
    s = s .. '%#TabLine#%' .. (last + 1) .. 'T' .. right_text
  end

  s = s .. '%#TabLineFill#%T'

  if last < #tabs then
    s = s .. ' >'
  end

  return s
end

vim.opt.tabline = '%!v:lua.my_tabline()'

-- Installs `lazy.nvim` plugin manager.
local lazypath = vim.fn.stdpath 'data' .. '/lazy/lazy.nvim'
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = 'https://github.com/folke/lazy.nvim.git'
  local out = vim.fn.system { 'git', 'clone', '--filter=blob:none', '--branch=stable', lazyrepo, lazypath }
  if vim.v.shell_error ~= 0 then
    error('Error cloning lazy.nvim:\n' .. out)
  end
end ---@diagnostic disable-next-line: undefined-field
vim.opt.rtp:prepend(lazypath)

---@diagnostic disable: missing-fields
require('lazy').setup {
  -- Allow plugins to add their own repeats onto . mapping.
  'tpope/vim-repeat',

  -- Add/delete/replace surroundings (brackets, quotes, etc.).
  'tpope/vim-surround',

  -- Detect tabstop and shiftwidth automatically.
  'tpope/vim-sleuth',

  -- Bracket mappings.
  'tpope/vim-unimpaired',

  -- UNIX helpers in command mode.
  'tpope/vim-eunuch',

  -- Helpers for modifying word under the cursor.
  'tpope/vim-abolish',

  {
    -- Continuously updated session files.
    'tpope/vim-obsession',
    config = function()
      local function S()
        local obsessions_dir = vim.fn.expand '~/.obsessions'

        vim.fn.mkdir(obsessions_dir, 'p')

        local session_name = vim.fn.fnamemodify(vim.fn.getcwd(), ':t')
        local path = obsessions_dir .. '/' .. session_name .. '.vim'

        if vim.fn.filereadable(path) == 0 then
          vim.cmd('Obsession ' .. vim.fn.fnameescape(path))
        else
          vim.cmd 'Obsession!'
        end
      end

      vim.api.nvim_create_user_command('S', S, {})
    end,
  },

  { -- Adds git related signs to the gutter, as well as utilities for managing changes
    'lewis6991/gitsigns.nvim',
    opts = {
      signs = {
        add = { text = '+' },
        change = { text = '~' },
        delete = { text = '-' },
        topdelete = { text = '-' },
        changedelete = { text = '~' },
      },
      on_attach = function(bufnr)
        local gitsigns = require 'gitsigns'

        local function map(mode, l, r, opts)
          opts = opts or {}
          opts.buffer = bufnr
          vim.keymap.set(mode, l, r, opts)
        end

        map('n', ']c', function()
          if vim.wo.diff then
            vim.cmd.normal { ']c', bang = true }
          else
            gitsigns.nav_hunk 'next'
          end
        end)

        map('n', '[c', function()
          if vim.wo.diff then
            vim.cmd.normal { '[c', bang = true }
          else
            gitsigns.nav_hunk 'prev'
          end
        end)

        map('n', '<leader>b', gitsigns.blame_line)
        map('n', '<leader>B', gitsigns.blame)
      end,
    },
  },

  { -- Adds marks to the gutter.
    'chentoast/marks.nvim',
    event = 'VeryLazy',
    opts = {
      builtin_marks = {
        -- Position where the cursor was the last time.
        '^',
        -- Position where the last change was made.
        '.',
        -- Last selected visual area.
        '<',
        '>',
      },
    },
    -- mappings:
    -- dmx Delete mark x
    -- dm<space> Delete all marks in the current buffer
  },

  { -- Fuzzy Finder (files, lsp, etc)
    'nvim-telescope/telescope.nvim',
    event = 'VimEnter',
    branch = 'master',
    dependencies = {
      'nvim-lua/plenary.nvim',
      { -- If encountering errors, see telescope-fzf-native README for installation instructions
        'nvim-telescope/telescope-fzf-native.nvim',

        -- `build` is used to run some command when the plugin is installed/updated.
        -- This is only run then, not every time Neovim starts up.
        build = 'make',

        -- `cond` is a condition used to determine whether this plugin should be
        -- installed and loaded.
        cond = function()
          return vim.fn.executable 'make' == 1
        end,
      },
      { 'nvim-telescope/telescope-ui-select.nvim' },

      -- Useful for getting pretty icons, but requires a Nerd Font.
      { 'nvim-tree/nvim-web-devicons' },
    },
    config = function()
      -- Telescope is a fuzzy finder that comes with a lot of different things that
      -- it can fuzzy find! It's more than just a "file finder", it can search
      -- many different aspects of Neovim, your workspace, LSP, and more!
      --
      -- The easiest way to use Telescope, is to start by doing something like:
      --  :Telescope help_tags
      --
      -- After running this command, a window will open up and you're able to
      -- type in the prompt window. You'll see a list of `help_tags` options and
      -- a corresponding preview of the help.
      --
      -- Two important keymaps to use while in Telescope are:
      --  - Insert mode: <c-/>
      --  - Normal mode: ?
      --
      -- This opens a window that shows you all of the keymaps for the current
      -- Telescope picker. This is really useful to discover what Telescope can
      -- do as well as how to actually do it!

      -- [[ Configure Telescope ]]
      -- See `:help telescope` and `:help telescope.setup()`
      require('telescope').setup {
        -- You can put your default mappings / updates / etc. in here
        --  All the info you're looking for is in `:help telescope.setup()`
        --
        defaults = {
          mappings = {
            i = {
              ['<Esc>'] = require('telescope.actions').close,
              ['<C-p>'] = require('telescope.actions').cycle_history_prev,
              ['<C-r>'] = require('telescope.actions').to_fuzzy_refine,
            },
          },
        },
        -- pickers = {}
        extensions = {
          ['ui-select'] = {
            require('telescope.themes').get_dropdown(),
          },
        },
      }

      -- Enable Telescope extensions if they are installed
      pcall(require('telescope').load_extension, 'fzf')
      pcall(require('telescope').load_extension, 'ui-select')

      -- See `:help telescope.builtin`
      local builtin = require 'telescope.builtin'
      vim.keymap.set('n', '<leader>sh', builtin.help_tags, { desc = '[S]earch [H]elp' })
      vim.keymap.set('n', '<leader>sk', builtin.keymaps, { desc = '[S]earch [K]eymaps' })
      vim.keymap.set('n', '<leader>sf', builtin.find_files, { desc = '[S]earch [F]iles' })
      vim.keymap.set('n', '<leader>ss', builtin.builtin, { desc = '[S]earch [S]elect Telescope' })
      vim.keymap.set('n', '<leader>sw', builtin.grep_string, { desc = '[S]earch current [W]ord' })
      vim.keymap.set('n', '<leader>sg', builtin.live_grep, { desc = '[S]earch by [G]rep' })
      vim.keymap.set('n', '<leader>sd', builtin.diagnostics, { desc = '[S]earch [D]iagnostics' })
      vim.keymap.set('n', '<leader>sr', builtin.resume, { desc = '[S]earch [R]esume' })
      vim.keymap.set('n', '<leader>s.', builtin.oldfiles, { desc = '[S]earch Recent Files ("." for repeat)' })
      vim.keymap.set('n', '<C-p>', function()
        local pickers = require 'telescope.pickers'
        local finders = require 'telescope.finders'
        local previewers = require 'telescope.previewers'
        local conf = require('telescope.config').values
        -- Collect diff stats
        local diff_stats = {}
        local function parse_numstat(lines)
          for _, line in ipairs(lines) do
            local added, removed, file = line:match '^(%d+)\t(%d+)\t(.+)$'
            if added and file then
              local existing = diff_stats[file]
              if existing and existing.added then
                diff_stats[file] = { added = existing.added + tonumber(added), removed = existing.removed + tonumber(removed) }
              else
                diff_stats[file] = { added = tonumber(added), removed = tonumber(removed) }
              end
            end
          end
        end
        parse_numstat(vim.fn.systemlist 'git diff --numstat 2>/dev/null')
        parse_numstat(vim.fn.systemlist 'git diff --cached --numstat 2>/dev/null')
        for _, file in ipairs(vim.fn.systemlist 'git ls-files --others --exclude-standard 2>/dev/null') do
          if file ~= '' and not diff_stats[file] then
            diff_stats[file] = { new = true }
          end
        end

        -- Collect first hunk line per file
        local first_hunk_line = {}
        local function parse_diff_hunks(lines)
          local current_file = nil
          for _, line in ipairs(lines) do
            local file = line:match '^%+%+%+ b/(.+)$'
            if file then
              current_file = file
            elseif current_file and not first_hunk_line[current_file] then
              local hunk_line = line:match '^@@ %S+ %+(%d+)'
              if hunk_line then
                first_hunk_line[current_file] = tonumber(hunk_line)
              end
            end
          end
        end
        parse_diff_hunks(vim.fn.systemlist 'git diff --no-color --unified=0 2>/dev/null')
        parse_diff_hunks(vim.fn.systemlist 'git diff --cached --no-color --unified=0 2>/dev/null')

        local function make_display(entry)
          -- Get devicon
          local icon, icon_hl = '', nil
          local ok, devicons = pcall(require, 'nvim-web-devicons')
          if ok then
            local filename = vim.fn.fnamemodify(entry.value, ':t')
            local ext = vim.fn.fnamemodify(entry.value, ':e')
            icon, icon_hl = devicons.get_icon(filename, ext, { default = true })
            icon = icon .. ' '
          end

          local file_part = icon .. entry.value

          -- Build stat string
          local stats = diff_stats[entry.value] or {}
          local stat_text = ''
          local stat_hl_ranges = {}
          if stats.new then
            stat_text = 'new'
            stat_hl_ranges = { { 'GitSignsAdd', 0, 3 } }
          elseif stats.added then
            local add_str = '+' .. stats.added
            local rem_str = '-' .. stats.removed
            stat_text = add_str .. ' ' .. rem_str
            stat_hl_ranges = {
              { 'GitSignsAdd', 0, #add_str },
              { 'GitSignsDelete', #add_str + 1, #add_str + 1 + #rem_str },
            }
          end

          -- Get results window width for right-alignment
          local telescope_state = require 'telescope.state'
          local status = telescope_state.get_status(vim.api.nvim_get_current_buf())
          local width = vim.api.nvim_win_get_width(status.results_win) - #status.picker.selection_caret

          -- Build display: file + padding + stats (right-aligned)
          local file_dw = vim.fn.strdisplaywidth(file_part)
          local stat_dw = vim.fn.strdisplaywidth(stat_text)
          local padding = math.max(1, width - file_dw - stat_dw)
          local display = file_part .. string.rep(' ', padding) .. stat_text

          -- Build highlights
          local highlights = {}
          if icon_hl then
            table.insert(highlights, { { 0, #icon - 1 }, icon_hl })
          end
          local stat_byte_start = #file_part + padding
          for _, hl in ipairs(stat_hl_ranges) do
            table.insert(highlights, { { stat_byte_start + hl[2], stat_byte_start + hl[3] }, hl[1] })
          end

          return display, highlights
        end

        local function entry_maker(line)
          return {
            value = line,
            ordinal = line,
            display = make_display,
            path = line,
            lnum = first_hunk_line[line],
          }
        end

        -- Git-changed files first (unstaged, staged, untracked), then all files, deduplicated
        local cmd = {
          'bash',
          '-c',
          '{ git diff --name-only --diff-filter=d; git diff --cached --name-only --diff-filter=d; git ls-files --others --exclude-standard; fd --type f --hidden --exclude .git; } 2>/dev/null | awk "seen[\\$0]++ == 0"',
        }

        pickers
          .new({}, {
            prompt_title = 'Find Files',
            finder = finders.new_oneshot_job(cmd, {
              entry_maker = entry_maker,
            }),
            sorter = conf.file_sorter {},
            previewer = previewers.new_buffer_previewer {
              title = 'File Preview',
              define_preview = function(self, entry)
                conf.buffer_previewer_maker(entry.path, self.state.bufnr, {
                  bufname = self.state.bufname,
                  winid = self.state.winid,
                  callback = function(bufnr)
                    if entry.lnum then
                      local line_count = vim.api.nvim_buf_line_count(bufnr)
                      local target = math.min(entry.lnum, line_count)
                      pcall(vim.api.nvim_win_set_cursor, self.state.winid, { target, 0 })
                      vim.api.nvim_win_call(self.state.winid, function()
                        vim.cmd 'normal! zz'
                      end)
                    end
                  end,
                })
              end,
            },
          })
          :find()
      end)
      vim.keymap.set('n', '//', builtin.live_grep)
      vim.keymap.set('n', '??', builtin.grep_string)
    end,
  },

  -- LSP Plugins
  {
    -- `lazydev` configures Lua LSP for your Neovim config, runtime and plugins
    -- used for completion, annotations and signatures of Neovim apis
    'folke/lazydev.nvim',
    ft = 'lua',
    opts = {
      library = {
        -- Load luvit types when the `vim.uv` word is found
        { path = '${3rd}/luv/library', words = { 'vim%.uv' } },
      },
    },
  },

  {
    -- Main LSP Configuration
    'neovim/nvim-lspconfig',
    dependencies = {
      -- Automatically install LSPs and related tools to stdpath for Neovim
      -- Mason must be loaded before its dependents so we need to set it up here.
      -- NOTE: `opts = {}` is the same as calling `require('mason').setup({})`
      { 'williamboman/mason.nvim', opts = {} },
      'williamboman/mason-lspconfig.nvim',
      'WhoIsSethDaniel/mason-tool-installer.nvim',

      'saghen/blink.cmp',
    },
    config = function()
      -- Fixes not being able to run Mason installed language servers on NixOS by calling patchelf.
      local mason_registry = require 'mason-registry'
      mason_registry:on('package:install:success', function(pkg)
        pkg:get_receipt():if_present(function()
          local command = ('patchelf --print-interpreter %q'):format "$(grep -oE '/nix/store/[a-z0-9]+-neovim-unwrapped-[0-9]+.[0-9]+.[0-9]+/bin/nvim' $(which nvim))"
          local handle = io.popen(command)
          local interpreter
          if handle ~= nil then
            interpreter = handle:read '*a'
            handle:close()
          end

          local bin_path = ''

          if pkg.name == 'lua-language-server' then
            bin_path = pkg:get_install_path() .. '/libexec/bin/lua-language-server'
          end
          if pkg.name == 'stylua' then
            print('stylua path', pkg:get_install_path())
            bin_path = pkg:get_install_path() .. '/stylua'
          end

          if bin_path ~= '' then
            os.execute(('patchelf --set-interpreter %q %q'):format(interpreter, bin_path))
          end
        end)
      end)

      -- Brief aside: **What is LSP?**
      --
      -- LSP is an initialism you've probably heard, but might not understand what it is.
      --
      -- LSP stands for Language Server Protocol. It's a protocol that helps editors
      -- and language tooling communicate in a standardized fashion.
      --
      -- In general, you have a "server" which is some tool built to understand a particular
      -- language (such as `gopls`, `lua_ls`, `rust_analyzer`, etc.). These Language Servers
      -- (sometimes called LSP servers, but that's kind of like ATM Machine) are standalone
      -- processes that communicate with some "client" - in this case, Neovim!
      --
      -- LSP provides Neovim with features like:
      --  - Go to definition
      --  - Find references
      --  - Autocompletion
      --  - Symbol Search
      --  - and more!
      --
      -- Thus, Language Servers are external tools that must be installed separately from
      -- Neovim. This is where `mason` and related plugins come into play.
      --
      -- If you're wondering about lsp vs treesitter, you can check out the wonderfully
      -- and elegantly composed help section, `:help lsp-vs-treesitter`

      --  This function gets run when an LSP attaches to a particular buffer.
      --    That is to say, every time a new file is opened that is associated with
      --    an lsp (for example, opening `main.rs` is associated with `rust_analyzer`) this
      --    function will be executed to configure the current buffer
      vim.api.nvim_create_autocmd('LspAttach', {
        group = vim.api.nvim_create_augroup('lsp-attach', { clear = true }),
        callback = function(event)
          -- NOTE: Remember that Lua is a real programming language, and as such it is possible
          -- to define small helper and utility functions so you don't have to repeat yourself.
          --
          -- In this case, we create a function that lets us more easily define mappings specific
          -- for LSP related items. It sets the mode, buffer and description for us each time.
          local map = function(keys, func, desc, mode)
            mode = mode or 'n'
            vim.keymap.set(mode, keys, func, { buffer = event.buf, desc = 'LSP: ' .. desc })
          end

          -- Jump to the definition of the word under the cursor.
          map('gd', require('telescope.builtin').lsp_definitions, '[G]oto [D]efinition')
          map('gD', function()
            vim.cmd 'vsplit'
            require('telescope.builtin').lsp_definitions()
          end, '[G]oto [D]efinition')

          -- Find references for the word under your cursor.
          map('gr', require('telescope.builtin').lsp_references, '[G]oto [R]eferences')

          -- Jump to the implementation of the word under your cursor.
          --  Useful when your language has ways of declaring types without an actual implementation.
          map('gI', require('telescope.builtin').lsp_implementations, '[G]oto [I]mplementation')

          -- Jump to the type of the word under your cursor.
          --  Useful when you're not sure what type a variable is and you want to see
          --  the definition of its *type*, not where it was *defined*.
          map('<leader>D', require('telescope.builtin').lsp_type_definitions, 'Type [D]efinition')

          -- Fuzzy find all the symbols in your current document.
          --  Symbols are things like variables, functions, types, etc.
          map('<leader>ds', require('telescope.builtin').lsp_document_symbols, '[D]ocument [S]ymbols')

          -- Fuzzy find all the symbols in your current workspace.
          --  Similar to document symbols, except searches over your entire project.
          map('<leader>ws', require('telescope.builtin').lsp_dynamic_workspace_symbols, '[W]orkspace [S]ymbols')

          -- Rename the variable under your cursor.
          --  Most Language Servers support renaming across files, etc.
          map('<leader>rn', vim.lsp.buf.rename, '[R]e[n]ame')

          -- Execute a code action, usually your cursor needs to be on top of an error
          -- or a suggestion from your LSP for this to activate.
          map('<leader>ca', vim.lsp.buf.code_action, '[C]ode [A]ction', { 'n', 'x' })

          -- The following two autocommands are used to highlight references of the
          -- word under your cursor when your cursor rests there for a little while.
          --    See `:help CursorHold` for information about when this is executed
          --
          -- When you move your cursor, the highlights will be cleared (the second autocommand).
          local client = vim.lsp.get_client_by_id(event.data.client_id)
          if client and client:supports_method(vim.lsp.protocol.Methods.textDocument_documentHighlight) then
            local highlight_augroup = vim.api.nvim_create_augroup('lsp-highlight', { clear = false })
            vim.api.nvim_create_autocmd({ 'CursorHold', 'CursorHoldI' }, {
              buffer = event.buf,
              group = highlight_augroup,
              callback = vim.lsp.buf.document_highlight,
            })

            vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
              buffer = event.buf,
              group = highlight_augroup,
              callback = vim.lsp.buf.clear_references,
            })

            vim.api.nvim_create_autocmd('LspDetach', {
              group = vim.api.nvim_create_augroup('lsp-detach', { clear = true }),
              callback = function(event2)
                vim.lsp.buf.clear_references()
                vim.api.nvim_clear_autocmds { group = 'lsp-highlight', buffer = event2.buf }
              end,
            })
          end

          -- The following code creates a keymap to toggle inlay hints in your
          -- code, if the language server you are using supports them
          --
          -- This may be unwanted, since they displace some of your code
          if client and client:supports_method(vim.lsp.protocol.Methods.textDocument_inlayHint) then
            map('<leader>th', function()
              vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled { bufnr = event.buf })
            end, '[T]oggle Inlay [H]ints')
          end
        end,
      })

      -- LSP servers and clients are able to communicate to each other what features they support.
      --  By default, Neovim doesn't support everything that is in the LSP specification.
      --  When you add nvim-cmp, luasnip, etc. Neovim now has *more* capabilities.
      --  So, we create new capabilities with nvim cmp, and then broadcast that to the servers.
      local capabilities = vim.lsp.protocol.make_client_capabilities()

      -- Enable the following language servers
      --  Feel free to add/remove any LSPs that you want here. They will automatically be installed.
      --
      --  Add any additional override configuration in the following tables. Available keys are:
      --  - cmd (table): Override the default command used to start the server
      --  - filetypes (table): Override the default list of associated filetypes for the server
      --  - capabilities (table): Override fields in capabilities. Can be used to disable certain LSP features.
      --  - settings (table): Override the default settings passed when initializing the server.
      --        For example, to see the options for `lua_ls`, you could go to: https://luals.github.io/wiki/settings/
      local servers = {
        -- clangd = {},
        -- gopls = {},
        -- pyright = {},
        -- rust_analyzer = {},
        -- ... etc. See `:help lspconfig-all` for a list of all the pre-configured LSPs
        --
        -- Some languages (like typescript) have entire language plugins that can be useful:
        --    https://github.com/pmizio/typescript-tools.nvim
        --
        -- But for many setups, the LSP (`ts_ls`) will work just fine
        -- ts_ls = {},
        --

        lua_ls = {
          -- cmd = { ... },
          -- filetypes = { ... },
          -- capabilities = {},
          settings = {
            Lua = {
              completion = {
                callSnippet = 'Replace',
              },
              -- You can toggle below to ignore Lua_LS's noisy `missing-fields` warnings
              diagnostics = { disable = { 'missing-fields' } },
            },
          },
        },

        ts_ls = {},

        eslint = {
          on_attach = function(_, bufnr)
            vim.api.nvim_create_autocmd('BufWritePre', {
              buffer = bufnr,
              command = 'EslintFixAll',
            })
          end,
        },
      }

      -- Ensure the servers and tools above are installed
      --
      -- To check the current status of installed tools and/or manually install
      -- other tools, you can run
      --    :Mason
      --
      -- You can press `g?` for help in this menu.
      --
      -- `mason` had to be setup earlier: to configure its options see the
      -- `dependencies` table for `nvim-lspconfig` above.
      --
      -- You can add other tools here that you want Mason to install
      -- for you, so that they are available from within Neovim.
      local ensure_installed = vim.tbl_keys(servers or {})
      vim.list_extend(ensure_installed, {
        'stylua', -- Used to format Lua code
      })
      require('mason-tool-installer').setup { ensure_installed = ensure_installed }

      require('mason-lspconfig').setup {
        handlers = {
          function(server_name)
            local server = servers[server_name] or {}
            -- This handles overriding only values explicitly passed
            -- by the server configuration above. Useful when disabling
            -- certain features of an LSP (for example, turning off formatting for ts_ls)
            server.capabilities = vim.tbl_deep_extend('force', {}, capabilities, server.capabilities or {})
            server.capabilities = require('blink.cmp').get_lsp_capabilities(server.capabilities)
            require('lspconfig')[server_name].setup(server)
          end,
        },
      }
    end,
  },

  { -- Autoformat
    'stevearc/conform.nvim',
    event = { 'BufWritePre' },
    cmd = { 'ConformInfo' },
    keys = {
      {
        '<leader>p',
        function()
          require('conform').format { async = true, lsp_format = 'fallback' }
        end,
        mode = '',
        desc = '[F]ormat buffer',
      },
    },
    opts = {
      notify_on_error = true,
      format_on_save = function(bufnr)
        -- Disable "format_on_save lsp_fallback" for languages that don't
        -- have a well standardized coding style. You can add additional
        -- languages here or re-enable it for the disabled ones.
        local disable_filetypes = { c = true, cpp = true }
        local lsp_format_opt
        if disable_filetypes[vim.bo[bufnr].filetype] then
          lsp_format_opt = 'never'
        else
          lsp_format_opt = 'fallback'
        end
        return {
          timeout_ms = 500,
          lsp_format = lsp_format_opt,
        }
      end,
      formatters_by_ft = {
        lua = { 'stylua' },
        javascript = { 'prettierd', 'prettier', stop_after_first = true },
        typescript = { 'prettierd', 'prettier', stop_after_first = true },
        typescriptreact = { 'prettierd', 'prettier', stop_after_first = true },
        html = { 'prettierd', 'prettier', stop_after_first = true },
        css = { 'prettierd', 'prettier', stop_after_first = true },
        json = { 'prettierd', 'prettier', stop_after_first = true },
      },
    },
  },

  { -- Completion.
    'saghen/blink.cmp',
    dependencies = {
      {
        'Kaiser-Yang/blink-cmp-dictionary',
        dependencies = { 'nvim-lua/plenary.nvim' },
      },
    },

    -- Download pre-built Rust binary.
    version = '*',

    config = function()
      local source_priority = {
        lsp = 3,
        path = 2,
        buffer = 1,
        dictionary = 0,
      }

      require('blink-cmp').setup {
        completion = {
          documentation = {
            auto_show = true,
          },
        },

        fuzzy = {
          implementation = 'prefer_rust_with_warning',

          sorts = {
            function(a, b)
              local a_priority = source_priority[a.source_id]
              local b_priority = source_priority[b.source_id]
              if a_priority ~= b_priority then
                return a_priority > b_priority
              end
            end,
            -- defaults
            'score',
            'sort_text',
          },
        },

        keymap = {
          preset = 'enter',

          ['<Tab>'] = { 'show', 'select_next', 'fallback' },
          ['<S-Tab>'] = { 'select_prev', 'fallback' },
        },

        signature = {
          enabled = true,
        },

        sources = {
          default = { 'lsp', 'path', 'buffer', 'dictionary' },

          providers = {
            lsp = {
              -- async = true,
            },

            path = {
              opts = {
                -- Completion from cwd instead of current buffer's parent dir.
                get_cwd = function(_)
                  return vim.fn.getcwd()
                end,
              },
            },

            buffer = {
              max_items = 10,
              opts = {
                -- Completion from all buffers.
                get_bufnrs = function()
                  return vim.tbl_filter(function(bufnr)
                    return vim.bo[bufnr].buftype == ''
                  end, vim.api.nvim_list_bufs())
                end,
              },
            },

            dictionary = {
              module = 'blink-cmp-dictionary',
              name = 'Dict',
              min_keyword_length = 3,
              max_items = 10,
              opts = {
                dictionary_files = function()
                  local path = vim.fn.expand '~/Dropbox/Assets/english-words.txt'
                  if vim.fn.filereadable(path) == 0 then
                    return {}
                  end
                  return { path }
                end,
              },
            },
          },

          per_filetype = {
            codecompanion = { 'codecompanion' },
          },
        },
      }
    end,
  },

  { -- Snippets.
    'L3MON4D3/LuaSnip',
    config = function()
      require('luasnip.loaders.from_snipmate').lazy_load()

      local ls = require 'luasnip'

      vim.keymap.set({ 'i' }, '<C-s>', function()
        ls.expand()
      end, { silent = true })
    end,
  },

  -- Highlight TODO, FIXME etc..
  { 'folke/todo-comments.nvim', event = 'VimEnter', dependencies = { 'nvim-lua/plenary.nvim' }, opts = { signs = false } },

  { -- Commenting.
    'numToStr/Comment.nvim',
    dependencies = {
      'JoosepAlviste/nvim-ts-context-commentstring',
    },
    config = function()
      local pre_hook = require('ts_context_commentstring.integrations.comment_nvim').create_pre_hook()
      require('Comment').setup {
        pre_hook = pre_hook,
      }
    end,
  },

  { -- Collection of various small independent plugins/modules
    'echasnovski/mini.nvim',
    config = function()
      -- Better Around/Inside textobjects
      --
      -- Examples:
      --  - va)  - [V]isually select [A]round [)]paren
      --  - yinq - [Y]ank [I]nside [N]ext [Q]uote
      --  - ci'  - [C]hange [I]nside [']quote
      require('mini.ai').setup {
        n_lines = 500,
        search_method = 'cover_or_nearest',
      }

      local CTRL_S = vim.api.nvim_replace_termcodes('<C-S>', true, true, true)
      local CTRL_V = vim.api.nvim_replace_termcodes('<C-V>', true, true, true)

      local modes = {
        ['n'] = { name = 'Normal', hl = 'StatuslineModeNormal' },
        ['v'] = { name = 'Visual', hl = 'StatuslineModeVisual' },
        ['V'] = { name = 'V-Line', hl = 'StatuslineModeVisual' },
        [CTRL_V] = { name = 'V-Block', hl = 'StatuslineModeVisual' },
        ['s'] = { name = 'Select', hl = 'StatuslineModeVisual' },
        ['S'] = { name = 'S-Line', hl = 'StatuslineModeVisual' },
        [CTRL_S] = { name = 'S-Block', hl = 'StatuslineModeVisual' },
        ['i'] = { name = 'Insert', hl = 'StatuslineModeInsert' },
        ['R'] = { name = 'Replace', hl = 'StatuslineModeReplace' },
        ['c'] = { name = 'Command', hl = 'StatuslineModeCommand' },
        ['r'] = { name = 'Prompt', hl = 'StatuslineModeOther' },
        ['!'] = { name = 'Shell', hl = 'StatuslineModeOther' },
        ['t'] = { name = 'Terminal', hl = 'StatuslineModeOther' },
      }

      local statusline = require 'mini.statusline'

      local section_mode = function()
        local icon = ''
        local mode_info = modes[vim.fn.mode()]

        return icon, mode_info.hl
      end

      local sign_levels = {
        { name = 'added', text = '+', hl = 'GitSignsAdd' },
        { name = 'changed', text = '~', hl = 'GitSignsChange' },
        { name = 'removed', text = '-', hl = 'GitSignsDelete' },
      }

      local section_git = function(args)
        if MiniStatusline.is_truncated(args.trunc_width) then
          return ''
        end

        if vim.b.gitsigns_head == nil then
          return ''
        end

        local t = {}
        for _, sign in ipairs(sign_levels) do
          local n = vim.b.gitsigns_status_dict[sign.name] or 0
          if n > 0 then
            table.insert(t, ' %#' .. sign.hl .. '#' .. sign.text .. n .. '%*')
          end
        end

        return '%#TabLineSel# ' .. vim.b.gitsigns_head .. ' %*' .. (#t == 0 and '' or (table.concat(t, '') .. ' '))
      end

      local section_location = function()
        return '%l:%v/%L'
      end

      local prose_counts = {}

      local count_prose = function(lines)
        local paragraphs, sentences, words = 0, 0, 0
        local in_paragraph = false
        for _, line in ipairs(lines) do
          local blank = line:match '^%s*$' ~= nil
          if not blank and not in_paragraph then
            paragraphs = paragraphs + 1
          end
          in_paragraph = not blank
          for _ in (line .. ' '):gmatch '[.!?]+%s' do
            sentences = sentences + 1
          end
          for _ in line:gmatch '%S+' do
            words = words + 1
          end
        end
        return paragraphs .. 'p,' .. sentences .. 's,' .. words .. 'w'
      end

      local section_prose = function()
        if vim.bo.filetype ~= 'markdown' then
          return ''
        end

        local mode = vim.fn.mode()
        if mode == 'v' or mode == 'V' or mode == CTRL_V then
          local lines = vim.fn.getregion(vim.fn.getpos 'v', vim.fn.getpos '.', { type = mode })
          return count_prose(lines)
        end

        local buf = vim.api.nvim_get_current_buf()
        local tick = vim.b.changedtick
        local cached = prose_counts[buf]
        if cached == nil or cached.tick ~= tick then
          cached = { tick = tick, text = count_prose(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) }
          prose_counts[buf] = cached
        end

        return cached.text
      end

      local diagnostic_levels = {
        { name = 'ERROR', text = 'E', hl = 'DiagnosticVirtualTextError' },
        { name = 'WARN', text = 'W', hl = 'DiagnosticVirtualTextWarn' },
        { name = 'INFO', text = 'I', hl = 'DiagnosticVirtualTextInfo' },
        { name = 'HINT', text = 'H', hl = 'DiagnosticVirtualTextHint' },
      }
      local diagnostic_counts = {}

      local get_diagnostic_count = function(buf_id)
        local res = {}
        for _, d in ipairs(vim.diagnostic.get(buf_id)) do
          res[d.severity] = (res[d.severity] or 0) + 1
        end
        return res
      end

      local track_diagnostics = vim.schedule_wrap(function(data)
        diagnostic_counts[data.buf] = vim.api.nvim_buf_is_valid(data.buf) and get_diagnostic_count(data.buf) or nil
        vim.cmd 'redrawstatus'
      end)
      vim.api.nvim_create_autocmd('DiagnosticChanged', { pattern = '*', callback = track_diagnostics })

      local section_diagnostics = function(args)
        if MiniStatusline.is_truncated(args.trunc_width) then
          return ''
        end

        local count = diagnostic_counts[vim.api.nvim_get_current_buf()]
        if count == nil then
          return ''
        end

        local t = {}
        for _, level in ipairs(diagnostic_levels) do
          local n = count[vim.diagnostic.severity[level.name]] or 0
          if n > 0 then
            table.insert(t, ' %#' .. level.hl .. '#[' .. level.text .. n .. ']%*')
          end
        end
        if #t == 0 then
          return ''
        end

        return table.concat(t, '')
      end

      statusline.setup {
        use_icons = false,
        content = {
          active = function()
            local mode, mode_hl = section_mode()
            local diagnostics = section_diagnostics { trunc_width = 75 }
            local filename = MiniStatusline.section_filename { trunc_width = 140 }
            local git = section_git { trunc_width = 40 }
            local fileinfo = MiniStatusline.section_fileinfo { trunc_width = 120 }
            local location = section_location()
            local prose = section_prose()
            local search = MiniStatusline.section_searchcount { trunc_width = 75 }

            return MiniStatusline.combine_groups {
              { hl = mode_hl, strings = { mode } },
              '%<', -- Mark general truncate point
              { hl = 'MiniStatuslineFilename', strings = { filename, git } },
              '%=', -- End left alignment
              { strings = { diagnostics, fileinfo } },
              { hl = 'TabLineSel', strings = { search, location, prose } },
            }
          end,
        },
      }
    end,
  },

  { -- Highlight, edit, and navigate code
    'nvim-treesitter/nvim-treesitter',
    branch = 'main',
    lazy = false,
    build = ':TSUpdate',
    config = function()
      local ensure_installed = {
        'bash',
        'c',
        'clojure',
        'cmake',
        'comment',
        'cpp',
        'c_sharp',
        'css',
        'dart',
        'diff',
        'dockerfile',
        'elixir',
        'gitcommit',
        'go',
        'html',
        'java',
        'javascript',
        'json',
        'lua',
        'luadoc',
        'markdown',
        'markdown_inline',
        'nix',
        'php',
        'po',
        'python',
        'query',
        'regex',
        'rst',
        'ruby',
        'rust',
        'scss',
        'sql',
        'terraform',
        'toml',
        'tsx',
        'typescript',
        'vim',
        'vimdoc',
        'yaml',
      }
      require('nvim-treesitter').setup()
      require('nvim-treesitter').install(ensure_installed)

      vim.api.nvim_create_autocmd('FileType', {
        callback = function(args)
          if not pcall(vim.treesitter.start, args.buf) then
            return
          end
          if vim.bo[args.buf].filetype == 'ruby' then
            -- Ruby indent rules rely on vim's regex syntax; keep it on alongside Treesitter.
            vim.bo[args.buf].syntax = 'ON'
          else
            vim.bo[args.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
          end
          if vim.bo[args.buf].filetype == 'markdown' then
            -- Fold headings (together with their subheadings), code blocks and lists.
            vim.wo[0][0].foldmethod = 'expr'
            vim.wo[0][0].foldexpr = 'v:lua.vim.treesitter.foldexpr()'
          end
        end,
      })
    end,
    -- There are additional nvim-treesitter modules that you can use to interact
    -- with nvim-treesitter. You should go explore a few and see what interests you:
    --
    --    - Incremental selection: Included, see `:help nvim-treesitter-incremental-selection-mod`
    --    - Show your current context: https://github.com/nvim-treesitter/nvim-treesitter-context
    --    - Treesitter + textobjects: https://github.com/nvim-treesitter/nvim-treesitter-textobjects
  },

  { -- Smooth scrolling.
    'karb94/neoscroll.nvim',
    opts = {
      duration_multiplier = 2 / 3,
      easing = 'cubic',
      -- The defaults without <C-u> and <C-d>, which skip the animation near an image (see half_page).
      mappings = { '<C-b>', '<C-f>', '<C-y>', '<C-e>', 'zt', 'zz', 'zb' },
    },
  },

  { -- File explorer.
    'nvim-neo-tree/neo-tree.nvim',
    dependencies = {
      'nvim-lua/plenary.nvim',
      'nvim-tree/nvim-web-devicons',
      'MunifTanjim/nui.nvim',
    },
    cmd = 'Neotree',
    keys = {
      { '<Tab>', ':Neotree reveal<CR>', silent = true },
    },
    opts = {
      filesystem = {
        filtered_items = {
          hide_dotfiles = false,
        },
        window = {
          mappings = {
            ['<Tab>'] = 'close_window',
            -- Keep the regular search, don't go into filter mode.
            ['/'] = 'noop',
          },
        },
      },
      window = {
        -- At most half of the screen on narrow terminals.
        width = function()
          return math.min(60, math.floor(vim.o.columns / 2))
        end,
      },
      event_handlers = {
        {
          event = 'file_open_requested',
          handler = function()
            require('neo-tree.command').execute { action = 'close' }
          end,
        },
      },
    },
  },

  { -- Auto-close delimiters.
    'windwp/nvim-autopairs',
    event = 'InsertEnter',
    config = true,
  },

  { -- Moves the argument to left or right side.
    'AndrewRadev/sideways.vim',
    keys = {
      { '<leader>,', ':SidewaysLeft<CR>' },
      { '<leader>.', ':SidewaysRight<CR>' },
    },
  },

  { -- Switch segments of text with predefined replacements.
    'AndrewRadev/switch.vim',
  },

  { -- Switch between vim splits and tmux splits.
    'christoomey/vim-tmux-navigator',
    init = function()
      vim.g.tmux_navigator_no_mappings = 1
    end,
    keys = {
      { '<M-Left>', ':TmuxNavigateLeft<CR>' },
      { '<M-Down>', ':TmuxNavigateDown<CR>' },
      { '<M-Up>', ':TmuxNavigateUp<CR>' },
      { '<M-Right>', ':TmuxNavigateRight<CR>' },
    },
  },

  { -- Indent guides.
    'lukas-reineke/indent-blankline.nvim',
    main = 'ibl',
    opts = {
      indent = {
        char = { '┆', '┇' },
      },
      scope = {
        enabled = true,
        highlight = 'NonText',
        show_start = false,
        show_end = false,
      },
    },
    config = function(_, opts)
      local hooks = require 'ibl.hooks'
      hooks.register(hooks.type.WHITESPACE, hooks.builtin.hide_first_space_indent_level)

      require('ibl').setup(opts)
    end,
  },

  { -- Edit GPG encrypted files.
    'jamessan/vim-gnupg',
    init = function()
      -- Do not let gpg start pinentry-curses because it fights with Neovim for keys.
      vim.g.GPGExecutable = 'gpg --trust-model always --pinentry-mode error'

      -- Ask for the passphrase in Neovim instead and cache it in gpg-agent before vim-gnupg decrypts.
      vim.api.nvim_create_autocmd('BufReadCmd', {
        pattern = '*.{gpg,asc,pgp}',
        callback = function(args)
          if vim.fn.filereadable(args.file) == 0 then
            return
          end

          local check = vim.system({ 'gpg', '--batch', '--status-fd', '1', '--pinentry-mode', 'error', '--output', '/dev/null', '--decrypt', args.file }):wait()
          if not check.stdout:find 'pkdecrypt_failed' then
            return
          end

          local passphrase = vim.fn.inputsecret 'Passphrase: '
          vim
            .system(
              { 'gpg', '--batch', '--pinentry-mode', 'loopback', '--passphrase-fd', '0', '--output', '/dev/null', '--decrypt', args.file },
              { stdin = passphrase }
            )
            :wait()
        end,
      })
    end,
  },

  { -- Handle line and column numbers in file names.
    'kopischke/vim-fetch',
  },

  {
    -- Multi-line support for f, F, t & T.
    'dahu/vim-fanfingtastic',
  },

  { -- Colorscheme.
    'EdenEast/nightfox.nvim',
    priority = 1000, -- Make sure to load this before all the other start plugins.
    init = function()
      local theme = os.getenv 'THEME'

      if theme == nil then
        vim.cmd.colorscheme 'nightfox'
        return
      end

      vim.cmd.colorscheme(theme)

      local function hi(hl, opts)
        local hl_opts = opts or {}

        if opts.fg then
          hl_opts.fg = os.getenv(opts.fg)
        end
        if opts.bg then
          hl_opts.bg = os.getenv(opts.bg)
        end

        vim.api.nvim_set_hl(0, hl, hl_opts)
      end

      hi('Normal', { bg = 'THEME_BG0' })
      hi('NormalNC', { bg = 'THEME_BG0' })

      hi('TabLine', { fg = 'THEME_FG1', bg = 'THEME_BG0' })
      hi('TabLineSel', { fg = 'THEME_WHITE', bg = 'THEME_BG3', bold = true })

      hi('IncSearch', { fg = 'THEME_BLACK', bg = 'THEME_YELLOW', bold = true })

      hi('StatuslineModeCommand', { fg = 'THEME_YELLOW', bg = 'THEME_BG0' })
      hi('StatuslineModeNormal', { fg = 'THEME_BLUE', bg = 'THEME_BG0' })
      hi('StatuslineModeInsert', { fg = 'THEME_GREEN', bg = 'THEME_BG0' })
      hi('StatuslineModeVisual', { fg = 'THEME_MAGENTA', bg = 'THEME_BG0' })
      hi('StatuslineModeReplace', { fg = 'THEME_RED', bg = 'THEME_BG0' })
      hi('StatuslineModeOther', { fg = 'THEME_ORANGE', bg = 'THEME_BG0' })
    end,
  },

  { -- Convert between color notations.
    'NTBBloodbath/color-converter.nvim',
    config = function()
      local color_converter = require 'color-converter'

      color_converter.setup {}

      vim.api.nvim_create_user_command('ColorConverterToHex', function()
        color_converter.to_hex()
      end, {})

      vim.api.nvim_create_user_command('ColorConverterToRgb', function()
        color_converter.to_rgb()
      end, {})

      vim.api.nvim_create_user_command('ColorConverterToHsl', function()
        color_converter.to_hsl()
      end, {})
    end,
  },

  { -- Images in Markdown, drawn with the kitty graphics protocol.
    'folke/snacks.nvim',
    priority = 1000,
    lazy = false,
    opts = {
      image = {
        enabled = true,
        -- A terminal without the kitty graphics protocol draws no images, so
        -- the float would open empty there.
        doc = { float = false },
      },
    },
  },

  {
    'olimorris/codecompanion.nvim',
    version = 'v18.5.1',
    dependencies = {
      { 'nvim-lua/plenary.nvim', branch = 'master' },
      'nvim-treesitter/nvim-treesitter',
    },
    config = function()
      require('codecompanion').setup {
        strategies = {
          chat = {
            adapter = 'anthropic',
            keymaps = {
              close = {
                -- Don't close on <C-c>
                modes = { n = '<Nop>', i = '<Nop>' },
              },
            },
          },
        },
        adapters = {
          acp = {
            opts = {
              show_presets = false,
            },
          },
        },
      }

      -- Toggle CodeCompanion chat buffer
      vim.keymap.set({ 'n' }, '<Leader>a', '<cmd>CodeCompanionChat Toggle<CR>', { noremap = true, silent = true })

      -- Expand 'cc' into 'CodeCompanion' in the command line
      vim.cmd [[cab cc CodeCompanion]]

      -- TODO: https://codecompanion.olimorris.dev/configuration/prompt-library
    end,
  },
}

local function search_for_diff_marker()
  vim.cmd '/\\v[=><]{4,}'
end

vim.api.nvim_create_user_command('SearchForDiffMarker', search_for_diff_marker, {})

vim.api.nvim_create_user_command('ReverseLines', function(opts)
  if opts.range > 0 then
    -- Work with visual selection
    vim.cmd(string.format('%d,%dg/^/m%d', opts.line1, opts.line2, opts.line1 - 1))
  else
    -- Work with entire buffer
    vim.cmd 'g/^/m0'
  end
end, { range = true })

local MD_PORT = 7777

local function md_port_free()
  local server = vim.uv.new_tcp()
  local ok = pcall(function()
    assert(server:bind('0.0.0.0', MD_PORT))
  end)
  server:close()
  return ok
end

vim.api.nvim_create_user_command('Md', function()
  local file = vim.fn.expand '%:p'
  if file == '' then
    vim.notify('Md: buffer has no file', vim.log.levels.ERROR)
    return
  end
  local cwd = vim.fn.getcwd()
  local rel = vim.fn.fnamemodify(file, ':.')
  if rel == file then
    vim.notify('Md: file is outside cwd ' .. cwd, vim.log.levels.ERROR)
    return
  end
  if md_port_free() then
    vim.fn.jobstart { vim.fn.expand '~/sh/md.js', cwd, '0.0.0.0:' .. tostring(MD_PORT) }
  end
  local host = vim.env.MD_HOSTNAME or 'localhost'
  local url = 'http://' .. host .. ':' .. MD_PORT .. '/' .. rel
  vim.fn.setreg('*', url)
  vim.fn.setreg('+', url)
  vim.notify('Md: preview at ' .. url .. ' (copied to clipboard)', vim.log.levels.INFO)
end, {})

vim.api.nvim_create_user_command('CopyPath', function()
  local file = vim.fn.expand '%:p'
  if file == '' then
    vim.notify('CopyPath: buffer has no file', vim.log.levels.ERROR)
    return
  end
  vim.fn.setreg('*', file)
  vim.fn.setreg('+', file)
  vim.notify('CopyPath: ' .. file .. ' (copied to clipboard)', vim.log.levels.INFO)
end, {})

-- The line beneath this is called `modeline`. See `:help modeline`
-- vim: ts=2 sts=2 sw=2 et
